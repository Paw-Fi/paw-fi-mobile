import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/mobile_sync_provider.dart';

import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/models/transaction_update_projection.dart';
import 'package:moneko/features/home/presentation/state/ai_quick_log.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/pockets/data/pocket_assignment_mutation_service.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_models.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

// Live cross-client journey (run by moneko-web/supabase/tests/local with the
// `mobile` client suite). One customer uses Mobile and Desktop on the same
// account: Mobile logs an AI-parsed expense, corrects its category, puts it in
// a Pocket and moves money between wallets; Desktop opens the account; both
// go offline and change things; both reconnect and restart. Mobile runs its
// own SQLite store, outbox and delta sync in this process; Desktop runs its
// own transaction, wallet and Pocket modules in separate Bun processes
// (moneko-desktop/src/test-support/journey-desktop-renderer.ts), one per
// window, sharing a durable store. Every step is checked against the rows the
// server holds. Faults are injected only at the network.
//
// Not covered here: the AI model itself (`analyze-expense` has no provider in
// the local stack), so the journey starts from the parsed result and builds
// the request exactly as `_persistAiTransactions` does; and the widgets.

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

class _Wallets extends ScopedWalletsNotifier {
  _Wallets(this.wallets);

  final List<WalletEntity> wallets;

  @override
  Future<List<WalletEntity>> build() async => wallets;
}

/// The device's network: the loopback stack only, or nothing.
class _Network extends http.BaseClient {
  _Network(this.inner, this.origin);

  final http.Client inner;
  final String origin;
  bool offline = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.url.origin, origin);
    if (offline) throw const SocketException('Synthetic offline device');
    request.followRedirects = false;
    return inner.send(request);
  }
}

Uri _localApi() {
  final api = Uri.parse(Platform.environment['MONEKO_LOCAL_API'] ?? '');
  if (api.scheme != 'http' || api.host != '127.0.0.1' || !api.hasPort) {
    throw StateError('Run against the disposable Local Supabase fixture');
  }
  return api;
}

Future<void> _waitForRetries(MonekoDatabase database) async {
  var latest = DateTime.now();
  for (final mutation in await database.getOutboxMutations()) {
    final retryAfter = mutation.retryAfter;
    if (retryAfter != null && retryAfter.isAfter(latest)) latest = retryAfter;
  }
  final wait = latest
      .add(const Duration(milliseconds: 50))
      .difference(DateTime.now());
  if (wait > Duration.zero) await Future<void>.delayed(wait);
}

void main() {
  // Created before the test binding, which replaces later HttpClients.
  final deviceHttp = IOClient(HttpClient());
  final observerHttp = IOClient(HttpClient());
  TestWidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;

  test(
    'one customer on Mobile and Desktop: AI log, category fix, Pocket, '
    'transfer, offline edits on both, reconnect and restart converge',
    () async {
      final api = _localApi();
      final desktop = Directory('../moneko-desktop').absolute;
      expect(
        File(
          '${desktop.path}/src/test-support/journey-desktop-renderer.ts',
        ).existsSync(),
        isTrue,
        reason: 'the Desktop checkout is a sibling of moneko-mobile',
      );
      addTearDown(deviceHttp.close);
      addTearDown(observerHttp.close);
      final network = _Network(deviceHttp, api.origin);

      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({});
      await Supabase.initialize(
        url: api.origin,
        anonKey: env['MONEKO_LOCAL_ANON_KEY']!,
        httpClient: network,
        authOptions: const FlutterAuthClientOptions(
          localStorage: EmptyLocalStorage(),
          autoRefreshToken: false,
          detectSessionInUri: false,
        ),
      );
      addTearDown(Supabase.instance.dispose);
      final device = Supabase.instance.client;

      // 1. Sign in (an account of its own: the whole copy is compared).
      final email = 'journey-${const Uuid().v4()}@example.test';
      final password = const Uuid().v4();
      await device.auth.signUp(email: email, password: password);
      final signedIn = await device.auth.signInWithPassword(
        email: email,
        password: password,
      );
      final user = AppUser.fromSession(signedIn.session);
      final token = signedIn.session!.accessToken;
      // The server's view, read as the same customer from another session.
      final observer = SupabaseClient(
        api.origin,
        env['MONEKO_LOCAL_ANON_KEY']!,
        httpClient: observerHttp,
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      addTearDown(observer.dispose);
      await observer.auth.signInWithPassword(email: email, password: password);

      Future<Map<String, dynamic>> invoke(
        String name,
        Map<String, dynamic> body,
      ) async {
        final response = await device.functions.invoke(name, body: body);
        final data = response.data as Map<String, dynamic>;
        expect(data['success'], isTrue, reason: '$name: $data');
        return data;
      }

      // 2. Personal Space with two wallets and two Pockets (set up through
      //    the endpoints the wallet and Pocket editors call).
      Future<WalletEntity> wallet(String name, int opening) async =>
          WalletEntity.fromJson(
            (await invoke('save-wallet', {
                  'name': name,
                  'currency': 'EUR',
                  'openingBalanceCents': opening,
                }))['data']
                as Map<String, dynamic>,
          );
      final main = await wallet('생활비', 100000);
      final savings = await wallet('저축', 0);
      final wallets = [main, savings];
      final dining = const Uuid().v4();
      final treats = const Uuid().v4();
      const month = '2026-11-01';
      final pocketsSaved = await device.rpc(
        'save_pockets_month_v1',
        params: {
          'p_user_id': user.uid,
          'p_scope': 'personal',
          'p_household_id': null,
          'p_period_month': month,
          'p_currency': 'EUR',
          'p_expected_revision': 0,
          'p_mutation_id': const Uuid().v4(),
          'p_snapshot': {
            'totalBudgetCents': 15000,
            'pockets': [
              {
                'name': 'Dining',
                'rolloverGroupId': dining,
                'budgetAmountCents': 10000,
                'categories': ['restaurants'],
              },
              {
                'name': 'Treats',
                'rolloverGroupId': treats,
                'budgetAmountCents': 5000,
                'categories': ['entertainment'],
              },
            ],
          },
        },
      );
      expect((pocketsSaved as Map)['success'], isTrue, reason: '$pocketsSaved');

      // Server views.
      Future<Map<String, Map<String, dynamic>>> serverExpenses() async {
        final rows = await observer
            .from('expenses')
            .select(
              'id,amount_cents,currency,category,merchant,raw_text,account_id,'
              'idempotency_key,sync_revision,household_id,deleted_at',
            )
            .eq('user_id', user.uid)
            .isFilter('deleted_at', null);
        return {for (final row in rows) row['id'] as String: row};
      }

      Future<Map<String, int>> balances() async {
        final reply = await observer.functions.invoke(
          'list-wallets',
          body: {'currency': 'EUR'},
        );
        return {
          for (final row in ((reply.data as Map)['data'] as List).cast<Map>())
            row['id'] as String: row['current_balance_cents'] as int,
        };
      }

      Future<Map<String, dynamic>> pocketMonth() async =>
          Map<String, dynamic>.from(
            await observer.rpc(
                  'get_pockets_month_v4',
                  params: {
                    'p_user_id': user.uid,
                    'p_scope': 'personal',
                    'p_budget_month': month,
                    'p_household_id': null,
                    'p_currency': 'EUR',
                    'p_include_projected_recurring': false,
                  },
                )
                as Map,
          );
      // Home totals as Mobile's dashboard reads them (dashboard_lazy_providers).
      Future<List<Object?>> mobileHome() async {
        final payload = Map<String, dynamic>.from(
          await observer.rpc(
                'get_dashboard_snapshot_v1',
                params: {
                  'p_user_id': user.uid,
                  'p_household_id': null,
                  'p_currency': 'EUR',
                  'p_start_date': '2026-11-01',
                  'p_end_date': '2026-11-30',
                  'p_interval_granularity': 'daily',
                },
              )
              as Map,
        );
        return [
          payload['expense_total_cents'],
          {
            for (final row
                in (payload['category_summaries'] as List).cast<Map>())
              row['category'] as String: row['amount_cents'] as int,
          },
        ];
      }

      Map<String, int> spentOf(Map<String, dynamic> plan) => {
        for (final envelope in (plan['envelopes'] as List).cast<Map>())
          envelope['name'] as String: envelope['spent_cents'] as int,
      };

      // Mobile: its own SQLite store, outbox and delta sync.
      final folder = await Directory.systemTemp.createTemp('moneko-journey-');
      addTearDown(() => folder.delete(recursive: true));
      MonekoDatabase open() => MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.open('${folder.path}/device.sqlite'),
      )..bindTransactionSession(user.uid);
      ProviderContainer mount(MonekoDatabase database) => ProviderContainer(
        overrides: [
          localDatabaseProvider.overrideWith((_) async => database),
          authProvider.overrideWith(() => _FixtureAuth(user)),
          analyticsProvider.overrideWith(_IdleAnalytics.new),
          walletAuthHeadersProvider.overrideWith(
            (ref) => {'Authorization': 'Bearer $token'},
          ),
          effectiveScopeWalletsProvider.overrideWith((ref) => wallets),
          archivedScopedAccountsProvider.overrideWith((ref) async => const []),
          scopedWalletsProvider.overrideWith(() => _Wallets(wallets)),
          walletsScopeQueryProvider.overrideWithValue(
            WalletsScopeQuery(
              userId: user.uid,
              householdId: null,
              selectedCurrency: 'EUR',
              currentMonthStart: DateTime(2026, 11),
            ),
          ),
        ],
      );
      var database = open();
      var container = mount(database);
      addTearDown(() async {
        container.dispose();
        await database.close();
      });
      Future<int> drain() async {
        final coordinator = await container.read(
          mobileOutboxSyncCoordinatorProvider.future,
        );
        return coordinator.drainOutbox();
      }

      Future<Map<String, List<Object?>>> localCopy() async {
        final records = database.localSyncScopeRecords(
          scopeKey: localScopeKey(userId: user.uid, householdId: null),
          kind: LocalSyncScopeKind.transactions,
        );
        return {
          for (final id in records.keys)
            id: await () async {
              final row = (await database.getTransactionByIdOrClientRecordId(
                id,
              ))!;
              return [
                row.amountCents,
                row.currency,
                row.category,
                row.merchant,
                row.walletId,
              ];
            }(),
        };
      }

      Map<String, List<Object?>> shapeOf(
        Map<String, Map<String, dynamic>> rows,
      ) => {
        for (final MapEntry(key: id, value: row) in rows.entries)
          id: [
            row['amount_cents'],
            row['currency'],
            row['category'],
            row['merchant'],
            row['account_id'],
          ],
      };

      final feedQuery = LocalTransactionsFeedQuery(
        userId: user.uid,
        householdId: null,
        currency: 'EUR',
        startDate: DateTime(2026, 11, 1),
        endDate: DateTime(2026, 11, 30),
      );

      // Desktop: one Bun process per window, a durable store across them.
      final desktopStore = '${folder.path}/desktop-storage.json';
      Future<Map<String, dynamic>> desktopWindow(
        String phase, [
        Map<String, Object?> extra = const {},
      ]) async {
        final result = await Process.run(
          'bun',
          [
            'run',
            '--no-env-file',
            'src/test-support/journey-desktop-renderer.ts',
            phase,
          ],
          workingDirectory: desktop.path,
          environment: {
            'MONEKO_JOURNEY_STORE': desktopStore,
            'MONEKO_JOURNEY_INPUT': jsonEncode({
              'email': email,
              'password': password,
              'from': '2026-11-01',
              'to': '2026-11-30',
              ...extra,
            }),
          },
        );
        expect(
          result.exitCode,
          0,
          reason: 'Desktop $phase window failed:\n${result.stderr}',
        );
        final lines = (result.stdout as String).trim().split('\n');
        return jsonDecode(lines.last) as Map<String, dynamic>;
      }

      // 3. "블루보틀 성수에서 카페 라떼 4.50유로" on the main wallet. The parsed
      //    result (model output, not run here) picks the wrong category; the
      //    request and the outbox row are those of `_persistAiTransactions`.
      final optimisticId = makeOptimisticTransactionId();
      final aiMetadata = buildTransactionMutationMetadata(optimisticId);
      final createdAt = DateTime.now();
      final aiEntry = ExpenseEntry(
        id: optimisticId,
        userId: user.uid,
        amountCents: 450,
        currency: 'EUR',
        date: DateTime(2026, 11, 10),
        createdAt: createdAt,
        category: 'shopping',
        merchant: '블루보틀 성수',
        rawText: '카페 라떼',
        walletId: main.id,
      );
      await database.writeOptimisticTransactionBatch([
        (
          entry: aiEntry,
          clientMutationId: aiMetadata.clientMutationId,
          operation: 'create',
          payload: <String, dynamic>{
            ...aiMetadata.toRequestJson(),
            'transaction': aiEntry.toJson(),
            'functionName': 'save-expense',
            'requestBody': <String, dynamic>{
              'userId': user.uid,
              'amount': 4.5,
              'category': 'shopping',
              'categoryAlreadyResolved': true,
              'currency': 'EUR',
              'date': '2026-11-10',
              'accountId': main.id,
              'clientCreatedAt': createdAt.toUtc().toIso8601String(),
              ...aiMetadata.toRequestJson(),
              'description': '카페 라떼',
              'merchant': '블루보틀 성수',
            },
          },
        ),
      ]);
      final pendingRow = (await database.getTransactionsFeedItems(
        feedQuery,
      )).single;
      expect(
        [pendingRow.id, pendingRow.amountCents],
        [optimisticId, 450],
        reason: 'shown at once, before the server answers',
      );
      expect(
        await database.getActiveManualTransactionMutations(user.uid),
        isNotEmpty,
        reason: 'pending until the server confirms it',
      );
      await drain();
      expect(
        await database.getActiveManualTransactionMutations(user.uid),
        isEmpty,
      );

      // 4. The saved record.
      var server = await serverExpenses();
      expect(server, hasLength(1), reason: 'one row for one sentence');
      final expenseId = server.keys.single;
      final saved = server[expenseId]!;
      expect(
        [
          saved['amount_cents'],
          saved['currency'],
          saved['category'],
          saved['merchant'],
          saved['raw_text'],
          saved['account_id'],
          saved['idempotency_key'],
          saved['household_id'],
        ],
        [
          450,
          'EUR',
          'shopping',
          '블루보틀 성수',
          '카페 라떼',
          main.id,
          aiMetadata.idempotencyKey,
          null,
        ],
      );
      expect(
        (await database.getTransactionsFeedItems(
          feedQuery,
        )).map((row) => [row.id, row.amountCents]),
        [
          [expenseId, 450],
        ],
        reason: 'the optimistic row became the saved row',
      );

      // 5. The user corrects the category on the edit screen.
      Future<void> editLocally(String id, Map<String, dynamic> updates) async {
        final stored = (await database.getTransactionByIdOrClientRecordId(id))!;
        final metadata = buildTransactionMutationMetadataForRecord(
          clientRecordId: id,
          operation: 'update_transaction',
        );
        await database.writeOptimisticTransactionUpdate(
          originalEntry: stored,
          updatedEntry: applyTransactionUpdate(stored, updates),
          clientMutationId: metadata.clientMutationId,
          payload: {
            ...metadata.toRequestJson(),
            'userId': user.uid,
            'expenseId': id,
            'updates': updates,
          },
        );
      }

      await editLocally(expenseId, {'category': 'restaurants'});
      await drain();
      expect((await serverExpenses())[expenseId]!['category'], 'restaurants');
      expect(spentOf(await pocketMonth()), {'Dining': 450, 'Treats': 0});

      // 6. It goes into the Treats Pocket instead (the Pocket detail's
      //    "Add expenses": one membership batch per expense, as queued by
      //    PocketsNotifier.setTransactionPocketMembership).
      final pocketOutboxId = pocketPolicyOutboxId(
        userId: user.uid,
        expenseRef: expenseId,
      );
      await database.enqueueMutation(
        clientMutationId: pocketOutboxId,
        entityType: pocketAssignmentEntityType,
        entityId: '$expenseId:policy',
        operation: pocketAssignmentOperation,
        payload: buildPocketMembershipPayload(
          userId: user.uid,
          expenseId: expenseId,
          changes: [
            pocketDecisionChange(treats, PocketAssignmentState.include),
          ],
          localRevision: DateTime.now().microsecondsSinceEpoch,
        ),
      );
      await drain();
      var plan = await pocketMonth();
      expect(spentOf(plan), {'Dining': 0, 'Treats': 450});
      expect(
        (plan['pocket_membership_policies'] as List).cast<Map>().map(
          (policy) => [policy['expense_id'], policy['mode']],
        ),
        [
          [expenseId, 'explicit'],
        ],
      );

      // 7. 200.00 EUR from the main wallet to savings.
      final actions = container.read(walletActionsProvider);
      final transfer = await actions.createTransfer(
        fromAccountId: main.id,
        toAccountId: savings.id,
        amountCents: 20000,
        currency: 'EUR',
        transferWallets: wallets,
        date: DateTime(2026, 11, 11),
        time: '09:15:00',
        note: '비상금',
      );
      final transferSaved = await transfer.completion;
      expect(
        transferSaved,
        isA<List<ExpenseEntry>>(),
        reason: '$transferSaved',
      );
      final transferId = (transferSaved! as List<ExpenseEntry>).first.id.split(
        ':',
      )[1];
      final storedTransfer = await observer
          .from('account_transfers')
          .select('from_account_id,to_account_id,amount_cents,currency')
          .eq('id', transferId)
          .single();
      expect(storedTransfer, {
        'from_account_id': main.id,
        'to_account_id': savings.id,
        'amount_cents': 20000,
        'currency': 'EUR',
      });
      expect(await balances(), {
        main.id: 100000 - 450 - 20000,
        savings.id: 20000,
      });

      // 8. Refresh: the device holds exactly what the server holds.
      Future<void> resync() async {
        final sync = await container.read(mobileSyncServiceProvider.future);
        final result = await sync.sync(userId: user.uid);
        expect(result.finished, isTrue);
      }

      await resync();
      expect(await localCopy(), shapeOf(await serverExpenses()));
      expect(
        (await database.getWalletTransferEntries(
          transferId,
        )).map((entry) => '${entry.id}:${entry.amountCents}'),
        ['transfer:$transferId:out:20000', 'transfer:$transferId:in:20000'],
      );

      // 9. The same account on Desktop.
      final journeyInput = {
        'expenseId': expenseId,
        'walletId': main.id,
        'pocketId': treats,
      };
      var screens = await desktopWindow('open', journeyInput);
      Map<String, Object?> desktopRow(Map<String, dynamic> view, String id) =>
          Map<String, Object?>.from(
            (view['rows'] as List).cast<Map>().singleWhere(
              (row) => row['id'] == id,
            ),
          );
      Map<String, int> desktopBalances(Map<String, dynamic> view) => {
        for (final row in (view['wallets'] as List).cast<Map>())
          row['id'] as String: row['balanceCents'] as int,
      };
      expect(desktopRow(screens, expenseId), {
        'id': expenseId,
        'amountCents': 450,
        'currency': 'EUR',
        'category': 'restaurants',
        'merchant': '블루보틀 성수',
        'description': '카페 라떼',
        'accountId': main.id,
        'date': '2026-11-10',
      }, reason: '$screens');
      expect(desktopBalances(screens), await balances());
      expect(screens['pockets'], {
        'spent': {'Dining': 0, 'Treats': 450},
        'explicit': [
          [expenseId, 'explicit'],
        ],
        'included': [
          [expenseId, treats],
        ],
      });
      // Home and the transaction detail on Desktop; Mobile's Home agrees and
      // the transfer is not spending.
      final home = Map<String, dynamic>.from(screens['home'] as Map);
      expect(
        [home['expenseTotalCents'], home['categories']],
        await mobileHome(),
        reason: '$home',
      );
      expect(await mobileHome(), [
        450,
        {'restaurants': 450},
      ]);
      expect(
        (home['recent'] as List).cast<Map>().where(
          (row) => row['id'] == expenseId,
        ),
        hasLength(1),
      );
      expect(
        (home['calendar'] as List).cast<Map>().where(
          (row) => row['id'] == expenseId,
        ),
        hasLength(1),
      );
      expect(screens['detail'], desktopRow(screens, expenseId));

      // 10. Both go offline and keep working. Desktop corrects the amount and
      //     logs a snack into Treats, then its window is closed.
      final desktopOffline = await desktopWindow('offline', journeyInput);
      expect(desktopOffline['editQueued'], isTrue, reason: '$desktopOffline');
      expect(desktopOffline['queuedCreates'], [
        [3.3, treats],
      ]);
      expect(desktopOffline['queuedEdits'], 1);
      expect(desktopOffline['shownAmountCents'], 520);
      expect(
        (await serverExpenses())[expenseId]!['amount_cents'],
        450,
        reason: 'an offline edit is not on the server',
      );

      // Mobile fixes the merchant name and logs groceries.
      network.offline = true;
      await editLocally(expenseId, {'merchant': '블루보틀 성수점'});
      final groceriesId = makeOptimisticTransactionId();
      final groceriesMetadata = buildTransactionMutationMetadata(groceriesId);
      await database.writeOptimisticTransaction(
        entry: ExpenseEntry(
          id: groceriesId,
          userId: user.uid,
          amountCents: 1200,
          currency: 'EUR',
          date: DateTime(2026, 11, 12),
          createdAt: DateTime.now(),
          category: 'groceries',
          merchant: '全家便利店',
          walletId: main.id,
        ),
        clientMutationId: groceriesMetadata.clientMutationId,
        operation: 'create',
        payload: {
          'functionName': 'save-expense',
          'requestBody': {
            'userId': user.uid,
            'amount': 12.0,
            'category': 'groceries',
            'categoryAlreadyResolved': true,
            'currency': 'EUR',
            'date': '2026-11-12',
            'accountId': main.id,
            'merchant': '全家便利店',
            ...groceriesMetadata.toRequestJson(),
          },
        },
      );
      expect(await drain(), 0, reason: 'nothing is sent while offline');
      expect(
        (await database.getTransactionsFeedItems(feedQuery))
            .where((row) => !row.id.startsWith('transfer:'))
            .map((row) => [row.id, row.amountCents, row.merchant]),
        unorderedEquals([
          [expenseId, 450, '블루보틀 성수점'],
          [groceriesId, 1200, '全家便利店'],
        ]),
        reason: 'both changes show at once on the device',
      );
      expect(
        await database.getActiveManualTransactionMutations(user.uid),
        hasLength(2),
        reason: 'and stay pending',
      );

      // 11. Reconnect: a new Desktop window replays its queue, then Mobile.
      final desktopBack = await desktopWindow('reconnect', journeyInput);
      expect(desktopBack['restored'], [1, 1], reason: '$desktopBack');
      expect(desktopBack['left'], [0, 0], reason: '$desktopBack');
      expect(
        desktopBack['conflicts'],
        isEmpty,
        reason: 'different fields: no conflict notice',
      );
      network.offline = false;
      for (var pass = 0; pass < 4; pass++) {
        if ((await database.getActiveManualTransactionMutations(
          user.uid,
        )).isEmpty) {
          break;
        }
        await _waitForRetries(database);
        await drain();
      }
      expect(
        await database.getActiveManualTransactionMutations(user.uid),
        isEmpty,
      );
      await resync();

      // 12. The server holds every change exactly once.
      server = await serverExpenses();
      final groceries = server.values
          .where(
            (row) => row['idempotency_key'] == groceriesMetadata.idempotencyKey,
          )
          .toList();
      final snacks = server.values
          .where((row) => row['idempotency_key'] == desktopOffline['createKey'])
          .toList();
      expect(groceries, hasLength(1));
      expect(snacks, hasLength(1));
      expect(server, hasLength(3), reason: '$server');
      expect(
        [
          server[expenseId]!['amount_cents'],
          server[expenseId]!['merchant'],
          server[expenseId]!['category'],
          server[expenseId]!['account_id'],
        ],
        [520, '블루보틀 성수점', 'restaurants', main.id],
        reason: 'both devices\' edits stand',
      );
      expect(
        [snacks.single['amount_cents'], snacks.single['account_id']],
        [330, main.id],
      );
      plan = await pocketMonth();
      expect(
        spentOf(plan),
        {'Dining': 0, 'Treats': 520 + 330},
        reason: 'the edits keep the chosen Pocket; the snack was saved into it',
      );
      expect(
        (plan['uncategorized_totals'] as List).cast<Map>().map(
          (row) => [row['category'], row['amount_cents']],
        ),
        [
          ['groceries', 1200],
        ],
      );
      final expectedBalances = {
        main.id: 100000 - 520 - 20000 - 330 - 1200,
        savings.id: 20000,
      };
      expect(await balances(), expectedBalances);

      // Mobile and Desktop show the server's values.
      expect(await localCopy(), shapeOf(server));
      screens = await desktopWindow('verify', journeyInput);
      for (final MapEntry(key: id, value: row) in server.entries) {
        final shown = desktopRow(screens, id);
        expect(
          [
            shown['amountCents'],
            shown['category'],
            shown['merchant'],
            shown['accountId'],
          ],
          [
            row['amount_cents'],
            row['category'],
            row['merchant'],
            row['account_id'],
          ],
          reason: 'Desktop row $id',
        );
      }
      expect(desktopBalances(screens), expectedBalances);
      expect((screens['pockets'] as Map)['spent'], {
        'Dining': 0,
        'Treats': 850,
      });
      expect(await mobileHome(), [
        520 + 330 + 1200,
        {'restaurants': 520, 'entertainment': 330, 'groceries': 1200},
      ]);
      expect([
        (screens['home'] as Map)['expenseTotalCents'],
        (screens['home'] as Map)['categories'],
      ], await mobileHome());
      expect(screens['detail'], desktopRow(screens, expenseId));

      // 13. Restart Mobile without a network: everything is still there.
      container.dispose();
      await database.close();
      network.offline = true;
      database = open();
      container = mount(database);
      expect(await localCopy(), shapeOf(server));
      expect(
        await database.getActiveManualTransactionMutations(user.uid),
        isEmpty,
      );
      expect(
        (await database.getWalletTransferEntries(
          transferId,
        )).map((entry) => entry.id),
        ['transfer:$transferId:out', 'transfer:$transferId:in'],
      );
      network.offline = false;
      await resync();
      expect(await localCopy(), shapeOf(await serverExpenses()));
    },
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
