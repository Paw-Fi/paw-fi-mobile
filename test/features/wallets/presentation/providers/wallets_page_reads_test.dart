import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_sync_provider.dart';
import 'package:moneko/core/sync/mobile_sync_service.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/entry_refresh.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_list_reader.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_models.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// What opening the Wallets page costs on the network, with the real providers
// and a backend that answers like list-wallets.

const _userId = '00000000-0000-4000-8000-0000000000aa';
const _spaces = [
  null,
  '00000000-0000-4000-8000-0000000000b1',
  '00000000-0000-4000-8000-0000000000b2',
];

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: _userId, email: '');
}

final _session = StateProvider<Map<String, String>?>(
  (ref) => const {'Authorization': 'Bearer test'},
);

/// Answers for whoever is signed in once [answer] is through.
class _Reader extends WalletListReader {
  final answer = Completer<void>();

  @override
  Future<List<WalletEntity>> read({
    required String userId,
    required String? householdId,
  }) async {
    await answer.future;
    return [
      WalletEntity.fromJson({
        'id': 'wallet of $userId',
        'user_id': userId,
        'currency': 'EUR',
      }),
    ];
  }
}

/// The delta: what other devices and members changed.
class _Sync implements MobileSyncService {
  _Sync(this.pull);

  /// Whether the device's copy changed.
  final Future<bool> Function() pull;

  @override
  int begunPasses = 0;

  @override
  Future<MobileSyncResult> syncAfter(int begun, {required String userId}) =>
      sync(userId: userId);

  @override
  Future<MobileSyncResult> sync({required String userId}) async {
    begunPasses++;
    return MobileSyncResult(finished: true, changedLocally: await pull());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late SharedPreferences prefs;
  late MonekoDatabase database;
  late List<Object?> walletReads;
  late int recurringReads;
  late int pulls;
  late List<ExpenseEntry> pulled;
  late int openingBalanceCents;
  Completer<void>? onTheWay;

  final today = effectiveNow(preferredTimezone: 'UTC');
  DateTime month(int back) => DateTime(today.year, today.month - back);

  List<Map<String, dynamic>> wallets(Object? householdId) => [
    for (final currency in ['EUR', 'USD'])
      {
        'id': '${householdId ?? 'personal'}-$currency',
        'user_id': _userId,
        'household_id': householdId,
        'name': currency,
        'icon': 'wallet',
        'color': '#6B7280',
        'currency': currency,
        'opening_balance_cents': openingBalanceCents,
        'is_default': false,
        'is_system': false,
        'is_archived': false,
        'current_balance_cents': openingBalanceCents,
      },
  ];

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-key',
      httpClient: MockClient((request) async {
        Object answer = const <Object>[];
        if (request.url.path.endsWith('/list-wallets')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final spaces = body['householdIds'] as List?;
          final currencies = body['currencies'] ?? body['currency'];
          walletReads.add(spaces ?? body['householdId']);
          answer = {
            'success': true,
            'data': spaces == null
                ? [
                    for (final wallet in wallets(body['householdId']))
                      if (currencies == null ||
                          '$currencies'.contains(wallet['currency'] as String))
                        wallet,
                  ]
                : [
                    for (final space in spaces)
                      {
                        'householdId': space,
                        'status': 200,
                        'success': true,
                        'data': wallets(space),
                      },
                  ],
          };
        } else if (request.url.query.contains('is_recurring=eq.true')) {
          recurringReads++;
        }
        await onTheWay?.future;
        return http.Response(
          jsonEncode(answer),
          200,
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

  ExpenseEntry spent(String id, int monthsBack, int cents) => ExpenseEntry(
    id: id,
    userId: _userId,
    amountCents: cents,
    currency: 'EUR',
    category: 'food',
    type: 'expense',
    date: month(monthsBack),
    createdAt: month(monthsBack),
    walletId: 'personal-EUR',
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    database = MonekoDatabase.inMemory();
    await database.upsertTransactions([
      for (var back = 0; back < 3; back++)
        spent('entry-$back', back, 100 * (back + 1)),
    ]);
    // The device holds everything; the server only sends what changes.
    for (final kind in LocalSyncScopeKind.values) {
      database.markSyncScope(
        userId: _userId,
        scopeKey: localScopeKey(userId: _userId, householdId: null),
        kind: kind,
        isComplete: true,
      );
    }
    pulls = 0;
    pulled = [];
    walletReads = [];
    recurringReads = 0;
    openingBalanceCents = 10000;
    onTheWay = null;
  });

  tearDown(() => database.close());

  final query = WalletsScopeQuery(
    userId: _userId,
    householdId: null,
    selectedCurrency: 'EUR',
    selectedCurrencies: const ['EUR'],
    currentMonthStart: month(0),
  );
  final page = walletsPageStateProvider(query);

  Future<ProviderContainer> app([List<Override> more = const []]) async {
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedIn.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        appPreferredTimezoneProvider.overrideWith((ref) => 'UTC'),
        walletAuthHeadersProvider.overrideWith((ref) => ref.watch(_session)),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
        localDatabaseProvider.overrideWith((ref) async => database),
        transactionsRemoteFeedServiceProvider.overrideWithValue(
          const EmptyTransactionsFeedService(),
        ),
        currencyRateTableProvider.overrideWith(
          (ref) async => const CurrencyRateTable(
            baseCurrency: 'USD',
            rates: {'USD': 1, 'EUR': .9},
          ),
        ),
        householdScopeProvider.overrideWithValue(
          const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: <String>{},
          ),
        ),
        mobileSyncServiceProvider.overrideWith(
          (ref) async => _Sync(() async {
            pulls++;
            final rows = pulled;
            pulled = [];
            await database.upsertTransactions(rows);
            return rows.isNotEmpty;
          }),
        ),
        walletScopeHouseholdIdProvider.overrideWithValue(null),
        walletsScopeQueryProvider.overrideWithValue(query),
        ...more,
      ],
    );
    addTearDown(container.dispose);
    await container.read(localDatabaseProvider.future);
    await container.read(networkReachabilityProvider.future);
    return container;
  }

  Future<void> settled() async {
    for (var turn = 0; turn < 40; turn++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  /// Spending per month on show, newest first.
  List<int?> spending(ProviderContainer container) {
    final state = container.read(page).requireValue;
    return [
      for (final month in state.visibleMonths)
        state.cachedSnapshotsByMonth[month]?.spentTotalCents,
    ];
  }

  /// What the shell does with the Wallets page at a start and on returning to
  /// the app.
  Future<void> shellRefresh(ProviderContainer container) async {
    await container.read(page.future);
    await container.read(page.notifier).refresh();
    await settled();
  }

  test('a start reads the wallets of every Space with one request, and '
      'opening the Wallets page takes one', () async {
    final container = await app();
    // The lists for shortcuts, transfers and the wallet pickers.
    for (final space in _spaces) {
      container.listen(
        shortcutDestinationWalletsByHouseholdIdProvider(space),
        (_, _) {},
      );
    }
    await container.read(scopedWalletsProvider.future);
    expect(walletReads, [_spaces]);

    container.listen(page, (_, _) {});
    await shellRefresh(container);
    expect(walletReads, [_spaces, null]);
    // A verified copy knows which occurrence each of its rows paid.
    expect(recurringReads, 0);
    expect(spending(container), [100, 200, 300]);
    expect(
      container.read(page).requireValue.displayedSnapshot!.walletBalances,
      {'personal-EUR': 9400},
    );

    // Later, the page asks again and shows what is new.
    openingBalanceCents = 20000;
    await shellRefresh(container);
    expect(walletReads, [_spaces, null, null]);
    expect(
      container.read(page).requireValue.displayedSnapshot!.walletBalances,
      {'personal-EUR': 19400},
    );
    expect(pulls, 2);
  });

  test('what another device saved while the page opened is counted', () async {
    final container = await app();
    container.listen(page, (_, _) {});
    // The refresh right after the first load brings it.
    pulled = [spent('elsewhere', 0, 5000)];
    await shellRefresh(container);
    expect(spending(container), [5100, 200, 300]);
    expect(pulls, 1);
  });

  test('after a save every month is counted again, older ones still open, and '
      'the page stays at the month on show', () async {
    final container = await app();
    container.listen(page, (_, _) {});
    await shellRefresh(container);
    final notifier = container.read(page.notifier);
    await notifier.selectMonth(month(1));

    await database.upsertTransactions([
      spent('saved', 0, 4000),
      spent('saved-earlier', 2, 6000),
    ]);
    announceSavedEverydayEntries(container.read);
    await settled();
    expect(spending(container).take(3), [4100, 200, 6300]);
    expect(container.read(page).requireValue.selectedMonthStart, month(1));

    await database.upsertTransactions([spent('old', 5, 700)]);
    announceSavedEverydayEntries(container.read);
    await settled();
    await notifier.selectMonth(month(2));
    await notifier.selectMonth(month(5));
    await settled();
    final state = container.read(page).requireValue;
    expect(state.isSelectedMonthLoading, isFalse);
    expect(state.selectedSnapshot?.spentTotalCents, 700);
  });

  test('an entry saved while the page loads is counted in the months loaded '
      'in advance', () async {
    final container = await app();
    container.listen(page, (_, _) {});
    onTheWay = Completer();
    while (walletReads.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    await database.upsertTransactions([
      spent('late-1', 1, 7000),
      spent('late-2', 2, 9000),
    ]);
    onTheWay!.complete();
    await container.read(page.future);
    await settled();
    expect(spending(container), [100, 7200, 9300]);
  });

  test('the wallets still arrive when the session is renewed on the way, also '
      'while no list is on screen', () async {
    final container = await app();
    container.listen(page, (_, _) {});
    await shellRefresh(container);
    onTheWay = Completer();
    final refreshed = container.read(page.notifier).refresh();
    await settled();
    container.read(_session.notifier).state = const {
      'Authorization': 'Bearer renewed',
    };
    await settled();
    onTheWay!.complete();
    expect(await refreshed.timeout(const Duration(seconds: 5)), isTrue);
  });

  test('the wallets of the next account are not counted for the one that '
      'asked', () async {
    final reader = _Reader();
    final container = await app([
      walletListReaderProvider.overrideWithValue(reader),
    ]);
    container.listen(
      shortcutDestinationWalletsByHouseholdIdProvider(null),
      (_, _) {},
    );
    final asked = container.read(walletsDataServiceProvider).fetchHistory(query)
      ..ignore();
    await settled();
    container.read(authProvider.notifier).state = const AppUser(
      uid: 'someone else',
      email: '',
    );
    await settled();
    reader.answer.complete();
    await expectLater(asked, throwsA(isA<AuthException>()));
  });
}
