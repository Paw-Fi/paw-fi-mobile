import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/households/data/services/device_registration_service.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:supabase_flutter/supabase_flutter.dart';

ExpenseEntry _entry(String id, DateTime date) => ExpenseEntry(
      id: id,
      userId: 'user-1',
      date: date,
      amountCents: 1000,
      createdAt: date,
      type: 'expense',
      category: 'food',
      currency: 'USD',
    );

ExpenseEntry _recurringTemplate(String id, DateTime date) => ExpenseEntry(
      id: id,
      userId: 'user-1',
      date: date,
      amountCents: 1000,
      createdAt: date,
      type: 'expense',
      category: 'food',
      currency: 'USD',
      isRecurring: true,
    );

class _FakeTransactionsFeedService extends TransactionsFeedService {
  int summaryCallCount = 0;
  int pageCallCount = 0;
  int allPagesCallCount = 0;
  final fetchedQueries = <TransactionsFeedQuery>[];

  TransactionsFeedSummary summary = const TransactionsFeedSummary(
    transactionCount: 3,
    expenseTotal: 30,
    incomeTotal: 0,
    hasMultipleCurrencies: false,
    categorySummaries: <TransactionsFeedCategorySummary>[
      TransactionsFeedCategorySummary(
        category: 'food',
        amount: 30,
        transactionCount: 3,
      ),
    ],
    yearlyPeriodTotals: <DateTime, double>{},
  );

  final List<TransactionsFeedPageResult> pages;
  final Object? allPagesError;

  final Future<void> Function()? beforePage;
  final Future<void> Function()? beforeAllPages;

  _FakeTransactionsFeedService(this.pages,
      {this.allPagesError, this.beforePage, this.beforeAllPages});

  @override
  Future<TransactionsFeedPageResult> fetchPage(
    TransactionsFeedQuery query, {
    TransactionsFeedCursor? cursor,
  }) async {
    fetchedQueries.add(query);
    final pageIndex = pageCallCount;
    pageCallCount += 1;
    await beforePage?.call();
    return pages[pageIndex];
  }

  @override
  Future<List<ExpenseEntry>> fetchAllPages(TransactionsFeedQuery query) async {
    allPagesCallCount += 1;
    await beforeAllPages?.call();
    if (allPagesError != null) throw allPagesError!;
    final items = <ExpenseEntry>[];
    for (final page in pages) {
      items.addAll(page.items);
      if (!page.hasMore) {
        break;
      }
    }
    return items;
  }

  @override
  Future<TransactionsFeedSummary> fetchSummary(
      TransactionsFeedQuery query) async {
    fetchedQueries.add(query);
    summaryCallCount += 1;
    return summary;
  }
}

void main() {
  TransactionsFeedQuery buildQuery(
      {String userId = 'user-1', String? householdId, String? accountId}) {
    return TransactionsFeedQuery(
      userId: userId,
      householdId: householdId,
      selectedAccountId: accountId,
      selectedCurrency: 'USD',
      selectedCategory: null,
      selectedType: 'all',
      searchQuery: '',
      startDate: null,
      endDate: null,
    );
  }

  test('query identity ignores primary currency when selected set is present',
      () {
    final usdPrimary = buildQuery().copyWith(
      selectedCurrency: 'USD',
      selectedCurrencies: const ['USD', 'EUR'],
    );
    final eurPrimary = buildQuery().copyWith(
      selectedCurrency: 'EUR',
      selectedCurrencies: const ['eur', 'usd'],
    );

    expect(usdPrimary, eurPrimary);
    expect(usdPrimary.hashCode, eurPrimary.hashCode);
  });

  test('bounded unfiltered pages use the analytics-aware RPC', () {
    final query = buildQuery().copyWith(
      startDate: DateTime(2025, 11, 1),
      endDate: DateTime(2026, 5, 31),
      selectedCurrencies: const ['USD', 'EUR'],
    );

    expect(
      transactionsPageRpcNameForTesting(query),
      'get_user_transactions_page_v6',
    );
  });

  test('filtered pages use the analytics-aware transaction RPC', () {
    final query = buildQuery().copyWith(
      startDate: DateTime(2026, 5, 1),
      endDate: DateTime(2026, 5, 31),
      selectedCategory: 'food',
    );

    expect(
      transactionsPageRpcNameForTesting(query),
      'get_user_transactions_page_v6',
    );
  });

  test('ranges over 800 days use the analytics-aware transaction RPC', () {
    final query = buildQuery().copyWith(
      startDate: DateTime(2023, 1, 1),
      endDate: DateTime(2026, 1, 1),
    );

    expect(
      transactionsPageRpcNameForTesting(query),
      'get_user_transactions_page_v6',
    );
  });

  test('transaction summaries use analytics-aware RPC', () {
    expect(
      transactionsSummaryRpcNameForTesting(),
      'get_user_transactions_summary_v2',
    );
  });

  test('loads summary and first page initially', () async {
    final service = _FakeTransactionsFeedService([
      TransactionsFeedPageResult(
        items: [_entry('a', DateTime(2026, 4, 2))],
        hasMore: true,
        nextCursor: TransactionsFeedCursor(
          date: DateTime(2026, 4, 2),
          createdAt: DateTime(2026, 4, 2, 10),
          id: 'a',
        ),
      ),
    ]);

    final container = ProviderContainer(
      overrides: [
        transactionsFeedServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);

    final query = buildQuery();
    await container
        .read(transactionsFeedProvider(query).notifier)
        .loadInitial();

    final state = container.read(transactionsFeedProvider(query));
    expect(service.summaryCallCount, 1);
    expect(service.pageCallCount, 1);
    expect(state.items.map((expense) => expense.id).toList(), ['a']);
    expect(state.summary.expenseTotal, 30);
    expect(state.hasMore, isTrue);
  });

  test('optimistic entries render before an initial remote page exists', () {
    final query = buildQuery().copyWith(selectedAccountId: 'wallet-1');
    final notifier = TransactionsFeedNotifier(
      service: _FakeTransactionsFeedService(const []),
      query: query,
    );
    addTearDown(notifier.dispose);

    notifier.applyOptimisticEntries([
      ExpenseEntry(
        id: 'transfer:optimistic-transfer-1:out',
        userId: 'user-1',
        date: DateTime(2026, 7, 28),
        amountCents: 2500,
        currency: 'USD',
        category: 'transfers',
        createdAt: DateTime.utc(2026, 7, 28, 12),
        walletId: 'wallet-1',
        type: 'expense',
        analyticsClass: 'transfer_out',
        analyticsSpendingMultiplier: 0,
        analyticsCountsTowardIncome: false,
      ),
    ]);

    expect(
      notifier.state.items.map((entry) => entry.id),
      ['transfer:optimistic-transfer-1:out'],
    );
  });

  test('an edited row stays in the list its counting fields put it in', () {
    // As the backend sends them: positive cents, the counting fields decide.
    ExpenseEntry row(
      String id, {
      required String type,
      required int multiplier,
      bool countsTowardIncome = false,
    }) =>
        ExpenseEntry(
          id: id,
          userId: 'user-1',
          date: DateTime(2026, 7, 28),
          createdAt: DateTime.utc(2026, 7, 28, 12),
          amountCents: 4000,
          currency: 'USD',
          category: 'shopping',
          type: type,
          analyticsSpendingMultiplier: multiplier,
          analyticsCountsTowardIncome: countsTowardIncome,
        );
    final rows = [
      row('purchase', type: 'expense', multiplier: 1),
      row('refund', type: 'income', multiplier: -1),
      row('salary', type: 'income', multiplier: 0, countsTowardIncome: true),
      row('card-payment', type: 'expense', multiplier: 0),
      row('transfer-in', type: 'income', multiplier: 0),
    ];

    List<String> listed(String type) {
      final notifier = TransactionsFeedNotifier(
        service: _FakeTransactionsFeedService(const []),
        query: buildQuery().copyWith(selectedType: type),
      );
      addTearDown(notifier.dispose);
      notifier.applyOptimisticEntries(rows);
      return [for (final item in notifier.state.items) item.id];
    }

    expect(listed('expense'), unorderedEquals(['purchase', 'refund']));
    expect(listed('income'), ['salary']);
    expect(listed('all'), hasLength(rows.length));
  });

  test('an amount typed with a decimal comma is asked for with a point', () {
    String? asked(String typed) =>
        buildQuery().copyWith(searchQuery: typed).normalizedSearchQuery;
    expect(asked(' 12,50 '), '12.50');
    expect(asked('12.50'), '12.50');
    expect(asked('Starbucks'), 'Starbucks');
    expect(asked(' '), isNull);
  });

  test('a row saved during a search is listed by merchant and amount', () {
    final row = ExpenseEntry(
      id: 'coffee',
      userId: 'user-1',
      date: DateTime(2026, 7, 28),
      createdAt: DateTime.utc(2026, 7, 28, 12),
      amountCents: 1250,
      currency: 'USD',
      category: 'food',
      rawText: 'coffee',
      merchant: 'Starbucks',
      type: 'expense',
    );
    bool listed(String search) {
      final notifier = TransactionsFeedNotifier(
        service: _FakeTransactionsFeedService(const []),
        query: buildQuery().copyWith(searchQuery: search),
      );
      addTearDown(notifier.dispose);
      notifier.applyOptimisticEntries([row]);
      return notifier.state.items.isNotEmpty;
    }

    for (final search in ['starbucks', '12.50', '12,50', '12.5', '']) {
      expect(listed(search), isTrue, reason: search);
    }
    expect(listed('12.51'), isFalse);
  });

  test('loadMore appends next page and preserves summary', () async {
    final service = _FakeTransactionsFeedService([
      TransactionsFeedPageResult(
        items: [_entry('a', DateTime(2026, 4, 2))],
        hasMore: true,
        nextCursor: TransactionsFeedCursor(
          date: DateTime(2026, 4, 2),
          createdAt: DateTime(2026, 4, 2, 10),
          id: 'a',
        ),
      ),
      TransactionsFeedPageResult(
        items: [_entry('b', DateTime(2026, 4, 1))],
        hasMore: false,
        nextCursor: null,
      ),
    ]);

    final container = ProviderContainer(
      overrides: [
        transactionsFeedServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);

    final query = buildQuery();
    final notifier = container.read(transactionsFeedProvider(query).notifier);
    await notifier.loadInitial();
    await notifier.loadMore();

    final state = container.read(transactionsFeedProvider(query));
    expect(state.items.map((expense) => expense.id).toList(), ['a', 'b']);
    expect(state.summary.expenseTotal, 30);
    expect(state.hasMore, isFalse);
  });

  test(
      'addingExpenses merges built-in category variants into canonical summary',
      () {
    final summary = const TransactionsFeedSummary(
      transactionCount: 1,
      expenseTotal: 11,
      incomeTotal: 0,
      hasMultipleCurrencies: false,
      categorySummaries: <TransactionsFeedCategorySummary>[
        TransactionsFeedCategorySummary(
          category: 'takeout/delivery',
          amount: 11,
          transactionCount: 1,
        ),
      ],
      yearlyPeriodTotals: <DateTime, double>{},
    ).addingExpenses([
      ExpenseEntry(
        id: 'projected',
        date: DateTime(2026, 4, 4),
        amountCents: 2200,
        createdAt: DateTime(2026, 4, 4),
        category: 'Takeout / Delivery',
        type: 'expense',
        currency: 'USD',
      ),
      ExpenseEntry(
        id: 'custom',
        date: DateTime(2026, 4, 4),
        amountCents: 3300,
        createdAt: DateTime(2026, 4, 4),
        category: 'cat insurance',
        type: 'expense',
        currency: 'USD',
      ),
    ]);

    expect(summary.categorySummaries.map((entry) => entry.category), [
      'takeout & delivery',
      'cat insurance',
    ]);
    expect(summary.categorySummaries.first.amount, 33);
    expect(summary.categorySummaries.first.transactionCount, 2);
    expect(summary.categorySummaries.last.amount, 33);
    expect(summary.categorySummaries.last.transactionCount, 1);
  });

  test('empty user skips remote fetches', () async {
    final service = _FakeTransactionsFeedService(const []);
    final container = ProviderContainer(
      overrides: [
        transactionsFeedServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);

    final query = buildQuery(userId: '');
    await container
        .read(transactionsFeedProvider(query).notifier)
        .loadInitial();

    final state = container.read(transactionsFeedProvider(query));
    expect(service.summaryCallCount, 0);
    expect(service.pageCallCount, 0);
    expect(state.items, isEmpty);
    expect(state.summary.expenseTotal, 0);
  });

  test('refresh reloads summary and first page', () async {
    final service = _FakeTransactionsFeedService([
      TransactionsFeedPageResult(
        items: [_entry('a', DateTime(2026, 4, 2))],
        hasMore: false,
        nextCursor: null,
      ),
      TransactionsFeedPageResult(
        items: [_entry('b', DateTime(2026, 4, 1))],
        hasMore: false,
        nextCursor: null,
      ),
    ]);

    final container = ProviderContainer(
      overrides: [
        transactionsFeedServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);

    final query = buildQuery();
    final notifier = container.read(transactionsFeedProvider(query).notifier);
    await notifier.loadInitial();
    await notifier.refresh();

    final state = container.read(transactionsFeedProvider(query));
    expect(service.summaryCallCount, 2);
    expect(service.pageCallCount, 2);
    expect(state.items.map((expense) => expense.id).toList(), ['b']);
  });

  test('all items provider fetches every page and reacts to refresh signal',
      () async {
    final service = _FakeTransactionsFeedService([
      TransactionsFeedPageResult(
        items: [_entry('a', DateTime(2026, 4, 2))],
        hasMore: true,
        nextCursor: TransactionsFeedCursor(
          date: DateTime(2026, 4, 2),
          createdAt: DateTime(2026, 4, 2, 10),
          id: 'a',
        ),
      ),
      TransactionsFeedPageResult(
        items: [_entry('b', DateTime(2026, 4, 1))],
        hasMore: false,
        nextCursor: null,
      ),
    ]);
    final container = ProviderContainer(
      overrides: [
        transactionsFeedServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);

    final query = buildQuery();
    final initialItems =
        await container.read(transactionsFeedAllItemsProvider(query).future);

    expect(initialItems.map((expense) => expense.id).toList(), ['a', 'b']);
    expect(service.allPagesCallCount, 1);

    service.pages
      ..clear()
      ..add(
        TransactionsFeedPageResult(
          items: [_entry('c', DateTime(2026, 4, 3))],
          hasMore: false,
          nextCursor: null,
        ),
      );
    container.read(transactionsFeedRefreshSignalProvider.notifier).state++;

    final refreshedItems =
        await container.read(transactionsFeedAllItemsProvider(query).future);

    expect(refreshedItems.map((expense) => expense.id).toList(), ['c']);
    expect(service.allPagesCallCount, 2);
  });

  test('a shared expense signal refreshes only the matching wallet feed',
      () async {
    final date = DateTime(2026, 12, 2);
    final own = _entry('own', date)
        .copyWith(householdId: 'family', accountId: 'wallet');
    final partner = _entry('partner', date)
        .copyWith(userId: 'user-2', householdId: 'family', accountId: 'wallet');
    final remote = _FakeTransactionsFeedService([
      TransactionsFeedPageResult(
          items: [own], hasMore: false, nextCursor: null),
    ]);
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await database.upsertTransactions([own]);
    remote.summary = const TransactionsFeedSummary(
      transactionCount: 1,
      expenseTotal: 10,
      incomeTotal: 0,
      hasMultipleCurrencies: false,
      categorySummaries: [],
      yearlyPeriodTotals: {},
    );
    final container = ProviderContainer(overrides: [
      transactionsFeedServiceProvider.overrideWithValue(
        LocalFirstTransactionsFeedService(
            database: database, remote: remote, remoteEnabled: true),
      ),
    ]);
    addTearDown(container.dispose);
    final query = buildQuery(householdId: 'family', accountId: 'wallet');
    final feed = transactionsFeedProvider(query);
    final updated = Completer<void>();
    final subscription = container.listen(feed, (_, next) {
      if (next.items.any((row) => row.id == partner.id) &&
          !updated.isCompleted) {
        updated.complete();
      }
    });
    addTearDown(subscription.close);
    await container.read(feed.notifier).loadInitial();
    await container.read(feed.notifier).refresh(background: true);
    expect(container.read(feed).items.map((entry) => entry.id), ['own']);
    final initialCalls = remote.pageCallCount;
    remote.summary = remote.summary.addingExpenses([partner]);
    remote.pages
      ..clear()
      ..addAll(List.filled(
          initialCalls + 1,
          TransactionsFeedPageResult(
            items: [partner, own],
            hasMore: false,
            nextCursor: null,
          )));

    container
        .read(householdRemoteMutationRefreshSignalProvider('other').notifier)
        .state++;
    await pumpEventQueue();
    expect(remote.pageCallCount, initialCalls);

    container
        .read(householdRemoteMutationRefreshSignalProvider('family').notifier)
        .state++;
    expect(container.read(feed).items.map((entry) => entry.id), ['own']);
    await updated.future.timeout(const Duration(seconds: 2));
    expect(container.read(feed).items.map((entry) => entry.id),
        unorderedEquals(['own', 'partner']));
    expect(
        remote.fetchedQueries.every((requested) => requested == query), isTrue);
  });

  test('local-first service returns cached page before remote', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await database.upsertTransactions([
      ExpenseEntry(
        id: 'local_1',
        userId: 'user-1',
        date: DateTime(2026, 4, 4),
        amountCents: 1100,
        currency: 'USD',
        category: 'food',
        createdAt: DateTime.utc(2026, 4, 4, 10),
        type: 'expense',
      ),
    ]);
    final remote = _FakeTransactionsFeedService([
      TransactionsFeedPageResult(
        items: [_entry('remote_1', DateTime(2026, 4, 5))],
        hasMore: false,
        nextCursor: null,
      ),
    ]);
    remote.summary = const TransactionsFeedSummary(
      transactionCount: 1,
      expenseTotal: 22,
      incomeTotal: 0,
      hasMultipleCurrencies: false,
      categorySummaries: <TransactionsFeedCategorySummary>[
        TransactionsFeedCategorySummary(
          category: 'food',
          amount: 22,
          transactionCount: 1,
        ),
      ],
      yearlyPeriodTotals: <DateTime, double>{},
    );
    final service = LocalFirstTransactionsFeedService(
      database: database,
      remote: remote,
    );

    final query = buildQuery();
    final page = await service.fetchPage(query);
    final summary = await service.fetchSummary(query);
    final allItems = await service.fetchAllPages(query);

    expect(page.items.map((entry) => entry.id), ['local_1']);
    expect(summary.transactionCount, 1);
    expect(summary.expenseTotal, 22);
    expect(allItems.map((entry) => entry.id), ['remote_1']);
    expect(remote.pageCallCount, 0);
    expect(remote.summaryCallCount, 1);
    expect(remote.allPagesCallCount, 1);

    await service.refreshFromRemote(query);

    final refreshed = await service.fetchPage(query);
    expect(remote.pageCallCount, 1);
    expect(remote.summaryCallCount, 2);
    expect(refreshed.items.map((entry) => entry.id), ['remote_1']);
  });

  test('local-first service merges pending rows into remote all-pages history',
      () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final pending = ExpenseEntry(
      id: 'pending_1',
      userId: 'user-1',
      date: DateTime(2026, 4, 6),
      amountCents: 1100,
      currency: 'USD',
      category: 'food',
      createdAt: DateTime.utc(2026, 4, 6, 10),
      type: 'expense',
    );
    await database.writeOptimisticTransaction(
      entry: pending,
      clientMutationId: 'mutation-1',
      operation: 'create',
      payload: {'id': pending.id},
    );
    final remote = _FakeTransactionsFeedService([
      TransactionsFeedPageResult(
        items: [_entry('remote_1', DateTime(2026, 4, 5))],
        hasMore: false,
        nextCursor: null,
      ),
    ]);
    remote.summary = const TransactionsFeedSummary(
      transactionCount: 1,
      expenseTotal: 22,
      incomeTotal: 0,
      hasMultipleCurrencies: false,
      categorySummaries: <TransactionsFeedCategorySummary>[
        TransactionsFeedCategorySummary(
          category: 'food',
          amount: 22,
          transactionCount: 1,
        ),
      ],
      yearlyPeriodTotals: <DateTime, double>{},
    );
    final service = LocalFirstTransactionsFeedService(
      database: database,
      remote: remote,
    );

    final query = buildQuery();
    final summary = await service.fetchSummary(query);
    final allItems = await service.fetchAllPages(query);

    expect(summary.transactionCount, 2);
    expect(summary.expenseTotal, 33);
    expect(allItems.map((entry) => entry.id), ['pending_1', 'remote_1']);
    expect(remote.summaryCallCount, 1);
    expect(remote.allPagesCallCount, 1);
  });

  test('local-first summary keeps optimistic deletes out of totals', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final deleted = _entry('deleted_1', DateTime(2026, 4, 5));
    await database.upsertTransactions([deleted]);
    await database.writeOptimisticTransactionDelete(
      entries: [deleted],
      clientMutationId: 'delete-mutation-1',
      payload: {'id': deleted.id},
    );
    final remote = _FakeTransactionsFeedService(const []);
    remote.summary = const TransactionsFeedSummary(
      transactionCount: 1,
      expenseTotal: 10,
      incomeTotal: 0,
      hasMultipleCurrencies: false,
      categorySummaries: <TransactionsFeedCategorySummary>[],
      yearlyPeriodTotals: <DateTime, double>{},
    );
    final service = LocalFirstTransactionsFeedService(
      database: database,
      remote: remote,
    );

    final summary = await service.fetchSummary(buildQuery());

    expect(summary.transactionCount, 0);
    expect(summary.expenseTotal, 0);
    expect(remote.summaryCallCount, 0);
  });

  test('local-first service does not hide remote authorization failures',
      () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await database.upsertTransactions([
      _entry('cached-household-row', DateTime(2026, 4, 5)),
    ]);
    final remote = _FakeTransactionsFeedService(
      const <TransactionsFeedPageResult>[],
      allPagesError: const PostgrestException(
        message: 'Unauthorized household bounded transaction access',
        code: '42501',
      ),
    );
    final service = LocalFirstTransactionsFeedService(
      database: database,
      remote: remote,
    );

    await expectLater(
      service.fetchAllPages(buildQuery()),
      throwsA(
        isA<PostgrestException>().having(
          (error) => error.code,
          'code',
          '42501',
        ),
      ),
    );
  });

  for (final read in ['page refresh', 'history', 'refresh history']) {
    test('expenses confirmed during $read survive SQLite reopen', () async {
      final root = await Directory.systemTemp.createTemp('moneko-feed-retry-');
      MonekoDatabase open() => MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite.sqlite3.open('${root.path}/transactions.sqlite'));
      var database = open();
      addTearDown(() async {
        await database.close();
        await root.delete(recursive: true);
      });

      final baseline = _entry('server-existing', DateTime(2026, 4, 3));
      final older = _entry('optimistic_ai_input_older_0', DateTime(2026, 4, 4));
      final retried =
          _entry('optimistic_ai_input_retry_0', DateTime(2026, 4, 6));
      await database.upsertTransactions([baseline]);
      for (final entry in [older, retried]) {
        await database.writeOptimisticTransaction(
          entry: entry,
          clientMutationId: 'mobile:${entry.id}',
          operation: 'create',
          payload: {'aiCaptureId': entry.id},
        );
      }

      final reading = Completer<void>();
      final release = Completer<void>();
      Future<void> delayResponse() {
        reading.complete();
        return release.future;
      }

      final remote = _FakeTransactionsFeedService([
        TransactionsFeedPageResult(
            items: [baseline],
            hasMore: read == 'refresh history',
            nextCursor: null),
      ],
          beforePage: read == 'page refresh' ? delayResponse : null,
          beforeAllPages: read == 'page refresh' ? null : delayResponse);
      final service =
          LocalFirstTransactionsFeedService(database: database, remote: remote);
      final query = buildQuery();
      final pendingRead = read == 'history'
          ? service.fetchAllPages(query)
          : service.refreshFromRemote(query);
      await reading.future;
      for (final entry in [older, retried]) {
        await database.replaceOptimisticTransaction(
          optimisticId: entry.id,
          savedEntry: entry.copyWith(id: 'saved-${entry.id}'),
          clientMutationId: 'mobile:${entry.id}',
        );
      }
      release.complete();
      await pendingRead;

      await database.close();
      database = open();
      final rows = await database.getRecentTransactions(
          userId: 'user-1', householdId: null);
      expect(rows.map((row) => row.id),
          ['saved-${retried.id}', 'saved-${older.id}', baseline.id]);
      final totals = await database.getTransactionsFeedSummary(
          const LocalTransactionsFeedQuery(
              userId: 'user-1',
              householdId: null,
              currency: 'USD',
              pageSize: 60));
      expect(totals.expenseTotalCents, 3000);
    });
  }

  test('local-first service removes synced local rows missing from remote page',
      () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await database.upsertTransactions([
      ExpenseEntry(
        id: 'stale_deleted',
        userId: 'user-1',
        date: DateTime(2026, 4, 4),
        amountCents: 1100,
        currency: 'USD',
        category: 'food',
        createdAt: DateTime.utc(2026, 4, 4, 10),
        type: 'expense',
      ),
    ]);
    final remote = _FakeTransactionsFeedService([
      const TransactionsFeedPageResult(
        items: <ExpenseEntry>[],
        hasMore: false,
        nextCursor: null,
      ),
    ]);
    remote.summary = const TransactionsFeedSummary.empty();
    final service = LocalFirstTransactionsFeedService(
      database: database,
      remote: remote,
    );

    await service.refreshFromRemote(buildQuery());

    final rows = await database.getRecentTransactions(
      userId: 'user-1',
      householdId: null,
      limit: 20,
    );
    expect(rows, isEmpty);
  });

  test('local-first service falls back to remote when cache is empty',
      () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final remote = _FakeTransactionsFeedService([
      TransactionsFeedPageResult(
        items: [_entry('remote_1', DateTime(2026, 4, 5))],
        hasMore: false,
        nextCursor: null,
      ),
    ]);
    final service = LocalFirstTransactionsFeedService(
      database: database,
      remote: remote,
    );

    final page = await service.fetchPage(buildQuery());
    final cached = await database.getRecentTransactions(
      userId: 'user-1',
      householdId: null,
      limit: 10,
    );

    expect(page.items.map((entry) => entry.id), ['remote_1']);
    expect(remote.pageCallCount, 1);
    expect(cached.map((entry) => entry.id), ['remote_1']);
  });

  test('local-first feed never returns a recurring template from remote rows',
      () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final occurrence = _entry('confirmed-occurrence', DateTime(2026, 4, 5));
    final remote = _FakeTransactionsFeedService([
      TransactionsFeedPageResult(
        items: [
          _recurringTemplate('recurring-template', DateTime(2026, 4, 5)),
          occurrence,
        ],
        hasMore: false,
        nextCursor: null,
      ),
    ]);
    final service = LocalFirstTransactionsFeedService(
      database: database,
      remote: remote,
    );

    final items = await service.fetchAllPages(buildQuery());

    expect(items.map((entry) => entry.id), ['confirmed-occurrence']);
    expect(items.single.isRecurring, isFalse);
  });
}
