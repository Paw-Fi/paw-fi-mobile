import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/bank_connections_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user', email: '');
}

void main() {
  var isReachable = true;
  var asked = 0;

  setUpAll(() async {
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
        asked++;
        if (!isReachable) throw http.ClientException('no route');
        return http.Response(
          jsonEncode([
            {'id': 'river-bank'},
          ]),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  // The Wallets tab keeps listening. Whoever had started the app offline read
  // "No internet connection" on the page of the banks until they tapped Retry.
  test('the banks are asked for again once the phone is online', () async {
    final network = StreamController<bool>();
    addTearDown(network.close);
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedIn.new),
        networkReachabilityProvider.overrideWith((ref) => network.stream),
      ],
    );
    addTearDown(container.dispose);
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 20));

    isReachable = false;
    network.add(false);
    container.listen(bankConnectionsProvider, (_, __) {});
    await settle();
    expect(container.read(bankConnectionsProvider).hasError, isTrue);

    isReachable = true;
    network.add(true);
    await settle();
    final banks = container.read(bankConnectionsProvider).requireValue;
    expect(banks.single.id, 'river-bank');

    // What is there already is not asked for again.
    final before = asked;
    network.add(false);
    await settle();
    network.add(true);
    await settle();
    expect(asked, before);
  });
}
