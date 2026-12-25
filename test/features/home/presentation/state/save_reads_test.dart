import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_initialization_provider_v2.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/mobile_sync_provider.dart';
import 'package:moneko/core/sync/mobile_sync_service.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/core/utils/date_formatter.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/features/home/presentation/models/user_contact.dart';
import 'package:moneko/features/home/presentation/state/ai_quick_log.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/bank_connections_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/dashboard_snapshot_models.dart';
import 'package:moneko/features/home/presentation/state/entry_refresh.dart';
import 'package:moneko/features/home/presentation/state/expense_save_providers.dart';
import 'package:moneko/features/home/presentation/state/transaction_edit_notifier.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_derived_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_models.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// What saving one entry costs on the network when Home, Pockets, Wallets and
// Recurring have been opened, with the real providers and a small backend.

const _userId = '00000000-0000-4000-8000-0000000000aa';
const _memberId = '00000000-0000-4000-8000-0000000000bb';
const _space = '00000000-0000-4000-8000-0000000000b1';
const _spaces = [
  _space,
  '00000000-0000-4000-8000-0000000000b2',
  '00000000-0000-4000-8000-0000000000b3',
];

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: _userId, email: '');
}

final _contact = UserContact(
  id: 'contact',
  userId: _userId,
  verified: true,
  preferredCurrency: 'EUR',
  preferredTimezone: 'UTC',
);

class _Started extends AppInitializationV2 {
  @override
  AppInitializationState build() => AppInitializationState(
    state: AppInitState.initialized,
    data: InitData(user: _contact, timestamp: DateTime.now()),
  );
}

final _forgetPocketsOfTheLastTest = FutureProvider(
  (ref) => clearPocketsCachesForUser(ref, userId: ''),
);

/// The entries the server has, each with the revision of its last change, and
/// what it calculates from them.
class _Server {
  final rows = <String, Map<String, dynamic>>{};
  final removed = <String, int>{};
  int revision = 0;

  /// Every request since the last look, by function, RPC or table.
  final asked = <String>[];
  bool refuses = false;
  bool isReachable = true;

  Map<String, dynamic> store(Map<String, dynamic> row) =>
      rows[row['id'] as String] = {...row, 'sync_revision': ++revision};

  void remove(String id) {
    rows.remove(id);
    removed[id] = ++revision;
  }

  Iterable<Map<String, dynamic>> _of(Object? householdId) =>
      rows.values.where((row) => row['household_id'] == householdId);

  int _spentIn(Object? householdId) => _of(
    householdId,
  ).fold(0, (sum, row) => sum + (row['amount_cents'] as int));

  MobileSyncPage changesSince(int cursor) => MobileSyncPage(
    horizon: revision + 1,
    epoch: 1,
    access: 'member',
    households: _spaces.toSet(),
    transactions: [
      for (final row in rows.values)
        if ((row['sync_revision'] as int) >= cursor) ExpenseEntry.fromJson(row),
    ],
    removedTransactionIds: [
      for (final MapEntry(key: id, value: at) in removed.entries)
        if (at >= cursor) id,
    ],
  );

  (int, Object) answer(http.Request request) {
    final name = request.url.path.split('/').last;
    asked.add(
      name == 'expenses' && request.url.query.contains('is_recurring=eq.true')
          ? 'recurring list'
          : name,
    );
    Map<String, dynamic> body() =>
        jsonDecode(request.body) as Map<String, dynamic>;
    Object wallets(Object? householdId) => [
      {
        'id': '${householdId ?? 'personal'}-EUR',
        'user_id': _userId,
        'household_id': householdId,
        'name': 'EUR',
        'icon': 'wallet',
        'color': '#6B7280',
        'currency': 'EUR',
        'opening_balance_cents': 0,
        'current_balance_cents': -_spentIn(householdId),
      },
    ];
    Object pocketMonth(Map<String, dynamic> ask) {
      final spent = _spentIn(ask['household_id']);
      final tag = 'spent $spent';
      if (ask['known'] == tag) return {'tag': tag};
      return {
        'tag': tag,
        'month': {
          'selected_currency': ask['currency'],
          'budget': {
            'id': 'budget',
            'currency': ask['currency'],
            'total_budget_cents': 100000,
          },
          'envelopes': const <Object>[],
          'allocations': const <Object>[],
          'category_links': const <Object>[],
          'total_spend_cents': spent,
          'server_revision': 1,
        },
      };
    }

    switch (name) {
      case 'save-expense' || 'update-expense' || 'delete-expense' when refuses:
        return (
          400,
          {'success': false, 'error': 'No', 'code': 'VALIDATION_ERROR'},
        );
      case 'save-expense':
        final sent = body();
        return (
          200,
          {
            'success': true,
            'data': store({
              'id':
                  '00000000-0000-4000-8000-0000000000e${rows.length.toRadixString(16)}',
              'user_id': _userId,
              'household_id': sent['householdId'],
              'date': sent['date'],
              'category': sent['category'],
              'amount_cents': ((sent['amount'] as num) * 100).round(),
              'currency': sent['currency'],
              'account_id': sent['accountId'],
              'type': 'expense',
              'created_at': '${sent['date']}T10:00:00.123456+00:00',
              'updated_at': '${sent['date']}T10:00:00.123456+00:00',
              'idempotency_key': sent['idempotencyKey'],
            }),
          },
        );
      case 'update-expense':
        final sent = body();
        return (
          200,
          {
            'success': true,
            'data': store({
              ...rows[sent['expenseId']]!,
              'amount_cents': ((sent['updates'] as Map)['amount_cents']),
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            }),
          },
        );
      case 'delete-expense':
        (body()['expenseIds'] as String).split(',').forEach(remove);
        return (200, {'success': true});
      case 'list-wallets':
        final spaces = body()['householdIds'] as List?;
        return (
          200,
          {
            'success': true,
            'data': spaces == null
                ? wallets(body()['householdId'])
                : [
                    for (final space in spaces)
                      {
                        'householdId': space,
                        'status': 200,
                        'success': true,
                        'data': wallets(space),
                      },
                  ],
          },
        );
      case 'recurring-read':
        return (
          200,
          {
            'success': true,
            'data': body()['operation'] == 'badge'
                ? false
                : {'items': const <Object>[], 'has_more': false},
          },
        );
      case 'get_user_transactions_page_v6':
        return (
          200,
          {'items': const <Object>[], 'has_more': false, 'next_cursor': null},
        );
      case 'mobile_sync_rows_v1':
        return (
          200,
          {
            'rows': [for (final id in body()['p_ids'] as List) ?rows[id]],
          },
        );
      case 'get_user_profile_snapshot_v1':
        return (
          200,
          {'contact': _contact.toJson(), 'budgets': const <Object>[]},
        );
      case 'read_pocket_months_v1':
        return (
          200,
          [
            for (final ask in body()['p_months'] as List)
              pocketMonth(Map<String, dynamic>.from(ask as Map)),
          ],
        );
    }
    return (
      200,
      request.url.path.contains('/functions/')
          ? {'success': true, 'data': const <Object>[]}
          : const <Object>[],
    );
  }
}

void main() {
  late SharedPreferences prefs;
  late MonekoDatabase database;
  late _Server server;
  late StreamController<bool> network;

  final today = effectiveNow(preferredTimezone: 'UTC');
  final monthStart = DateTime(today.year, today.month);
  final monthEnd = DateTime(today.year, today.month + 1, 0);

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-key',
      httpClient: MockClient((request) async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        if (!server.isReachable) {
          server.asked.add('unreachable ${request.url.pathSegments.last}');
          throw http.ClientException('no route');
        }
        final (status, answer) = server.answer(request);
        return http.Response(
          jsonEncode(answer),
          status,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    final claims = base64Url
        .encode(
          utf8.encode(
            jsonEncode({
              'sub': _userId,
              'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
            }),
          ),
        )
        .replaceAll('=', '');
    await Supabase.instance.client.auth.recoverSession(
      jsonEncode({
        'access_token': 'header.$claims.signature',
        'refresh_token': 'refresh',
        'token_type': 'bearer',
        'expires_in': 3600,
        'user': {
          'id': _userId,
          'app_metadata': {},
          'user_metadata': {},
          'aud': 'authenticated',
          'created_at': '2026-12-12T00:00:00Z',
        },
      }),
    );
  });

  Map<String, dynamic> row(
    String id,
    int cents, {
    String? space,
    String owner = _userId,
    Map<String, dynamic> more = const {},
  }) => {
    'id': id,
    'user_id': owner,
    'household_id': space,
    'date': formatDateOnlyYmd(monthStart),
    'category': 'food',
    'amount_cents': cents,
    'currency': 'EUR',
    'type': 'expense',
    'created_at': '${formatDateOnlyYmd(monthStart)}T08:00:00.000Z',
    'updated_at': '${formatDateOnlyYmd(monthStart)}T08:00:00.000Z',
    ...more,
  };

  const ownPersonal = '00000000-0000-4000-8000-000000000001';
  const ownShared = '00000000-0000-4000-8000-000000000010';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    server = _Server()
      ..store(row(ownPersonal, 1000))
      ..store(row(ownShared, 2000, space: _space));
    database = MonekoDatabase.inMemory();
    network = StreamController<bool>.broadcast();
    await database.upsertTransactions([
      for (final stored in server.rows.values) ExpenseEntry.fromJson(stored),
    ]);
    await database.setMobileSyncState(
      _userId,
      MobileSyncState(
        cursor: server.revision + 1,
        epoch: 1,
        access: 'member',
        households: _spaces.toSet(),
      ),
    );
    for (final space in [null, ..._spaces]) {
      for (final kind in LocalSyncScopeKind.values) {
        database.markSyncScope(
          userId: _userId,
          scopeKey: localScopeKey(userId: _userId, householdId: space),
          kind: kind,
          isComplete: true,
        );
      }
    }
  });

  tearDown(() async {
    await network.close();
    database.close();
  });

  DashboardScopeQuery home(String? space) => DashboardScopeQuery(
    userId: _userId,
    householdId: space,
    selectedCurrency: 'EUR',
    selectedCurrencies: const ['EUR'],
    startDate: monthStart,
    endDate: monthEnd,
  );

  WalletsScopeQuery wallets(String? space) => WalletsScopeQuery(
    userId: _userId,
    householdId: space,
    selectedCurrency: 'EUR',
    selectedCurrencies: const ['EUR'],
    currentMonthStart: monthStart,
  );

  PocketsScopeParams pockets(String? space) => PocketsScopeParams(
    scope: space == null
        ? PocketsScopeType.personal
        : PocketsScopeType.household,
    householdId: space,
    periodMonth: monthStart,
    currency: 'EUR',
    includeUpcomingRecurring: false,
  );

  Future<void> settled() async {
    var seen = -1;
    var quiet = 0;
    while (quiet < 12) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      quiet = server.asked.length == seen ? quiet + 1 : 0;
      seen = server.asked.length;
    }
  }

  Map<String, int> costs() {
    final counts = <String, int>{};
    for (final name in server.asked) {
      counts[name] = (counts[name] ?? 0) + 1;
    }
    server.asked.clear();
    return counts;
  }

  /// The app with Home of every Space, Pockets, Wallets and Recurring open.
  Future<ProviderContainer> app({String? selected}) async {
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedIn.new),
        appInitializationV2Provider.overrideWith(_Started.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        appPreferredTimezoneProvider.overrideWith((ref) => 'UTC'),
        walletAuthHeadersProvider.overrideWith(
          (ref) => const {'Authorization': 'Bearer test'},
        ),
        networkReachabilityProvider.overrideWith((ref) async* {
          yield true;
          yield* network.stream;
        }),
        localDatabaseProvider.overrideWith((ref) async => database),
        currencyRateTableProvider.overrideWith(
          (ref) async => const CurrencyRateTable(
            baseCurrency: 'USD',
            rates: {'USD': 1, 'EUR': .9},
          ),
        ),
        householdScopeProvider.overrideWithValue(
          HouseholdScope(
            viewMode: selected == null ? ViewMode.personal : ViewMode.household,
            selected: SelectedHouseholdState(householdId: selected),
            portfolioHouseholdIds: const <String>{},
          ),
        ),
        mobileSyncServiceProvider.overrideWith(
          (ref) async => MobileSyncService(
            database: database,
            fetchPage:
                ({
                  required userId,
                  required cursor,
                  required afterRevision,
                  required afterId,
                  required limit,
                  required verify,
                }) async {
                  server.asked.add('pull');
                  final page = server.changesSince(cursor);
                  await Future<void>.delayed(const Duration(milliseconds: 40));
                  return page;
                },
            fetchIndex:
                ({
                  required userId,
                  required kind,
                  required householdId,
                  required afterId,
                  required limit,
                }) async => throw UnimplementedError(),
            fetchRows: ({required userId, required kind, required ids}) async =>
                throw UnimplementedError(),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(_forgetPocketsOfTheLastTest.future);
    await container.read(localDatabaseProvider.future);
    await container.read(networkReachabilityProvider.future);
    await container.read(analyticsProvider.notifier).loadData(_userId);

    void show(ProviderListenable<Object?> provider) =>
        container.listen<Object?>(provider, (_, _) {});
    show(
      dashboardRecentTransactionsProvider(
        DashboardRecentTransactionsRequest(query: home(selected)),
      ),
    );
    show(dashboardCalendarTransactionsProvider(home(null)));
    for (final space in _spaces) {
      show(householdDashboardProjectionProvider(home(space)));
    }
    if (selected != null) {
      show(
        householdPairwiseSettlementBalancesV2Provider(
          PairwiseSettlementBalancesParams(
            householdId: selected,
            currency: 'EUR',
          ),
        ),
      );
    }
    show(walletsPageStateProvider(wallets(selected)));
    for (final space in _spaces) {
      show(householdMembersProvider(space));
    }
    // Invalidating a provider nobody opened reads it, in a debug build only.
    unawaited(container.read(archivedScopedAccountsProvider.future));
    show(scopedWalletsProvider);
    show(bankConnectionsProvider);
    for (final space in [null, ..._spaces]) {
      show(shortcutDestinationWalletsByHouseholdIdProvider(space));
      show(pocketsProvider(pockets(space)));
    }
    show(recurringTransactionsProvider(selected));
    final recurring = RecurringReadScope(
      userId: _userId,
      householdId: selected,
      currencies: const ['EUR'],
    );
    show(recurringActionableBadgeProvider(recurring));
    show(
      recurringSeriesPageProvider(RecurringSeriesPageQuery(scope: recurring)),
    );
    await settled();
    return container;
  }

  /// What the pages say was spent in [space] this month.
  Map<String, int?> shown(ProviderContainer container, String? space) => {
    'home': container
        .read(dashboardCalendarTransactionsProvider(home(space)))
        .requireValue
        .fold<int>(0, (sum, entry) => sum + entry.amountCents),
    'wallets': container
        .read(walletsPageStateProvider(wallets(space)))
        .requireValue
        .selectedSnapshot
        ?.spentTotalCents,
    'pockets':
        ((container.read(pocketsProvider(pockets(space))).aggregateTotalSpent ??
                    0) *
                100)
            .round(),
  };

  Map<String, int> everywhere(int cents) => {
    'home': cents,
    'wallets': cents,
    'pockets': cents,
  };

  /// As the entry sheet does: the row and its save are stored, every page is
  /// told, the outbox sends it.
  Future<void> saveFromTheSheet(
    ProviderContainer container,
    int cents, {
    String? space,
    String id = 'optimistic_1',
  }) async {
    final local = ExpenseEntry.fromJson(row(id, cents, space: space));
    final metadata = buildTransactionMutationMetadata(local.id);
    await database.writeOptimisticTransaction(
      entry: local,
      clientMutationId: metadata.clientMutationId,
      operation: 'create',
      payload: {
        ...metadata.toRequestJson(),
        'transaction': local.toJson(),
        'functionName': 'save-expense',
        'requestBody': {
          ...metadata.toRequestJson(),
          'userId': _userId,
          'amount': cents / 100,
          'currency': 'EUR',
          'category': 'food',
          'date': formatDateOnlyYmd(monthStart),
          'type': 'expense',
          'householdId': space,
        },
      },
    );
    addOptimisticTransactionWithContainer(
      container: container,
      entry: local,
      householdId: space,
    );
    announceUnsentEntries(container.read);
    scheduleMobileOutboxDrain(container);
  }

  Map<String, dynamic> answerOf(String? space) =>
      server.rows[space == null ? ownPersonal : ownShared]!;

  Future<void> saveDirectly(ProviderContainer container, String? space) =>
      container
          .read(expenseSaveNotifierProvider.notifier)
          .saveExpense(
            expense: ParsedExpense(
              amount: 12.5,
              category: 'food',
              currency: 'EUR',
              currencySymbol: 'EUR',
              date: monthStart,
              description: 'Lunch',
            ),
            householdId: space,
          );

  Future<void> edit(ProviderContainer container, String? space, int cents) {
    final stored = ExpenseEntry.fromJson(answerOf(space));
    return container.read(transactionEditProvider.notifier).updateExpense(
      stored.id,
      {'amount_cents': cents},
      originalExpense: stored,
    );
  }

  Future<bool> delete(ProviderContainer container, String? space) => container
      .read(transactionEditProvider.notifier)
      .deleteExpensesOptimistically([ExpenseEntry.fromJson(answerOf(space))]);

  /// One pull for every view, the balances and the months of the Pockets: the
  /// server counts them, and nothing else can have changed.
  Map<String, int> oneRound(String write, String? space) => {
    write: 1,
    'pull': 1,
    'list-wallets': 1,
    'read_pocket_months_v1': 1,
    if (space != null) 'households_get_pairwise_settlement_balances_v2': 1,
  };

  for (final space in [null, _space]) {
    final where = space == null ? 'Personal' : 'a Space';

    test('an entry saved, changed or deleted in $where shows at once on every '
        'page and costs one round of reads', () async {
      final container = await app(selected: space);
      final before = answerOf(space)['amount_cents'] as int;
      expect(shown(container, space), everywhere(before));
      costs();

      await saveFromTheSheet(container, 2345, space: space);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(server.rows, hasLength(2), reason: 'not answered yet');
      expect(shown(container, space), everywhere(before + 2345));
      await settled();
      expect(costs(), oneRound('save-expense', space));
      expect(shown(container, space), everywhere(before + 2345));

      await saveDirectly(container, space);
      await settled();
      expect(costs(), oneRound('save-expense', space));
      expect(shown(container, space), everywhere(before + 2345 + 1250));

      await edit(container, space, 4321);
      await settled();
      expect(costs(), oneRound('update-expense', space));
      expect(shown(container, space), everywhere(4321 + 2345 + 1250));

      expect(await delete(container, space), isTrue);
      await settled();
      expect(costs(), {
        ...oneRound('delete-expense', space),
        // Until the server has answered the balances are counted here.
        if (space != null) ...{
          'households_get_split_groups_snapshot_v1': 1,
          'households_get_settlement_events_snapshot_v1': 1,
        },
      });
      expect(shown(container, space), everywhere(2345 + 1250));
    });
  }

  test('what another device changed meanwhile comes with the pull of a save, '
      'and shows on every page', () async {
    final container = await app(selected: _space);
    costs();
    server
      ..store(row('theirs', 700, space: _space, owner: _memberId))
      ..store(row('elsewhere', 60));

    await saveFromTheSheet(container, 2345, space: _space);
    await settled();
    expect(shown(container, _space), everywhere(2000 + 2345 + 700));
    expect(
      container
          .read(dashboardCalendarTransactionsProvider(home(null)))
          .requireValue
          .map((entry) => entry.amountCents),
      unorderedEquals([1000, 60]),
    );
    final cost = costs();
    expect(cost['pull'], 1);
    expect(cost['get_user_transactions_page_v6'], isNull);

    server
      ..remove('theirs')
      ..remove('elsewhere')
      ..remove(ownPersonal);
    await edit(container, _space, 100);
    await settled();
    expect(shown(container, _space), everywhere(100 + 2345));
    expect(
      container
          .read(dashboardCalendarTransactionsProvider(home(null)))
          .requireValue,
      isEmpty,
    );
    expect(costs()['pull'], 1);
  });

  for (final space in [null, _space]) {
    test('what the server refuses in ${space == null ? 'Personal' : 'a Space'} '
        'leaves every page as it was', () async {
      final container = await app(selected: space);
      final before = answerOf(space)['amount_cents'] as int;
      server.refuses = true;

      await saveFromTheSheet(container, 2345, space: space);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(shown(container, space), everywhere(before + 2345));
      await settled();
      expect(shown(container, space), everywhere(before));

      await edit(container, space, 4321);
      await settled();
      expect(shown(container, space), everywhere(before));

      expect(await delete(container, space), isFalse);
      await settled();
      expect(shown(container, space), everywhere(before));
    });
  }

  test('offline a save shows on every page and asks nothing; back online it '
      'is sent once', () async {
    final container = await app(selected: _space);
    costs();
    server.isReachable = false;
    network.add(false);
    await pumpEventQueue();
    await saveFromTheSheet(container, 2345, space: _space);
    await settled();
    expect(shown(container, _space), everywhere(4345));
    expect(costs(), {'unreachable save-expense': 1});

    server.store(row('theirs', 700, space: _space, owner: _memberId));
    server.isReachable = true;
    network.add(true);
    await settled();
    expect(shown(container, _space), everywhere(2000 + 2345 + 700));

    // The outbox tries again by itself, some seconds later.
    scheduleMobileOutboxDrain(container);
    while (server.rows.length < 4) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await settled();
    expect(shown(container, _space), everywhere(2000 + 2345 + 700));
    expect(costs()['save-expense'], 1);
  });

  test(
    'a change of a recurring payment has the recurring page read again',
    () async {
      server.store(
        row(
          ownPersonal,
          1000,
          more: {
            'parent_recurring_id': '00000000-0000-4000-8000-0000000000c1',
            'scheduled_occurrence_date': formatDateOnlyYmd(monthStart),
          },
        ),
      );
      await database.upsertTransactions([
        ExpenseEntry.fromJson(server.rows[ownPersonal]!),
      ]);
      final container = await app();
      costs();
      await edit(container, null, 4321);
      await settled();
      expect(costs(), containsPair('recurring-read', 2));
    },
  );

  test('a change nobody names has the server asked', () async {
    final container = await app(selected: _space);
    costs();
    server.store(row('theirs', 700, space: _space, owner: _memberId));
    container.read(transactionsFeedRefreshSignalProvider.notifier).state++;
    container.read(dashboardRefreshSignalProvider.notifier).state++;
    await settled();
    expect(shown(container, _space), everywhere(2700));
  });
}
