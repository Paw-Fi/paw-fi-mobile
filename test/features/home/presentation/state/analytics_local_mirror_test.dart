import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';

const _user = 'user-1';

ExpenseEntry _entry(
  String id, {
  int amountCents = 1000,
  int day = 0,
  String? householdId,
  String? splitGroupId,
  bool isRecurring = false,
}) {
  final date = DateTime(2026, 1, 1).add(Duration(days: day));
  return ExpenseEntry(
    id: id,
    userId: _user,
    householdId: householdId,
    splitGroupId: splitGroupId,
    isRecurring: isRecurring,
    date: date,
    amountCents: amountCents,
    currency: 'EUR',
    createdAt: date.toUtc(),
    updatedAt: date.toUtc(),
    type: 'expense',
  );
}

void main() {
  late MonekoDatabase database;
  late ProviderContainer container;

  setUp(() {
    database = MonekoDatabase.inMemory();
    container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((ref) async => database),
        // Offline: any request to the server would fail the test's premise.
        networkReachabilityProvider.overrideWith((ref) => Stream.value(false)),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  void verifyPersonalSpace() {
    database.markSyncScope(
      userId: _user,
      scopeKey: localScopeKey(userId: _user, householdId: null),
      kind: LocalSyncScopeKind.transactions,
      isComplete: true,
    );
  }

  List<String> shownIds() => [
    for (final entry in container.read(analyticsProvider).allExpenses) entry.id,
  ];

  test('a verified Personal Space is read in full from the device', () async {
    await database.upsertTransactions([
      for (var index = 0; index < 1300; index++)
        _entry('row-${index.toString().padLeft(4, '0')}', day: index % 400),
      _entry('shared', householdId: 'space-1'),
      _entry('split', splitGroupId: 'group-1'),
      _entry('template', isRecurring: true),
      _entry('transfer:00000001-0000-4000-8000-000000000000:in'),
    ]);
    verifyPersonalSpace();

    await container.read(analyticsProvider.notifier).loadData(_user);

    final state = container.read(analyticsProvider);
    expect(state.allExpenses, hasLength(1300));
    expect(state.expenses, hasLength(1300));
    expect(state.isLoading, isFalse);
    expect(state.hasLoadedOnce, isTrue);
    expect(state.error, isNull);
    expect(
      shownIds().toSet().intersection({'shared', 'split', 'template'}),
      isEmpty,
    );
    expect(shownIds().any((id) => id.startsWith('transfer:')), isFalse);
    // Newest first, as the server snapshot was.
    final dates = [for (final entry in state.allExpenses) entry.date];
    expect(dates, [...dates]..sort((a, b) => b.compareTo(a)));
  });

  test('later loads apply only what changed on the device', () async {
    await database.upsertTransactions([
      _entry('a', day: 1),
      _entry('b', day: 2),
      _entry('c', day: 3),
    ]);
    verifyPersonalSpace();
    final notifier = container.read(analyticsProvider.notifier);
    await notifier.loadData(_user);
    expect(shownIds(), ['c', 'b', 'a']);

    // Nothing changed: the very same state object stays in place.
    final before = container.read(analyticsProvider);
    await notifier.loadData(_user, forceReload: true);
    expect(identical(container.read(analyticsProvider), before), isTrue);

    await database.upsertTransactions([
      _entry('d', day: 4),
      _entry(
        'b',
        day: 2,
        amountCents: 7700,
      ).copyWith(updatedAt: DateTime.utc(2026, 6)),
      _entry('moved', day: 5, householdId: 'space-1'),
    ]);
    await database.deleteTransactionsByIds(['a']);
    await notifier.loadData(_user, forceReload: true);

    expect(shownIds(), ['d', 'c', 'b']);
    expect(
      container
          .read(analyticsProvider)
          .allExpenses
          .firstWhere((entry) => entry.id == 'b')
          .amountCents,
      7700,
    );
  });

  test('pending local changes are part of the list', () async {
    await database.upsertTransactions([
      _entry('a', day: 1),
      _entry('b', day: 2),
    ]);
    verifyPersonalSpace();
    final notifier = container.read(analyticsProvider.notifier);
    await notifier.loadData(_user);

    await database.writeOptimisticTransaction(
      entry: _entry('optimistic_new', day: 9),
      clientMutationId: 'mobile:optimistic_new',
      operation: 'create',
      payload: const {},
    );
    await database.writeOptimisticTransactionDelete(
      entries: [_entry('a', day: 1)],
      clientMutationId: 'mobile:delete_a',
      payload: const {},
    );
    await notifier.loadData(_user, forceReload: true);

    expect(shownIds(), ['optimistic_new', 'b']);
  });

  test('a row that moves into the Personal Space appears', () async {
    await database.upsertTransactions([
      _entry('a', day: 1),
      _entry('moved', day: 5, householdId: 'space-1'),
    ]);
    verifyPersonalSpace();
    final notifier = container.read(analyticsProvider.notifier);
    await notifier.loadData(_user);
    expect(shownIds(), ['a']);

    await database.upsertTransactions([
      _entry('moved', day: 5).copyWith(updatedAt: DateTime.utc(2026, 6)),
    ]);
    await notifier.loadData(_user, forceReload: true);
    expect(shownIds(), ['moved', 'a']);
  });

  test(
    'more changes than are worth applying one by one re-read the Space',
    () async {
      await database.upsertTransactions([_entry('a', day: 1)]);
      verifyPersonalSpace();
      final notifier = container.read(analyticsProvider.notifier);
      await notifier.loadData(_user);

      await database.upsertTransactions([
        for (var index = 0; index < 2100; index++)
          _entry('bulk-$index', day: index % 300),
      ]);
      await notifier.loadData(_user, forceReload: true);
      expect(container.read(analyticsProvider).allExpenses, hasLength(2101));
    },
  );
}
