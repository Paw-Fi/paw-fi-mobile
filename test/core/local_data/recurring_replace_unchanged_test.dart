import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

ExpenseEntry _series({
  String id = 'rent',
  int amountCents = 120000,
  String userId = 'user_1',
}) {
  return ExpenseEntry(
    id: id,
    userId: userId,
    date: DateTime(2026, 4, 1),
    amountCents: amountCents,
    currency: 'EUR',
    category: 'housing',
    createdAt: DateTime.utc(2026, 4, 1, 8),
    updatedAt: DateTime.utc(2026, 4, 1, 9),
    rawText: 'Rent',
    isRecurring: true,
    recurrenceRuleJson: const {'frequency': 'monthly'},
  );
}

void main() {
  late MonekoDatabase database;
  late int notifications;

  Future<int> changesDuring(Future<void> Function() action) async {
    await pumpEventQueue();
    notifications = 0;
    final revision = database.transactionRevision;
    await action();
    await pumpEventQueue();
    expect(database.transactionRevision - revision, notifications);
    return notifications;
  }

  Future<void> replace(List<ExpenseEntry> entries) {
    return database.replaceRecurringTransactionsForScope(
      userId: 'user_1',
      householdId: null,
      entries: entries,
    );
  }

  Future<List<ExpenseEntry>> stored() {
    return database.getRecurringTransactions(
      userId: 'user_1',
      householdId: null,
    );
  }

  setUp(() {
    database = MonekoDatabase.inMemory();
    notifications = 0;
    database.transactionChanges.listen((_) => notifications++);
  });

  tearDown(() => database.close());

  test('a list identical to the stored series changes nothing', () async {
    final list = [_series(), _series(id: 'gym', amountCents: 4500)];
    expect(await changesDuring(() => replace(list)), 1);

    expect(await changesDuring(() => replace(list)), 0);
    expect(await changesDuring(() => replace(list.reversed.toList())), 0);
    expect((await stored()).map((entry) => entry.id).toSet(), {'rent', 'gym'});
  });

  test('an empty list over an empty scope changes nothing', () async {
    expect(await changesDuring(() => replace(const [])), 0);
  });

  test('a series with different content notifies once', () async {
    await replace([_series(), _series(id: 'gym', amountCents: 4500)]);

    expect(
      await changesDuring(
        () => replace([
          _series(amountCents: 130000),
          _series(id: 'gym', amountCents: 4500),
        ]),
      ),
      1,
    );
    final rows = {for (final entry in await stored()) entry.id: entry};
    expect(rows['rent']!.amountCents, 130000);
    expect(rows['gym']!.amountCents, 4500);
  });

  test('an added series notifies once', () async {
    await replace([_series()]);

    expect(
      await changesDuring(
        () => replace([_series(), _series(id: 'gym', amountCents: 4500)]),
      ),
      1,
    );
    expect((await stored()).map((entry) => entry.id).toSet(), {'rent', 'gym'});
  });

  test('a removed series notifies once and leaves other rows alone', () async {
    await replace([_series(), _series(id: 'gym', amountCents: 4500)]);
    await database.upsertTransactions([
      ExpenseEntry(
        id: 'lunch',
        userId: 'user_1',
        date: DateTime(2026, 4, 2),
        amountCents: 1200,
        currency: 'EUR',
        createdAt: DateTime.utc(2026, 4, 2, 8),
      ),
    ]);
    await database.replaceRecurringTransactionsForScope(
      userId: 'user_2',
      householdId: null,
      entries: [_series(id: 'other-user-rent', userId: 'user_2')],
    );

    expect(await changesDuring(() => replace([_series()])), 1);
    expect((await stored()).map((entry) => entry.id), ['rent']);
    expect(
      await database.getTransactionByIdOrClientRecordId('lunch'),
      isNotNull,
    );
    expect(
      await database.getTransactionByIdOrClientRecordId('other-user-rent'),
      isNotNull,
    );

    expect(await changesDuring(() => replace(const [])), 1);
    expect(await stored(), isEmpty);
    expect(await changesDuring(() => replace(const [])), 0);
  });
}
