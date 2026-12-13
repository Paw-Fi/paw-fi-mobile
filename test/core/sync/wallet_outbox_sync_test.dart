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
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'o@x.test');
}

const _transferId = '00000000-0000-4000-8000-000000000001';

Map<String, dynamic> _transferRow(int amountCents, {String id = _transferId}) =>
    {
      'id': id,
      'from_account_id': 'from',
      'to_account_id': 'to',
      'amount_cents': amountCents,
      'currency': 'USD',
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
  var offline = false;
  // Functions that reject every request with this status.
  final rejections = <String, int>{};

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
        if (rejection != null) {
          return reply(request, {
            'success': false,
            'code': 'VALIDATION_ERROR',
            'error': 'Rejected',
          }, rejection);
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
    rejections.clear();
    offline = false;
    clock = DateTime.utc(2026, 12, 1, 9);
    db = MonekoDatabase.inMemory();
    container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((_) async => db),
        authProvider.overrideWith(_Auth.new),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    live = await container.read(mobileOutboxSyncCoordinatorProvider.future);
  }

  /// One outbox drain as the app runs it, then the longest retry delay passes.
  Future<void> drain({
    int maxAttempts = transactionSyncAttentionAttempts,
  }) async {
    await SyncCoordinator(
      database: db,
      now: () => clock,
      maxAttempts: maxAttempts,
      dispatchMutation: live.dispatchMutation,
      onMutationCancelled: live.onMutationCancelled,
    ).drainOutbox();
    clock = clock.add(const Duration(minutes: 10));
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
      expect(queued.attemptCount, attempts);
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
}
