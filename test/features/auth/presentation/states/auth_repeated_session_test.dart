import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/auth/presentation/states/auth_session_renewed_provider.dart';
import 'package:moneko/features/households/data/services/device_registration_service.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/counting_backend.dart';
import '../../../../helpers/session_json.dart';

class _Devices implements DeviceRegistrationService {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  late CountingBackend backend;
  late bool offline;
  late Map<String, dynamic> renewed;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final name in ['notification_capture', 'siri_shortcut_auth']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            MethodChannel('moneko/$name'),
            (_) async => null,
          );
    }
    SharedPreferences.setMockInitialValues({});
    backend = CountingBackend((request) {
      if (offline) throw const _NoConnection();
      return request.url.pathSegments.last == 'token' ? renewed : const [];
    });
    await Supabase.initialize(
      url: 'https://example.test',
      anonKey: 'anon',
      httpClient: backend,
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
    );
    Supabase.instance.client.auth.stopAutoRefresh();
  });
  tearDownAll(() => Supabase.instance.dispose());

  GoTrueClient session() => Supabase.instance.client.auth;

  /// Opens the app as [user] and counts how often a read that depends on the
  /// account runs, and which wallet token applies.
  Future<({ProviderContainer app, List<String> reads})> open(
    Map<String, dynamic> stored, {
    Future<void> Function() settle = pumpEventQueue,
  }) async {
    offline = false;
    backend.requests.clear();
    await session().setInitialSession(jsonEncode(stored));
    final app = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        deviceRegistrationServiceProvider.overrideWith((_) => _Devices()),
      ],
    );
    final reads = <String>[];
    app.listen(
      FutureProvider((ref) async => reads.add(ref.watch(authProvider).uid)),
      (_, _) {},
      fireImmediately: true,
    );
    await settle();
    return (app: app, reads: reads);
  }

  test('the session that every start reports asks nothing again', () async {
    final (:app, :reads) = await open(sessionJson('mia'));

    expect(reads, ['mia']);
    expect(app.read(authProvider).uid, 'mia');
  });

  test('a renewed token asks nothing again but is used from then on', () async {
    final (:app, :reads) = await open(sessionJson('mia'));
    expect(app.read(authAccessTokenProvider), endsWith('.first'));

    renewed = sessionJson('mia', token: 'second');
    await session().refreshSession();
    await pumpEventQueue();

    expect(reads, ['mia']);
    expect(app.read(authAccessTokenProvider), endsWith('.second'));
    expect(app.read(authSessionRenewedSignalProvider), 1);
  });

  testWidgets('after a renewal that failed, the next one asks again', (
    tester,
  ) async {
    Future<void> settle() => tester.pump(const Duration(seconds: 1));
    final (:app, :reads) = await open(
      sessionJson('mia', valid: Duration.zero),
      settle: settle,
    );
    offline = true;
    var gaveUp = false;
    unawaited(
      session().refreshSession().then<void>(
        (_) {},
        onError: (Object _) => gaveUp = true,
      ),
    );
    // Supabase tries it several times before it gives up.
    for (var second = 0; second < 60 && !gaveUp; second++) {
      await settle();
    }
    expect(gaveUp, isTrue);
    expect(reads, ['mia']);

    offline = false;
    renewed = sessionJson('mia', token: 'second');
    unawaited(session().refreshSession());
    await settle();
    await settle();
    expect(reads, ['mia', 'mia']);
    expect(app.read(authAccessTokenProvider), endsWith('.second'));

    renewed = sessionJson('mia', token: 'third');
    unawaited(session().refreshSession());
    await settle();
    await settle();
    expect(reads, ['mia', 'mia'], reason: 'only the first good session');
    expect(app.read(authAccessTokenProvider), endsWith('.third'));
  });

  test('another account, another name and signing out all count', () async {
    final (:app, :reads) = await open(sessionJson('mia'));

    renewed = sessionJson('mia', token: 'second', name: 'Mia');
    await session().refreshSession();
    await pumpEventQueue();
    expect(reads, ['mia', 'mia']);
    expect(app.read(authProvider).displayName, 'Mia');

    await session().setInitialSession(jsonEncode(sessionJson('ana')));
    await pumpEventQueue();
    expect(reads.last, 'ana');

    await session().signOut(scope: SignOutScope.local);
    await pumpEventQueue();
    expect(reads.last, '');
    expect(app.read(authAccessTokenProvider), isNull);
  });
}

class _NoConnection implements Exception {
  const _NoConnection();
}
