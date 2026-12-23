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
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_models.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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

const _to = '00000000-0000-4000-8000-0000000000b0';
const _stored = '00000000-0000-4000-8000-0000000000a0';
final _wallets = [_wallet(_to)];

class _Wallets extends ScopedWalletsNotifier {
  @override
  Future<List<WalletEntity>> build() async => _wallets;
}

bool _namesLocalWallet(Object? value) => switch (value) {
  final Map<dynamic, dynamic> map => map.values.any(_namesLocalWallet),
  final List<dynamic> list => list.any(_namesLocalWallet),
  final String text => text.startsWith(localWalletIdPrefix),
  _ => false,
};

/// A wallet made offline, and the expense, edit and transfer made with it
/// before it reached the server, all reach the server naming the stored
/// wallet; when the server refuses the wallet, they are undone without being
/// sent.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final requests = <(String, Map<String, dynamic>)>[];
  var offline = false;
  final rejections = <String, int>{};
  final rejectionCodes = <String, String>{};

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
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add((function, body));
        final rejection = rejections[function];
        // As the server does: an ID that is not a UUID is refused.
        if (rejection != null || _namesLocalWallet(body)) {
          return reply(request, {
            'success': false,
            'code': rejectionCodes[function] ?? 'VALIDATION_ERROR',
            'error': 'Invalid accountId',
          }, rejection ?? 400);
        }
        return switch (function) {
          'save-wallet' => reply(request, {
            'success': true,
            'data': {
              ..._wallet(_stored).toJson(),
              'name': body['name'],
              'current_balance_cents': 0,
            },
          }),
          'update-wallet' => reply(request, {
            'success': true,
            'data': {'id': body['accountId']},
          }),
          'create-wallet-transfer' => reply(request, {
            'success': true,
            'data': {
              'id': '00000000-0000-4000-8000-0000000000c0',
              'from_account_id': body['fromAccountId'],
              'to_account_id': body['toAccountId'],
              'amount_cents': body['amountCents'],
              'currency': body['currency'],
              'to_amount_cents': body['amountCents'],
              'to_currency': body['currency'],
              'exchange_rate': '1',
              'fee_amount_cents': 0,
              'date': body['date'],
              'time': body['time'],
              'note': null,
              'created_by_user_id': 'owner',
              'household_id': null,
              'created_at': '2026-12-01T08:00:00Z',
            },
          }),
          // The expense's own outcome is not under test: a server failure
          // keeps a keyed save queued.
          _ => reply(request, {
            'success': false,
            'code': 'SERVER_ERROR',
            'error': 'Unavailable',
          }, 503),
        };
      }),
    );
  });

  late MonekoDatabase db;
  late ProviderContainer container;
  late SyncCoordinator live;
  late DateTime clock;

  Future<void> start() async {
    requests.clear();
    rejections.clear();
    rejectionCodes.clear();
    offline = false;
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
        walletScopeHouseholdIdProvider.overrideWithValue(null),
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

  /// Creates a wallet with no connection and returns its local ID.
  Future<String> createWalletOffline() async {
    offline = true;
    await container
        .read(walletActionsProvider)
        .createAccount(
          name: 'Travel',
          icon: 'wallet',
          color: '#6B7280',
          currency: 'USD',
        );
    return (await db.getOutboxMutations())
        .singleWhere((m) => m.payloadJson.contains('"save-wallet"'))
        .entityId;
  }

  /// The wallet's expense, edit and transfer, made before it synced.
  Future<void> useWalletOffline(String localWallet) async {
    final actions = container.read(walletActionsProvider);
    final expense = ExpenseEntry(
      id: 'optimistic-expense-1',
      userId: 'owner',
      date: DateTime(2026, 12, 1),
      amountCents: 1200,
      currency: 'USD',
      category: 'food',
      createdAt: DateTime.utc(2026, 12, 1, 9),
      rawText: 'Lunch',
      walletId: localWallet,
      type: 'expense',
    );
    await db.writeOptimisticTransaction(
      entry: expense,
      clientMutationId: 'mobile:expense_1',
      operation: 'create',
      payload: {
        'functionName': 'save-expense',
        'transaction': expense.toJson(),
        'requestBody': {
          'userId': 'owner',
          'amount': 12,
          'currency': 'USD',
          'accountId': localWallet,
          'idempotencyKey': 'mobile:expense_1',
        },
      },
    );
    await actions.updateAccount(walletId: localWallet, name: 'Trips');
    final transfer = await actions.createTransfer(
      fromAccountId: localWallet,
      toAccountId: _to,
      amountCents: 500,
      currency: 'USD',
      date: DateTime(2026, 12, 1),
      transferWallets: [_wallet(localWallet), _wallet(_to)],
    );
    expect(await transfer.completion, isNull, reason: 'kept queued');
  }

  Map<String, String> statuses(List<LocalMutationOutboxData> mutations) => {
    for (final m in mutations)
      (jsonDecode(m.payloadJson)['functionName'] as String? ?? m.operation):
          m.status,
  };

  test('writes made with a wallet created offline reach the server after it, '
      'naming the stored wallet, and none is undone', () async {
    await start();
    final localWallet = await createWalletOffline();
    await useWalletOffline(localWallet);
    expect(requests, isEmpty);

    offline = false;
    await drain();

    expect(requests.first.$1, 'save-wallet');
    for (final (function, body) in requests) {
      expect(_namesLocalWallet(body), isFalse, reason: function);
    }
    Map<String, dynamic> sent(String function) =>
        requests.firstWhere((request) => request.$1 == function).$2;
    expect(sent('save-expense')['accountId'], _stored);
    expect(sent('update-wallet')['accountId'], _stored);
    expect(sent('create-wallet-transfer')['fromAccountId'], _stored);
    expect(statuses(await db.getOutboxMutations()), {
      'save-wallet': localMutationStatusSynced,
      'save-expense': localMutationStatusFailed,
      'update-wallet': localMutationStatusSynced,
      'create-wallet-transfer': localMutationStatusSynced,
    });
    final expense = await db.getTransactionByIdOrClientRecordId(
      'optimistic-expense-1',
    );
    expect(expense?.walletId, _stored);
    expect(container.read(appMutationErrorProvider), isNull);
  });

  test('when the server refuses the wallet, the writes made with it are undone '
      'without being sent, and the user is told', () async {
    await start();
    final localWallet = await createWalletOffline();
    await useWalletOffline(localWallet);

    offline = false;
    rejections['save-wallet'] = 400;
    // The refusal ends the create once its attempts are used up.
    await drain(maxAttempts: 1);

    expect([
      for (final (function, _) in requests) function,
    ], everyElement('save-wallet'));
    expect(
      (await db.getOutboxMutations()).map((m) => m.status),
      everyElement(localMutationStatusCancelled),
    );
    final refusedOnDevice = (await db.getOutboxMutations()).where(
      (m) =>
          m.payloadJson.contains('"save-expense"') ||
          m.payloadJson.contains('"update-wallet"'),
    );
    expect(
      refusedOnDevice.map((m) => m.lastError),
      everyElement(localWalletNotCreatedCode),
    );
    // As for any refused create, the expense stays on the device, marked as
    // not synced, instead of disappearing.
    expect(
      await db.getTransactionByIdOrClientRecordId('optimistic-expense-1'),
      isNotNull,
    );
    // The transfer is undone with it.
    expect(
      (await db.getOutboxMutations())
          .where((m) => m.payloadJson.contains('"create-wallet-transfer"'))
          .single
          .status,
      localMutationStatusCancelled,
    );
    expect(container.read(appMutationErrorProvider), isNotNull);
  });

  test('a refused queued transfer tells the user why', () async {
    await start();
    offline = true;
    final transfer = await container
        .read(walletActionsProvider)
        .createTransfer(
          fromAccountId: _stored,
          toAccountId: _to,
          amountCents: 500,
          currency: 'USD',
          date: DateTime(2026, 12, 1),
          transferWallets: [_wallet(_stored), _wallet(_to)],
        );
    expect(await transfer.completion, isNull, reason: 'kept queued');

    offline = false;
    rejections['create-wallet-transfer'] = 422;
    rejectionCodes['create-wallet-transfer'] = 'TRANSFER_FEE_SPLIT';
    await drain(maxAttempts: 1);

    final notice = container.read(appMutationErrorProvider);
    expect(notice?.feature, transferChangeErrorFeature);
    expect(notice?.code, 'TRANSFER_FEE_SPLIT');
  });

  test('a wallet create and its replay send the same clientMutationId, '
      'so the server stores it once', () async {
    await start();
    await container
        .read(walletActionsProvider)
        .createAccount(
          name: 'Home',
          icon: 'wallet',
          color: '#6B7280',
          currency: 'USD',
        );
    final direct = await db.getOutboxMutations();
    expect(
      requests.single.$2['clientMutationId'],
      direct.single.clientMutationId,
    );

    requests.clear();
    offline = true;
    await container
        .read(walletActionsProvider)
        .createAccount(
          name: 'Travel',
          icon: 'wallet',
          color: '#6B7280',
          currency: 'USD',
        );
    final queued = (await db.getOutboxMutations()).last;
    offline = false;
    await drain();

    expect(requests.first.$1, 'save-wallet');
    expect(requests.first.$2['clientMutationId'], queued.clientMutationId);
  });

  test('a create an older build queued without an id gets the row id '
      'before it is replayed', () async {
    await start();
    await db.enqueueMutation(
      clientMutationId: 'mobile:wallet_save-wallet_optimistic-wallet-1',
      entityType: 'wallet',
      entityId: '${localWalletIdPrefix}1',
      operation: 'invoke_function',
      payload: {
        'functionName': 'save-wallet',
        'userId': 'owner',
        'requestBody': {
          'name': 'Old',
          'icon': 'wallet',
          'color': '#6B7280',
          'currency': 'USD',
          'openingBalanceCents': 0,
        },
      },
    );

    await drain();

    expect(requests.single.$1, 'save-wallet');
    expect(
      requests.single.$2['clientMutationId'],
      'mobile:wallet_save-wallet_optimistic-wallet-1',
    );
  });

  test(
    'a wallet create reports success only once the server stored it',
    () async {
      await start();
      final actions = container.read(walletActionsProvider);

      final stored = await actions.createAccount(
        name: 'Travel',
        icon: 'wallet',
        color: '#6B7280',
        currency: 'USD',
      );
      offline = true;
      final queued = await actions.createAccount(
        name: 'Trips',
        icon: 'wallet',
        color: '#6B7280',
        currency: 'USD',
      );

      expect(stored, isTrue);
      expect(queued, isFalse);
    },
  );

  test('a change made from a screen still showing the local wallet after it '
      'was stored is sent naming the stored wallet', () async {
    await start();
    // Stored at once, while online.
    await container
        .read(walletActionsProvider)
        .createAccount(
          name: 'Travel',
          icon: 'wallet',
          color: '#6B7280',
          currency: 'USD',
        );
    final create = (await db.getOutboxMutations()).single;
    expect(create.status, localMutationStatusSynced);
    final localWallet = create.entityId;
    expect(localWallet, startsWith(localWalletIdPrefix));

    await container
        .read(walletActionsProvider)
        .updateAccount(walletId: localWallet, name: 'Trips');
    await drain();

    final edits = [
      for (final (function, body) in requests)
        if (function == 'update-wallet') body,
    ];
    expect(edits, hasLength(1));
    expect(edits.single['accountId'], _stored);
    expect(
      statuses(await db.getOutboxMutations())['update-wallet'],
      localMutationStatusSynced,
    );
    expect(container.read(appMutationErrorProvider), isNull);
  });
}
