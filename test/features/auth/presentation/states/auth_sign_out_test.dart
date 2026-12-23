import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/data/services/device_registration_service.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Only signing out reaches it here.
class _Devices implements DeviceRegistrationService {
  _Devices(this.unregister);
  final Future<void> Function() unregister;
  @override
  Future<void> unregisterDevice() => unregister();
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

String _session(String userId) {
  String part(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
  return jsonEncode({
    'access_token':
        '${part({'alg': 'HS256'})}.${part({'sub': userId, 'exp': exp})}.${part('x')}',
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-$userId',
    'user': {
      'id': userId,
      'aud': 'authenticated',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'created_at': '2026-01-01T00:00:00Z',
    },
  });
}

void main() {
  late Future<http.Response> Function() onLogout;
  late Future<void> Function() onUnregister;
  late int logouts;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final name in ['notification_capture', 'siri_shortcut_auth']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel('moneko/$name'), (_) async {
            return null;
          });
    }
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://sign-out.test',
      anonKey: 'anon',
      httpClient: MockClient((request) async {
        if (request.url.path == '/auth/v1/logout') {
          logouts++;
          return onLogout();
        }
        return http.Response('[]', 200, request: request);
      }),
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  GoTrueClient session() => Supabase.instance.client.auth;

  Future<Auth> open() async {
    logouts = 0;
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await session().setInitialSession(_session('user_1'));
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        deviceRegistrationServiceProvider.overrideWith(
          (_) => _Devices(() => onUnregister()),
        ),
      ],
    );
    // Its auth listener outlives a container, so the containers stay open.
    expect(container.read(authProvider).uid, 'user_1');
    final Auth auth = container.read(authProvider.notifier);
    auth.deviceTimeout = const Duration(milliseconds: 100);
    auth.logoutTimeout = const Duration(milliseconds: 100);
    return auth;
  }

  test('ends when the server never answers', () async {
    onUnregister = () async {};
    onLogout = () => Completer<http.Response>().future;
    final auth = await open();

    await auth.signOut().timeout(const Duration(seconds: 5));

    expect(logouts, 1);
    expect(session().currentSession, isNull);
  });

  test('ends when unregistering the device never does', () async {
    onUnregister = () => Completer<void>().future;
    onLogout = () async => http.Response('', 204);
    final auth = await open();

    await auth.signOut().timeout(const Duration(seconds: 5));

    expect(session().currentSession, isNull);
  });

  test("a late sign-out keeps the next account's session", () async {
    final device = Completer<void>();
    onUnregister = () => device.future;
    onLogout = () async => http.Response('', 204);
    final auth = await open();
    auth.deviceTimeout = const Duration(seconds: 30);

    final signingOut = auth.signOut();
    await pumpEventQueue();
    await session().setInitialSession(_session('user_2'));
    device.complete();
    await signingOut;

    expect(session().currentUser?.id, 'user_2');
    expect(logouts, 0);
  });
}
