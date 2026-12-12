import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/local_data/transaction_change_events.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';

const _user = 'user-1';
const _space = 'space-1';

ExpenseEntry _row(
  String id,
  String date, {
  String? household,
  int amount = 100,
  int? revision,
}) => ExpenseEntry.fromJson({
  'id': id,
  'user_id': _user,
  'household_id': household,
  'date': date,
  'amount_cents': amount,
  'currency': 'EUR',
  'created_at': '2026-01-01T00:00:00Z',
  'updated_at': '2026-01-01T00:00:00Z',
  'sync_revision': revision,
});

void main() {
  late MonekoDatabase database;
  late ProviderContainer container;

  final personal = localScopeKey(userId: _user, householdId: null);
  final shared = localScopeKey(userId: _user, householdId: _space);
  ({String scopeKey, DateTime through}) view(String scopeKey, String through) =>
      (scopeKey: scopeKey, through: DateTime.parse(through));
  final february = view(personal, '2026-02-28');
  final march = view(personal, '2026-03-31');
  final april = view(personal, '2026-04-30');
  final sharedApril = view(shared, '2026-04-30');

  /// How many relevant changes each view has seen.
  List<int> seen() => [
    for (final key in [february, march, april, sharedApril])
      container.read(transactionChangesThroughProvider(key)),
  ];

  /// One mutation bumps both signals, as the app does.
  Future<void> signal() async {
    container.read(transactionsFeedRefreshSignalProvider.notifier).state++;
    container.read(dashboardRefreshSignalProvider.notifier).state++;
    await Future<void>.delayed(Duration.zero);
  }

  setUp(() async {
    database = MonekoDatabase.inMemory();
    container = ProviderContainer(
      overrides: [localDatabaseProvider.overrideWith((ref) async => database)],
    );
    await container.read(localDatabaseProvider.future);
    // Mount the views, as an open report does.
    for (final key in [february, march, april, sharedApril]) {
      container.listen(transactionChangesThroughProvider(key), (_, _) {});
    }
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  test('a change reaches its own period and every later one, in its Space only',
      () async {
    await database.upsertTransactions([_row('a', '2026-03-10')]);
    await signal();
    expect(seen(), [0, 1, 1, 0]);

    await database.upsertTransactions([
      _row('b', '2026-04-02', household: _space),
    ]);
    await signal();
    expect(seen(), [0, 1, 1, 1]);
  });

  test('moving or deleting a transaction counts from its earlier date',
      () async {
    await database.upsertTransactions([_row('a', '2026-04-10')]);
    await signal();
    expect(seen(), [0, 0, 1, 0]);

    // Moved back into February: February, March and April all change.
    await database.upsertTransactions([_row('a', '2026-02-10', amount: 100)]);
    await signal();
    expect(seen(), [1, 1, 2, 0]);

    // Moved forward again: February loses the row, so it changes too.
    await database.upsertTransactions([_row('a', '2026-04-10')]);
    await signal();
    expect(seen(), [2, 2, 3, 0]);

    await database.deleteTransactionsByIds(['a']);
    await signal();
    expect(seen(), [2, 2, 4, 0]);
  });

  test('one mutation is one event, however many signals it bumps', () async {
    await database.upsertTransactions([_row('a', '2026-03-10')]);
    await signal();
    expect(container.read(transactionChangeEventProvider).sequence, 1);
    expect(seen(), [0, 1, 1, 0]);
  });

  test('a signal without a stored change is assumed to affect every view',
      () async {
    await signal();
    expect(seen(), [1, 1, 1, 1]);
  });

  test('recording the server revision of an unchanged row is not a change',
      () async {
    await database.upsertTransactions([_row('a', '2026-03-10', revision: 5)]);
    await signal();
    expect(seen(), [0, 1, 1, 0]);

    await database.upsertTransactions([_row('a', '2026-03-10', revision: 6)]);
    await database.upsertTransactions([_row('c', '2026-04-20')]);
    await signal();
    // Only the April row counts; the revision-only write is silent.
    expect(seen(), [0, 1, 2, 0]);
  });
}
