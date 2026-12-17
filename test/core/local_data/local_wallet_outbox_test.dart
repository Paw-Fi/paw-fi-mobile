import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';

const _localWallet = '${localWalletIdPrefix}1';
const _serverWallet = '00000000-0000-4000-8000-00000000aaaa';
const _createId = 'mobile:wallet_save-wallet_1';
const _expenseId = 'mobile:expense_1';
const _editId = 'mobile:wallet_update-wallet_1';
const _transferId = 'mobile:wallet_optimistic-transfer-1';
const _unrelatedId = 'mobile:unrelated_edit';

ExpenseEntry _expense() => ExpenseEntry(
  id: 'optimistic-expense-1',
  userId: 'owner',
  date: DateTime(2026, 12, 1),
  amountCents: 1200,
  currency: 'USD',
  category: 'food',
  createdAt: DateTime.utc(2026, 12, 1, 9),
  rawText: 'Lunch',
  walletId: _localWallet,
  type: 'expense',
);

List<ExpenseEntry> _transferLegs() => buildWalletTransferFeedEntries(
  transferJson: {
    'id': 'optimistic-transfer-1',
    'from_account_id': _localWallet,
    'to_account_id': 'wallet-b',
    'amount_cents': 500,
    'currency': 'USD',
    'to_amount_cents': 500,
    'to_currency': 'USD',
    'exchange_rate': '1',
    'fee_amount_cents': 0,
    'date': '2026-12-01',
    'time': null,
    'note': null,
    'created_by_user_id': 'owner',
    'household_id': null,
    'created_at': '2026-12-01T08:00:00Z',
  },
  fallbackUserId: 'owner',
);

Future<void> _queueWallet(MonekoDatabase db) => db.enqueueMutation(
  clientMutationId: _createId,
  entityType: 'wallet',
  entityId: _localWallet,
  operation: 'invoke_function',
  payload: {
    'functionName': 'save-wallet',
    'userId': 'owner',
    'requestBody': {'name': 'Travel', 'currency': 'USD'},
  },
);

Future<void> _queueWalletEdit(
  MonekoDatabase db, {
  String id = _editId,
  String walletId = _localWallet,
}) => db.enqueueMutation(
  clientMutationId: id,
  entityType: 'wallet',
  entityId: walletId,
  operation: 'invoke_function',
  payload: {
    'functionName': 'update-wallet',
    'userId': 'owner',
    'requestBody': {'accountId': walletId, 'name': 'Trips'},
  },
);

/// The wallet made offline, then an expense, an edit and a transfer naming
/// it, and an unrelated edit, all queued before anything reached the server.
Future<MonekoDatabase> _offlineWork() async {
  final db = MonekoDatabase.inMemory();
  addTearDown(db.close);
  await _queueWallet(db);
  final expense = _expense();
  await db.writeOptimisticTransaction(
    entry: expense,
    clientMutationId: _expenseId,
    operation: 'create',
    payload: {
      'functionName': 'save-expense',
      'transaction': expense.toJson(),
      'requestBody': {
        'userId': 'owner',
        'amount': 12,
        'currency': 'USD',
        'accountId': _localWallet,
        'idempotencyKey': _expenseId,
      },
    },
  );
  await _queueWalletEdit(db);
  await db.writeOptimisticWalletTransfer(
    entries: _transferLegs(),
    clientMutationId: _transferId,
    entityId: 'optimistic-transfer-1',
    payload: {
      'functionName': 'create-wallet-transfer',
      'userId': 'owner',
      'requestBody': {
        'fromAccountId': _localWallet,
        'toAccountId': 'wallet-b',
        'amountCents': 500,
        'currency': 'USD',
        'date': '2026-12-01',
      },
      'affectedWalletIds': [_localWallet, 'wallet-b'],
    },
  );
  await db.enqueueMutation(
    clientMutationId: _unrelatedId,
    entityType: 'transaction',
    entityId: 'expense-x',
    operation: 'update_transaction',
    payload: {
      'userId': 'owner',
      'expenseId': 'expense-x',
      'updates': {'category': 'travel'},
    },
  );
  return db;
}

Future<LocalMutationOutboxData> _mutation(MonekoDatabase db, String id) async =>
    (await db.getOutboxMutations()).singleWhere(
      (mutation) => mutation.clientMutationId == id,
    );

Future<List<String>> _schedulable(MonekoDatabase db) async => [
  for (final mutation in await db.getSchedulableOutboxMutations())
    mutation.clientMutationId,
];

/// Writes naming a wallet created on this device wait for its create, are
/// moved to the stored wallet when it is stored, and are refused on the
/// device when it is refused.
void main() {
  test('writes naming a wallet made offline wait for its create, without '
      'holding up other work', () async {
    final db = await _offlineWork();

    expect(await _schedulable(db), [_createId, _unrelatedId]);
    for (final id in [_expenseId, _editId, _transferId]) {
      expect(await db.mutationWaitsForEarlierWrite(id), isTrue, reason: id);
      expect(
        (await db.resolveLocalWalletReferences(await _mutation(db, id))).status,
        LocalWalletReferenceStatus.pending,
        reason: id,
      );
    }
    expect(await db.mutationWaitsForEarlierWrite(_createId), isFalse);
  });

  test('when the create is stored, every queued write and local row names '
      'the stored wallet and nothing is cancelled', () async {
    final db = await _offlineWork();

    final moved = await db.retargetLocalWallet(
      localWalletId: _localWallet,
      serverWalletId: _serverWallet,
      syncedClientMutationId: _createId,
    );

    expect(moved, isTrue);
    expect(await _schedulable(db), [
      _expenseId,
      _editId,
      _transferId,
      _unrelatedId,
    ]);
    final mutations = await db.getOutboxMutations();
    expect(
      {for (final m in mutations) m.clientMutationId: m.status},
      {
        _createId: localMutationStatusSynced,
        _expenseId: localMutationStatusQueued,
        _editId: localMutationStatusQueued,
        _transferId: localMutationStatusQueued,
        _unrelatedId: localMutationStatusQueued,
      },
    );
    for (final id in [_expenseId, _editId, _transferId]) {
      final mutation = await _mutation(db, id);
      expect(mutation.payloadJson, isNot(contains(_localWallet)), reason: id);
      expect(
        (await db.resolveLocalWalletReferences(mutation)).status,
        LocalWalletReferenceStatus.ready,
      );
    }
    final expense = jsonDecode((await _mutation(db, _expenseId)).payloadJson);
    expect(expense['requestBody']['accountId'], _serverWallet);
    expect(expense['transaction']['account_id'], _serverWallet);
    final edit = await _mutation(db, _editId);
    expect(edit.entityId, _serverWallet);
    expect(
      jsonDecode(edit.payloadJson)['requestBody']['accountId'],
      _serverWallet,
    );
    final transfer = jsonDecode((await _mutation(db, _transferId)).payloadJson);
    expect(transfer['requestBody']['fromAccountId'], _serverWallet);
    expect(transfer['affectedWalletIds'], [_serverWallet, 'wallet-b']);
    // The create keeps its own identity.
    expect((await _mutation(db, _createId)).entityId, _localWallet);

    final row = await db.getTransactionByIdOrClientRecordId(
      'optimistic-expense-1',
    );
    expect(row?.walletId, _serverWallet);
    final outLeg = _transferLegs().firstWhere(
      (leg) => leg.walletId == _localWallet,
    );
    expect(
      (await db.getTransactionByIdOrClientRecordId(outLeg.id))?.walletId,
      _serverWallet,
    );
  });

  test('a write queued with the local ID after the create was stored is sent '
      'with the stored wallet, and only by the outbox', () async {
    final db = await _offlineWork();
    await db.retargetLocalWallet(
      localWalletId: _localWallet,
      serverWalletId: _serverWallet,
      syncedClientMutationId: _createId,
    );

    // A screen still showing the local wallet.
    await _queueWalletEdit(db, id: 'mobile:wallet_late_edit');
    final late = await _mutation(db, 'mobile:wallet_late_edit');

    expect(
      await db.mutationWaitsForEarlierWrite(late.clientMutationId),
      isTrue,
    );
    final resolved = await db.resolveLocalWalletReferences(late);
    expect(resolved.status, LocalWalletReferenceStatus.ready);
    expect(resolved.payload?['requestBody']['accountId'], _serverWallet);
    // Its stored payload is unchanged, so its settlement still matches.
    expect(late.payloadJson, contains(_localWallet));
  });

  test(
    'a write being sent when the create is stored is left as it is',
    () async {
      final db = await _offlineWork();
      await db.markMutationSyncing(_editId);

      await db.retargetLocalWallet(
        localWalletId: _localWallet,
        serverWalletId: _serverWallet,
      );

      final edit = await _mutation(db, _editId);
      expect(edit.status, localMutationStatusSyncing);
      expect(edit.entityId, _localWallet);
      expect(edit.payloadJson, contains(_localWallet));
    },
  );

  test('when the create is refused, writes naming the wallet stop waiting and '
      'are refused on the device', () async {
    final db = await _offlineWork();

    await db.markMutationCancelled(
      clientMutationId: _createId,
      error: 'VALIDATION_ERROR',
    );

    // The transfer still follows the queued edit of the same wallet, which
    // is refused first.
    expect(await _schedulable(db), [_expenseId, _editId, _unrelatedId]);
    for (final id in [_expenseId, _editId, _transferId]) {
      expect(
        (await db.resolveLocalWalletReferences(await _mutation(db, id))).status,
        LocalWalletReferenceStatus.refused,
        reason: id,
      );
    }
    await db.markMutationCancelled(
      clientMutationId: _editId,
      error: localWalletNotCreatedCode,
    );
    expect(await _schedulable(db), [_expenseId, _transferId, _unrelatedId]);
    expect(
      (await db.resolveLocalWalletReferences(
        await _mutation(db, _unrelatedId),
      )).status,
      LocalWalletReferenceStatus.ready,
    );
  });

  test('a wallet create that failed and waits for a retry keeps its writes '
      'waiting', () async {
    final db = await _offlineWork();
    await db.markMutationSyncing(_createId);
    await db.markMutationFailed(
      clientMutationId: _createId,
      error: 'SocketException',
      retryAfter: DateTime.now().toUtc().add(const Duration(minutes: 5)),
    );

    expect(
      (await db.nextRetryableMutation(DateTime.now()))?.clientMutationId,
      _unrelatedId,
    );
    expect(await _schedulable(db), [_createId, _unrelatedId]);
  });
}
