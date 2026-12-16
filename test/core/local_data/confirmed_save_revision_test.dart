import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

/// A confirmed edit reply is stored with the revision it carries, so a sync
/// page read before the edit committed cannot bring the older values back.
void main() {
  late MonekoDatabase db;

  setUp(() {
    db = MonekoDatabase.inMemory();
    addTearDown(db.close);
  });

  ExpenseEntry row({required int amountCents, required int revision}) =>
      ExpenseEntry(
        id: '00000000-0000-4000-8000-0000000000b1',
        userId: 'owner',
        amountCents: amountCents,
        currency: 'EUR',
        category: 'groceries',
        date: DateTime(2026, 10, 16),
        createdAt: DateTime.utc(2026, 10, 16, 8),
        type: 'expense',
        syncRevision: revision,
      );

  Future<ExpenseEntry> stored() async =>
      (await db.getTransactionByIdOrClientRecordId(
        '00000000-0000-4000-8000-0000000000b1',
      ))!;

  Future<void> confirmEdit(int amountCents, int revision) async {
    final current = await stored();
    await db.writeOptimisticTransactionUpdate(
      originalEntry: current,
      updatedEntry: current.copyWith(amountCents: amountCents),
      clientMutationId: 'edit-$revision',
      payload: {
        'userId': 'owner',
        'expenseId': current.id,
        'updates': {'amount_cents': amountCents},
      },
    );
    await db.markOptimisticTransactionUpdateSynced(
      entry: row(amountCents: amountCents, revision: revision),
      clientMutationId: 'edit-$revision',
    );
  }

  test('an older sync page does not replace a confirmed edit', () async {
    await db.upsertTransactions([row(amountCents: 4000, revision: 1)]);
    await confirmEdit(4200, 3);
    expect((await stored()).syncRevision, 3);

    // Another device's revision 2, read before this edit committed.
    await db.upsertTransactions([row(amountCents: 4100, revision: 2)]);
    expect((await stored()).amountCents, 4200);

    // A later revision still applies.
    await db.upsertTransactions([row(amountCents: 4300, revision: 4)]);
    expect((await stored()).amountCents, 4300);
    expect((await stored()).syncRevision, 4);
  });

  test('a restored original never lowers the recorded revision', () async {
    await db.upsertTransactions([row(amountCents: 4000, revision: 1)]);
    await confirmEdit(4200, 3);
    final confirmed = await stored();
    await db.writeOptimisticTransactionUpdate(
      originalEntry: confirmed,
      updatedEntry: confirmed.copyWith(amountCents: 9900),
      clientMutationId: 'refused',
      payload: {
        'userId': 'owner',
        'expenseId': confirmed.id,
        'updates': {'amount_cents': 9900},
      },
    );
    await db.rollbackOptimisticTransactionUpdate(
      originalEntry: row(amountCents: 4000, revision: 1),
      clientMutationId: 'refused',
      error: 'refused',
    );
    expect((await stored()).syncRevision, 3);
  });
}
