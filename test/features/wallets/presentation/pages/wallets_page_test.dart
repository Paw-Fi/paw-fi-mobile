import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/bank_connections_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/pages/wallets_page.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_models.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_cache_store.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';
import 'package:moneko/features/wallets/presentation/widgets/wallet_stack_card.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/swipe_hint_row.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuthNotifier extends Auth {
  @override
  AppUser build() {
    return const AppUser(uid: 'u1', email: 'u1@example.com');
  }
}

class _EmptyAuthNotifier extends Auth {
  @override
  AppUser build() => AppUser.empty;
}

class _StaticScopedWalletsNotifier extends ScopedWalletsNotifier {
  _StaticScopedWalletsNotifier(this.wallets);

  final List<WalletEntity> wallets;

  @override
  Future<List<WalletEntity>> build() async => wallets;

  @override
  Future<List<WalletEntity>> refreshFromNetwork() async => wallets;
}

class _StubHouseholdRepository implements HouseholdRepository {
  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeWalletsDataService implements WalletsDataService {
  @override
  Future<WalletsHistorySummary> fetchHistory(WalletsScopeQuery query) async {
    return WalletsHistorySummary(
      availableMonths: [DateTime(2026, 4, 1), DateTime(2026, 3, 1)],
      netWorthSeries: [
        WalletNetWorthPoint(
            monthStart: DateTime(2026, 3, 1), netWorthCents: 1000),
        WalletNetWorthPoint(
            monthStart: DateTime(2026, 4, 1), netWorthCents: 1200),
      ],
    );
  }

  @override
  Future<WalletsMonthSnapshot> fetchMonthSnapshot(
      WalletsMonthQuery query) async {
    return WalletsMonthSnapshot(
      monthStart: query.monthStart,
      monthEndExclusive:
          DateTime(query.monthStart.year, query.monthStart.month + 1, 1),
      incomeTotalCents: 500,
      spentTotalCents: 300,
      netWorthCents: 1200,
      walletBalances: const {'a1': 1200},
    );
  }
}

class _VndWalletsDataService extends _FakeWalletsDataService {
  @override
  Future<WalletsMonthSnapshot> fetchMonthSnapshot(
          WalletsMonthQuery query) async =>
      WalletsMonthSnapshot(
        monthStart: query.monthStart,
        monthEndExclusive:
            DateTime(query.monthStart.year, query.monthStart.month + 1, 1),
        incomeTotalCents: 0,
        spentTotalCents: 0,
        netWorthCents: 37597,
        walletBalances: const {'a1': 989450000},
      );
}

class _MismatchedCurrentBalanceWalletsDataService
    implements WalletsDataService {
  @override
  Future<WalletsHistorySummary> fetchHistory(WalletsScopeQuery query) async {
    return WalletsHistorySummary(
      availableMonths: [query.currentMonthStart],
      netWorthSeries: [
        WalletNetWorthPoint(
          monthStart: query.currentMonthStart,
          netWorthCents: -600,
        ),
      ],
    );
  }

  @override
  Future<WalletsMonthSnapshot> fetchMonthSnapshot(
    WalletsMonthQuery query,
  ) async {
    return WalletsMonthSnapshot(
      monthStart: query.monthStart,
      monthEndExclusive:
          DateTime(query.monthStart.year, query.monthStart.month + 1, 1),
      incomeTotalCents: 0,
      spentTotalCents: 0,
      netWorthCents: -600,
      walletBalances: const {'a1': -600},
    );
  }
}

class _ThrowingWalletsDataService implements WalletsDataService {
  @override
  Future<WalletsHistorySummary> fetchHistory(WalletsScopeQuery query) {
    throw StateError('preview mode should not hit live history service');
  }

  @override
  Future<WalletsMonthSnapshot> fetchMonthSnapshot(WalletsMonthQuery query) {
    throw StateError('preview mode should not hit live month snapshot service');
  }
}

class _DelayedWalletsDataService implements WalletsDataService {
  _DelayedWalletsDataService({required this.snapshotCompleter});

  final Completer<void> snapshotCompleter;

  @override
  Future<WalletsHistorySummary> fetchHistory(WalletsScopeQuery query) async {
    return WalletsHistorySummary(
      availableMonths: [DateTime(2026, 4, 1)],
      netWorthSeries: [
        WalletNetWorthPoint(
          monthStart: DateTime(2026, 4, 1),
          netWorthCents: 1200,
        ),
      ],
    );
  }

  @override
  Future<WalletsMonthSnapshot> fetchMonthSnapshot(
    WalletsMonthQuery query,
  ) async {
    await snapshotCompleter.future;
    return WalletsMonthSnapshot(
      monthStart: query.monthStart,
      monthEndExclusive:
          DateTime(query.monthStart.year, query.monthStart.month + 1, 1),
      incomeTotalCents: 500,
      spentTotalCents: 300,
      netWorthCents: 1200,
      walletBalances: const {'a1': 1200},
    );
  }
}

class _FailingSnapshotWalletsDataService implements WalletsDataService {
  @override
  Future<WalletsHistorySummary> fetchHistory(WalletsScopeQuery query) async {
    return WalletsHistorySummary(
      availableMonths: [DateTime(2026, 4, 1)],
      netWorthSeries: [
        WalletNetWorthPoint(
          monthStart: DateTime(2026, 4, 1),
          netWorthCents: 1200,
        ),
      ],
    );
  }

  @override
  Future<WalletsMonthSnapshot> fetchMonthSnapshot(
    WalletsMonthQuery query,
  ) async {
    throw Exception('snapshot failed');
  }
}

class _WindowedWalletsDataService implements WalletsDataService {
  _WindowedWalletsDataService({
    required this.delayedMonths,
    this.unknownMonths = const <DateTime>{},
  });

  final Map<DateTime, Completer<void>> delayedMonths;

  /// Months that end before the bank wallet's first imported entry.
  final Set<DateTime> unknownMonths;

  @override
  Future<WalletsHistorySummary> fetchHistory(WalletsScopeQuery query) async {
    return WalletsHistorySummary(
      availableMonths: [
        DateTime(2026, 4, 1),
        DateTime(2026, 3, 1),
        DateTime(2026, 2, 1),
      ],
      netWorthSeries: [
        WalletNetWorthPoint(
          monthStart: DateTime(2026, 2, 1),
          netWorthCents: 900,
        ),
        WalletNetWorthPoint(
          monthStart: DateTime(2026, 3, 1),
          netWorthCents: 1000,
        ),
        WalletNetWorthPoint(
          monthStart: DateTime(2026, 4, 1),
          netWorthCents: 1200,
        ),
      ],
    );
  }

  @override
  Future<WalletsMonthSnapshot> fetchMonthSnapshot(
    WalletsMonthQuery query,
  ) async {
    final completer = delayedMonths[query.monthStart];
    if (completer != null) {
      await completer.future;
    }

    if (unknownMonths.contains(query.monthStart)) {
      return WalletsMonthSnapshot(
        monthStart: query.monthStart,
        monthEndExclusive:
            DateTime(query.monthStart.year, query.monthStart.month + 1, 1),
        incomeTotalCents: 500,
        spentTotalCents: 300,
        netWorthCents: 0,
        walletBalances: const {},
        walletsWithoutBalance: const {'a1'},
        hasNetWorth: false,
      );
    }

    return WalletsMonthSnapshot(
      monthStart: query.monthStart,
      monthEndExclusive:
          DateTime(query.monthStart.year, query.monthStart.month + 1, 1),
      incomeTotalCents: 500,
      spentTotalCents: 300,
      netWorthCents: 1200 - ((4 - query.monthStart.month) * 100),
      walletBalances: {
        'a1': 1200 - ((4 - query.monthStart.month) * 100),
      },
    );
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
  });

  setUp(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  });

  testWidgets('wallets page renders rpc-backed wallet snapshot',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    const wallets = [
      WalletEntity(
        id: 'a1',
        userId: 'u1',
        householdId: null,
        name: 'Spending',
        icon: 'wallet',
        color: '#6B7280',
        openingBalanceCents: 0,
        goalAmountCents: null,
        isDefault: true,
        isSystem: true,
        isArchived: false,
        currentBalanceCents: 1200,
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_FakeAuthNotifier.new),
          authAccessTokenProvider.overrideWith((ref) => 'token-123'),
          bankConnectionsProvider.overrideWith((ref) async => const []),
          appPreferredTimezoneProvider.overrideWith((ref) => null),
          mainShellTabIndexProvider.overrideWith((ref) => 0),
          sharedPreferencesProvider.overrideWithValue(prefs),
          scopedWalletsProvider
              .overrideWith(() => _StaticScopedWalletsNotifier(wallets)),
          effectiveScopeWalletsProvider.overrideWith((ref) => wallets),
          walletsDataServiceProvider
              .overrideWithValue(_FakeWalletsDataService()),
          householdScopeProvider.overrideWith(
            (ref) => const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: <String>{},
            ),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setPersonalMode(),
          ),
        ],
        child: const MaterialApp(home: AccountsPage()),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Spending'), findsWidgets);
    expect(find.text('Total Net Worth'), findsWidgets);

    final overview = find.byKey(const ValueKey('wallets-overview-active'));
    final surface = find.descendant(
      of: overview,
      matching: find.byKey(const ValueKey('wallets-overview-surface')),
    );
    expect(surface, findsOneWidget);
    expect(tester.widget<Container>(surface).decoration, isNull);
    expect(
        find.byKey(const ValueKey('wallets-overview-currency')), findsNothing);
    expect(find.text('Transfer'), findsOneWidget);
  });

  testWidgets('a card shows its balance in the wallet currency, unconverted',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    const wallets = [
      WalletEntity(
        id: 'a1',
        userId: 'u1',
        householdId: null,
        name: 'Cash',
        icon: 'wallet',
        color: '#6B7280',
        openingBalanceCents: 0,
        goalAmountCents: null,
        isDefault: true,
        isSystem: false,
        isArchived: false,
        currentBalanceCents: 0,
        currency: 'VND',
      ),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_FakeAuthNotifier.new),
          authAccessTokenProvider.overrideWith((ref) => 'token-123'),
          bankConnectionsProvider.overrideWith((ref) async => const []),
          appPreferredTimezoneProvider.overrideWith((ref) => null),
          mainShellTabIndexProvider.overrideWith((ref) => 0),
          sharedPreferencesProvider.overrideWithValue(prefs),
          scopedWalletsProvider
              .overrideWith(() => _StaticScopedWalletsNotifier(wallets)),
          effectiveScopeWalletsProvider.overrideWith((ref) => wallets),
          walletsDataServiceProvider
              .overrideWithValue(_VndWalletsDataService()),
          walletsScopeQueryProvider.overrideWithValue(WalletsScopeQuery(
            userId: 'u1',
            householdId: null,
            selectedCurrency: 'USD',
            selectedCurrencies: const ['USD', 'VND'],
            currentMonthStart: DateTime(2026, 10, 1),
          )),
          householdScopeProvider.overrideWith(
            (ref) => const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: <String>{},
            ),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setPersonalMode(),
          ),
        ],
        child: const MaterialApp(home: AccountsPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final card = tester.widget<WalletStackCard>(find.byType(WalletStackCard));
    expect(card.displayBalanceCents, 989450000);
  });

  testWidgets('wallet stack updates both cards after a local transfer',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final month = DateTime(2026, 10, 1);
    final scope = WalletsScopeQuery(
      userId: 'u1',
      householdId: null,
      selectedCurrency: 'USD',
      currentMonthStart: month,
    );
    const wallets = [
      WalletEntity(
        id: 'a1',
        userId: 'u1',
        householdId: null,
        name: 'Spending',
        icon: 'wallet',
        color: '#6B7280',
        openingBalanceCents: 10000,
        goalAmountCents: null,
        isDefault: true,
        isSystem: true,
        isArchived: false,
        currentBalanceCents: 10000,
      ),
      WalletEntity(
        id: 'a2',
        userId: 'u1',
        householdId: null,
        name: 'Reserve',
        icon: 'wallet',
        color: '#6B7280',
        openingBalanceCents: 3000,
        goalAmountCents: null,
        isDefault: false,
        isSystem: false,
        isArchived: false,
        currentBalanceCents: 3000,
      ),
    ];
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_FakeAuthNotifier.new),
      authAccessTokenProvider.overrideWith((ref) => 'token-123'),
      bankConnectionsProvider.overrideWith((ref) async => const []),
      appPreferredTimezoneProvider.overrideWith((ref) => null),
      mainShellTabIndexProvider.overrideWith((ref) => 0),
      sharedPreferencesProvider.overrideWithValue(prefs),
      localDatabaseProvider.overrideWith((ref) async => database),
      networkReachabilityProvider.overrideWith((ref) => Stream.value(false)),
      dashboardRefreshSignalProvider.overrideWith((ref) => 1),
      walletsScopeQueryProvider.overrideWithValue(scope),
      scopedWalletsProvider
          .overrideWith(() => _StaticScopedWalletsNotifier(wallets)),
      walletsDataServiceProvider.overrideWithValue(_FakeWalletsDataService()),
      householdScopeProvider.overrideWithValue(const HouseholdScope(
        viewMode: ViewMode.personal,
        selected: SelectedHouseholdState(),
        portfolioHouseholdIds: <String>{},
      )),
      viewModeProvider
          .overrideWith((ref) => ViewModeNotifier()..setPersonalMode()),
    ]);
    addTearDown(container.dispose);
    await container.read(localDatabaseProvider.future);
    await container.read(networkReachabilityProvider.future);
    container.read(walletsListSessionCacheProvider.notifier).state = {
      walletsListCacheKey(
          userId: 'u1',
          householdId: null,
          selectedCurrency: 'USD',
          currentMonthStart: month): wallets,
    };
    container.read(walletsPageStateSessionCacheProvider.notifier).state = {
      walletsPageStateCacheKey(scope): WalletsPageState(
        history: WalletsHistorySummary(availableMonths: [
          month
        ], netWorthSeries: [
          WalletNetWorthPoint(monthStart: month, netWorthCents: 13000),
        ]),
        visibleMonths: [month],
        selectedMonthStart: month,
        cachedSnapshotsByMonth: {
          month: WalletsMonthSnapshot(
            monthStart: month,
            monthEndExclusive: DateTime(2026, 11, 1),
            incomeTotalCents: 0,
            spentTotalCents: 0,
            netWorthCents: 13000,
            walletBalances: const {'a1': 10000, 'a2': 3000},
          )
        },
        loadingMonths: const {},
        monthErrorsByMonth: const {},
        lastResolvedSelectedMonthStart: month,
      ),
    };
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: AccountsPage()),
    ));
    await tester.pumpAndSettle();
    int? balance(String id) => tester
        .widget<WalletStackCard>(find.byWidgetPredicate(
          (widget) => widget is WalletStackCard && widget.wallet.id == id,
        ))
        .displayBalanceCents;
    expect(balance('a1'), 10000);
    expect(balance('a2'), 3000);

    for (var index = 0; index < 2; index++) {
      final entries = buildWalletTransferFeedEntries(
        transferJson: {
          'id': 'optimistic-transfer-$index',
          'from_account_id': 'a1',
          'to_account_id': 'a2',
          'amount_cents': 1500,
          'currency': 'USD',
          'date': '2026-10-01'
        },
        fallbackUserId: 'u1',
        fromWallet: wallets[0],
        toWallet: wallets[1],
      );
      await database.writeOptimisticWalletTransfer(
        entries: entries,
        clientMutationId: 'transfer-$index',
        entityId: 'optimistic-transfer-$index',
        payload: const {'functionName': 'create-wallet-transfer'},
      );
      await tester.pumpAndSettle();
      expect(balance('a1'), 10000 - (index + 1) * 1500);
      expect(balance('a2'), 3000 + (index + 1) * 1500);
    }
    expect(
        container
            .read(walletsPageStateProvider(scope))
            .requireValue
            .displayedSnapshot
            ?.netWorthCents,
        13000);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wallet overview fits the title, totals, and hint at large text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final prefs = await SharedPreferences.getInstance();

    final configurations = [
      for (final theme in [AppTheme.lightTheme(), AppTheme.darkTheme()])
        for (final scale in [1.0, 1.2, 1.3, 1.5, 2.0, 3.0])
          (theme: theme, scale: scale, locale: const Locale('es')),
      for (final scale in [1.0, 1.5, 2.0])
        (theme: AppTheme.darkTheme(), scale: scale, locale: const Locale('ur')),
    ];
    for (final configuration in configurations) {
      final scale = configuration.scale;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_FakeAuthNotifier.new),
            authAccessTokenProvider.overrideWith((ref) => 'token-123'),
            bankConnectionsProvider.overrideWith((ref) async => const []),
            appPreferredTimezoneProvider.overrideWith((ref) => null),
            mainShellTabIndexProvider.overrideWith((ref) => 0),
            sharedPreferencesProvider.overrideWithValue(prefs),
            scopedWalletsProvider.overrideWith(
              () => _StaticScopedWalletsNotifier(const []),
            ),
            effectiveScopeWalletsProvider.overrideWith((ref) => const []),
            walletsDataServiceProvider
                .overrideWithValue(_FakeWalletsDataService()),
            householdScopeProvider.overrideWith(
              (ref) => const HouseholdScope(
                viewMode: ViewMode.personal,
                selected: SelectedHouseholdState(),
                portfolioHouseholdIds: <String>{},
              ),
            ),
            viewModeProvider.overrideWith(
              (ref) => ViewModeNotifier()..setPersonalMode(),
            ),
          ],
          child: MaterialApp(
            theme: configuration.theme,
            locale: configuration.locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                disableAnimations: configuration.locale.languageCode == 'ur',
              ),
              child: child!,
            ),
            home: const AccountsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull, reason: 'text scale $scale');
      final activeCard = find.byKey(const ValueKey('wallets-overview-active'));
      final localization = Localizations.of<AppLocalizations>(
        tester.element(activeCard),
        AppLocalizations,
      )!;
      final title = find.descendant(
        of: activeCard,
        matching: find.text(localization.totalNetWorth),
      );
      final monthLabel = find.descendant(
        of: activeCard,
        matching: find.byKey(const ValueKey('wallets-overview-month-label')),
      );
      expect(title, findsOneWidget);
      expect(monthLabel, findsOneWidget);
      final totalAmount = find.descendant(
        of: activeCard,
        matching: find.byKey(const ValueKey('wallets-overview-total-amount')),
      );
      final totalAmountText = find.descendant(
        of: totalAmount,
        matching: find.byType(Text),
      );
      expect(totalAmount, findsOneWidget);
      expect(tester.widget<Text>(totalAmountText).maxLines, 1);
      expect(tester.widget<Text>(totalAmountText).softWrap, isFalse);
      if (scale >= 1.2) {
        expect(
          tester.getTopLeft(monthLabel).dy,
          greaterThan(tester.getBottomLeft(title).dy),
          reason: 'the month must move below the title at scale $scale',
        );
      }
      final hint = find.descendant(
        of: activeCard,
        matching: find.byType(SwipeHintRow),
      );
      final chart = find.descendant(
        of: activeCard,
        matching: find.byType(LineChart),
      );
      expect(hint, findsOneWidget);
      expect(chart, findsNothing);
      expect(
        find.descendant(
          of: activeCard,
          matching: find.byIcon(Icons.south_west_rounded),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: activeCard,
          matching: find.byIcon(Icons.north_east_rounded),
        ),
        findsNothing,
      );
      final pageBottom = tester.getRect(find.byType(PageView)).bottom;
      final hintBottom = tester.getRect(hint).bottom;
      expect(
        hintBottom,
        lessThan(pageBottom),
        reason: 'swipe hint must remain inside the carousel at scale $scale',
      );
    }
  });

  testWidgets('current month net worth follows displayed wallet balances',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    const wallets = [
      WalletEntity(
        id: 'a1',
        userId: 'u1',
        householdId: null,
        name: 'Spending',
        icon: 'wallet',
        color: '#6B7280',
        openingBalanceCents: 0,
        goalAmountCents: null,
        isDefault: true,
        isSystem: true,
        isArchived: false,
        currentBalanceCents: -620,
      ),
      WalletEntity(
        id: 'a2',
        userId: 'u1',
        householdId: null,
        name: 'Off-books Reserve',
        icon: 'savings',
        color: '#6B7280',
        openingBalanceCents: 50000,
        goalAmountCents: null,
        isDefault: false,
        isSystem: false,
        isArchived: false,
        currentBalanceCents: 50000,
        excludeFromAnalytics: true,
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_FakeAuthNotifier.new),
          authAccessTokenProvider.overrideWith((ref) => 'token-123'),
          bankConnectionsProvider.overrideWith((ref) async => const []),
          appPreferredTimezoneProvider.overrideWith((ref) => null),
          mainShellTabIndexProvider.overrideWith((ref) => 0),
          localDatabaseProvider.overrideWith((ref) async => database),
          sharedPreferencesProvider.overrideWithValue(prefs),
          scopedWalletsProvider
              .overrideWith(() => _StaticScopedWalletsNotifier(wallets)),
          effectiveScopeWalletsProvider.overrideWith((ref) => wallets),
          walletsDataServiceProvider.overrideWithValue(
            _MismatchedCurrentBalanceWalletsDataService(),
          ),
          householdScopeProvider.overrideWith(
            (ref) => const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: <String>{},
            ),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setPersonalMode(),
          ),
        ],
        child: const MaterialApp(home: AccountsPage()),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 2));

    final spendingCard = tester.widget<WalletStackCard>(
      find.byWidgetPredicate(
        (widget) => widget is WalletStackCard && widget.wallet.id == 'a1',
      ),
    );
    expect(spendingCard.displayBalanceCents, -600);
    expect(find.text('Off-books Reserve'), findsWidgets);
    expect(find.text('Excluded from analytics'), findsOneWidget);
  });

  for (final marchIsKnown in [true, false]) {
    testWidgets(
        'wallet cards follow the carousel selected month'
        '${marchIsKnown ? '' : ', without a figure where none is known'}',
        (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final scopeQuery = WalletsScopeQuery(
        userId: 'u1',
        householdId: null,
        selectedCurrency: 'USD',
        currentMonthStart: DateTime(2026, 4, 1),
      );
      const wallets = [
        WalletEntity(
          id: 'a1',
          userId: 'u1',
          householdId: null,
          name: 'Spending',
          icon: 'wallet',
          color: '#6B7280',
          openingBalanceCents: 0,
          goalAmountCents: null,
          isDefault: true,
          isSystem: true,
          isArchived: false,
          currentBalanceCents: 1200,
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_FakeAuthNotifier.new),
            authAccessTokenProvider.overrideWith((ref) => 'token-123'),
            bankConnectionsProvider.overrideWith((ref) async => const []),
            appPreferredTimezoneProvider.overrideWith((ref) => null),
            mainShellTabIndexProvider.overrideWith((ref) => 0),
            sharedPreferencesProvider.overrideWithValue(prefs),
            walletsScopeQueryProvider.overrideWith((ref) => scopeQuery),
            scopedWalletsProvider
                .overrideWith(() => _StaticScopedWalletsNotifier(wallets)),
            effectiveScopeWalletsProvider.overrideWith((ref) => wallets),
            walletsDataServiceProvider.overrideWithValue(
              _WindowedWalletsDataService(
                delayedMonths: const {},
                unknownMonths: {if (!marchIsKnown) DateTime(2026, 3, 1)},
              ),
            ),
            householdScopeProvider.overrideWith(
              (ref) => const HouseholdScope(
                viewMode: ViewMode.personal,
                selected: SelectedHouseholdState(),
                portfolioHouseholdIds: <String>{},
              ),
            ),
            viewModeProvider.overrideWith(
              (ref) => ViewModeNotifier()..setPersonalMode(),
            ),
          ],
          child: const MaterialApp(home: AccountsPage()),
        ),
      );

      await tester.pumpAndSettle();

      WalletStackCard walletCard() => tester.widget<WalletStackCard>(
            find.byWidgetPredicate(
              (widget) => widget is WalletStackCard && widget.wallet.id == 'a1',
            ),
          );

      expect(walletCard().displayBalanceCents, 1200);

      await tester.drag(find.byType(PageView), const Offset(500, 0));
      await tester.pumpAndSettle();

      expect(walletCard().displayBalanceCents, marchIsKnown ? 1100 : null);
      // The total and the wallet show a dash, never an amount that reads as 0.
      expect(find.text('—'), marchIsKnown ? findsNothing : findsAtLeast(2));
    });
  }

  testWidgets('connect bank option remains available from new wallet sheet',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    const wallets = [
      WalletEntity(
        id: 'a1',
        userId: 'u1',
        householdId: null,
        name: 'Spending',
        icon: 'wallet',
        color: '#6B7280',
        openingBalanceCents: 0,
        goalAmountCents: null,
        isDefault: true,
        isSystem: true,
        isArchived: false,
        currentBalanceCents: 1200,
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_FakeAuthNotifier.new),
          authAccessTokenProvider.overrideWith((ref) => 'token-123'),
          appPreferredTimezoneProvider.overrideWith(
            (ref) => 'America/New_York',
          ),
          bankConnectionsProvider.overrideWith((ref) async => const []),
          mainShellTabIndexProvider.overrideWith((ref) => 0),
          sharedPreferencesProvider.overrideWithValue(prefs),
          scopedWalletsProvider
              .overrideWith(() => _StaticScopedWalletsNotifier(wallets)),
          effectiveScopeWalletsProvider.overrideWith((ref) => wallets),
          walletsDataServiceProvider
              .overrideWithValue(_FakeWalletsDataService()),
          householdScopeProvider.overrideWith(
            (ref) => const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: <String>{},
            ),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setPersonalMode(),
          ),
        ],
        child: const MaterialApp(home: AccountsPage()),
      ),
    );

    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(find.text('Add Wallet')).dy,
      lessThan(tester.getTopLeft(find.byType(WalletStackCard)).dy),
      reason: 'wallet creation must be discoverable above the wallet stack',
    );
    await tester.ensureVisible(find.text('Add Wallet'));
    await tester.tap(find.text('Add Wallet'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Connect Bank'), findsOneWidget);
    expect(find.byType(AccountsPage), findsOneWidget);
  });

  testWidgets('wallets page renders preview wallet data in preview mode',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_FakeAuthNotifier.new),
          authAccessTokenProvider.overrideWith((ref) => 'token-123'),
          mainShellTabIndexProvider.overrideWith((ref) => 0),
          bankConnectionsProvider.overrideWith((ref) async => const []),
          sharedPreferencesProvider.overrideWithValue(prefs),
          previewModeProvider.overrideWith(
            (ref) => PreviewModeNotifier(initiallyActive: true),
          ),
          walletsDataServiceProvider
              .overrideWithValue(_ThrowingWalletsDataService()),
          householdScopeProvider.overrideWith(
            (ref) => const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: <String>{},
            ),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setPersonalMode(),
          ),
        ],
        child: const MaterialApp(home: AccountsPage()),
      ),
    );

    await tester.pumpAndSettle();

    final spendingCard = find.byKey(const ValueKey('preview-spending'));
    final savingsCard = find.byKey(const ValueKey('preview-savings'));

    expect(find.text('Everyday Spending'), findsWidgets);
    expect(find.text('Chase Sapphire'), findsWidgets);
    expect(find.text('High-Yield Savings'), findsWidgets);
    expect(
      tester.getTopLeft(spendingCard).dy,
      lessThan(tester.getTopLeft(savingsCard).dy),
    );
    expect(find.text('Total Net Worth'), findsWidgets);
  });

  testWidgets(
      'wallets page renders household preview wallet data without live service',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final previewHouseholds = <Household>[
      Household(
        id: 'preview-house-1',
        name: 'Preview Shared Space',
        ownerId: 'u1',
        currency: 'USD',
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_FakeAuthNotifier.new),
          authAccessTokenProvider.overrideWith((ref) => 'token-123'),
          mainShellTabIndexProvider.overrideWith((ref) => 0),
          bankConnectionsProvider.overrideWith((ref) async => const []),
          sharedPreferencesProvider.overrideWithValue(prefs),
          previewModeProvider.overrideWith(
            (ref) => PreviewModeNotifier(initiallyActive: true),
          ),
          walletsDataServiceProvider
              .overrideWithValue(_ThrowingWalletsDataService()),
          userHouseholdsProvider.overrideWith(
            (ref, userId) => UserHouseholdsNotifier(
              _StubHouseholdRepository(),
              userId,
              ref,
              initialHouseholds: previewHouseholds,
            ),
          ),
          householdScopeProvider.overrideWith(
            (ref) => const HouseholdScope(
              viewMode: ViewMode.household,
              selected: SelectedHouseholdState(householdId: 'preview-house-1'),
              portfolioHouseholdIds: {'preview-card', 'preview-savings'},
            ),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setMode(ViewMode.household),
          ),
        ],
        child: const MaterialApp(home: AccountsPage()),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Loft Shared Spending'), findsWidgets);
    expect(find.text('Total Net Worth'), findsWidgets);
  });

  testWidgets('wallets page stays in skeleton state while auth is not ready',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_EmptyAuthNotifier.new),
          mainShellTabIndexProvider.overrideWith((ref) => 0),
          bankConnectionsProvider.overrideWith((ref) async => const []),
          sharedPreferencesProvider.overrideWithValue(prefs),
          householdScopeProvider.overrideWith(
            (ref) => const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: <String>{},
            ),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setPersonalMode(),
          ),
        ],
        child: const MaterialApp(home: AccountsPage()),
      ),
    );

    await tester.pump();

    expect(find.text('Total Net Worth'), findsNothing);
    expect(find.text('New Wallet'), findsNothing);
    expect(find.text('Add Wallet'), findsNothing);
  });

  testWidgets(
      'wallets page stays in skeleton state while auth session headers are unavailable',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_FakeAuthNotifier.new),
          walletAuthHeadersProvider.overrideWith((ref) => null),
          mainShellTabIndexProvider.overrideWith((ref) => 0),
          bankConnectionsProvider.overrideWith((ref) async => const []),
          sharedPreferencesProvider.overrideWithValue(prefs),
          householdScopeProvider.overrideWith(
            (ref) => const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: <String>{},
            ),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setPersonalMode(),
          ),
        ],
        child: const MaterialApp(home: AccountsPage()),
      ),
    );

    await tester.pump();

    expect(find.text('Total Net Worth'), findsNothing);
    expect(find.text('New Wallet'), findsNothing);
    expect(find.text('Add Wallet'), findsNothing);
    expect(find.text('No wallets yet'), findsNothing);
  });

  testWidgets('wallets page remains usable while selected snapshot resolves',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final snapshotCompleter = Completer<void>();
    const wallets = [
      WalletEntity(
        id: 'a1',
        userId: 'u1',
        householdId: null,
        name: 'Spending',
        icon: 'wallet',
        color: '#6B7280',
        openingBalanceCents: 0,
        goalAmountCents: null,
        isDefault: true,
        isSystem: true,
        isArchived: false,
        currentBalanceCents: 1200,
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_FakeAuthNotifier.new),
          authAccessTokenProvider.overrideWith((ref) => 'token-123'),
          appPreferredTimezoneProvider.overrideWith((ref) => null),
          mainShellTabIndexProvider.overrideWith((ref) => 0),
          bankConnectionsProvider.overrideWith((ref) async => const []),
          sharedPreferencesProvider.overrideWithValue(prefs),
          scopedWalletsProvider
              .overrideWith(() => _StaticScopedWalletsNotifier(wallets)),
          effectiveScopeWalletsProvider.overrideWith((ref) => wallets),
          walletsDataServiceProvider.overrideWithValue(
            _DelayedWalletsDataService(snapshotCompleter: snapshotCompleter),
          ),
          householdScopeProvider.overrideWith(
            (ref) => const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: <String>{},
            ),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setPersonalMode(),
          ),
        ],
        child: const MaterialApp(home: AccountsPage()),
      ),
    );

    await tester.pump();

    expect(find.text('Total Net Worth'), findsOneWidget);
    expect(find.text('Spending'), findsWidgets);
    expect(
      find.byKey(const ValueKey('wallets-overview-loading')),
      findsNothing,
    );

    snapshotCompleter.complete();
    await tester.pumpAndSettle();

    expect(find.text('Total Net Worth'), findsWidgets);
    expect(find.text('Spending'), findsWidgets);
  });

  testWidgets(
      'wallets page keeps wallet content visible when snapshot load fails',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    const wallets = [
      WalletEntity(
        id: 'a1',
        userId: 'u1',
        householdId: null,
        name: 'Spending',
        icon: 'wallet',
        color: '#6B7280',
        openingBalanceCents: 0,
        goalAmountCents: null,
        isDefault: true,
        isSystem: true,
        isArchived: false,
        currentBalanceCents: 1200,
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_FakeAuthNotifier.new),
          authAccessTokenProvider.overrideWith((ref) => 'token-123'),
          appPreferredTimezoneProvider.overrideWith((ref) => null),
          mainShellTabIndexProvider.overrideWith((ref) => 0),
          bankConnectionsProvider.overrideWith((ref) async => const []),
          sharedPreferencesProvider.overrideWithValue(prefs),
          scopedWalletsProvider
              .overrideWith(() => _StaticScopedWalletsNotifier(wallets)),
          effectiveScopeWalletsProvider.overrideWith((ref) => wallets),
          walletsDataServiceProvider.overrideWithValue(
            _FailingSnapshotWalletsDataService(),
          ),
          householdScopeProvider.overrideWith(
            (ref) => const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: <String>{},
            ),
          ),
          viewModeProvider.overrideWith(
            (ref) => ViewModeNotifier()..setPersonalMode(),
          ),
        ],
        child: const MaterialApp(home: AccountsPage()),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Total Net Worth'), findsOneWidget);
    expect(find.text('Spending'), findsWidgets);
  });

  testWidgets('wallets page keeps wallet stack visible while older month loads',
      (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final januaryCompleter = Completer<void>();
    const wallets = [
      WalletEntity(
        id: 'a1',
        userId: 'u1',
        householdId: null,
        name: 'Spending',
        icon: 'wallet',
        color: '#6B7280',
        openingBalanceCents: 0,
        goalAmountCents: null,
        isDefault: true,
        isSystem: true,
        isArchived: false,
        currentBalanceCents: 1200,
      ),
    ];
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_FakeAuthNotifier.new),
      authAccessTokenProvider.overrideWith((ref) => 'token-123'),
      appPreferredTimezoneProvider.overrideWith((ref) => null),
      mainShellTabIndexProvider.overrideWith((ref) => 0),
      bankConnectionsProvider.overrideWith((ref) async => const []),
      sharedPreferencesProvider.overrideWithValue(prefs),
      scopedWalletsProvider
          .overrideWith(() => _StaticScopedWalletsNotifier(wallets)),
      effectiveScopeWalletsProvider.overrideWith((ref) => wallets),
      walletsDataServiceProvider.overrideWithValue(
        _WindowedWalletsDataService(
          delayedMonths: {DateTime(2026, 1, 1): januaryCompleter},
        ),
      ),
      householdScopeProvider.overrideWith(
        (ref) => const HouseholdScope(
          viewMode: ViewMode.personal,
          selected: SelectedHouseholdState(),
          portfolioHouseholdIds: <String>{},
        ),
      ),
      viewModeProvider.overrideWith(
        (ref) => ViewModeNotifier()..setPersonalMode(),
      ),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AccountsPage()),
      ),
    );

    await tester.pumpAndSettle();

    final scope = container.read(walletsScopeQueryProvider);
    final walletsPageState =
        await container.read(walletsPageStateProvider(scope).future);
    final olderMonthAnchor = walletsPageState.visibleMonths.last;

    await container
        .read(walletsPageStateProvider(scope).notifier)
        .selectMonth(olderMonthAnchor);
    await tester.pump();
    await container
        .read(walletsPageStateProvider(scope).notifier)
        .selectMonth(DateTime(2026, 1, 1));
    await tester.pump();
    await tester.pump();

    expect(
        find.byKey(const ValueKey('wallets-overview-loading')), findsNothing);
    expect(find.text('Spending'), findsWidgets);
    expect(find.text('Add Wallet'), findsOneWidget);

    januaryCompleter.complete();
    await tester.pumpAndSettle();

    expect(
        find.byKey(const ValueKey('wallets-overview-loading')), findsNothing);
  });
}
