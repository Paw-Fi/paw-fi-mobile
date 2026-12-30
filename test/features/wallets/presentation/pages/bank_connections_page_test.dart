import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/bank_account.dart';
import 'package:moneko/features/home/presentation/models/bank_connection.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/bank_accounts_provider.dart';
import 'package:moneko/features/home/presentation/state/bank_connections_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/pages/bank_connections_page.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_cache_store.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_models.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'u1', email: 'u1@example.com');
}

class _IdleAnalytics extends AnalyticsNotifier {
  _IdleAnalytics(super.ref);

  @override
  Future<void> loadData(
    String userId, {
    int retryCount = 0,
    bool forceReload = false,
  }) async {}
}

/// Follows the wallet list, like the mounted Wallets page.
class _WalletFigures implements WalletsDataService {
  _WalletFigures(this.balanceCents);

  final int Function() balanceCents;

  @override
  Future<WalletsHistorySummary> fetchHistory(WalletsScopeQuery query) async =>
      WalletsHistorySummary(
        availableMonths: [query.currentMonthStart],
        netWorthSeries: [
          WalletNetWorthPoint(
            monthStart: query.currentMonthStart,
            netWorthCents: balanceCents(),
          ),
        ],
      );

  @override
  Future<WalletsMonthSnapshot> fetchMonthSnapshot(
    WalletsMonthQuery query,
  ) async => WalletsMonthSnapshot(
    monthStart: query.monthStart,
    monthEndExclusive: DateTime(
      query.monthStart.year,
      query.monthStart.month + 1,
    ),
    incomeTotalCents: 0,
    spentTotalCents: 0,
    netWorthCents: balanceCents(),
    walletBalances: {'w1': balanceCents()},
  );
}

Widget _testApp(
  List<BankConnection> connections, {
  Key? key,
  List<BankAccount> accounts = const [],
  String? preferredTimezone = 'America/New_York',
  Locale? locale,
}) => ProviderScope(
  key: key,
  overrides: [
    bankConnectionsProvider.overrideWith((ref) async => connections),
    allVisibleBankAccountsProvider.overrideWith((ref) async => accounts),
    appPreferredTimezoneProvider.overrideWithValue(preferredTimezone),
  ],
  child: MaterialApp(
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: const BankConnectionsPage(),
  ),
);

void main() {
  late http.Response Function(http.Request request) reply;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        // No deep-link listener: app_links has no plugin in tests.
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async => reply(request)),
    );
  });

  testWidgets('supported region empty state routes to wallets add action', (
    tester,
  ) async {
    await tester.pumpWidget(_testApp(const []));
    await tester.pumpAndSettle();

    expect(find.text('Add Wallet'), findsOneWidget);
    expect(
      find.text(
        'Connect your bank to automatically import transactions into wallets instead of entering everything by hand.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('revoked unassigned connection offers reconnect', (tester) async {
    await tester.pumpWidget(
      _testApp(const [
        BankConnection(
          id: 'connection-1',
          institutionName: 'Recovery Bank',
          status: 'needs_reauth',
          itemStatus: 'pending_relink',
          relinkState: 'required',
          canReconnect: true,
          canDisconnect: true,
        ),
      ]),
    );
    await tester.pumpAndSettle();

    expect(find.text('Recovery Bank'), findsOneWidget);
    expect(find.text('Reconnect'), findsOneWidget);
    expect(find.text('Finish setup'), findsNothing);
    expect(find.text('Disconnect Bank'), findsOneWidget);
  });

  testWidgets('regular household member sees guidance without actions', (
    tester,
  ) async {
    await tester.pumpWidget(
      _testApp(const [
        BankConnection(
          id: 'connection-2',
          householdId: 'household-1',
          institutionName: 'Household Bank',
          status: 'needs_reauth',
          itemStatus: 'pending_relink',
          relinkState: 'required',
          linkedWalletCount: 1,
          roleGuidance:
              'A household owner or admin must manage this bank connection.',
        ),
      ]),
    );
    await tester.pumpAndSettle();

    expect(find.text('Household Bank'), findsOneWidget);
    // In the user's language, not in the server's words.
    expect(
      find.text(
        'Only the Space owner or a Space admin can manage bank connections.',
      ),
      findsOneWidget,
    );
    expect(find.text('Reconnect'), findsNothing);
    expect(find.text('Disconnect'), findsNothing);
  });

  testWidgets('shows accounts under the connection-level disconnect boundary', (
    tester,
  ) async {
    await tester.pumpWidget(
      _testApp(
        const [
          BankConnection(
            id: 'connection-3',
            institutionName: 'Accounts Bank',
            itemStatus: 'active',
            itemHealthState: 'healthy',
            linkedBankAccountCount: 2,
            canDisconnect: true,
          ),
        ],
        accounts: const [
          BankAccount(
            id: 'account-1',
            name: 'Current account',
            mask: '1234',
            bankConnectionId: 'connection-3',
            currency: 'GBP',
          ),
          BankAccount(
            id: 'account-2',
            name: 'Savings account',
            mask: '5678',
            bankConnectionId: 'connection-3',
            currency: 'GBP',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Current account ••••1234'), findsOneWidget);
    expect(find.text('Savings account ••••5678'), findsOneWidget);
    expect(find.text('Sync Bank'), findsOneWidget);
    expect(find.text('Disconnect Bank'), findsOneWidget);
  });

  testWidgets('the accounts and the wait are told in the language of the app', (
    tester,
  ) async {
    const kinds = [
      ('depository', 'checking', 'CAD · 当座預金'),
      ('depository', 'savings', 'CAD · 普通預金'),
      ('credit', 'credit card', 'CAD · クレジットカード'),
      ('loan', 'mortgage', 'CAD · ローン'),
      ('depository', 'hsa', 'CAD'),
    ];
    await tester.pumpWidget(
      _testApp(
        [
          BankConnection(
            id: 'connection-5',
            institutionName: 'Toronto Bank',
            itemStatus: 'active',
            itemHealthState: 'healthy',
            nextManualRefreshEligibleAt: DateTime.now().add(
              const Duration(hours: 5, minutes: 30, seconds: 30),
            ),
          ),
        ],
        accounts: [
          for (final (type, subtype, _) in kinds)
            BankAccount(
              id: subtype,
              name: 'Account',
              bankConnectionId: 'connection-5',
              currency: 'cad',
              type: type,
              subtype: subtype,
            ),
        ],
        locale: const Locale('ja'),
      ),
    );
    await tester.pumpAndSettle();
    for (final (_, _, text) in kinds) {
      expect(find.text(text), findsOneWidget);
    }

    final l10n = lookupAppLocalizations(const Locale('ja'));
    await tester.tap(find.text(l10n.syncBank));
    await tester.pumpAndSettle();
    expect(
      find.text(l10n.youCannotSyncMoreThanOncePerDay('5時間30分')),
      findsOneWidget,
    );
  });

  testWidgets('large text on a small phone stays inside the page', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(375, 667);
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    for (final language in ['ru', 'ur']) {
      await tester.pumpWidget(
        _testApp(
          const [
            BankConnection(
              id: 'connection-6',
              institutionName: 'River Bank',
              itemStatus: 'active',
              itemHealthState: 'healthy',
              canDisconnect: true,
            ),
          ],
          accounts: const [
            BankAccount(
              id: 'account-1',
              name: 'Everyday checking',
              mask: '1234',
              bankConnectionId: 'connection-6',
              currency: 'USD',
              type: 'depository',
              subtype: 'checking',
            ),
          ],
          locale: Locale(language),
          key: ValueKey(language),
        ),
      );
      await tester.pumpAndSettle();
      final l10n = lookupAppLocalizations(Locale(language));
      expect(find.text(l10n.bankAccount), findsOneWidget);
      expect(tester.takeException(), isNull, reason: language);
    }
  });

  testWidgets('a refresh refused as too recent explains the wait', (
    tester,
  ) async {
    // plaid-item-control refuses with 409 and a reason, which
    // functions_client raises as FunctionException.
    reply = (request) => http.Response(
      jsonEncode({
        'error': 'Manual refresh is not available for this item right now',
        'reason': 'recent_sync',
      }),
      409,
      headers: {'content-type': 'application/json'},
    );
    await tester.pumpWidget(
      _testApp(const [
        BankConnection(
          id: 'connection-4',
          institutionName: 'Fresh Bank',
          itemStatus: 'active',
          itemHealthState: 'healthy',
          canDisconnect: true,
        ),
      ]),
    );
    await tester.pumpAndSettle();

    final l10n = lookupAppLocalizations(const Locale('en'));
    final cooldown = find.text(l10n.cannotRequestAnotherPlaidRefreshYet);
    await tester.tap(find.text('Sync Bank'));
    // functions_client decodes the JSON reply on a background isolate, which
    // needs real time between frames.
    for (var i = 0; i < 200 && cooldown.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(cooldown, findsOneWidget);
    expect(
      find.text('This item changed recently. Please refresh and try again.'),
      findsNothing,
    );
    await tester.tap(find.text(l10n.gotIt));
    await tester.pumpAndSettle();
    expect(cooldown, findsNothing);
  });

  testWidgets('an expired bank login asks to reconnect and shows it', (
    tester,
  ) async {
    // plaid-item-control marks the connection as needing a reconnect and
    // answers 409 with reason reconnect_required.
    reply = (request) => http.Response(
      jsonEncode({
        'error': 'Bank re-authentication is required',
        'errorCode': 'ITEM_LOGIN_REQUIRED',
        'reason': 'reconnect_required',
        'relinkState': 'required',
      }),
      409,
      headers: {'content-type': 'application/json'},
    );
    var connectionReads = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          bankConnectionsProvider.overrideWith((ref) async {
            connectionReads++;
            return const [
              BankConnection(
                id: 'connection-5',
                institutionName: 'Expired Bank',
                itemStatus: 'active',
                itemHealthState: 'healthy',
                canDisconnect: true,
              ),
            ];
          }),
          allVisibleBankAccountsProvider.overrideWith((ref) async => const []),
          appPreferredTimezoneProvider.overrideWithValue('America/New_York'),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: BankConnectionsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(connectionReads, 1);

    final l10n = lookupAppLocalizations(const Locale('en'));
    final prompt = find.text(l10n.bankConnectionReconnect);
    await tester.tap(find.text('Sync Bank'));
    for (var i = 0; i < 200 && prompt.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(prompt, findsOneWidget);
    expect(find.text(l10n.reconnectBank), findsOneWidget);

    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
    expect(connectionReads, 2, reason: 'The card must show Reconnect.');
  });

  testWidgets('a disconnect refreshes the wallets and what depends on them', (
    tester,
  ) async {
    var disconnected = false;
    reply = (request) {
      disconnected = true;
      return http.Response(
        jsonEncode({'success': true, 'action': 'remove_item'}),
        200,
        headers: {'content-type': 'application/json'},
      );
    };
    final month = DateTime(2026, 12);
    final scope = WalletsScopeQuery(
      userId: 'u1',
      householdId: null,
      selectedCurrency: 'USD',
      currentMonthStart: month,
    );
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_FakeAuth.new),
        walletAuthHeadersProvider.overrideWith(
          (ref) => const {'Authorization': 'Bearer test'},
        ),
        analyticsProvider.overrideWith(_IdleAnalytics.new),
        householdScopeProvider.overrideWithValue(
          const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: <String>{},
          ),
        ),
        walletsScopeQueryProvider.overrideWithValue(scope),
        walletsByHouseholdIdProvider.overrideWith(
          (ref, householdId) async => [
            WalletEntity(
              id: 'w1',
              userId: 'u1',
              householdId: null,
              name: 'Checking',
              icon: 'bank',
              color: '#6B7280',
              currency: 'USD',
              openingBalanceCents: 0,
              goalAmountCents: null,
              isDefault: false,
              isSystem: false,
              isArchived: false,
              currentBalanceCents: 5000,
              hasProviderBalance: !disconnected,
              linkedBankAccountId: disconnected ? null : 'account-1',
            ),
          ],
        ),
        walletsDataServiceProvider.overrideWithValue(
          _WalletFigures(() => disconnected ? 5000 : 7000),
        ),
        bankConnectionsProvider.overrideWith(
          (ref) async => [
            if (!disconnected)
              const BankConnection(
                id: 'connection-6',
                institutionName: 'Old Bank',
                itemStatus: 'active',
                itemHealthState: 'healthy',
                canDisconnect: true,
              ),
          ],
        ),
        bankAccountsProvider.overrideWith((ref) async => const []),
        allVisibleBankAccountsProvider.overrideWith((ref) async => const []),
        appPreferredTimezoneProvider.overrideWithValue('America/New_York'),
      ],
    );
    addTearDown(container.dispose);
    // The Wallets page stays mounted below this page.
    container.listen(scopedWalletsProvider, (_, __) {});
    container.listen(walletsPageStateProvider(scope), (_, __) {});

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: BankConnectionsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    WalletEntity shownWallet() =>
        container.read(scopedWalletsProvider).requireValue.single;
    WalletsPageState shownFigures() =>
        container.read(walletsPageStateProvider(scope)).requireValue;
    expect(shownWallet().hasProviderBalance, isTrue);
    expect(shownFigures().cachedSnapshotsByMonth[month]?.netWorthCents, 7000);
    final signals = [
      walletsRefreshSignalProvider,
      transactionsFeedRefreshSignalProvider,
      dashboardRefreshSignalProvider,
    ];
    final before = [for (final signal in signals) container.read(signal)];

    final l10n = lookupAppLocalizations(const Locale('en'));
    await tester.tap(find.text(l10n.disconnectBank));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.disconnectBank).last);
    for (var i = 0; i < 200 && !disconnected; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Old Bank'), findsNothing);
    expect(shownWallet().hasProviderBalance, isFalse);
    expect(shownFigures().cachedSnapshotsByMonth[month]?.netWorthCents, 5000);
    expect(
      container
          .read(walletsPageStateSessionCacheProvider)
          .values
          .map((state) => state.cachedSnapshotsByMonth[month]?.netWorthCents),
      everyElement(5000),
    );
    // Home, transactions and Pockets listen to these.
    for (var i = 0; i < signals.length; i++) {
      expect(container.read(signals[i]), greaterThan(before[i]));
    }
    await tester.pump(const Duration(seconds: 10));
  });
}
