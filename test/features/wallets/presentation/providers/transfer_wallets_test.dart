import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_models.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _userId = '00000000-0000-4000-8000-0000000000aa';
const _spaceId = '00000000-0000-4000-8000-0000000000bb';

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: _userId, email: '');
}

void main() {
  late SharedPreferences prefs;
  late bool offline;
  late int dollarBalanceCents;

  Map<String, dynamic> wallet(String id, String currency, int balanceCents) => {
    'id': id,
    'user_id': _userId,
    'name': id,
    'icon': 'wallet',
    'color': '#6B7280',
    'currency': currency,
    'opening_balance_cents': 0,
    'goal_amount_cents': null,
    'is_default': id == 'euros',
    'is_system': false,
    'is_archived': false,
    'current_balance_cents': balanceCents,
  };

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-key',
      httpClient: MockClient((request) async {
        if (offline || !request.url.path.endsWith('/list-wallets')) {
          throw http.ClientException('offline', request.url);
        }
        // Like the server: only the currencies asked for.
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final currencies =
            body['currencies'] ??
            (body['currency'] == null ? null : [body['currency']]);
        return http.Response(
          jsonEncode({
            'success': true,
            'data': [
              for (final row in [
                wallet('euros', 'EUR', 10000),
                wallet('dollars', 'USD', dollarBalanceCents),
              ])
                if (currencies == null ||
                    (currencies as List).contains(row['currency']))
                  {...row, 'household_id': body['householdId']},
            ],
          }),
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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    offline = false;
    dollarBalanceCents = 5000;
  });

  /// The app with the currency filter on EUR.
  ProviderContainer app(String? householdId) {
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedIn.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        walletAuthHeadersProvider.overrideWith(
          (ref) => const {'Authorization': 'Bearer test'},
        ),
        walletScopeHouseholdIdProvider.overrideWithValue(householdId),
        walletsScopeQueryProvider.overrideWithValue(
          WalletsScopeQuery(
            userId: _userId,
            householdId: householdId,
            selectedCurrency: 'EUR',
            selectedCurrencies: const ['EUR'],
            currentMonthStart: DateTime(2026, 12),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<List<String>> transferWalletIds(
    ProviderContainer container,
    String? householdId,
  ) async => [
    for (final wallet in await readTransferWallets(
      container,
      householdId: householdId,
    ))
      wallet.id,
  ];

  for (final (name, householdId) in [
    ('Personal', null),
    ('a Space', _spaceId),
  ]) {
    test('a transfer in $name offers wallets of every currency while the list '
        'shows one, also after a restart without a connection', () async {
      final online = app(householdId);
      final listed = await online.read(scopedWalletsProvider.future);
      expect(listed.map((wallet) => wallet.id), ['euros']);
      expect(await transferWalletIds(online, householdId), [
        'euros',
        'dollars',
      ]);
      await pumpEventQueue();

      offline = true;
      final restarted = app(householdId);
      await restarted.read(scopedWalletsProvider.future);
      expect(await transferWalletIds(restarted, householdId), [
        'euros',
        'dollars',
      ]);
      // The list's own background refresh.
      await pumpEventQueue();
    });
  }

  test('a first read that failed is tried again', () async {
    offline = true;
    final container = app(null);
    expect(await transferWalletIds(container, null), isEmpty);
    offline = false;
    expect(
      await transferWalletIds(container, null),
      containsAll(['euros', 'dollars']),
    );
  });

  test('the pending balance of a wallet the filter hides ends once the server '
      'confirms it', () async {
    final container = app(null);
    await container.read(scopedWalletsProvider.future);
    final dollars = (await readTransferWallets(
      container,
      householdId: null,
    )).last;
    final overrides = container.read(
      optimisticScopedAccountsOverridesProvider.notifier,
    );
    overrides.state = {dollars.id: dollars.copyWith(currentBalanceCents: 9000)};
    int balance() => container
        .read(transferWalletCatalogProvider(null))
        .last
        .currentBalanceCents;
    final catalog = shortcutDestinationWalletsByHouseholdIdProvider(null);

    // Not confirmed yet.
    await container.refresh(catalog.future);
    expect(balance(), 9000);

    dollarBalanceCents = 9000;
    await container.refresh(catalog.future);
    expect(overrides.state, isEmpty);
    // A later change elsewhere shows.
    dollarBalanceCents = 100;
    await container.refresh(catalog.future);
    expect(balance(), 100);
  });
}
