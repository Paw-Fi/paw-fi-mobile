import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/features/home/presentation/models/bank_account.dart';
import 'package:moneko/features/home/presentation/models/bank_connection.dart';
import 'package:moneko/features/home/presentation/state/bank_accounts_provider.dart';
import 'package:moneko/features/home/presentation/state/bank_connections_provider.dart';
import 'package:moneko/features/wallets/presentation/pages/bank_connections_page.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Widget _testApp(
  List<BankConnection> connections, {
  List<BankAccount> accounts = const [],
  String? preferredTimezone = 'America/New_York',
}) =>
    ProviderScope(
      overrides: [
        bankConnectionsProvider.overrideWith((ref) async => connections),
        allVisibleBankAccountsProvider.overrideWith((ref) async => accounts),
        appPreferredTimezoneProvider.overrideWithValue(preferredTimezone),
      ],
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: BankConnectionsPage(),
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

  testWidgets('supported region empty state routes to wallets add action',
      (tester) async {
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
    await tester.pumpWidget(_testApp(const [
      BankConnection(
        id: 'connection-1',
        institutionName: 'Recovery Bank',
        status: 'needs_reauth',
        itemStatus: 'pending_relink',
        relinkState: 'required',
        canReconnect: true,
        canDisconnect: true,
      ),
    ]));
    await tester.pumpAndSettle();

    expect(find.text('Recovery Bank'), findsOneWidget);
    expect(find.text('Reconnect'), findsOneWidget);
    expect(find.text('Finish setup'), findsNothing);
    expect(find.text('Disconnect Bank'), findsOneWidget);
  });

  testWidgets('regular household member sees guidance without actions',
      (tester) async {
    await tester.pumpWidget(_testApp(const [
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
    ]));
    await tester.pumpAndSettle();

    expect(find.text('Household Bank'), findsOneWidget);
    expect(
      find.text('A household owner or admin must manage this bank connection.'),
      findsOneWidget,
    );
    expect(find.text('Reconnect'), findsNothing);
    expect(find.text('Disconnect'), findsNothing);
  });

  testWidgets('shows accounts under the connection-level disconnect boundary',
      (tester) async {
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

  testWidgets('a refresh refused as too recent explains the wait',
      (tester) async {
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
    await tester.pumpWidget(_testApp(const [
      BankConnection(
        id: 'connection-4',
        institutionName: 'Fresh Bank',
        itemStatus: 'active',
        itemHealthState: 'healthy',
        canDisconnect: true,
      ),
    ]));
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

  testWidgets('an expired bank login asks to reconnect and shows it',
      (tester) async {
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
    await tester.pumpWidget(ProviderScope(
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
    ));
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
}
