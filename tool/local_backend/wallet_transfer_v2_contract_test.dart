import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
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
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Live Mobile contract for transfer contract version 2 (run by
// moneko-web/supabase/tests/local with the `mobile` client suite). The app's
// own WalletActions, SQLite store and outbox create, edit (offline, then
// through the outbox) and delete a cross-currency transfer with a fee against
// the disposable stack. The wallets live in a Space of their own, so the
// fixture user's personal free-plan wallet limit stays available to the
// Desktop contract. Faults are injected only at the network.

class _FixtureAuth extends Auth {
  _FixtureAuth(this.user);

  final AppUser user;

  @override
  AppUser build() => user;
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

class _SpaceWallets extends ScopedWalletsNotifier {
  _SpaceWallets(this.wallets);

  final List<WalletEntity> wallets;

  @override
  Future<List<WalletEntity>> build() async => wallets;
}

/// The loopback stack only; offline while [offline] returns true.
class _LoopbackClient extends http.BaseClient {
  _LoopbackClient(this.network, this.origin, this.offline);

  final http.Client network;
  final String origin;
  final bool Function() offline;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.url.origin, origin);
    if (offline()) throw const SocketException('Network is unreachable');
    request.followRedirects = false;
    return network.send(request);
  }
}

void main() {
  // Before the test binding replaces HttpClient with its mock.
  final network = IOClient(HttpClient());
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a cross-currency transfer with a fee is created, edited offline through the outbox and deleted',
    () async {
      final env = Platform.environment;
      final api = Uri.parse(env['MONEKO_LOCAL_API'] ?? '');
      if (api.scheme != 'http' || api.host != '127.0.0.1' || !api.hasPort) {
        throw StateError('Run against the disposable Local Supabase fixture');
      }
      addTearDown(network.close);
      var offline = false;

      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({});
      await Supabase.initialize(
        url: api.origin,
        anonKey: env['MONEKO_LOCAL_ANON_KEY']!,
        httpClient: _LoopbackClient(network, api.origin, () => offline),
        authOptions: const FlutterAuthClientOptions(
          localStorage: EmptyLocalStorage(),
          autoRefreshToken: false,
          detectSessionInUri: false,
        ),
      );
      addTearDown(Supabase.instance.dispose);
      final client = Supabase.instance.client;
      // A free account owns one shared Space. This contract creates its own
      // Space, so it runs as a new synthetic account rather than the shared
      // fixture account the Desktop settlement contract also uses.
      final freshEmail = 'mobile-transfer-${const Uuid().v4()}@example.test';
      final freshPassword = const Uuid().v4();
      await client.auth.signUp(email: freshEmail, password: freshPassword);
      final signedIn = await client.auth.signInWithPassword(
        email: freshEmail,
        password: freshPassword,
      );
      final user = AppUser.fromSession(signedIn.session);
      final token = signedIn.session!.accessToken;

      Future<Map<String, dynamic>> invoke(
        String name,
        Map<String, dynamic> body,
      ) async {
        final response = await client.functions.invoke(name, body: body);
        final data = response.data as Map<String, dynamic>;
        expect(data['success'], isTrue, reason: '$name: $data');
        return data;
      }

      final space = await client
          .from('households')
          .insert({
            'name': 'Mobile transfer contract Space',
            'owner_id': user.uid,
            'currency': 'EUR',
          })
          .select('id')
          .single();
      final spaceId = space['id'] as String;
      Future<WalletEntity> wallet(
        String name,
        String currency,
        int opening,
      ) async => WalletEntity.fromJson(
        (await invoke('save-wallet', {
              'name': name,
              'currency': currency,
              'openingBalanceCents': opening,
              'householdId': spaceId,
            }))['data']
            as Map<String, dynamic>,
      );
      final euros = await wallet('Contract euros', 'EUR', 50000);
      final dollars = await wallet('Contract dollars', 'USD', 1000);
      final wallets = [euros, dollars];

      final folder = await Directory.systemTemp.createTemp('moneko-transfer-');
      addTearDown(() => folder.delete(recursive: true));
      final database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.open('${folder.path}/outbox.sqlite'),
      )..bindTransactionSession(user.uid);
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: [
          localDatabaseProvider.overrideWith((_) async => database),
          authProvider.overrideWith(() => _FixtureAuth(user)),
          analyticsProvider.overrideWith(_IdleAnalytics.new),
          walletAuthHeadersProvider.overrideWith(
            (ref) => {'Authorization': 'Bearer $token'},
          ),
          effectiveScopeWalletsProvider.overrideWith((ref) => wallets),
          archivedScopedAccountsProvider.overrideWith((ref) async => const []),
          scopedWalletsProvider.overrideWith(() => _SpaceWallets(wallets)),
          walletsScopeQueryProvider.overrideWithValue(
            WalletsScopeQuery(
              userId: user.uid,
              householdId: spaceId,
              selectedCurrency: 'EUR',
              currentMonthStart: DateTime(2026, 11),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final live = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      final actions = container.read(walletActionsProvider);

      Future<Map<String, dynamic>?> storedTransfer(String id) => client
          .from('account_transfers')
          .select(
            'id, from_account_id, to_account_id, amount_cents, currency, '
            'to_amount_cents, to_currency, exchange_rate::text, '
            'fee_amount_cents, fee_expense_id, transfer_contract_version, '
            'date, time, note, created_by_user_id, household_id, created_at, '
            'updated_at',
          )
          .eq('id', id)
          .maybeSingle();
      Future<Map<String, dynamic>?> storedFee(String id) => client
          .from('expenses')
          .select('id, amount_cents, currency, account_id, deleted_at')
          .eq('id', id)
          .maybeSingle();
      Future<Map<String, int>> balances() async {
        final result = <String, int>{};
        for (final currency in ['EUR', 'USD']) {
          final data = await invoke('list-wallets', {
            'currency': currency,
            'householdId': spaceId,
          });
          for (final row in (data['data'] as List).cast<Map>()) {
            result[row['id'] as String] = row['current_balance_cents'] as int;
          }
        }
        return result;
      }

      // 1. Create: 100.00 EUR at 1.0825 = 108.25 USD, with a 2.50 EUR fee.
      final operation = await actions.createTransfer(
        fromAccountId: euros.id,
        toAccountId: dollars.id,
        amountCents: 10000,
        currency: 'EUR',
        toAmountCents: 10825,
        toCurrency: 'USD',
        exchangeRate: '1.0825',
        feeAmountCents: 250,
        transferWallets: wallets,
        date: DateTime(2026, 11, 20),
        time: '08:30:00',
        note: 'Mobile contract move',
      );
      expect(operation.entries, hasLength(3), reason: 'both legs and the fee');
      final saved = await operation.completion;
      expect(saved, isA<List<ExpenseEntry>>(), reason: 'confirmed: $saved');
      final transferId = (saved! as List<ExpenseEntry>).first.id.split(':')[1];
      final created = (await storedTransfer(transferId))!;
      expect(
        [
          created['amount_cents'],
          created['to_amount_cents'],
          created['to_currency'],
          created['exchange_rate'],
          created['fee_amount_cents'],
          created['transfer_contract_version'],
          created['household_id'],
        ],
        [10000, 10825, 'USD', '1.0825', 250, 2, spaceId],
      );
      final feeId = created['fee_expense_id'] as String;
      expect(
        (await database.getWalletTransferEntries(transferId)).map((e) => e.id),
        ['transfer:$transferId:out', 'transfer:$transferId:in', feeId],
      );
      expect(await balances(), {
        euros.id: 50000 - 10000 - 250,
        dollars.id: 1000 + 10825,
      });

      // 2. Edit offline: rate 1.1, fee 3.00. It is stored and queued.
      offline = true;
      final outcome = await actions.updateTransfer(
        existingTransfer: WalletTransfer.fromJson(created),
        fromAccountId: euros.id,
        toAccountId: dollars.id,
        amountCents: 10000,
        currency: 'EUR',
        toAmountCents: 11000,
        toCurrency: 'USD',
        exchangeRate: '1.1',
        feeAmountCents: 300,
        transferWallets: wallets,
        date: DateTime(2026, 11, 20),
        time: '08:30:00',
        note: 'Mobile contract move',
      );
      expect(outcome, WalletTransferUpdateResult.queued);
      final pending = await database.getWalletTransferEntries(transferId);
      expect(pending.map((e) => '${e.id}:${e.amountCents}'), [
        'transfer:$transferId:out:10000',
        'transfer:$transferId:in:11000',
        '$feeId:300',
      ]);

      // 3. Back online, the outbox sends it with its baseline and settles it.
      offline = false;
      await SyncCoordinator(
        database: database,
        now: () => DateTime.now().toUtc().add(const Duration(minutes: 10)),
        maxAttempts: transactionSyncAttentionAttempts,
        dispatchMutation: live.dispatchMutation,
        onMutationCancelled: live.onMutationCancelled,
      ).drainOutbox();
      final edited = (await storedTransfer(transferId))!;
      expect(
        [
          edited['to_amount_cents'],
          edited['exchange_rate'],
          edited['fee_amount_cents'],
        ],
        [11000, '1.1', 300],
      );
      expect((await storedFee(feeId))!['amount_cents'], 300);
      expect(
        (await database.getOutboxMutations()).map((m) => m.status),
        everyElement(localMutationStatusSynced),
      );
      expect(await balances(), {
        euros.id: 50000 - 10000 - 300,
        dollars.id: 1000 + 11000,
      });

      // 4. Delete: both legs and the fee leave, on the server and here.
      await actions.deleteTransfer(WalletTransfer.fromJson(edited));
      await SyncCoordinator(
        database: database,
        now: () => DateTime.now().toUtc().add(const Duration(minutes: 10)),
        maxAttempts: transactionSyncAttentionAttempts,
        dispatchMutation: live.dispatchMutation,
        onMutationCancelled: live.onMutationCancelled,
      ).drainOutbox();
      expect(await storedTransfer(transferId), isNull);
      final removedFee = await storedFee(feeId);
      expect(
        removedFee == null || removedFee['deleted_at'] != null,
        isTrue,
        reason: 'the fee is no longer a live expense',
      );
      expect(await database.getWalletTransferEntries(transferId), isEmpty);
      expect(await balances(), {euros.id: 50000, dollars.id: 1000});
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
