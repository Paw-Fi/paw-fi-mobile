import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/import/data/import_existing_rows.dart';

ExpenseEntry _row(
  String id, {
  required DateTime date,
  String? householdId,
  String? splitGroupId,
  bool isRecurring = false,
}) {
  return ExpenseEntry(
    id: id,
    userId: 'user-1',
    householdId: householdId,
    splitGroupId: splitGroupId,
    isRecurring: isRecurring,
    date: date,
    amountCents: 1250,
    currency: 'JPY',
    category: 'food',
    createdAt: date,
    type: 'expense',
    rawText: '昼食 $id',
  );
}

void main() {
  late MonekoDatabase database;
  late ImportExistingRows existing;

  setUp(() {
    database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    existing = ImportExistingRows(() async => database);
  });

  Future<Set<String>> datedBetween(
    DateTime first,
    DateTime last, {
    String? householdId,
  }) async {
    final rows = await existing.datedBetween(
      userId: 'user-1',
      householdId: householdId,
      first: first,
      last: last,
    );
    return rows.map((row) => row.id).toSet();
  }

  test(
    'reads the rows on both dates and between them, and nothing else',
    () async {
      await database.upsertTransactions([
        _row('before', date: DateTime(2024, 2, 29)),
        _row('first', date: DateTime(2024, 3, 1)),
        _row('middle', date: DateTime(2024, 3, 15)),
        _row('last', date: DateTime(2024, 3, 31)),
        _row('after', date: DateTime(2024, 4, 1)),
      ]);

      expect(await datedBetween(DateTime(2024, 3, 1), DateTime(2024, 3, 31)), {
        'first',
        'middle',
        'last',
      });
      expect(await datedBetween(DateTime(2024, 3, 15), DateTime(2024, 3, 15)), {
        'middle',
      });
    },
  );

  test('keeps the rules of the history read for the same dates', () async {
    Future<void> seed(DateTime day, String suffix) async {
      await database.upsertTransactions([
        _row('posted-$suffix', date: day),
        _row('template-$suffix', date: day, isRecurring: true),
        _row('split-$suffix', date: day, splitGroupId: 'group-$suffix'),
        _row(
          'transfer:00000001-0000-4000-8000-00000000000$suffix:in',
          date: day,
        ),
        _row('shared-$suffix', date: day, householdId: 'space-1'),
        _row('deleted-$suffix', date: day),
      ]);
      await database.upsertTransactions([
        _row('failed-$suffix', date: day),
      ], syncStatus: localSyncStatusFailed);
      // A local row whose change is no longer queued is not listed.
      await database.upsertTransactions([
        _row('orphan-$suffix', date: day),
      ], syncStatus: localSyncStatusLocal);
      await database.writeOptimisticTransaction(
        entry: _row('pending-$suffix', date: day),
        clientMutationId: 'mutation-pending-$suffix',
        operation: 'create',
        payload: const {},
      );
      await database.writeOptimisticTransactionDelete(
        entries: [_row('deleted-$suffix', date: day)],
        clientMutationId: 'mutation-delete-$suffix',
        payload: const {},
      );
    }

    await seed(DateTime(2024, 3, 10), '1');
    await seed(DateTime(2023, 1, 10), '2');

    final inRange = await datedBetween(
      DateTime(2024, 3, 1),
      DateTime(2024, 3, 31),
    );
    final history = await existing.personalHistory(
      userId: 'user-1',
      isCurrent: () => true,
    );
    final historyInRange = history
        .where(
          (row) =>
              !row.date.isBefore(DateTime(2024, 3, 1)) &&
              !row.date.isAfter(DateTime(2024, 3, 31)),
        )
        .map((row) => row.id)
        .toSet();

    expect(inRange, {'posted-1', 'pending-1'});
    expect(inRange, historyInRange);
    expect(
      history.map((row) => row.id),
      containsAll(['posted-2', 'pending-2']),
    );
  });

  test('a shared Space keeps its split rows and only its own rows', () async {
    final day = DateTime(2024, 3, 10);
    await database.upsertTransactions([
      _row(
        'shared-split',
        date: day,
        householdId: 'space-1',
        splitGroupId: 'group-1',
      ),
      _row('shared-plain', date: day, householdId: 'space-1'),
      _row(
        'transfer:00000001-0000-4000-8000-000000000000:out',
        date: day,
        householdId: 'space-1',
      ),
      _row('other-space', date: day, householdId: 'space-2'),
      _row('personal', date: day),
    ]);

    expect(await datedBetween(day, day, householdId: 'space-1'), {
      'shared-split',
      'shared-plain',
    });
  });
}
