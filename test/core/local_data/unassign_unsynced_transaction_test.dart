import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/models/transaction_update_projection.dart';

void main() {
  const savedId = '22222222-2222-4222-8222-222222222222';

  // The create was queued before the user chose "No wallet", so the server
  // may answer it with a wallet; the queued edit then takes it out again.
  test('a transaction set to "No wallet" before its first sync ends up '
      'without one', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final draft = ExpenseEntry(
      id: 'optimistic_1',
      userId: 'owner',
      date: DateTime(2026, 12, 9),
      amountCents: 1200,
      currency: 'USD',
      category: 'other',
      createdAt: DateTime.utc(2026, 12, 9, 9),
      type: 'expense',
      walletId: 'everyday',
    );
    await database.writeOptimisticTransaction(
      entry: draft,
      clientMutationId: 'create',
      operation: 'create',
      payload: {
        'functionName': 'save-expense',
        'transaction': draft.toJson(),
        'requestBody': {'accountId': 'everyday'},
      },
    );
    const updates = <String, dynamic>{'account_id': null};
    await database.writeOptimisticTransactionUpdate(
      originalEntry: (await database.getTransactionByIdOrClientRecordId(
        draft.id,
      ))!,
      updatedEntry: applyTransactionUpdate(draft, updates),
      clientMutationId: 'edit',
      payload: {'userId': 'owner', 'expenseId': draft.id, 'updates': updates},
    );
    expect(
      (await database.getTransactionByIdOrClientRecordId(draft.id))?.walletId,
      isNull,
    );

    final saved = draft.copyWith(id: savedId, clientRecordId: draft.id);
    await database.replaceOptimisticTransaction(
      optimisticId: draft.id,
      savedEntry: saved,
      clientMutationId: 'create',
    );

    // Still shown without a wallet, and the edit is addressed to the saved
    // row with its explicit null.
    expect(
      (await database.getTransactionByIdOrClientRecordId(savedId))?.walletId,
      isNull,
    );
    final edit = (await database.getOutboxMutations()).singleWhere(
      (mutation) => mutation.clientMutationId == 'edit',
    );
    final payload = jsonDecode(edit.payloadJson) as Map<String, dynamic>;
    expect(edit.status, localMutationStatusQueued);
    expect(payload['expenseId'], savedId);
    expect((payload['updates'] as Map).containsKey('account_id'), isTrue);
    expect((payload['updates'] as Map)['account_id'], isNull);

    // Refused for good: the saved row and its wallet are back.
    await database.rollbackOptimisticTransactionUpdate(
      originalEntry: ExpenseEntry.fromJson(
        Map<String, dynamic>.from(payload['originalEntry'] as Map),
      ),
      clientMutationId: 'edit',
      error: 'refused',
    );
    expect(
      (await database.getTransactionByIdOrClientRecordId(savedId))?.walletId,
      'everyday',
    );
  });
}
