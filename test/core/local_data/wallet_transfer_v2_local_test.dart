import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';
import 'package:sqlite3/sqlite3.dart';

// Transfer contract version 2 on the device: both legs stay native to their
// wallets and the fee is its own expense row, linked to its transfer by
// transfer_fee_transfer_id. Every local write, reconciliation and rollback
// moves the three rows together.

const _canonical = '00000000-0000-4000-8000-000000000001';
const _optimistic = 'optimistic-transfer-1';
const _feeId = '00000000-0000-4000-8000-00000000fee1';

Map<String, dynamic> _transfer({
  String id = _canonical,
  int fee = 250,
  String? feeExpenseId = _feeId,
  int received = 10825,
}) => {
  'id': id,
  'from_account_id': 'euros',
  'to_account_id': 'dollars',
  'amount_cents': 10000,
  'currency': 'EUR',
  'to_amount_cents': received,
  'to_currency': 'USD',
  'exchange_rate': '1.0825',
  'fee_amount_cents': fee,
  'fee_expense_id': fee > 0 ? feeExpenseId : null,
  'transfer_contract_version': 2,
  'date': '2026-12-15',
  'time': '08:30:00',
  'created_by_user_id': 'owner',
  'household_id': null,
  'created_at': '2026-12-15T08:30:00Z',
};

List<ExpenseEntry> _rows(Map<String, dynamic> transfer) =>
    buildWalletTransferFeedEntries(
      transferJson: transfer,
      fallbackUserId: 'owner',
    );

Map<String, dynamic> _payload(String function, [Map<String, dynamic>? body]) =>
    {
      'functionName': function,
      'userId': 'owner',
      'requestBody': body ?? {'transferId': _canonical},
      'affectedWalletIds': ['euros', 'dollars'],
    };

List<String> _shape(List<ExpenseEntry> rows) => [
  for (final row in rows)
    '${row.id}|${row.walletId}|${row.amountCents}|${row.currency}|${row.type}'
        '|${row.transferFeeTransferId}',
];

Future<String?> _status(MonekoDatabase db, String id) async {
  for (final status in [localSyncStatusLocal, localSyncStatusSynced]) {
    final row = await db.getTransactionByIdOrClientRecordId(
      id,
      syncStatus: status,
    );
    if (row != null) return status;
  }
  return null;
}

void main() {
  test(
    'schema 17 adds the fee link to an existing database and keeps its rows',
    () async {
      final directory = await Directory.systemTemp.createTemp('transfer-v2-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/local.sqlite';
      var db = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.open(path),
      );
      final legacyRows = _rows(_transfer(fee: 0));
      await db.upsertTransactions(legacyRows);
      await db.close();

      // A version 16 database: no fee link column.
      final legacy = sqlite3.open(path);
      legacy.execute(
        'ALTER TABLE local_transactions DROP COLUMN transfer_fee_transfer_id',
      );
      legacy.execute('PRAGMA user_version = 16');
      legacy.dispose();

      db = MonekoDatabase.fromExistingDatabaseForTesting(sqlite3.open(path));
      addTearDown(db.close);
      final upgraded = sqlite3.open(path);
      addTearDown(upgraded.dispose);
      expect(upgraded.select('PRAGMA user_version').first['user_version'], 18);
      expect(
        upgraded
            .select('PRAGMA table_info(local_transactions)')
            .map((c) => c['name']),
        contains('transfer_fee_transfer_id'),
      );
      expect(
        _shape(await db.getWalletTransferEntries(_canonical)),
        _shape(legacyRows),
      );

      // The link round-trips through the upgraded table.
      await db.upsertTransactions(_rows(_transfer()));
      final fee = await db.getTransactionByIdOrClientRecordId(_feeId);
      expect(fee?.transferFeeTransferId, _canonical);
      expect(fee?.toJson()['transfer_fee_transfer_id'], _canonical);
    },
  );

  test(
    'a cross-currency transfer with a fee is three native rows, and its confirmation gives the fee its stored id',
    () async {
      final db = MonekoDatabase.inMemory();
      addTearDown(db.close);
      final optimistic = _rows(_transfer(id: _optimistic, feeExpenseId: null));
      expect(_shape(optimistic), [
        'transfer:$_optimistic:out|euros|10000|EUR|expense|null',
        'transfer:$_optimistic:in|dollars|10825|USD|income|null',
        'transfer-fee:$_optimistic|euros|250|EUR|expense|$_optimistic',
      ]);
      final fee = optimistic.last;
      expect(
        [
          fee.category,
          fee.analyticsSpendingMultiplier,
          fee.analyticsCountsTowardIncome,
        ],
        ['bank fees', 1, false],
      );
      for (final leg in optimistic.take(2)) {
        expect(
          [leg.analyticsSpendingMultiplier, leg.analyticsCountsTowardIncome],
          [0, false],
        );
      }

      await db.writeOptimisticWalletTransfer(
        entries: optimistic,
        clientMutationId: 'create-1',
        entityId: _optimistic,
        payload: _payload('create-wallet-transfer', {'amountCents': 10000}),
      );
      expect(await db.getWalletTransferEntries(_optimistic), hasLength(3));
      expect(
        await _status(db, 'transfer-fee:$_optimistic'),
        localSyncStatusLocal,
      );

      // The outbox names only the legs; the fee follows by its link.
      await db.replaceOptimisticWalletTransfer(
        optimisticIds: walletTransferFeedEntryIds(_optimistic),
        savedEntries: _rows(_transfer()),
        clientMutationId: 'create-1',
      );
      expect(await db.getWalletTransferEntries(_optimistic), isEmpty);
      expect(
        await db.getTransactionByIdOrClientRecordId(
          'transfer-fee:$_optimistic',
        ),
        isNull,
      );
      final canonical = await db.getWalletTransferEntries(_canonical);
      expect(_shape(canonical), [
        'transfer:$_canonical:out|euros|10000|EUR|expense|null',
        'transfer:$_canonical:in|dollars|10825|USD|income|null',
        '$_feeId|euros|250|EUR|expense|$_canonical',
      ]);
      expect(await _status(db, _feeId), localSyncStatusSynced);
    },
  );

  test('a rejected create removes its fee with its legs', () async {
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    await db.writeOptimisticWalletTransfer(
      entries: _rows(_transfer(id: _optimistic, feeExpenseId: null)),
      clientMutationId: 'create-1',
      entityId: _optimistic,
      payload: _payload('create-wallet-transfer', {'amountCents': 10000}),
    );
    await db.rollbackOptimisticWalletTransfer(
      optimisticIds: walletTransferFeedEntryIds(_optimistic),
      clientMutationId: 'create-1',
      error: 'VALIDATION_ERROR',
    );
    expect(await db.getWalletTransferEntries(_optimistic), isEmpty);
    expect(
      (await db.getOutboxMutations()).single.status,
      localMutationStatusCancelled,
    );
  });

  test(
    'an edit that removes the fee hides it until settled; a rejection brings it back',
    () async {
      final db = MonekoDatabase.inMemory();
      addTearDown(db.close);
      final stored = _rows(_transfer());
      await db.upsertTransactions(stored);
      final edited = _rows(_transfer(fee: 0, received: 11000));
      await db.writeOptimisticWalletTransferUpdate(
        originalEntries: stored,
        updatedEntries: edited,
        clientMutationId: 'edit-1',
        transferId: _canonical,
        payload: _payload('update-wallet-transfer'),
      );
      expect(
        _shape(await db.getWalletTransferEntries(_canonical)),
        _shape(edited),
      );
      expect(await db.getTransactionByIdOrClientRecordId(_feeId), isNull);

      await db.rollbackOptimisticWalletTransferMutation(
        originalEntries: stored,
        clientMutationId: 'edit-1',
        isDelete: false,
        error: 'VALIDATION_ERROR',
      );
      expect(
        _shape(await db.getWalletTransferEntries(_canonical)),
        _shape(stored),
      );
      expect(await _status(db, _feeId), localSyncStatusSynced);
    },
  );

  test(
    'a rejected edit that added a fee removes it; a confirmed one keeps the stored fee id',
    () async {
      final db = MonekoDatabase.inMemory();
      addTearDown(db.close);
      final stored = _rows(_transfer(fee: 0));
      await db.upsertTransactions(stored);
      // The device does not know the fee expense id yet.
      final withFee = _rows(_transfer(fee: 120, feeExpenseId: null));
      expect(withFee.last.id, 'transfer-fee:$_canonical');

      await db.writeOptimisticWalletTransferUpdate(
        originalEntries: stored,
        updatedEntries: withFee,
        clientMutationId: 'edit-1',
        transferId: _canonical,
        payload: _payload('update-wallet-transfer'),
      );
      expect(await db.getWalletTransferEntries(_canonical), hasLength(3));
      await db.rollbackOptimisticWalletTransferMutation(
        originalEntries: stored,
        clientMutationId: 'edit-1',
        isDelete: false,
        error: 'VALIDATION_ERROR',
      );
      expect(
        _shape(await db.getWalletTransferEntries(_canonical)),
        _shape(stored),
      );

      await db.writeOptimisticWalletTransferUpdate(
        originalEntries: stored,
        updatedEntries: withFee,
        clientMutationId: 'edit-2',
        transferId: _canonical,
        payload: _payload('update-wallet-transfer'),
      );
      final saved = _rows(_transfer(fee: 120));
      await db.markOptimisticWalletTransferMutationSynced(
        clientMutationId: 'edit-2',
        isDelete: false,
        savedEntries: saved,
        confirmedTransfer: _transfer(fee: 120),
      );
      expect(
        _shape(await db.getWalletTransferEntries(_canonical)),
        _shape(saved),
      );
      expect(
        await db.getTransactionByIdOrClientRecordId('transfer-fee:$_canonical'),
        isNull,
      );
      expect(await _status(db, _feeId), localSyncStatusSynced);
    },
  );

  test(
    'deleting a transfer whose create is still queued keeps its fee deleted after confirmation',
    () async {
      final db = MonekoDatabase.inMemory();
      addTearDown(db.close);
      final optimistic = _rows(_transfer(id: _optimistic, feeExpenseId: null));
      await db.writeOptimisticWalletTransfer(
        entries: optimistic,
        clientMutationId: 'create-1',
        entityId: _optimistic,
        payload: _payload('create-wallet-transfer', {'amountCents': 10000}),
      );
      await db.writeOptimisticWalletTransferDelete(
        entries: optimistic,
        clientMutationId: 'delete-1',
        transferId: _optimistic,
        payload: _payload('delete-wallet-transfer', {
          'transferId': _optimistic,
        }),
      );
      expect(await db.getWalletTransferEntries(_optimistic), isEmpty);

      await db.replaceOptimisticWalletTransfer(
        optimisticIds: walletTransferFeedEntryIds(_optimistic),
        savedEntries: _rows(_transfer()),
        clientMutationId: 'create-1',
      );
      // The queued delete now names the stored transfer and fee; none of the
      // three rows comes back while it waits.
      expect(await db.getWalletTransferEntries(_canonical), isEmpty);
      final delete = (await db.getOutboxMutations()).firstWhere(
        (mutation) => mutation.clientMutationId == 'delete-1',
      );
      final payload = jsonDecode(delete.payloadJson) as Map<String, dynamic>;
      expect(payload['requestBody']['transferId'], _canonical);
      expect(
        [for (final entry in payload['originalEntries'] as List) entry['id']],
        ['transfer:$_canonical:out', 'transfer:$_canonical:in', _feeId],
      );
    },
  );

  test('an edit behind a stored one compares with the exact rate', () async {
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    const rate = '1.082514285714285714285714';
    final stored = _rows(_transfer());
    await db.upsertTransactions(stored);
    for (final id in ['edit-1', 'edit-2']) {
      await db.writeOptimisticWalletTransferUpdate(
        originalEntries: stored,
        updatedEntries: stored,
        clientMutationId: id,
        transferId: _canonical,
        payload: _payload('update-wallet-transfer', {
          'transferId': _canonical,
          'exchangeRate': id == 'edit-1' ? rate : '1.1',
          'baseline': {'exchange_rate': '1.0825'},
        }),
      );
    }

    // The reply has the rate as a JSON number.
    await db.markOptimisticWalletTransferMutationSynced(
      clientMutationId: 'edit-1',
      isDelete: false,
      savedEntries: stored,
      confirmedTransfer: {..._transfer(), 'exchange_rate': double.parse(rate)},
    );

    final next = (await db.getOutboxMutations()).singleWhere(
      (mutation) => mutation.clientMutationId == 'edit-2',
    );
    final body = (jsonDecode(next.payloadJson) as Map)['requestBody'] as Map;
    expect((body['baseline'] as Map)['exchange_rate'], rate);
    expect((body['baseline'] as Map)['amount_cents'], 10000);
  });
}
