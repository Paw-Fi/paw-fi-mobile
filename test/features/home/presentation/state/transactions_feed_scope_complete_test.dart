import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';

const _user = 'user-1';

TransactionsFeedQuery _query({
  String? category,
  String? accountId,
  String search = '',
  DateTime? start,
  DateTime? end,
  String? householdId,
}) => TransactionsFeedQuery(
  userId: _user,
  householdId: householdId,
  selectedCurrency: 'EUR',
  selectedCategory: category,
  selectedAccountId: accountId,
  selectedType: 'all',
  searchQuery: search,
  startDate: start,
  endDate: end,
);

ExpenseEntry _entry(
  String id,
  int cents, {
  DateTime? date,
  String category = 'food',
  String? userId = _user,
  String? contactId,
  String? walletId,
}) => ExpenseEntry(
  id: id,
  userId: userId,
  contactId: contactId,
  date: date ?? DateTime(2026, 9, 20),
  createdAt: DateTime.utc(2026, 9, 20, 12),
  updatedAt: DateTime.utc(2026, 9, 20, 12),
  amountCents: cents,
  currency: 'EUR',
  category: category,
  walletId: walletId,
  type: 'expense',
);

/// A server whose every call is counted.
class _Backend extends TransactionsFeedService {
  List<ExpenseEntry> items = [];
  int? reportedCount;
  int pageCalls = 0;
  int summaryCalls = 0;

  int get calls => pageCalls + summaryCalls;

  @override
  Future<TransactionsFeedPageResult> fetchPage(
    TransactionsFeedQuery query, {
    TransactionsFeedCursor? cursor,
  }) async {
    pageCalls++;
    return TransactionsFeedPageResult(
      items: items,
      hasMore: false,
      nextCursor: null,
    );
  }

  @override
  Future<TransactionsFeedSummary> fetchSummary(
    TransactionsFeedQuery query,
  ) async {
    summaryCalls++;
    return TransactionsFeedSummary(
      transactionCount: reportedCount ?? items.length,
      expenseTotal: 999,
      incomeTotal: 0,
      hasMultipleCurrencies: false,
      categorySummaries: const [],
      yearlyPeriodTotals: const {},
    );
  }
}

void main() {
  late MonekoDatabase database;
  late _Backend backend;
  late LocalFirstTransactionsFeedService service;

  setUp(() {
    database = MonekoDatabase.inMemory();
    backend = _Backend();
    service = LocalFirstTransactionsFeedService(
      database: database,
      remote: backend,
    );
  });

  tearDown(() => database.close());

  void verify({
    String? householdId,
    LocalSyncScopeKind kind = LocalSyncScopeKind.transactions,
  }) {
    database.markSyncScope(
      userId: _user,
      scopeKey: localScopeKey(userId: _user, householdId: householdId),
      kind: kind,
      isComplete: true,
    );
  }

  Future<TransactionsFeedNotifier> open(TransactionsFeedQuery query) async {
    final notifier = TransactionsFeedNotifier(service: service, query: query);
    addTearDown(notifier.dispose);
    await notifier.loadInitial();
    await pumpEventQueue();
    return notifier;
  }

  group('a verified Space', () {
    setUp(() async {
      await database.upsertTransactions([
        _entry('a', 2000, category: 'food'),
        _entry('b', 500, category: 'travel', date: DateTime(2026, 8, 3)),
        _entry('c', 1500, category: 'food', date: DateTime(2026, 8, 9)),
      ]);
      verify();
    });

    test('opens any filter without asking the server', () async {
      for (final query in [
        _query(),
        _query(category: 'travel'),
        _query(search: 'trav'),
        _query(start: DateTime(2026, 8), end: DateTime(2026, 8, 31)),
      ]) {
        final notifier = await open(query);
        expect(notifier.state.hasLoadedInitial, isTrue);
        expect(notifier.state.isLoading, isFalse);
      }
      expect(backend.calls, 0);
    });

    test('summarises from the device, pending rows included', () async {
      final month = _query(
        start: DateTime(2026, 8),
        end: DateTime(2026, 8, 31),
      );
      final notifier = await open(month);
      expect(notifier.state.items.map((item) => item.id), ['c', 'b']);
      expect(notifier.state.summary.transactionCount, 2);
      expect(notifier.state.summary.expenseTotal, 20);

      await database.writeOptimisticTransaction(
        entry: _entry('optimistic_1', 700, date: DateTime(2026, 8, 20)),
        clientMutationId: 'mobile:optimistic_1',
        operation: 'create',
        payload: const {},
      );
      await notifier.refresh();

      expect(notifier.state.summary.transactionCount, 3);
      expect(notifier.state.summary.expenseTotal, 27);
      expect(backend.calls, 0);
    });

    test('reads every page from the device', () async {
      final all = await service.fetchAllPages(_query());
      expect(all.map((item) => item.id), ['a', 'c', 'b']);
      expect(backend.calls, 0);
    });

    test('has nothing to reconcile', () async {
      await service.refreshFromRemote(_query());
      expect(service.needsReconciliation(_query()), isFalse);
      expect(backend.calls, 0);
    });

    test('a refresh pulls server changes instead of re-reading pages', () async {
      final pulled = <String>[];
      final refreshing = LocalFirstTransactionsFeedService(
        database: database,
        remote: backend,
        pullChanges: (userId) async => pulled.add(userId),
      );
      await refreshing.refreshFromRemote(_query());
      expect(pulled, [_user]);
      expect(backend.calls, 0);

      // An unverified Space is still reconciled page by page.
      await refreshing.refreshFromRemote(_query(householdId: 'space-1'));
      expect(pulled, [_user]);
      expect(backend.calls, greaterThan(0));

      // Offline, nothing is asked at all.
      final offline = LocalFirstTransactionsFeedService(
        database: database,
        remote: backend,
        remoteEnabled: false,
        pullChanges: (userId) async => pulled.add(userId),
      );
      await offline.refreshFromRemote(_query());
      expect(pulled, [_user]);
    });

    test('still asks the server about another Space', () async {
      await open(_query(householdId: 'space-1'));
      expect(backend.calls, greaterThan(0));
    });

    test('needs verified transfers before a wallet is read locally', () async {
      final wallet = _query(accountId: 'wallet-1');
      expect(service.needsReconciliation(wallet), isTrue);

      verify(kind: LocalSyncScopeKind.transfers);
      expect(service.needsReconciliation(wallet), isFalse);
      await open(wallet);
      expect(backend.calls, 0);
    });
  });

  group('an unverified Space', () {
    test('keeps reconciling with the server', () async {
      backend.items = [_entry('a', 2000)];
      final notifier = await open(_query());
      expect(backend.pageCalls, greaterThan(0));
      expect(notifier.state.summary.expenseTotal, 999);
    });

    test('caches a contact-saved Personal row under the caller', () async {
      backend.items = [
        _entry('own', 2000),
        _entry('via-contact', 300, userId: null, contactId: 'contact-1'),
      ];
      await open(_query());

      final cached = await database.getTransactionByIdOrClientRecordId(
        'via-contact',
      );
      expect(cached?.userId, _user);
    });

    test(
      'does not repeat a full re-read for a difference it cannot close',
      () async {
        backend.items = [_entry('a', 2000)];
        backend.reportedCount = 5;

        await service.refreshFromRemote(_query());
        final afterFirst = backend.pageCalls;
        await database.upsertTransactions([_entry('z', 100)]);
        await database.deleteTransactionsByIds(['z']);
        await service.refreshFromRemote(_query());
        await database.upsertTransactions([_entry('y', 100)]);
        await database.deleteTransactionsByIds(['y']);
        await service.refreshFromRemote(_query());

        // First pass: the page, then one full re-read. Later passes: the page.
        expect(afterFirst, 2);
        expect(backend.pageCalls, 4);
      },
    );

    test('re-reads in full again when the difference changes', () async {
      backend.items = [_entry('a', 2000)];
      backend.reportedCount = 5;
      await service.refreshFromRemote(_query());
      expect(backend.pageCalls, 2);

      backend.reportedCount = 6;
      await database.upsertTransactions([_entry('z', 100)]);
      await database.deleteTransactionsByIds(['z']);
      await service.refreshFromRemote(_query());
      expect(backend.pageCalls, 4);
    });
  });
}
