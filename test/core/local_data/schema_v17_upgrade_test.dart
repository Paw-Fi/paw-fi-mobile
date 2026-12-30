import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';
import 'package:sqlite3/sqlite3.dart';

// Local schema 16 -> 17 (transfer contract version 2): the only schema change
// is local_transactions.transfer_fee_transfer_id. At HEAD (schema 16) the
// table is the current one without that column; no other table differs. A
// v16 file is therefore made by writing realistic local data through the
// real write APIs, then dropping the column and setting user_version 16.
// Every upgrade below runs the real constructor and _migrateSchemaIfNeeded.

const _owner = 'owner';
const _member = 'member';
const _space = 'space-1';
const _transferId = '00000000-0000-4000-8000-0000000000a1';
const _date = '2026-11-10';

ExpenseEntry _entry(
  String id, {
  String user = _owner,
  String? household,
  int amount = 1250,
  String currency = 'EUR',
  String type = 'expense',
  String category = 'groceries',
  String? wallet = 'wallet-eur',
  bool recurring = false,
  String? parent,
  DateTime? scheduled,
}) => ExpenseEntry(
  id: id,
  userId: user,
  householdId: household,
  date: DateTime.parse(_date),
  amountCents: amount,
  currency: currency,
  category: category,
  categoryIconKey: category == 'groceries' ? 'cart' : null,
  createdAt: DateTime.utc(2026, 11, 10, 9),
  updatedAt: DateTime.utc(2026, 11, 10, 9),
  rawText: 'Synthetic $id',
  merchant: 'Corner Shop',
  merchantId: 'merchant-1',
  merchantDomain: 'corner.example',
  merchantStructuredName: 'Corner Shop Ltd',
  walletId: wallet,
  type: type,
  analyticsSpendingMultiplier: type == 'income' ? 0 : 1,
  analyticsCountsTowardIncome: type == 'income',
  isRecurring: recurring,
  recurrenceRuleJson: recurring
      ? {'frequency': 'monthly', 'interval': 1, 'anchor_date': _date}
      : null,
  parentRecurringId: parent,
  scheduledOccurrenceDate: scheduled,
  recurringConfirmedAt: scheduled == null ? null : DateTime.utc(2026, 11, 10),
  recurringConfirmationSource: scheduled == null ? null : 'user',
);

Map<String, dynamic> _transfer(
  String id, {
  int amount = 3000,
  String toCurrency = 'EUR',
  int? received,
  String rate = '1',
  int fee = 0,
  String? feeId,
  int version = 1,
}) => {
  'id': id,
  'from_account_id': 'wallet-eur',
  'to_account_id': toCurrency == 'EUR' ? 'wallet-eur-2' : 'wallet-usd',
  'amount_cents': amount,
  'currency': 'EUR',
  if (version == 2) ...{
    'to_amount_cents': received ?? amount,
    'to_currency': toCurrency,
    'exchange_rate': rate,
    'fee_amount_cents': fee,
    'fee_expense_id': fee > 0 ? feeId : null,
    'transfer_contract_version': 2,
  },
  'date': _date,
  'time': '10:00:00',
  'created_by_user_id': _owner,
  'household_id': null,
  'created_at': '2026-11-10T10:00:00Z',
};

List<ExpenseEntry> _rows(Map<String, dynamic> transfer) =>
    buildWalletTransferFeedEntries(
      transferJson: transfer,
      fallbackUserId: _owner,
    );

MonekoDatabase _open(String path) =>
    MonekoDatabase.fromExistingDatabaseForTesting(sqlite3.open(path))
      ..bindTransactionSession(_owner);

int _version(String path) {
  final raw = sqlite3.open(path);
  try {
    return raw.select('PRAGMA user_version').first['user_version'] as int;
  } finally {
    raw.dispose();
  }
}

List<String> _columns(String path) {
  final raw = sqlite3.open(path);
  try {
    return [
      for (final column in raw.select('PRAGMA table_info(local_transactions)'))
        column['name'] as String,
    ];
  } finally {
    raw.dispose();
  }
}

/// What schema 18 added or lets the next sync read again; it has its own test
/// in mobile_sync_service_test.dart.
const _schema18Columns = {
  'provider_pending',
  'classification_source',
  'has_bank_match',
  'server_revision',
  'verified_at',
};

/// Sums per category and per wallet that every app up to 6.0.5 wrote and none
/// ever read. Opening the database drops them.
const _droppedTables = {
  'category_monthly_summaries',
  'wallet_balance_snapshots',
};

Set<String> _tables(String path) {
  final raw = sqlite3.open(path);
  try {
    return {
      for (final row in raw.select(
        "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name",
      ))
        row['name'] as String,
    };
  } finally {
    raw.dispose();
  }
}

/// Every row of every other table, without the schema 17 column and without the
/// feed cache completeness flag (the upgrade deliberately resets it).
Map<String, List<String>> _contents(String path) {
  final tables = _tables(path).difference(_droppedTables);
  final raw = sqlite3.open(path);
  try {
    return {
      for (final table in tables)
        table: [
          for (final row in raw.select('SELECT * FROM "$table"'))
            jsonEncode({
              for (final entry in row.entries)
                if (entry.key != 'transfer_fee_transfer_id' &&
                    !_schema18Columns.contains(entry.key) &&
                    !(table == 'local_transaction_feed_cache' &&
                        entry.key == 'is_complete'))
                  entry.key: entry.value,
            }),
        ]..sort(),
    };
  } finally {
    raw.dispose();
  }
}

/// A schema 16 database with historical and pending local data. Returns the
/// path; the file is a real v16 file (no fee link column, user_version 16).
Future<String> _v16Fixture(Directory folder, String name) async {
  final path = '${folder.path}/$name.sqlite';
  final db = _open(path);
  await db.upsertTransactions([
    // Personal and Space history, expense and income, merchant/category data.
    _entry('personal-expense'),
    _entry(
      'personal-income',
      type: 'income',
      category: 'salary',
      amount: 500000,
    ),
    _entry('space-expense', household: _space, wallet: 'space-wallet'),
    _entry(
      'space-income-member',
      user: _member,
      household: _space,
      type: 'income',
      category: 'salary',
      wallet: 'space-wallet',
    ),
    _entry('usd-expense', currency: 'USD', wallet: 'wallet-usd'),
    // Recurring template and a confirmed actual.
    _entry('rent-template', category: 'rent', recurring: true),
    _entry(
      'rent-actual',
      category: 'rent',
      parent: 'rent-template',
      scheduled: DateTime.parse(_date),
    ),
    _entry('to-edit'),
    _entry('to-delete'),
    // A synced same-currency (version 1) transfer.
    ..._rows(_transfer(_transferId)),
  ]);

  // Pending offline operations of every kind.
  await db.writeOptimisticTransaction(
    entry: _entry('optimistic-create'),
    clientMutationId: 'mobile:create-1',
    operation: 'create',
    payload: {
      'functionName': 'save-expense',
      'requestBody': {
        'userId': _owner,
        'idempotencyKey': 'mobile:create-1',
        'amount': 12.5,
      },
    },
  );
  await db.writeOptimisticTransactionUpdate(
    originalEntry: _entry('to-edit'),
    updatedEntry: _entry('to-edit', amount: 4200),
    clientMutationId: 'mobile:edit-1',
    payload: {
      'functionName': 'update-expense',
      'requestBody': {'expenseId': 'to-edit', 'amount': 42},
    },
  );
  await db.writeOptimisticTransactionDelete(
    entries: [_entry('to-delete')],
    clientMutationId: 'mobile:delete-1',
    payload: {
      'functionName': 'delete-expense',
      'requestBody': {'expenseId': 'to-delete'},
    },
  );
  for (final (id, entity, operation, payload) in [
    (
      'mobile:pocket-batch-1',
      'pocket_assignment',
      'set_pocket_assignments',
      {
        'functionName': 'set_pocket_transaction_assignments_v1',
        'requestBody': {
          'changes': [
            {
              'expenseId': 'personal-expense',
              'pocketId': 'pocket-1',
              'state': 'include',
            },
            {
              'expenseId': 'space-expense',
              'pocketId': 'pocket-2',
              'state': 'exclude',
            },
          ],
        },
      },
    ),
    (
      'mobile:pockets-month-1',
      'pockets_month',
      'save_pockets_month',
      {
        'requestBody': {'periodMonth': '2026-11-01', 'expectedRevision': 3},
      },
    ),
    (
      'mobile:pocket-category-1',
      'pocket_category',
      'assign_pocket_category',
      {
        'requestBody': {'pocketId': 'pocket-1', 'category': 'groceries'},
      },
    ),
    (
      'mobile:skip-1',
      'recurring_occurrence',
      'skip_recurring_occurrence',
      {
        'userId': _owner,
        'requestBody': {
          'recurringId': 'rent-template',
          'scheduledOccurrenceDate': '2026-12-10',
        },
      },
    ),
    (
      'mobile:wallet-1',
      'wallet',
      'invoke_function',
      {
        'functionName': 'update-wallet',
        'userId': _owner,
        'requestBody': {'accountId': 'wallet-eur', 'name': 'Travel'},
      },
    ),
  ]) {
    await db.enqueueMutation(
      clientMutationId: id,
      entityType: entity,
      entityId: id,
      operation: operation,
      payload: payload,
    );
  }
  // A same-currency transfer queued by the version 1 app, and a queued edit
  // of the synced one.
  await db.writeOptimisticWalletTransfer(
    entries: _rows(_transfer('optimistic-transfer-old')),
    clientMutationId: 'mobile:wallet_optimistic-transfer-old',
    entityId: 'optimistic-transfer-old',
    payload: {
      'functionName': 'create-wallet-transfer',
      'userId': _owner,
      'requestBody': {
        'fromAccountId': 'wallet-eur',
        'toAccountId': 'wallet-eur-2',
        'amountCents': 3000,
        'currency': 'EUR',
        'date': _date,
        'clientRecordId': 'mobile-pending-old',
      },
      'affectedWalletIds': ['wallet-eur', 'wallet-eur-2'],
    },
  );

  // Pocket, wallet and recurring caches the app keeps as JSON.
  for (final (namespace, key, payload) in [
    (
      'pockets_month',
      '$_owner:personal:2026-11',
      {
        'pockets': [
          {'id': 'pocket-1', 'spent_cents': 1250},
        ],
      },
    ),
    (
      'pocket_assignments',
      '$_owner:personal',
      {'personal-expense': 'pocket-1'},
    ),
    (
      'wallets_page_state',
      '$_owner:personal:EUR',
      {
        'wallets': [
          {'id': 'wallet-eur', 'current_balance_cents': 9000},
        ],
      },
    ),
    (
      'recurring_series',
      '$_owner:personal',
      {
        'items': [
          {'id': 'rent-template'},
        ],
      },
    ),
  ]) {
    await db.upsertJsonCache(
      namespace: namespace,
      cacheKey: key,
      payload: payload,
    );
  }
  await db.close();

  final raw = sqlite3.open(path);
  // Nothing written by an older app carries a fee link.
  expect(
    raw
        .select(
          'SELECT COUNT(*) AS n FROM local_transactions WHERE transfer_fee_transfer_id IS NOT NULL',
        )
        .first['n'],
    0,
  );
  raw.execute(
    "INSERT INTO local_transaction_feed_cache (query_key, is_complete, updated_at) "
    "VALUES ('$_owner:personal:EUR', 1, '2026-11-10T10:00:00Z')",
  );
  raw.execute(
    'ALTER TABLE local_transactions DROP COLUMN transfer_fee_transfer_id',
  );
  raw.execute(
    'CREATE TABLE category_monthly_summaries (scope_key TEXT NOT NULL, '
    'month TEXT NOT NULL, currency TEXT NOT NULL, category TEXT NOT NULL, '
    'type TEXT NOT NULL, amount_cents INTEGER NOT NULL DEFAULT 0, '
    'transaction_count INTEGER NOT NULL DEFAULT 0, updated_at TEXT NOT NULL, '
    'PRIMARY KEY (scope_key, month, currency, category, type))',
  );
  raw.execute(
    "INSERT INTO category_monthly_summaries VALUES ('$_owner:personal', "
    "'2026-11-01', 'EUR', 'food', 'expense', 1000, 1, '2026-11-10T10:00:00Z')",
  );
  raw.execute(
    'CREATE TABLE wallet_balance_snapshots (scope_key TEXT NOT NULL, '
    'wallet_id TEXT NOT NULL, currency TEXT NOT NULL, '
    'balance_cents INTEGER NOT NULL DEFAULT 0, updated_at TEXT NOT NULL, '
    'PRIMARY KEY (scope_key, wallet_id, currency))',
  );
  raw.execute(
    "INSERT INTO wallet_balance_snapshots VALUES ('$_owner:personal', "
    "'wallet-eur', 'EUR', -1000, '2026-11-10T10:00:00Z')",
  );
  raw.execute('PRAGMA user_version = 16');
  raw.dispose();
  expect(_columns(path), isNot(contains('transfer_fee_transfer_id')));
  return path;
}

/// Drains the outbox. Transfer creates are reconciled locally exactly as the
/// app's dispatcher does after the server confirms them; other kinds only
/// need to be read, dispatched and settled.
Future<List<String>> _drain(MonekoDatabase db) async {
  final dispatched = <String>[];
  await SyncCoordinator(
    database: db,
    now: () => DateTime.now().toUtc().add(const Duration(days: 1)),
    dispatchMutation: (mutation) async {
      final payload = jsonDecode(mutation.payloadJson) as Map<String, dynamic>;
      dispatched.add('${mutation.entityType}/${mutation.operation}');
      if (payload['functionName'] == 'create-wallet-transfer') {
        final body = payload['requestBody'] as Map<String, dynamic>;
        final canonical =
            '00000000-0000-4000-8000-${mutation.entityId.hashCode.toUnsigned(32).toRadixString(16).padLeft(12, '0')}';
        final v2 = body['transferContractVersion'] == 2;
        await db.replaceOptimisticWalletTransfer(
          optimisticIds: walletTransferFeedEntryIds(mutation.entityId),
          savedEntries: _rows(
            _transfer(
              canonical,
              amount: body['amountCents'] as int,
              toCurrency: (body['toCurrency'] as String?) ?? 'EUR',
              received: body['toAmountCents'] as int?,
              rate: (body['exchangeRate'] as String?) ?? '1',
              fee: (body['feeAmountCents'] as int?) ?? 0,
              feeId: '00000000-0000-4000-8000-00000000fee9',
              version: v2 ? 2 : 1,
            ),
          ),
          clientMutationId: mutation.clientMutationId,
        );
      }
    },
  ).drainOutbox();
  return dispatched;
}

void main() {
  late Directory folder;
  setUp(
    () async => folder = await Directory.systemTemp.createTemp('schema-17-'),
  );
  tearDown(() => folder.delete(recursive: true));

  test(
    'upgrading a v16 database keeps every table row and every pending operation',
    () async {
      final path = await _v16Fixture(folder, 'upgrade');
      final before = _contents(path);
      // The comparison below covers real data, not empty tables.
      // 9 synced rows + 2 transfer legs + a pending create + 2 queued
      // transfer legs, less the row a pending delete moved to a tombstone.
      expect(before['local_transactions'], hasLength(13));
      expect(before['local_mutation_outbox'], hasLength(9));
      expect(before['local_transaction_tombstones'], isNotEmpty);
      expect(before['local_json_cache']!.length, greaterThanOrEqualTo(4));
      expect(before['monthly_summaries'], isNotEmpty);
      expect(_tables(path), containsAll(_droppedTables));
      expect(before['local_transaction_feed_cache'], hasLength(1));

      final db = _open(path);
      addTearDown(db.close);
      expect(_version(path), 18);
      expect(_columns(path), contains('transfer_fee_transfer_id'));
      expect(
        _contents(path),
        before,
        reason: 'no other row, table or field lost or changed',
      );
      expect(_tables(path).intersection(_droppedTables), isEmpty);

      // Read back through the app's own reads.
      for (final id in [
        'personal-expense',
        'space-expense',
        'space-income-member',
        'rent-template',
        'rent-actual',
        'usd-expense',
      ]) {
        final row = await db.getTransactionByIdOrClientRecordId(id);
        expect(row, isNotNull, reason: id);
        expect(row!.transferFeeTransferId, isNull);
      }
      final memberIncome = (await db.getTransactionByIdOrClientRecordId(
        'space-income-member',
      ))!;
      expect(
        [
          memberIncome.userId,
          memberIncome.householdId,
          memberIncome.type,
          memberIncome.merchantStructuredName,
          memberIncome.merchantDomain,
        ],
        [_member, _space, 'income', 'Corner Shop Ltd', 'corner.example'],
      );
      final template = (await db.getTransactionByIdOrClientRecordId(
        'rent-template',
      ))!;
      expect(
        [template.isRecurring, template.recurrenceRuleJson?['frequency']],
        [true, 'monthly'],
      );
      final actual = (await db.getTransactionByIdOrClientRecordId(
        'rent-actual',
      ))!;
      expect(
        [actual.parentRecurringId, actual.recurringConfirmationSource],
        ['rent-template', 'user'],
      );
      expect(
        (await db.getTransactionByIdOrClientRecordId('to-edit'))!.amountCents,
        4200,
        reason: 'pending edit still shown',
      );
      expect(
        await db.getTransactionByIdOrClientRecordId(
          'to-delete',
          visibleOnly: true,
        ),
        isNull,
        reason: 'pending delete still hidden',
      );
      expect(
        (await db.getJsonCache(
          namespace: 'pocket_assignments',
          cacheKey: '$_owner:personal',
        ))?.payload,
        {'personal-expense': 'pocket-1'},
      );

      // Every queued operation still drains.
      final pending = await db.getOutboxMutations();
      expect(
        pending.map((m) => m.status),
        everyElement(localMutationStatusQueued),
      );
      final dispatched = await _drain(db);
      expect(dispatched.toSet(), {
        'transaction/create',
        'transaction/update_transaction',
        'transaction/delete_transaction',
        'pocket_assignment/set_pocket_assignments',
        'pockets_month/save_pockets_month',
        'pocket_category/assign_pocket_category',
        'recurring_occurrence/skip_recurring_occurrence',
        'wallet/invoke_function',
      });
      expect(
        (await db.getOutboxMutations()).map((m) => m.status),
        everyElement(localMutationStatusSynced),
      );
      // The version 1 transfer queued before the upgrade reconciled to two legs.
      expect(
        await db.getWalletTransferEntries('optimistic-transfer-old'),
        isEmpty,
      );
    },
  );

  test(
    'an existing same-currency transfer stays readable and can be edited with a fee after the upgrade',
    () async {
      final path = await _v16Fixture(folder, 'transfer');
      final db = _open(path);
      addTearDown(db.close);
      final legs = await db.getWalletTransferEntries(_transferId);
      expect(
        legs.map(
          (e) =>
              '${e.id}|${e.walletId}|${e.amountCents}|${e.currency}|${e.type}',
        ),
        [
          'transfer:$_transferId:out|wallet-eur|3000|EUR|expense',
          'transfer:$_transferId:in|wallet-eur-2|3000|EUR|income',
        ],
      );

      final edited = _rows(
        _transfer(_transferId, amount: 3500, fee: 120, version: 2),
      );
      expect(edited.last.id, 'transfer-fee:$_transferId');
      await db.writeOptimisticWalletTransferUpdate(
        originalEntries: legs,
        updatedEntries: edited,
        clientMutationId: 'mobile:edit-transfer',
        transferId: _transferId,
        payload: {
          'functionName': 'update-wallet-transfer',
          'requestBody': {
            'transferId': _transferId,
            'amountCents': 3500,
            'feeAmountCents': 120,
            'transferContractVersion': 2,
          },
        },
      );
      expect(await db.getWalletTransferEntries(_transferId), hasLength(3));
      final saved = _rows(
        _transfer(
          _transferId,
          amount: 3500,
          fee: 120,
          feeId: '00000000-0000-4000-8000-00000000fee1',
          version: 2,
        ),
      );
      await db.markOptimisticWalletTransferMutationSynced(
        clientMutationId: 'mobile:edit-transfer',
        isDelete: false,
        savedEntries: saved,
      );
      expect(
        (await db.getWalletTransferEntries(
          _transferId,
        )).map((e) => '${e.id}|${e.amountCents}|${e.transferFeeTransferId}'),
        [
          'transfer:$_transferId:out|3500|null',
          'transfer:$_transferId:in|3500|null',
          '00000000-0000-4000-8000-00000000fee1|120|$_transferId',
        ],
      );
    },
  );

  test(
    'a cross-currency transfer with a fee made after the upgrade is stored, queued, synced and survives a restart',
    () async {
      final path = await _v16Fixture(folder, 'cross');
      var db = _open(path);
      final optimistic = _rows(
        _transfer(
          'optimistic-transfer-new',
          amount: 10000,
          toCurrency: 'USD',
          received: 10825,
          rate: '1.0825',
          fee: 250,
          version: 2,
        ),
      );
      await db.writeOptimisticWalletTransfer(
        entries: optimistic,
        clientMutationId: 'mobile:wallet_optimistic-transfer-new',
        entityId: 'optimistic-transfer-new',
        payload: {
          'functionName': 'create-wallet-transfer',
          'userId': _owner,
          'requestBody': {
            'fromAccountId': 'wallet-eur',
            'toAccountId': 'wallet-usd',
            'amountCents': 10000,
            'currency': 'EUR',
            'toAmountCents': 10825,
            'toCurrency': 'USD',
            'exchangeRate': '1.0825',
            'feeAmountCents': 250,
            'transferContractVersion': 2,
            'date': _date,
            'clientRecordId': 'mobile-pending-new',
          },
          'affectedWalletIds': ['wallet-eur', 'wallet-usd'],
        },
      );
      // Restart before it syncs: rows, link and payload persist.
      await db.close();
      db = _open(path);
      addTearDown(db.close);
      expect(
        (await db.getWalletTransferEntries('optimistic-transfer-new')).map(
          (e) =>
              '${e.walletId}|${e.amountCents}|${e.currency}|${e.transferFeeTransferId}',
        ),
        [
          'wallet-eur|10000|EUR|null',
          'wallet-usd|10825|USD|null',
          'wallet-eur|250|EUR|optimistic-transfer-new',
        ],
      );
      final queued = (await db.getOutboxMutations()).firstWhere(
        (m) => m.entityId == 'optimistic-transfer-new',
      );
      final body =
          (jsonDecode(queued.payloadJson)
                  as Map<String, dynamic>)['requestBody']
              as Map<String, dynamic>;
      expect(
        [
          body['toAmountCents'],
          body['toCurrency'],
          body['exchangeRate'],
          body['feeAmountCents'],
          body['transferContractVersion'],
        ],
        [10825, 'USD', '1.0825', 250, 2],
      );

      await _drain(db);
      expect(
        await db.getWalletTransferEntries('optimistic-transfer-new'),
        isEmpty,
      );
      final fee = await db.getTransactionByIdOrClientRecordId(
        '00000000-0000-4000-8000-00000000fee9',
      );
      expect(
        [
          fee?.amountCents,
          fee?.currency,
          fee?.walletId,
          fee?.transferFeeTransferId?.isNotEmpty,
        ],
        [250, 'EUR', 'wallet-eur', true],
      );
      expect(
        await db.getWalletTransferEntries(fee!.transferFeeTransferId!),
        hasLength(3),
      );
    },
  );

  test(
    'reopening, repeating the upgrade step and an interrupted upgrade leave no corruption',
    () async {
      // Reopening an upgraded database changes nothing.
      final path = await _v16Fixture(folder, 'idempotent');
      final v16 = _contents(path);
      await _open(path).close();
      final upgraded = _contents(path);
      expect(upgraded, v16);
      await _open(path).close();
      expect(_version(path), 18);
      expect(_contents(path), upgraded);

      // The upgrade step run again over a schema that already has the column.
      final raw = sqlite3.open(path);
      raw.execute('PRAGMA user_version = 16');
      raw.dispose();
      await _open(path).close();
      expect(_version(path), 18);
      expect(
        _columns(path).where((c) => c == 'transfer_fee_transfer_id'),
        hasLength(1),
      );
      expect(_contents(path), upgraded);

      // A failure inside the upgrade transaction (after the column is added)
      // rolls the whole step back; the next open completes it.
      final interrupted = await _v16Fixture(folder, 'interrupted');
      final interruptedBefore = _contents(interrupted);
      final crash = sqlite3.open(interrupted);
      crash.execute(
        'CREATE TRIGGER simulated_crash BEFORE UPDATE ON local_transaction_feed_cache '
        "BEGIN SELECT RAISE(ABORT, 'simulated crash during upgrade'); END",
      );
      crash.dispose();
      final handle = sqlite3.open(interrupted);
      expect(
        () => MonekoDatabase.fromExistingDatabaseForTesting(handle),
        throwsA(isA<SqliteException>()),
      );
      handle.dispose();
      expect(_version(interrupted), 16, reason: 'not marked upgraded');
      expect(
        _columns(interrupted),
        isNot(contains('transfer_fee_transfer_id')),
        reason: 'column addition rolled back',
      );
      expect(_contents(interrupted), interruptedBefore);
      final repair = sqlite3.open(interrupted);
      expect(repair.select('PRAGMA integrity_check').first.values.first, 'ok');
      repair.execute('DROP TRIGGER simulated_crash');
      repair.dispose();

      final recovered = _open(interrupted);
      addTearDown(recovered.close);
      expect(_version(interrupted), 18);
      expect(_columns(interrupted), contains('transfer_fee_transfer_id'));
      expect(_contents(interrupted), interruptedBefore);
      expect(
        await recovered.getWalletTransferEntries(_transferId),
        hasLength(2),
      );
    },
  );

  test('a fresh install creates the current schema directly', () async {
    final path = '${folder.path}/fresh.sqlite';
    final db = _open(path);
    addTearDown(db.close);
    expect(_version(path), 18);
    final columns = _columns(path);
    // Created with the table, next to transfer_time, not appended by ALTER.
    expect(
      columns[columns.indexOf('transfer_time') + 1],
      'transfer_fee_transfer_id',
    );
    final memory = MonekoDatabase.inMemory();
    addTearDown(memory.close);
    await memory.upsertTransactions(
      _rows(_transfer(_transferId, fee: 50, feeId: 'fee-x', version: 2)),
    );
    expect(
      (await memory.getTransactionByIdOrClientRecordId(
        'fee-x',
      ))?.transferFeeTransferId,
      _transferId,
    );
  });
}
