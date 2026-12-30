import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/plaid/pages/bank_connected_page.dart';
import 'package:moneko/core/plaid/pages/plaid_sync_walkthrough_page.dart';
import 'package:moneko/features/bank_payments/domain/bank_import_stage.dart';
import 'package:moneko/features/bank_payments/presentation/providers/bank_import_provider.dart';
import 'package:moneko/features/home/presentation/state/bank_accounts_provider.dart';
import 'package:moneko/features/home/presentation/state/bank_connections_provider.dart';
import 'package:moneko/features/home/presentation/state/bank_sync_result_provider.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/features/subscription/presentation/widgets/plus_locked_sheet.dart';
import 'package:moneko/features/wallets/presentation/pages/bank_connections_page.dart';
import 'package:plaid_flutter/plaid_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../features/bank_payments/bank_payment_fixtures.dart';
import '../../../features/bank_payments/bank_screen_harness.dart';
import '../../../helpers/paywall_test_fonts.dart';

class _Plus extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => Subscription(
        id: 'subscription',
        userId: 'owner',
        plan: 'lifetime',
        status: 'active',
        createdAt: DateTime(2026),
      );
}

/// Stands in for the sign-in of the bank, and answers at once.
class _BankSignIn extends PlaidPlatformInterface {
  final _objects = StreamController<LinkObject>.broadcast();
  final opened = <String>[];
  bool isCancelled = false;

  @override
  Stream<LinkObject> get onObject => _objects.stream;

  @override
  Future<void> create({required LinkTokenConfiguration configuration}) async =>
      opened.add(configuration.token);

  @override
  Future<void> open() async => _objects.add(
        isCancelled
            ? LinkExit(
                metadata: LinkExitMetadata(
                  status: null,
                  requestId: null,
                  linkSessionId: null,
                  institution: null,
                ),
              )
            : LinkSuccess(
                publicToken: 'public-token',
                metadata: LinkSuccessMetadata(
                  linkSessionId: 'session',
                  institution: LinkInstitution(id: 'ins_1', name: '三井住友銀行'),
                  accounts: [
                    LinkAccount(
                      id: 'plaid-account',
                      mask: '0001',
                      name: '普通預金',
                      type: 'depository',
                      subtype: 'checking',
                      verificationStatus: null,
                    ),
                  ],
                ),
              ),
      );

  @override
  Future<void> close() async {}
}

class _Import extends BankImportNotifier {
  int starts = 0;

  @override
  BankImportStage build(String arg) => BankImportStage.running;

  @override
  Future<void> start() async => starts++;
}

typedef _Reply = (int, Map<String, dynamic>);

Map<String, dynamic> _connected() => {
      'connectionId': 'bank_1',
      'targetHouseholdId': 'space_1',
      'accounts': [
        {
          'id': 'account_1',
          'name': '普通預金',
          'type': 'depository',
          'provider_balance_current_cents': 1234500,
          'linkedWallet': {
            'id': 'wallet_1',
            'name': '普通預金',
            'icon': 'bank',
            'color': '#336699',
            'currency': 'JPY',
            'household_id': 'space_1',
          },
        },
      ],
    };

void main() {
  late _BankSignIn signIn;
  late _Import import;
  late Map<String, _Reply> replies;
  late List<(String, Map<String, dynamic>)> requests;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
      httpClient: MockClient((request) async {
        final name = request.url.pathSegments.last;
        requests.add((
          name,
          Map<String, dynamic>.from(jsonDecode(request.body) as Map),
        ));
        final (status, body) = replies[name]!;
        return http.Response.bytes(
          utf8.encode(jsonEncode(body)),
          status,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  setUp(() {
    PlaidPlatformInterface.instance = signIn = _BankSignIn();
    import = _Import();
    requests = [];
    replies = {
      'plaid-create-link-token': (
        200,
        {'linkToken': 'link-token', 'linkCompletionNonce': 'nonce'},
      ),
      'plaid-exchange-public-token': (200, _connected()),
      'plaid-item-control': (200, _connected()),
    };
  });

  /// The app's router, as far as this flow needs it.
  GoRouter routerFor(PlaidSyncWalkthroughPage page, VoidCallback onReturn) =>
      GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  await Navigator.of(
                    context,
                  ).push(MaterialPageRoute<void>(builder: (_) => page));
                  onReturn();
                },
                child: const Text('open'),
              ),
            ),
          ),
          GoRoute(
            path: '/plus-locked',
            builder: (context, state) =>
                Text('Plus: ${state.uri.queryParameters['feature']}'),
          ),
        ],
      );

  /// Opens [page] from another one, goes to its last step and connects.
  /// Returns what is there once the caller of [page] goes on.
  Future<List<String>> connect(
    WidgetTester tester,
    PlaidSyncWalkthroughPage page, {
    String button = 'Connect Bank',
  }) async {
    await tester.runAsync(loadPaywallTestFonts);
    final returned = <String>[];
    final router = routerFor(page, () => returned.add('caller'));
    addTearDown(router.dispose);
    await pumpBankScreen(
      tester,
      Router.withConfig(config: router),
      questions: FakeBankPaymentQuestions(listJson()),
      overrides: [
        subscriptionNotifierProvider.overrideWith(_Plus.new),
        bankImportProvider.overrideWith(() => import),
        bankConnectionsProvider.overrideWith((ref) async => const []),
        allVisibleBankAccountsProvider.overrideWith((ref) async => const []),
      ],
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    for (var step = 0; step < 3; step++) {
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text(button));
    for (var turn = 0; turn < 40; turn++) {
      await tester.pump(const Duration(milliseconds: 25));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
    return returned;
  }

  BankSyncResult? forHome(WidgetTester tester) => ProviderScope.containerOf(
        tester.element(find.byType(BankConnectedPage)),
      ).read(bankSyncResultProvider);

  testWidgets('a new bank is connected without a question', (tester) async {
    final returned = await connect(
      tester,
      const PlaidSyncWalkthroughPage(targetHouseholdId: 'space_1'),
    );

    expect(find.text('三井住友銀行 is connected'), findsOneWidget);
    expect(find.text('普通預金'), findsOneWidget);
    expect(find.text('¥12,345'), findsOneWidget);
    expect(import.starts, 1);
    expect(forHome(tester)?.currencyCode, 'JPY');
    // Whoever opened this refreshes now, while the page is still open.
    expect(returned, ['caller']);

    expect(signIn.opened, ['link-token']);
    final [(first, asked), (second, exchanged)] = requests;
    expect((
      first,
      second
    ), (
      'plaid-create-link-token',
      'plaid-exchange-public-token',
    ));
    expect(asked['mode'], 'new');
    expect(asked['targetHouseholdId'], 'space_1');
    expect(exchanged['publicToken'], 'public-token');
    expect(exchanged['linkCompletionNonce'], 'nonce');
    expect(exchanged['targetHouseholdId'], 'space_1');
    expect(exchanged['institutionName'], '三井住友銀行');
    expect(
        (exchanged['selectedAccounts'] as List).single['id'], 'plaid-account');

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('a repaired bank leaves the currency of Home alone', (
    tester,
  ) async {
    replies['plaid-create-link-token'] = (
      200,
      {
        'linkToken': 'link-token',
        'connectionId': 'bank_1',
        'modeUsed': 'reconnect',
        'updateCompletionNonce': 'nonce',
      },
    );
    await connect(
      tester,
      const PlaidSyncWalkthroughPage(
        connectionId: 'bank_1',
        flowReason: 'reconnect',
      ),
      button: 'Reconnect Bank',
    );
    expect(find.byType(BankConnectedPage), findsOneWidget);
    expect(import.starts, 1);
    expect(forHome(tester), isNotNull);
    expect(forHome(tester)?.currencyCode, isNull);
    final (name, body) = requests.last;
    expect(name, 'plaid-item-control');
    expect(body['action'], 'update_mode_complete');
    expect(body['connectionId'], 'bank_1');
    expect(body['updateCompletionNonce'], 'nonce');
  });

  testWidgets('leaving the sign-in of the bank changes nothing', (
    tester,
  ) async {
    signIn.isCancelled = true;
    final returned = await connect(tester, const PlaidSyncWalkthroughPage());
    expect(requests.map((request) => request.$1), ['plaid-create-link-token']);
    expect(find.byType(BankConnectedPage), findsNothing);
    expect(returned, isEmpty);

    // It can be tried again at once.
    signIn.isCancelled = false;
    await tester.tap(find.text('Connect Bank'));
    for (var turn = 0; turn < 40; turn++) {
      await tester.pump(const Duration(milliseconds: 25));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
    expect(find.byType(BankConnectedPage), findsOneWidget);
  });

  for (final code in [
    'plaid_connection_limit_reached',
    'plaid_subscription_required',
  ]) {
    testWidgets('$code shows what Plus offers', (tester) async {
      replies['plaid-create-link-token'] = (
        403,
        {'error': 'You have reached the limit.', 'errorCode': code},
      );
      await connect(tester, const PlaidSyncWalkthroughPage());
      expect(find.text('Plus: ${PlusFeature.bankSync.name}'), findsOneWidget);
      expect(find.text('You have reached the limit.'), findsNothing);
    });
  }

  for (final (name, code, text) in [
    (
      'a member who may not manage the banks of a Space',
      'household_connection_requires_admin',
      'Only the Space owner or a Space admin can manage bank connections.',
    ),
    (
      'anyone whose bank does not answer',
      'plaid_exchange_failed',
      'Could not connect this bank right now.',
    ),
  ]) {
    testWidgets('$name is told so in their words', (tester) async {
      replies['plaid-exchange-public-token'] = (
        409,
        {'error': 'INTERNAL_DETAIL', 'errorCode': code},
      );
      await connect(tester, const PlaidSyncWalkthroughPage());
      expect(find.text(text), findsOneWidget);
      expect(find.textContaining('INTERNAL_DETAIL'), findsNothing);
      expect(find.textContaining('Plus: '), findsNothing);
      expect(find.byType(BankConnectedPage), findsNothing);
      // The page is still there to try again.
      expect(find.text('Connect Bank'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    });
  }

  testWidgets('a bank that is connected already is shown instead', (
    tester,
  ) async {
    replies['plaid-exchange-public-token'] = (
      409,
      {
        'error': 'These accounts are already connected.',
        'errorCode': 'duplicate_item_accounts',
        'existingConnectionId': 'bank_0',
      },
    );
    await connect(tester, const PlaidSyncWalkthroughPage());
    final page = tester.widget<BankConnectionsPage>(
      find.byType(BankConnectionsPage),
    );
    expect(page.initialConnectionId, 'bank_0');
    expect(import.starts, 0);
  });

  // plaid-exchange-public-token answers 409 when the linked accounts already
  // belong to a connection; functions_client raises it as FunctionException.
  test('a duplicate bank link keeps the connection to open', () {
    final reply = duplicateBankConnectionReply(
      const FunctionException(
        status: 409,
        details: {
          'error': 'These accounts are already connected.',
          'errorCode': 'duplicate_item_accounts',
          'existingConnectionId': 'connection-1',
          'duplicateConnectionIds': ['connection-1'],
        },
      ),
    );

    expect(reply?['existingConnectionId'], 'connection-1');
  });

  test('other link failures are not duplicates', () {
    expect(
      duplicateBankConnectionReply(
        const FunctionException(
          status: 500,
          details: {'errorCode': 'plaid_exchange_failed'},
        ),
      ),
      isNull,
    );
    expect(duplicateBankConnectionReply(StateError('offline')), isNull);
  });
}
