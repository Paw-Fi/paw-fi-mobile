import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/domain/entities/wallet_transfer.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_models.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/signed_in_session.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'o@x.test');
}

class _IdleAnalytics extends AnalyticsNotifier {
  _IdleAnalytics(super.ref) {
    state = AnalyticsData();
  }

  @override
  Future<void> loadData(
    String userId, {
    int retryCount = 0,
    bool forceReload = false,
  }) async {}
}

WalletEntity _wallet(String id) => WalletEntity(
  id: id,
  userId: 'owner',
  householdId: null,
  name: id,
  icon: 'wallet',
  color: '#6B7280',
  currency: 'USD',
  openingBalanceCents: 10000,
  goalAmountCents: null,
  isDefault: false,
  isSystem: false,
  isArchived: false,
  currentBalanceCents: 10000,
);

final _wallets = [_wallet('from'), _wallet('to')];

class _Wallets extends ScopedWalletsNotifier {
  @override
  Future<List<WalletEntity>> build() async => _wallets;
}

const _transferId = '00000000-0000-4000-8000-000000000001';

Map<String, dynamic> _transferRow(int amountCents, {String id = _transferId}) =>
    {
      'id': id,
      'from_account_id': 'from',
      'to_account_id': 'to',
      'amount_cents': amountCents,
      'currency': 'USD',
      // Transfer contract version 2 columns, as stored for a same-currency
      // transfer.
      'to_amount_cents': amountCents,
      'to_currency': 'USD',
      'exchange_rate': '1',
      'fee_amount_cents': 0,
      'date': '2026-12-01',
      'time': null,
      'note': null,
      'created_by_user_id': 'owner',
      'household_id': null,
      'created_at': '2026-12-01T08:00:00Z',
    };

List<ExpenseEntry> _legs(Map<String, dynamic> row) =>
    buildWalletTransferFeedEntries(transferJson: row, fallbackUserId: 'owner');

/// Queued wallet and transfer writes stay queued through offline and server
/// failures, and only the server's explicit rejection undoes them, visibly.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Every request that reached the server, by function name.
  final requests = <(String, Map<String, dynamic>)>[];
  // The server's transfers by id.
  final transfers = <String, Map<String, dynamic>>{};
  var offline = false;
  // Replies lost after the server committed the request.
  var lostReplies = 0;
  // Functions that reject every request with this status.
  final rejections = <String, int>{};
  // Each wallet on the server: opening balance and last change.
  final storedWallets = <String, (int, DateTime)>{};
  // Reads of them, and whether they fail.
  var walletReads = 0;
  var walletReadsFail = false;
  // Requests rejected with 400.
  bool Function(String function, Map<String, dynamic> body)? rejectIf;
  // Reads of a transfer's stored id by its client record ID, and whether
  // they fail.
  var transferLookups = 0;
  var transferLookupsFail = false;

  http.Response reply(http.Request request, Object body, [int status = 200]) =>
      http.Response(
        jsonEncode(body),
        status,
        request: request,
        headers: {'content-type': 'application/json'},
      );

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        if (offline) throw const SocketException('Network is unreachable');
        final function = request.url.pathSegments.last;
        if (request.method == 'GET' && function == 'accounts') {
          walletReads++;
          if (walletReadsFail) return reply(request, {'message': 'down'}, 500);
          final ids = request.url.queryParameters['id']!;
          return reply(request, [
            for (final MapEntry(key: id, value: (opening, time))
                in storedWallets.entries)
              if (ids.contains('"$id"') ||
                  ids.contains('($id') ||
                  ids.contains(',$id'))
                {
                  'id': id,
                  'opening_balance_cents': opening,
                  'updated_at': time.toIso8601String(),
                },
          ]);
        }
        if (request.method == 'GET' && function == 'account_transfers') {
          // As the table does: the caller's own transfer with that key.
          transferLookups++;
          if (transferLookupsFail) {
            return reply(request, {'message': 'down'}, 500);
          }
          final query = request.url.queryParameters;
          return reply(request, [
            for (final row in transfers.values)
              if (query['client_record_id'] ==
                      'eq.${row['client_record_id']}' &&
                  query['created_by_user_id'] ==
                      'eq.${row['created_by_user_id']}')
                {'id': row['id'], 'fee_expense_id': row['fee_expense_id']},
          ]);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add((function, body));
        final rejection =
            rejections[function] ??
            (rejectIf?.call(function, body) == true ? 400 : null);
        if (rejection != null) {
          return reply(request, {
            'success': false,
            'code': 'VALIDATION_ERROR',
            'error': 'Rejected',
          }, rejection);
        }
        Map<String, dynamic>? committed;
        if (function == 'create-wallet-transfer') {
          // As the server does: a known client record ID returns the stored
          // transfer instead of inserting it again.
          final key = body['clientRecordId'];
          committed = transfers.values
              .where((row) => key != null && row['client_record_id'] == key)
              .firstOrNull;
          if (committed == null) {
            final id = '00000000-0000-4000-8000-1000000000${transfers.length}';
            final fee = (body['feeAmountCents'] as int?) ?? 0;
            final feeId =
                '00000000-0000-4000-8000-2000000000${transfers.length}';
            committed = transfers[id] = {
              ..._transferRow(body['amountCents'] as int, id: id),
              'time': body['time'],
              'client_record_id': key,
              // As the server does: the received side, rate and fee as
              // requested, and the fee as its own expense.
              if (body['toAmountCents'] != null)
                'to_amount_cents': body['toAmountCents'],
              if (body['toCurrency'] != null) 'to_currency': body['toCurrency'],
              if (body['exchangeRate'] != null)
                'exchange_rate': body['exchangeRate'],
              'fee_amount_cents': fee,
              'fee_expense_id': fee > 0 ? feeId : null,
              'fee_expense': fee > 0
                  ? {
                      'id': feeId,
                      'user_id': 'owner',
                      'account_id': body['fromAccountId'],
                      'amount_cents': fee,
                      'currency': body['currency'],
                      'date': body['date'],
                      'category': 'bank fees',
                      'type': 'expense',
                      'transfer_fee_transfer_id': id,
                      'created_at': '2026-12-01T08:00:00Z',
                    }
                  : null,
            };
          }
        }
        if (const {
          'update-wallet',
          'archive-wallet',
          'restore-wallet',
        }.contains(function)) {
          final id = body['accountId'] as String;
          final now = DateTime.now().toUtc();
          storedWallets[id] = (
            body['openingBalanceCents'] as int? ?? storedWallets[id]?.$1 ?? 0,
            now,
          );
          // As the server does: one default wallet, by changing the others.
          if (body['isDefault'] == true) {
            for (final other in storedWallets.keys.toList()) {
              if (other != id) {
                storedWallets[other] = (storedWallets[other]!.$1, now);
              }
            }
          }
          committed = {'id': id};
        }
        if (function == 'update-wallet-balance') {
          committed = {'id': body['accountId']};
        }
        if (function == 'save-wallet') {
          storedWallets['created'] ??= (
            body['openingBalanceCents'] as int,
            DateTime.now().toUtc(),
          );
          committed = {'id': 'created'};
        }
        if (function == 'update-wallet-transfer') {
          final stored = transfers[body['transferId']]!;
          final changes = <String, dynamic>{
            'from_account_id': body['fromAccountId'],
            'to_account_id': body['toAccountId'],
            'amount_cents': body['amountCents'],
            'currency': body['currency'],
            'to_amount_cents': body['toAmountCents'] ?? body['amountCents'],
            'to_currency': body['toCurrency'] ?? body['currency'],
            'exchange_rate': body['exchangeRate'] ?? '1',
            'fee_amount_cents': body['feeAmountCents'] ?? 0,
            'date': body['date'],
            if (body.containsKey('time')) 'time': body['time'],
            'note': body['note'],
          };
          // As the server does: a transfer is one unit, so any baseline field
          // changed since keeps the stored transfer, unless the request only
          // repeats what is stored.
          final baseline = body['baseline'];
          final replay = changes.entries.every(
            (change) => stored[change.key] == change.value,
          );
          final conflicts = baseline is! Map || replay
              ? const <String>[]
              : [
                  for (final field in baseline.keys)
                    if (stored[field] != baseline[field]) '$field',
                ];
          if (conflicts.isNotEmpty) {
            return reply(request, {
              'success': true,
              'applied': false,
              'data': stored,
              'conflicts': conflicts,
            });
          }
          committed = stored..addAll(changes);
        }
        if (function == 'delete-wallet-transfer') {
          committed = transfers.remove(body['transferId']);
        }
        if (committed != null) {
          if (lostReplies > 0) {
            lostReplies--;
            return reply(request, {
              'success': false,
              'code': 'SERVER_ERROR',
              'error': 'Gateway timeout',
            }, 504);
          }
          return reply(request, {'success': true, 'data': committed});
        }
        return reply(request, {
          'success': false,
          'code': 'NOT_FOUND',
          'error': 'Unknown function',
        }, 404);
      }),
    );
  });

  late MonekoDatabase db;
  late ProviderContainer container;
  late SyncCoordinator live;
  late DateTime clock;

  Future<void> start() async {
    requests.clear();
    transfers.clear();
    rejections.clear();
    storedWallets.clear();
    walletReads = 0;
    walletReadsFail = false;
    transferLookups = 0;
    transferLookupsFail = false;
    rejectIf = null;
    offline = false;
    lostReplies = 0;
    clock = DateTime.now().toUtc();
    db = MonekoDatabase.inMemory();
    container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((_) async => db),
        authProvider.overrideWith(_Auth.new),
        analyticsProvider.overrideWith(_IdleAnalytics.new),
        walletAuthHeadersProvider.overrideWith(
          (ref) => const {'Authorization': 'Bearer test'},
        ),
        effectiveScopeWalletsProvider.overrideWith((ref) => _wallets),
        archivedScopedAccountsProvider.overrideWith((ref) async => const []),
        scopedWalletsProvider.overrideWith(_Wallets.new),
        walletsScopeQueryProvider.overrideWithValue(
          WalletsScopeQuery(
            userId: 'owner',
            householdId: null,
            selectedCurrency: 'USD',
            currentMonthStart: DateTime(2026, 12),
          ),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    live = await container.read(mobileOutboxSyncCoordinatorProvider.future);
  }

  /// The longest retry delay passes, then the outbox drains as the app runs
  /// it, after any drain an action started.
  Future<void> drain({
    int maxAttempts = transactionSyncAttentionAttempts,
  }) async {
    await container.read(mobileOutboxDrainerProvider).drain();
    clock = clock.add(const Duration(minutes: 10));
    await SyncCoordinator(
      database: db,
      now: () => clock,
      maxAttempts: maxAttempts,
      dispatchMutation: live.dispatchMutation,
      onMutationCancelled: live.onMutationCancelled,
    ).drainOutbox();
  }

  test(
    'a transfer made offline stays queued and shown through every retry',
    () async {
      await start();
      offline = true;
      final optimistic = _legs(_transferRow(2500, id: 'optimistic-transfer-1'));
      await db.writeOptimisticWalletTransfer(
        entries: optimistic,
        clientMutationId: 'mobile:wallet_optimistic-transfer-1',
        entityId: 'optimistic-transfer-1',
        payload: {
          'functionName': 'create-wallet-transfer',
          'userId': 'owner',
          'requestBody': {
            'fromAccountId': 'from',
            'toAccountId': 'to',
            'amountCents': 2500,
            'currency': 'USD',
            'date': '2026-12-01',
            'time': null,
          },
          'affectedWalletIds': ['from', 'to'],
        },
      );

      // More attempts than the budget that used to cancel it.
      const attempts = transactionSyncAttentionAttempts + 2;
      for (var attempt = 0; attempt < attempts; attempt++) {
        await drain();
      }

      final queued = (await db.getOutboxMutations()).single;
      expect(queued.status, localMutationStatusFailed);
      expect(queued.attemptCount, greaterThanOrEqualTo(attempts));
      for (final entry in optimistic) {
        expect(
          await db.getTransactionByIdOrClientRecordId(entry.id),
          isNotNull,
        );
      }
      expect(container.read(appMutationErrorProvider), isNull);
    },
  );

  test(
    'a transfer edit the server rejects is undone and its owner is told',
    () async {
      await start();
      final stored = _transferRow(1000);
      final original = _legs(stored);
      await db.upsertTransactions(original);
      rejections['update-wallet-transfer'] = 400;
      await db.writeOptimisticWalletTransferUpdate(
        originalEntries: original,
        updatedEntries: _legs({...stored, 'amount_cents': 1200}),
        clientMutationId: 'mobile:wallet_update-transfer_1',
        transferId: _transferId,
        payload: {
          'functionName': 'update-wallet-transfer',
          'userId': 'owner',
          'requestBody': {
            'transferId': _transferId,
            'fromAccountId': 'from',
            'toAccountId': 'to',
            'amountCents': 1200,
            'currency': 'USD',
            'date': '2026-12-01',
            'time': null,
          },
          'affectedWalletIds': ['from', 'to'],
        },
      );

      await drain(maxAttempts: 1);

      expect(
        (await db.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
      final out = await db.getTransactionByIdOrClientRecordId(
        'transfer:$_transferId:out',
      );
      expect(out?.amountCents, 1000);
      final notice = container.read(appMutationErrorProvider);
      expect(notice?.feature, transferChangeErrorFeature);
      expect(notice?.ownerId, 'owner');
    },
  );

  test(
    'a wallet edit the server rejects is undone and its owner is told',
    () async {
      await start();
      rejections['update-wallet'] = 400;
      await db.enqueueMutation(
        clientMutationId: 'mobile:wallet_update-wallet_from_1',
        entityType: 'wallet',
        entityId: 'from',
        operation: 'invoke_function',
        payload: {
          'functionName': 'update-wallet',
          'userId': 'owner',
          'requestBody': {'accountId': 'from', 'name': 'Travel'},
        },
      );

      await drain(maxAttempts: 1);

      expect(
        (await db.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
      final notice = container.read(appMutationErrorProvider);
      expect(notice?.feature, walletChangeErrorFeature);
      expect(notice?.ownerId, 'owner');
    },
  );

  test('a transfer whose reply was lost is stored once when retried', () async {
    await start();
    lostReplies = 1;
    final operation = await container
        .read(walletActionsProvider)
        .createTransfer(
          fromAccountId: 'from',
          toAccountId: 'to',
          amountCents: 2500,
          currency: 'USD',
          date: DateTime(2026, 12, 1),
          time: '09:30:00',
        );
    expect(await operation.completion, isNull, reason: 'kept queued');

    await drain();

    expect(transfers, hasLength(1));
    final keys = [
      for (final (function, body) in requests)
        if (function == 'create-wallet-transfer') body['clientRecordId'],
    ];
    expect(keys, hasLength(2));
    expect(keys.first, isA<String>());
    expect(keys.last, keys.first);
    expect(
      (await db.getOutboxMutations()).single.status,
      localMutationStatusSynced,
    );
  });

  test(
    'a transfer queued before creates had a client record ID is stored once',
    () async {
      await start();
      lostReplies = 1;
      await db.writeOptimisticWalletTransfer(
        entries: _legs(_transferRow(2500, id: 'optimistic-transfer-1')),
        clientMutationId: 'mobile:wallet_optimistic-transfer-1',
        entityId: 'optimistic-transfer-1',
        payload: {
          'functionName': 'create-wallet-transfer',
          'requestBody': {
            'fromAccountId': 'from',
            'toAccountId': 'to',
            'amountCents': 2500,
            'currency': 'USD',
            'date': '2026-12-01',
            'time': null,
          },
          'affectedWalletIds': ['from', 'to'],
        },
      );

      await drain();
      await drain();

      expect(transfers, hasLength(1));
      expect(
        [
          for (final (function, body) in requests)
            if (function == 'create-wallet-transfer') body['clientRecordId'],
        ],
        ['optimistic-transfer-1', 'optimistic-transfer-1'],
      );
    },
  );

  test('an edit, archive and restore of one wallet made offline all reach the '
      'server, in order', () async {
    await start();
    offline = true;
    final actions = container.read(walletActionsProvider);
    await actions.updateAccount(walletId: 'from', name: 'Travel');
    await actions.archiveAccount('from');
    await actions.restoreAccount('from');
    offline = false;

    await drain();

    expect(
      [
        for (final (function, body) in requests)
          if (body['accountId'] == 'from') function,
      ],
      ['update-wallet', 'archive-wallet', 'restore-wallet'],
    );
    expect(
      (await db.getOutboxMutations()).map((mutation) => mutation.status),
      everyElement(localMutationStatusSynced),
    );
  });

  WalletTransfer shown(int amountCents) =>
      WalletTransfer.fromJson(_transferRow(amountCents));

  Future<WalletTransferUpdateResult> editAmount(
    WalletTransfer existing,
    int amountCents,
  ) => container
      .read(walletActionsProvider)
      .updateTransfer(
        existingTransfer: existing,
        fromAccountId: 'from',
        toAccountId: 'to',
        amountCents: amountCents,
        currency: 'USD',
        date: DateTime(2026, 12, 1),
        time: null,
      );

  Future<void> storeTransfer(int amountCents) async {
    transfers[_transferId] = _transferRow(amountCents);
    await db.upsertTransactions(_legs(_transferRow(amountCents)));
  }

  Future<int?> shownAmount() async =>
      (await db.getTransactionByIdOrClientRecordId(
        'transfer:$_transferId:out',
      ))?.amountCents;

  List<Map<String, dynamic>> sentTransferEdits() => [
    for (final (function, body) in requests)
      if (function == 'update-wallet-transfer') body,
  ];

  test('a transfer edit made while an earlier one is queued is sent after it, '
      'compared with what that one confirmed', () async {
    await start();
    await storeTransfer(1000);
    offline = true;
    expect(
      await editAmount(shown(1000), 1200),
      WalletTransferUpdateResult.queued,
    );
    // It says whose change it is: the transfer can be another member's.
    expect(
      jsonDecode((await db.getOutboxMutations()).single.payloadJson),
      containsPair('userId', 'owner'),
    );
    offline = false;
    // The editor now shows the first edit's preview.
    expect(
      await editAmount(shown(1200), 1500),
      WalletTransferUpdateResult.queued,
    );

    await drain();

    final edits = sentTransferEdits();
    expect(edits.map((body) => body['amountCents']), [1200, 1500]);
    expect(edits.map((body) => (body['baseline'] as Map)['amount_cents']), [
      1000,
      1200,
    ]);
    expect(transfers[_transferId]!['amount_cents'], 1500);
    expect(await shownAmount(), 1500);
    expect(container.read(appMutationErrorProvider), isNull);
  });

  test(
    'a transfer edit the server keeps as changed elsewhere is not saved',
    () async {
      await start();
      await storeTransfer(1000);
      // Another device changed the amount after this device loaded it.
      transfers[_transferId]!['amount_cents'] = 1300;

      expect(
        await editAmount(shown(1000), 1200),
        WalletTransferUpdateResult.keptNewer,
      );

      expect(transfers[_transferId]!['amount_cents'], 1300);
      expect(await shownAmount(), 1300);
      expect(
        container.read(appMutationErrorProvider)?.feature,
        transactionEditKeptNewerFeature,
      );
    },
  );

  test('a rate an older version cut is not compared', () async {
    await start();
    await storeTransfer(1000);
    transfers[_transferId]!['exchange_rate'] = '1.082514285714285714285714';
    await db.writeOptimisticWalletTransferUpdate(
      originalEntries: _legs(_transferRow(1000)),
      updatedEntries: _legs(_transferRow(1200)),
      clientMutationId: 'mobile:wallet_update-transfer_1',
      transferId: _transferId,
      payload: {
        'functionName': 'update-wallet-transfer',
        'userId': 'owner',
        'requestBody': {
          'transferId': _transferId,
          'fromAccountId': 'from',
          'toAccountId': 'to',
          'amountCents': 1200,
          'currency': 'USD',
          'date': '2026-12-01',
          'time': null,
          'baseline': {
            'amount_cents': 1000,
            'exchange_rate': 1.0825142857142857,
          },
        },
        'affectedWalletIds': ['from', 'to'],
      },
    );

    await drain();

    expect(sentTransferEdits().single['baseline'], {'amount_cents': 1000});
    expect(transfers[_transferId]!['amount_cents'], 1200);
    expect(container.read(appMutationErrorProvider), isNull);
  });

  test('a transfer edit queued behind a rejected one compares with what that '
      'one was made from', () async {
    await start();
    await storeTransfer(1000);
    rejectIf = (function, body) =>
        function == 'update-wallet-transfer' && body['amountCents'] == 1200;
    offline = true;
    await editAmount(shown(1000), 1200);
    await editAmount(shown(1200), 1500);
    offline = false;

    await drain(maxAttempts: 1);

    expect((sentTransferEdits().last['baseline'] as Map)['amount_cents'], 1000);
    expect(transfers[_transferId]!['amount_cents'], 1500);
    expect(await shownAmount(), 1500);
    expect(
      container.read(appMutationErrorProvider)?.feature,
      transferChangeErrorFeature,
    );
  });

  test('an edit of a transfer whose create keeps failing does not hold up '
      'other changes', () async {
    await start();
    rejections['create-wallet-transfer'] = 503;
    final created = _legs(_transferRow(2500, id: 'optimistic-transfer-1'));
    await db.writeOptimisticWalletTransfer(
      entries: created,
      clientMutationId: 'mobile:wallet_optimistic-transfer-1',
      entityId: 'optimistic-transfer-1',
      payload: {
        'functionName': 'create-wallet-transfer',
        'userId': 'owner',
        'requestBody': {
          'fromAccountId': 'from',
          'toAccountId': 'to',
          'amountCents': 2500,
          'currency': 'USD',
          'date': '2026-12-01',
          'time': null,
          'clientRecordId': 'mobile-pending-1',
        },
        'affectedWalletIds': ['from', 'to'],
      },
    );
    // An edit of that transfer, made before its create was stored.
    await db.writeOptimisticWalletTransferUpdate(
      originalEntries: created,
      updatedEntries: _legs(_transferRow(3000, id: 'optimistic-transfer-1')),
      clientMutationId: 'mobile:wallet_update-transfer_1',
      transferId: 'optimistic-transfer-1',
      payload: {
        'functionName': 'update-wallet-transfer',
        'requestBody': {
          'transferId': 'optimistic-transfer-1',
          'fromAccountId': 'from',
          'toAccountId': 'to',
          'amountCents': 3000,
          'currency': 'USD',
          'date': '2026-12-01',
          'time': null,
        },
        'affectedWalletIds': ['from', 'to'],
      },
    );
    // An unrelated change, queued after both.
    await db.enqueueMutation(
      clientMutationId: 'mobile:wallet_update-wallet_from_1',
      entityType: 'wallet',
      entityId: 'from',
      operation: 'invoke_function',
      payload: {
        'functionName': 'update-wallet',
        'userId': 'owner',
        'requestBody': {'accountId': 'from', 'name': 'Travel'},
      },
    );

    await drain();
    await drain();

    final statuses = {
      for (final mutation in await db.getOutboxMutations())
        mutation.clientMutationId: mutation.status,
    };
    expect(
      statuses['mobile:wallet_update-wallet_from_1'],
      localMutationStatusSynced,
    );
    // The edit waits for its create instead of being picked and put back.
    expect(
      statuses['mobile:wallet_update-transfer_1'],
      localMutationStatusQueued,
    );
    expect(
      statuses['mobile:wallet_optimistic-transfer-1'],
      isNot(localMutationStatusCancelled),
    );
  });

  // A transfer keeps its local ID on a screen opened before its create was
  // stored. A change saved from that screen afterwards names the local ID.
  group('a change of a transfer under its local ID, after it was stored', () {
    const localId = 'optimistic-transfer-1';
    const storedId = '00000000-0000-4000-8000-0000000000aa';
    const createId = 'mobile:wallet_optimistic-transfer-1';
    const changeId = 'mobile:wallet_change-transfer_1';
    const renameId = 'mobile:wallet_update-wallet_from_1';

    Map<String, dynamic> transferBody(int amountCents) => {
      'fromAccountId': 'from',
      'toAccountId': 'to',
      'amountCents': amountCents,
      'currency': 'USD',
      'date': '2026-12-01',
      'time': null,
    };

    /// The phone as version 6.0.3 left it: the create was stored (as
    /// [storedId] when [onServer]), the change was queued under the local ID
    /// afterwards, and another change was made after that. Only the create
    /// says whose it is; [changedBy] is what a newer version adds to the
    /// change.
    Future<void> stuck({
      required bool isDelete,
      String? clientRecordId = 'mobile-pending-1',
      bool onServer = true,
      String createdBy = 'owner',
      String? changedBy,
    }) async {
      if (onServer) {
        transfers[storedId] = {
          ..._transferRow(2500, id: storedId),
          'client_record_id': clientRecordId ?? localId,
        };
      }
      await db.enqueueMutation(
        clientMutationId: createId,
        entityType: 'wallet',
        entityId: localId,
        operation: 'invoke_function',
        payload: {
          'functionName': 'create-wallet-transfer',
          'userId': createdBy,
          'requestBody': {
            ...transferBody(2500),
            if (clientRecordId != null) 'clientRecordId': clientRecordId,
          },
          'affectedWalletIds': ['from', 'to'],
        },
      );
      await db.markMutationSynced(createId);
      await db.upsertTransactions(_legs(_transferRow(2500, id: storedId)));
      final shown = _legs(_transferRow(2500, id: localId));
      if (isDelete) {
        await db.writeOptimisticWalletTransferDelete(
          entries: shown,
          clientMutationId: changeId,
          transferId: localId,
          payload: {
            'functionName': 'delete-wallet-transfer',
            'userId': ?changedBy,
            'requestBody': {'transferId': localId},
            'affectedWalletIds': ['from', 'to'],
          },
        );
      } else {
        await db.writeOptimisticWalletTransferUpdate(
          originalEntries: shown,
          updatedEntries: _legs(_transferRow(3000, id: localId)),
          clientMutationId: changeId,
          transferId: localId,
          payload: {
            'functionName': 'update-wallet-transfer',
            'userId': ?changedBy,
            'requestBody': {'transferId': localId, ...transferBody(3000)},
            'affectedWalletIds': ['from', 'to'],
          },
        );
      }
      await db.enqueueMutation(
        clientMutationId: renameId,
        entityType: 'wallet',
        entityId: 'from',
        operation: 'invoke_function',
        payload: {
          'functionName': 'update-wallet',
          'userId': 'owner',
          'requestBody': {'accountId': 'from', 'name': 'Travel'},
        },
      );
    }

    Future<Map<String, String>> statuses() async => {
      for (final mutation in await db.getOutboxMutations())
        mutation.clientMutationId: mutation.status,
    };

    Future<List<int>> amounts(String transferId) async => [
      for (final row in await db.getWalletTransferEntries(transferId))
        row.amountCents,
    ];

    List<Object?> sentTransferIds(String function) => [
      for (final (name, body) in requests)
        if (name == function) body['transferId'],
    ];

    test('an edit kept waiting by an older version is sent under the stored '
        'id, and so is the change behind it', () async {
      await start();
      await stuck(isDelete: false);

      await drain();

      expect(sentTransferIds('update-wallet-transfer'), [storedId]);
      expect(transfers[storedId]!['amount_cents'], 3000);
      expect(await statuses(), {
        createId: localMutationStatusSynced,
        changeId: localMutationStatusSynced,
        renameId: localMutationStatusSynced,
      });
      // One transfer on this device, as edited.
      expect(await amounts(storedId), [3000, 3000]);
      expect(await amounts(localId), isEmpty);
      expect(container.read(appMutationErrorProvider), isNull);
    });

    test(
      'a delete kept waiting by an older version deletes the stored transfer',
      () async {
        await start();
        await stuck(isDelete: true);

        await drain();

        expect(sentTransferIds('delete-wallet-transfer'), [storedId]);
        expect(transfers, isEmpty);
        expect(await statuses(), {
          createId: localMutationStatusSynced,
          changeId: localMutationStatusSynced,
          renameId: localMutationStatusSynced,
        });
        expect(await amounts(storedId), isEmpty);
        expect(await amounts(localId), isEmpty);
        expect(container.read(appMutationErrorProvider), isNull);
      },
    );

    test('a transfer created before creates had a client record ID is found '
        'by its local ID', () async {
      await start();
      await stuck(isDelete: false, clientRecordId: null);

      await drain();

      expect(sentTransferIds('update-wallet-transfer'), [storedId]);
      expect(await amounts(storedId), [3000, 3000]);
    });

    test('a change whose stored transfer cannot be found is undone, its owner '
        'is told, and the change behind it is sent', () async {
      await signInForTest('owner');
      await start();
      await stuck(isDelete: false, onServer: false);

      await drain();

      expect(requests.map((request) => request.$1), ['update-wallet']);
      expect(await statuses(), {
        createId: localMutationStatusSynced,
        changeId: localMutationStatusCancelled,
        renameId: localMutationStatusSynced,
      });
      // The transfer is shown once, as it was before the change.
      expect(await amounts(storedId), [2500, 2500]);
      expect(await amounts(localId), isEmpty);
      final notice = container.read(appMutationErrorProvider);
      expect(notice?.id, changeId);
      expect(notice?.feature, transferChangeErrorFeature);
      expect(notice?.ownerId, 'owner');
    });

    test('a delete whose stored transfer cannot be found is undone and its '
        'owner is told', () async {
      await signInForTest('owner');
      await start();
      await stuck(isDelete: true, onServer: false);

      await drain();

      expect(requests.map((request) => request.$1), ['update-wallet']);
      expect((await statuses())[changeId], localMutationStatusCancelled);
      expect(await amounts(storedId), [2500, 2500]);
      expect(
        await db.getActiveTransactionTombstoneIds(userId: 'owner'),
        isEmpty,
      );
      expect(
        container.read(appMutationErrorProvider)?.feature,
        transferChangeErrorFeature,
      );
    });

    test('while the stored id cannot be read the change stays queued and the '
        'change behind it is sent', () async {
      await start();
      await stuck(isDelete: false);
      transferLookupsFail = true;

      await drain();

      expect(sentTransferIds('update-wallet-transfer'), isEmpty);
      expect(await statuses(), {
        createId: localMutationStatusSynced,
        changeId: localMutationStatusFailed,
        renameId: localMutationStatusSynced,
      });
      // Nothing is undone: the edit is still shown, waiting.
      expect(await amounts(localId), [3000, 3000]);
      expect(container.read(appMutationErrorProvider), isNull);

      transferLookupsFail = false;
      await drain();

      expect(sentTransferIds('update-wallet-transfer'), [storedId]);
      expect((await statuses())[changeId], localMutationStatusSynced);
      expect(await amounts(storedId), [3000, 3000]);
      expect(await amounts(localId), isEmpty);
    });

    test('a transfer with a fee is shown once under its stored ids, and two '
        'edits of it are sent in order', () async {
      await start();
      const feeId = '00000000-0000-4000-8000-0000000000fe';
      Map<String, dynamic> withFee(String id, int amountCents) => {
        ..._transferRow(amountCents, id: id),
        'fee_amount_cents': 150,
        'transfer_contract_version': 2,
      };
      Map<String, dynamic> feeBody(int amountCents) => {
        'transferId': localId,
        ...transferBody(amountCents),
        'toAmountCents': amountCents,
        'toCurrency': 'USD',
        'exchangeRate': '1',
        'feeAmountCents': 150,
        'transferContractVersion': 2,
      };
      transfers[storedId] = {
        ...withFee(storedId, 2500),
        'client_record_id': 'mobile-pending-1',
        'fee_expense_id': feeId,
        'fee_expense': {
          'id': feeId,
          'user_id': 'owner',
          'account_id': 'from',
          'amount_cents': 150,
          'currency': 'USD',
          'date': '2026-12-01',
          'category': 'bank fees',
          'type': 'expense',
          'transfer_fee_transfer_id': storedId,
          'created_at': '2026-12-01T08:00:00Z',
        },
      };
      await db.enqueueMutation(
        clientMutationId: createId,
        entityType: 'wallet',
        entityId: localId,
        operation: 'invoke_function',
        payload: {
          'functionName': 'create-wallet-transfer',
          'userId': 'owner',
          'requestBody': {
            ...feeBody(2500)..remove('transferId'),
            'clientRecordId': 'mobile-pending-1',
          },
        },
      );
      await db.markMutationSynced(createId);
      await db.upsertTransactions(_legs(transfers[storedId]!));
      // Two edits from the screen that still held the local ID.
      await db.writeOptimisticWalletTransferUpdate(
        originalEntries: _legs(withFee(localId, 2500)),
        updatedEntries: _legs(withFee(localId, 3000)),
        clientMutationId: changeId,
        transferId: localId,
        payload: {
          'functionName': 'update-wallet-transfer',
          'userId': 'owner',
          'requestBody': feeBody(3000),
        },
      );
      await db.writeOptimisticWalletTransferUpdate(
        originalEntries: _legs(withFee(localId, 3000)),
        updatedEntries: _legs(withFee(localId, 3500)),
        clientMutationId: '$changeId-second',
        transferId: localId,
        payload: {
          'functionName': 'update-wallet-transfer',
          'userId': 'owner',
          'requestBody': feeBody(3500),
        },
      );

      await drain();

      expect(
        [
          for (final (function, body) in requests)
            if (function == 'update-wallet-transfer')
              '${body['transferId']}|${body['amountCents']}',
        ],
        ['$storedId|3000', '$storedId|3500'],
      );
      expect(
        [
          for (final row in await db.getWalletTransferEntries(storedId))
            '${row.id}|${row.amountCents}',
        ],
        [
          'transfer:$storedId:out|3500',
          'transfer:$storedId:in|3500',
          '$feeId|150',
        ],
      );
      expect(await db.getWalletTransferEntries(localId), isEmpty);
      expect(
        (await statuses()).values,
        everyElement(localMutationStatusSynced),
      );
    });

    for (final (shape, createdBy, changedBy) in [
      ('as version 6.0.3 queued it', 'someone-else', null),
      ('as this version queues it', 'owner', 'someone-else'),
    ]) {
      test(
        'another account\'s change is neither sent nor undone ($shape)',
        () async {
          await start();
          await stuck(
            isDelete: false,
            createdBy: createdBy,
            changedBy: changedBy,
          );

          await drain();

          expect(transferLookups, 0);
          expect(sentTransferIds('update-wallet-transfer'), isEmpty);
          expect(await statuses(), {
            createId: localMutationStatusSynced,
            changeId: localMutationStatusQueued,
            renameId: localMutationStatusSynced,
          });
          expect(await amounts(localId), [3000, 3000]);
          expect(container.read(appMutationErrorProvider), isNull);
        },
      );
    }

    test('a refused edit of a transfer whose create still waits leaves the '
        'transfer shown', () async {
      await start();
      final shown = _legs(_transferRow(2500, id: localId));
      await db.writeOptimisticWalletTransfer(
        entries: shown,
        clientMutationId: createId,
        entityId: localId,
        payload: {
          'functionName': 'create-wallet-transfer',
          'userId': 'owner',
          'requestBody': transferBody(2500),
        },
      );
      await db.writeOptimisticWalletTransferUpdate(
        originalEntries: shown,
        updatedEntries: _legs(_transferRow(3000, id: localId)),
        clientMutationId: changeId,
        transferId: localId,
        payload: {
          'functionName': 'update-wallet-transfer',
          'userId': 'owner',
          'requestBody': {'transferId': localId, ...transferBody(3000)},
        },
      );

      await db.rollbackOptimisticWalletTransferMutation(
        originalEntries: shown,
        clientMutationId: changeId,
        isDelete: false,
        error: 'refused',
      );

      expect(await amounts(localId), [2500, 2500]);
    });

    WalletTransfer shownBeforeStored(String id) =>
        WalletTransfer.fromJson(_transferRow(2500, id: id));

    /// Creates a transfer that the server stores at once and returns the
    /// local ID a screen opened before that still holds.
    Future<String> createStored() async {
      final operation = await container
          .read(walletActionsProvider)
          .createTransfer(
            fromAccountId: 'from',
            toAccountId: 'to',
            amountCents: 2500,
            currency: 'USD',
            date: DateTime(2026, 12, 1),
          );
      expect(await operation.completion, isA<List<ExpenseEntry>>());
      return operation.entries.first.id.split(':')[1];
    }

    test('an edit saved from a screen opened before the transfer was stored '
        'changes the stored transfer', () async {
      await start();
      final heldId = await createStored();
      final stored = transfers.keys.single;

      final result = await container
          .read(walletActionsProvider)
          .updateTransfer(
            existingTransfer: shownBeforeStored(heldId),
            fromAccountId: 'from',
            toAccountId: 'to',
            amountCents: 3000,
            currency: 'USD',
            date: DateTime(2026, 12, 1),
            time: null,
          );
      await drain();

      expect(result, WalletTransferUpdateResult.saved);
      expect(sentTransferIds('update-wallet-transfer'), [stored]);
      expect(transfers[stored]!['amount_cents'], 3000);
      expect(await amounts(stored), [3000, 3000]);
      expect(await amounts(heldId), isEmpty);
      expect(
        (await statuses()).values,
        everyElement(localMutationStatusSynced),
      );
    });

    test('a delete from a screen opened before the transfer was stored '
        'deletes the stored transfer', () async {
      await start();
      final heldId = await createStored();
      final stored = transfers.keys.single;

      await container
          .read(walletActionsProvider)
          .deleteTransfer(shownBeforeStored(heldId));
      await drain();

      expect(sentTransferIds('delete-wallet-transfer'), [stored]);
      expect(transfers, isEmpty);
      expect(await amounts(stored), isEmpty);
      expect(await amounts(heldId), isEmpty);
      expect(
        (await statuses()).values,
        everyElement(localMutationStatusSynced),
      );
    });
  });

  test('a change sent from the screen and answered 401 stays queued, as in the '
      'outbox', () async {
    await start();
    await storeTransfer(1000);
    for (final function in [
      'update-wallet',
      'create-wallet-transfer',
      'update-wallet-transfer',
    ]) {
      rejections[function] = 401;
    }
    final actions = container.read(walletActionsProvider);

    await actions.updateAccount(walletId: 'from', name: 'Travel');
    final created = await actions.createTransfer(
      fromAccountId: 'from',
      toAccountId: 'to',
      amountCents: 2500,
      currency: 'USD',
      date: DateTime(2026, 12, 1),
    );
    expect(await created.completion, isNull, reason: 'kept queued');
    expect(
      await editAmount(shown(1000), 1200),
      WalletTransferUpdateResult.queued,
    );

    final pending = await db.getOutboxMutations();
    expect(pending, hasLength(3));
    expect(
      pending.map((mutation) => mutation.status),
      everyElement(localMutationStatusQueued),
    );
    expect(await shownAmount(), 1200);
  });

  test('a transfer with a fee is queued as three rows, sent with the v2 contract '
      'and reconciled to the stored fee', () async {
    await start();
    offline = true;
    final operation = await container
        .read(walletActionsProvider)
        .createTransfer(
          fromAccountId: 'from',
          toAccountId: 'to',
          amountCents: 2500,
          currency: 'USD',
          feeAmountCents: 150,
          date: DateTime(2026, 12, 1),
          time: '09:30:00',
        );
    expect(await operation.completion, isNull, reason: 'kept queued');
    final optimisticId = operation.entries.first.id.split(':')[1];
    final queued = await db.getWalletTransferEntries(optimisticId);
    expect(
      [
        for (final row in queued)
          '${row.walletId}|${row.amountCents}|${row.type}|${row.transferFeeTransferId}',
      ],
      [
        'from|2500|expense|null',
        'to|2500|income|null',
        'from|150|expense|$optimisticId',
      ],
    );
    // The source wallet gives up the amount and the fee at once.
    final balances = {
      for (final wallet
          in container.read(optimisticScopedAccountsOverridesProvider).values)
        wallet.id: wallet.currentBalanceCents,
    };
    expect(balances, {'from': 10000 - 2500 - 150, 'to': 10000 + 2500});

    offline = false;
    await drain();
    final sent = requests
        .lastWhere((request) => request.$1 == 'create-wallet-transfer')
        .$2;
    expect(
      [
        sent['transferContractVersion'],
        sent['toAmountCents'],
        sent['toCurrency'],
        sent['exchangeRate'],
        sent['feeAmountCents'],
      ],
      [2, 2500, 'USD', '1', 150],
    );
    final stored = transfers.values.single;
    final rows = await db.getWalletTransferEntries(stored['id'] as String);
    expect(
      [for (final row in rows) row.id],
      [
        'transfer:${stored['id']}:out',
        'transfer:${stored['id']}:in',
        stored['fee_expense_id'],
      ],
    );
    expect(await db.getWalletTransferEntries(optimisticId), isEmpty);
    expect(
      (await db.getOutboxMutations()).single.status,
      localMutationStatusSynced,
    );
  });

  // Builds before this one sent the opening balance on screen with every edit,
  // changed or not, so a queued edit does not say which it was.
  group('a wallet edit queued by an older build', () {
    DateTime ago(int minutes) =>
        DateTime.now().toUtc().subtract(Duration(minutes: minutes));

    Future<void> queue(
      String function,
      DateTime at, {
      String wallet = 'from',
      Map<String, Object?> body = const {},
    }) => db.enqueueMutation(
      clientMutationId: 'mobile:wallet_$function:$wallet:$at',
      entityType: 'wallet',
      entityId: wallet,
      operation: 'invoke_function',
      createdAt: at,
      payload: {
        'functionName': function,
        'userId': 'owner',
        'requestBody': {
          if (function != 'save-wallet') 'accountId': wallet,
          ...body,
        },
      },
    );

    Future<void> queueEdit(
      DateTime at,
      String name,
      int opening, {
      String wallet = 'from',
    }) => queue(
      'update-wallet',
      at,
      wallet: wallet,
      body: {'name': name, 'openingBalanceCents': opening},
    );

    /// Name and opening balance of each edit sent.
    List<(Object?, Object?)> sent() => [
      for (final (function, body) in requests)
        if (function == 'update-wallet')
          (body['name'], body['openingBalanceCents']),
    ];

    test('keeps its opening balance while the wallet is unchanged', () async {
      await start();
      storedWallets['from'] = (100, ago(60));
      await queueEdit(ago(30), 'Travel', 500);
      await drain();
      expect(sent(), [('Travel', 500)]);
    });

    test('leaves it out once the wallet changed on the server', () async {
      await start();
      await queueEdit(ago(30), 'Travel', 500);
      storedWallets['from'] = (700, ago(10));
      await drain();
      expect(sent(), [('Travel', null)]);
      expect(storedWallets['from']!.$1, 700);
      expect(
        (await db.getOutboxMutations()).single.status,
        localMutationStatusSynced,
      );
    });

    test('waits while the state of the wallet cannot be read', () async {
      await start();
      await queueEdit(ago(30), 'Travel', 500);
      storedWallets['from'] = (700, ago(10));
      walletReadsFail = true;
      for (var i = 0; i < transactionSyncAttentionAttempts + 1; i++) {
        await drain();
      }
      expect(sent(), isEmpty);
      expect(
        (await db.getOutboxMutations()).single.status,
        isNot(localMutationStatusCancelled),
      );

      walletReadsFail = false;
      await drain();
      expect(sent(), [('Travel', null)]);
    });

    test('does not take earlier writes of this device for a change', () async {
      await start();
      storedWallets['from'] = (100, ago(60));
      await queueEdit(ago(30), 'Travel', 500);
      await queue('archive-wallet', ago(25));
      await queue('restore-wallet', ago(20));
      await queueEdit(ago(15), 'Trips', 900);
      await drain();
      expect(sent(), [('Travel', 500), ('Trips', 900)]);
    });

    test('nor one whose reply was lost', () async {
      await start();
      storedWallets['from'] = (100, ago(60));
      await queueEdit(ago(30), 'Travel', 500);
      await queueEdit(ago(20), 'Trips', 900);
      lostReplies = 1;
      await drain();
      await drain();
      expect(sent().first, ('Travel', 500));
      expect(sent().last, ('Trips', 900));
      expect(storedWallets['from']!.$1, 900);
    });

    test('nor losing the default to another wallet', () async {
      await start();
      storedWallets['from'] = (100, ago(60));
      storedWallets['to'] = (0, ago(60));
      await queue(
        'update-wallet',
        ago(30),
        wallet: 'to',
        body: {'name': 'Main', 'isDefault': true},
      );
      await queueEdit(ago(20), 'Travel', 500);
      await drain();
      expect(sent(), [('Main', null), ('Travel', 500)]);
    });

    test('nor losing the default to one chosen on screen meanwhile', () async {
      await start();
      storedWallets['from'] = (100, ago(60));
      storedWallets['to'] = (0, ago(60));
      await queueEdit(ago(20), 'Travel', 500);
      final actions = container.read(walletActionsProvider);
      await actions.updateAccount(
        walletId: 'to',
        name: 'Main',
        isDefault: true,
      );
      await drain();
      expect(sent(), containsAll([('Main', null), ('Travel', 500)]));
    });

    test(
      'is not hidden by such a write from a change made before it',
      () async {
        await start();
        await queueEdit(ago(30), 'Travel', 500);
        await queueEdit(ago(20), 'Trips', 500);
        storedWallets['from'] = (700, ago(10));
        await drain();
        expect(sent(), [('Travel', null), ('Trips', null)]);
      },
    );

    test(
      'keeps it when only an earlier edit is older than the change',
      () async {
        await start();
        await queueEdit(ago(30), 'Travel', 500);
        storedWallets['from'] = (700, ago(20));
        await queueEdit(ago(10), 'Trips', 900);
        await drain();
        expect(sent(), [('Travel', null), ('Trips', 900)]);
      },
    );

    test(
      'drops it when the balance changes between two of its edits',
      () async {
        await start();
        storedWallets['from'] = (100, ago(60));
        await queueEdit(ago(30), 'Travel', 500);
        await queueEdit(ago(20), 'Trips', 500);
        rejectIf = (function, body) {
          // Someone else changes the balance right after the first edit.
          if (body['name'] == 'Travel') {
            Future<void>.delayed(
              Duration.zero,
              () => storedWallets['from'] = (700, DateTime.now().toUtc()),
            );
          }
          return false;
        };
        await drain();
        expect(sent(), [('Travel', 500), ('Trips', null)]);
      },
    );

    group('of a wallet created on this device', () {
      const local = '${localWalletIdPrefix}1';
      Future<void> queueCreate() => queue(
        'save-wallet',
        ago(30),
        wallet: local,
        body: {'name': 'Trips', 'openingBalanceCents': 500},
      );

      test('keeps it', () async {
        await start();
        await queueCreate();
        await queueEdit(ago(20), 'Trips', 900, wallet: local);
        await drain();
        expect(sent(), [('Trips', 900)]);
      });

      test('drops it when the balance changed after a create whose reply was '
          'lost', () async {
        await start();
        await queueCreate();
        await queueEdit(ago(20), 'Trips', 500, wallet: local);
        // The create had reached the server.
        storedWallets['created'] = (700, ago(10));
        await drain();
        expect(sent(), [('Trips', null)]);
        expect(storedWallets['created']!.$1, 700);
      });
    });
  });

  test('an edit that changes the opening balance now says so and always sends '
      'it', () async {
    await start();
    offline = true;
    final actions = container.read(walletActionsProvider);
    await actions.updateAccount(walletId: 'from', openingBalanceCents: 700);
    await actions.updateAccount(walletId: 'from', name: 'Travel');
    offline = false;
    storedWallets['from'] = (
      100,
      DateTime.now().toUtc().add(const Duration(minutes: 1)),
    );
    await drain();
    expect(
      [
        for (final (function, body) in requests)
          if (function == 'update-wallet') body['openingBalanceCents'],
      ],
      [700, null],
    );
    expect(walletReads, 0);
  });

  test('a balance change is sent with the same id on every attempt', () async {
    await start();
    lostReplies = 2;
    await container
        .read(walletActionsProvider)
        .updateBalance(walletId: 'from', targetBalanceCents: 5000);
    final mutationId = (await db.getOutboxMutations()).single.clientMutationId;
    // Queued by a build that did not send the id.
    await db.enqueueMutation(
      clientMutationId: 'mobile:wallet_update-wallet-balance_to_1',
      entityType: 'wallet',
      entityId: 'to',
      operation: 'invoke_function',
      payload: {
        'functionName': 'update-wallet-balance',
        'userId': 'owner',
        'requestBody': {'accountId': 'to', 'targetBalanceCents': 700},
      },
    );
    await drain();
    await drain();

    List<Object?> idsFor(String wallet) => [
      for (final (_, body) in requests)
        if (body['accountId'] == wallet) body['clientMutationId'],
    ];
    expect(idsFor('from'), [mutationId, mutationId, mutationId]);
    expect(idsFor('to'), ['mobile:wallet_update-wallet-balance_to_1']);
  });

  test('a balance change that cannot reach the server is undone after the '
      'attempt budget, and its owner is told', () async {
    await start();
    offline = true;
    await db.enqueueMutation(
      clientMutationId: 'mobile:wallet_update-wallet-balance_from_1',
      entityType: 'wallet',
      entityId: 'from',
      operation: 'invoke_function',
      payload: {
        'functionName': 'update-wallet-balance',
        'userId': 'owner',
        'requestBody': {'accountId': 'from', 'targetBalanceCents': 5000},
      },
    );

    for (var drains = 0; drains < transactionSyncAttentionAttempts; drains++) {
      await drain();
    }

    expect(
      (await db.getOutboxMutations()).single.status,
      localMutationStatusCancelled,
    );
    final notice = container.read(appMutationErrorProvider);
    expect(notice?.feature, walletChangeErrorFeature);
    expect(notice?.ownerId, 'owner');
  });
}
