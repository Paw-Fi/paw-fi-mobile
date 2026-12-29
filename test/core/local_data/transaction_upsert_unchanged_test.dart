import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

ExpenseEntry _entry({
  String id = 'expense_1',
  int amountCents = 1200,
  DateTime? updatedAt,
  String? merchantId,
  String? merchantDomain,
  String? parentRecurringId,
}) {
  return ExpenseEntry(
    id: id,
    userId: 'user_1',
    date: DateTime(2026, 4, 1),
    amountCents: amountCents,
    currency: 'EUR',
    category: 'food',
    createdAt: DateTime.utc(2026, 4, 1, 8),
    updatedAt: updatedAt ?? DateTime.utc(2026, 4, 1, 9),
    rawText: 'Lunch',
    merchantId: merchantId,
    merchantDomain: merchantDomain,
    parentRecurringId: parentRecurringId,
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

  Future<ExpenseEntry> stored([String id = 'expense_1']) async {
    return (await database.getTransactionByIdOrClientRecordId(id))!;
  }

  setUp(() {
    database = MonekoDatabase.inMemory();
    notifications = 0;
    database.transactionChanges.listen((_) => notifications++);
  });

  tearDown(() => database.close());

  test('a server row identical to the stored one changes nothing', () async {
    expect(
      await changesDuring(() => database.upsertTransactions([_entry()])),
      1,
    );
    expect(
      await changesDuring(() => database.upsertTransactions([_entry()])),
      0,
    );
    expect((await stored()).amountCents, 1200);
  });

  test('a changed field at the same server version is stored', () async {
    await database.upsertTransactions([_entry()]);

    expect(
      await changesDuring(
        () => database.upsertTransactions([
          _entry(merchantId: 'm1', merchantDomain: 'cafe.example'),
        ]),
      ),
      1,
    );
    expect((await stored()).merchantDomain, 'cafe.example');
  });

  test('one changed row in a batch of unchanged rows notifies once', () async {
    final rows = [
      for (var index = 0; index < 20; index++) _entry(id: 'expense_$index'),
    ];
    await database.upsertTransactions(rows);

    final next = [...rows]..[7] = _entry(id: 'expense_7', amountCents: 9900);
    expect(await changesDuring(() => database.upsertTransactions(next)), 1);
    expect((await stored('expense_7')).amountCents, 9900);
    expect((await stored('expense_8')).amountCents, 1200);
  });

  test('an older server version never replaces a newer one', () async {
    await database.upsertTransactions([
      _entry(amountCents: 2000, updatedAt: DateTime.utc(2026, 4, 2)),
    ]);

    expect(
      await changesDuring(
        () => database.upsertTransactions([
          _entry(amountCents: 1200, updatedAt: DateTime.utc(2026, 4, 1)),
        ]),
      ),
      0,
    );
    expect((await stored()).amountCents, 2000);
  });

  test(
    'a read that omits retained fields does not erase or rewrite them',
    () async {
      await database.upsertTransactions([
        _entry(
          merchantId: 'm1',
          merchantDomain: 'cafe.example',
          parentRecurringId: 'series_1',
        ),
      ]);

      expect(
        await changesDuring(
          () => database.upsertTransactions([_entry(merchantId: 'm1')]),
        ),
        0,
      );
      final row = await stored();
      expect(row.merchantDomain, 'cafe.example');
      expect(row.parentRecurringId, 'series_1');
    },
  );

  test('only a sync row can remove the link to a series', () async {
    final linked = _entry(parentRecurringId: 'series_1').copyWith(
      scheduledOccurrenceDate: DateTime(2026, 4, 1),
      recurringConfirmedAt: DateTime.utc(2026, 4, 2),
      recurringConfirmationSource: 'linked',
      syncRevision: 1,
    );
    await database.upsertTransactions([linked]);
    final later = DateTime.utc(2026, 4, 3);

    await database.upsertTransactions([_entry(updatedAt: later)]);
    expect((await stored()).parentRecurringId, 'series_1');
    expect((await stored()).isLinkedToRecurring, isTrue);

    await database.upsertTransactions([
      _entry(updatedAt: later).copyWith(syncRevision: 2),
    ]);
    final row = await stored();
    expect(row.parentRecurringId, isNull);
    expect(row.scheduledOccurrenceDate, isNull);
    expect(row.recurringConfirmedAt, isNull);
    expect(row.isLinkedToRecurring, isFalse);
    expect(row.amountCents, 1200);
  });

  test('a server row never replaces a pending local edit', () async {
    await database.upsertTransactions([_entry()]);
    await database.writeOptimisticTransactionUpdate(
      originalEntry: _entry(),
      updatedEntry: _entry(amountCents: 4500),
      clientMutationId: 'mutation_1',
      payload: const {},
    );

    expect(
      await changesDuring(
        () => database.upsertTransactions([
          _entry(amountCents: 1300, updatedAt: DateTime.utc(2026, 4, 3)),
        ]),
      ),
      0,
    );
    expect((await stored()).amountCents, 4500);
  });

  test(
    'a server row never restores a row with a pending local delete',
    () async {
      await database.upsertTransactions([_entry()]);
      await database.writeOptimisticTransactionDelete(
        entries: [_entry()],
        clientMutationId: 'mutation_1',
        payload: const {},
      );
      final afterDelete = await database.getTransactionByIdOrClientRecordId(
        'expense_1',
        visibleOnly: true,
      );

      expect(
        await changesDuring(
          () => database.upsertTransactions([
            _entry(updatedAt: DateTime.utc(2026, 4, 3)),
          ]),
        ),
        0,
      );
      final afterServerRow = await database.getTransactionByIdOrClientRecordId(
        'expense_1',
        visibleOnly: true,
      );
      expect(afterServerRow?.amountCents, afterDelete?.amountCents);
      expect(
        await database.getTransactionsFeedPage(
          const LocalTransactionsFeedQuery(userId: 'user_1', householdId: null),
        ),
        isA<LocalTransactionsFeedPage>().having(
          (page) => page.items,
          'items',
          isEmpty,
        ),
      );
    },
  );

  test('a canonical copy of an unreconciled create is held back', () async {
    final optimistic = ExpenseEntry(
      id: 'optimistic_1',
      userId: 'user_1',
      date: DateTime(2026, 4, 1),
      amountCents: 1200,
      currency: 'EUR',
      createdAt: DateTime.utc(2026, 4, 1, 8),
      idempotencyKey: 'mobile:optimistic_1',
    );
    await database.writeOptimisticTransaction(
      entry: optimistic,
      clientMutationId: 'mobile:optimistic_1',
      operation: 'create',
      payload: const {
        'functionName': 'save-expense',
        'requestBody': {
          'userId': 'user_1',
          'idempotencyKey': 'mobile:optimistic_1',
        },
      },
    );

    final canonical = ExpenseEntry(
      id: 'canonical_1',
      userId: 'user_1',
      date: DateTime(2026, 4, 1),
      amountCents: 1200,
      currency: 'EUR',
      createdAt: DateTime.utc(2026, 4, 1, 8),
      updatedAt: DateTime.utc(2026, 4, 1, 9),
      idempotencyKey: 'mobile:optimistic_1',
    );
    expect(
      await changesDuring(
        () => database.upsertTransactions([_entry(id: 'other'), canonical]),
      ),
      1,
    );
    expect(
      await database.getTransactionByIdOrClientRecordId('canonical_1'),
      isNull,
    );
    expect(
      await database.getTransactionByIdOrClientRecordId('other'),
      isNotNull,
    );
  });
}
