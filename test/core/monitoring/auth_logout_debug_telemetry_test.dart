import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/monitoring/auth_logout_debug_telemetry.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _crashlyticsChannel = MethodChannel('plugins.flutter.io/firebase_crashlytics');

class _FirebaseAppWithCrashlytics extends MockFirebaseApp {
  @override
  Future<List<CoreInitializeResponse>> initializeCore() async {
    final apps = await super.initializeCore();
    apps.single.pluginConstants = {
      _crashlyticsChannel.name: {'isCrashlyticsCollectionEnabled': true},
    };
    return apps;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the auth stream records the original failure and stack once', () async {
    TestFirebaseCoreHostApi.setUp(_FirebaseAppWithCrashlytics());
    await Firebase.initializeApp();
    final reports = <Map<Object?, Object?>>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_crashlyticsChannel, (call) async {
      if (call.method == 'Crashlytics#recordError') {
        reports.add(call.arguments as Map<Object?, Object?>);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_crashlyticsChannel, null));

    dotenv.testLoad(
      fileInput: 'SUPABASE_URL=https://example.test\nSUPABASE_ANON_KEY=test-key',
    );
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.test',
      anonKey: 'test-key',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
    );
    addTearDown(Supabase.instance.dispose);
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
    ]);
    addTearDown(container.dispose);
    container.read(authProvider);
    final auth = Supabase.instance.client.auth;
    final claims = base64Url.encode(utf8.encode(jsonEncode({
      'sub': 'test-actor',
      'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
    }))).replaceAll('=', '');
    final session = (await auth.recoverSession(jsonEncode({
      'access_token': 'header.$claims.signature',
      'refresh_token': 'test-refresh',
      'token_type': 'bearer',
      'expires_in': 300,
      'user': {
        'id': 'test-actor',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'aud': 'authenticated',
        'created_at': '2026-10-03T00:00:00Z',
      },
    }))).session;
    await Future<void>.delayed(Duration.zero);

    // Inject the same event that GoTrue publishes after a failed refresh.
    // ignore: invalid_use_of_internal_member
    auth.notifyException(
      AuthRetryableFetchException(
        message: 'OS Error: Bad file descriptor, errno = 9',
      ),
      StackTrace.fromString(
        '#0 GotrueFetch._handleRequest (package:gotrue/src/fetch.dart:190:7)\n',
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(auth.currentSession, same(session));
    expect(container.read(authProvider).uid, 'test-actor');
    expect(reports, hasLength(1));
    expect(reports.single['reason'], 'auth_stream_error:other');
    expect(
      reports.single['stackTraceElements'],
      contains(containsPair('file', contains('package:gotrue/src/fetch.dart'))),
    );
  });

  group('AuthLogoutDebugTelemetry', () {
    test('rememberRoute redacts opaque path identifiers', () {
      AuthLogoutDebugTelemetry.rememberRoute(
        '/households/550e8400-e29b-41d4-a716-446655440000/settings'
        '?tab=members',
      );

      expect(
        AuthLogoutDebugTelemetry.currentRoute,
        '/households/<id>/settings',
      );
    });

    test('auth state payload is token-free and includes transition context',
        () {
      final payload = AuthLogoutDebugTelemetry.authStatePayload(
        event: 'tokenRefreshed',
        previousUserId: 'user-123',
        nextUserId: 'user-123',
        hasSession: true,
        sessionExpiresAt: 1893456000,
        sessionIsExpired: false,
        lifecycleState: 'resumed',
        route: '/dashboard',
        platform: 'android',
        appVersion: '2.2.1+195',
      );

      expect(payload['event'], 'tokenRefreshed');
      expect(payload['previousAuthState'], 'authenticated');
      expect(payload['nextAuthState'], 'authenticated');
      expect(payload['userChanged'], isFalse);
      expect(payload['sessionPresent'], isTrue);
      expect(payload['sessionExpiresAt'], 1893456000);
      expect(payload['sessionIsExpired'], isFalse);
      expect(payload['lifecycleState'], 'resumed');
      expect(payload['route'], '/dashboard');
      expect(payload['platform'], 'android');
      expect(payload['appVersion'], '2.2.1+195');
      expect(payload.containsKey('accessToken'), isFalse);
      expect(payload.containsKey('refreshToken'), isFalse);
      expect(payload.values, isNot(contains('user-123')));
      expect(payload['nextUserIdHash'], isNotEmpty);
    });

    test('auth stream error payload classifies refresh token reuse', () {
      final payload = AuthLogoutDebugTelemetry.authStreamErrorPayload(
        error: Exception('Invalid Refresh Token: Already Used'),
        hasSession: true,
        sessionExpiresAt: 1893456000,
        sessionIsExpired: true,
        lifecycleState: 'resumed',
        route: '/dashboard',
        platform: 'android',
        appVersion: '2.2.1+195',
        notificationCapture: const AuthDebugNativeCaptureSnapshot(
          available: true,
          enabled: true,
          hasAuthStorage: true,
          hasCredentials: true,
          isReady: true,
          hasNotificationAccess: true,
          enabledPackagesCount: 2,
          expiresAt: 1893456000,
          isAccessTokenExpired: true,
        ),
      );

      expect(payload['errorKind'], 'refresh_token_reuse');
      expect(payload['sessionPresent'], isTrue);
      expect(payload['sessionIsExpired'], isTrue);
      expect(payload['notificationCaptureEnabled'], isTrue);
      expect(payload['notificationCaptureReady'], isTrue);
      expect(payload['notificationCaptureEnabledPackagesCount'], 2);
      expect(payload.values.join('|').contains('Already Used'), isFalse);
    });
  });

  group('AuthLogoutDebugSnapshot', () {
    test('support snapshot includes auth and native capture state only', () {
      const debugSnapshot = AuthLogoutDebugSnapshot(
        platform: 'android',
        appVersion: '2.2.1+195',
        lifecycleState: 'resumed',
        route: '/settings',
        flutterSession: AuthDebugSessionSnapshot(
          hasSession: true,
          isExpired: false,
          expiresAt: 1893456000,
          userId: 'user-123',
        ),
        androidNotificationCapture: AuthDebugNativeCaptureSnapshot(
          available: true,
          enabled: true,
          hasAuthStorage: true,
          hasCredentials: true,
          isReady: true,
          hasNotificationAccess: true,
          enabledPackagesCount: 3,
          expiresAt: 1893456000,
          isAccessTokenExpired: false,
        ),
      );
      final snapshot = debugSnapshot.toJson();

      expect(snapshot['platform'], 'android');
      expect(snapshot['flutterSessionPresent'], isTrue);
      expect(snapshot['flutterSessionExpired'], isFalse);
      expect(snapshot['flutterSessionExpiresAt'], 1893456000);
      expect(snapshot['flutterUserIdHash'], isNotEmpty);
      expect(snapshot['androidNotificationCaptureEnabled'], isTrue);
      expect(
          snapshot['androidNotificationCaptureHasNotificationAccess'], isTrue);
      expect(snapshot['androidNotificationCaptureEnabledPackagesCount'], 3);
      expect(snapshot.values, isNot(contains('user-123')));
      expect(snapshot.containsKey('accessToken'), isFalse);
      expect(snapshot.containsKey('refreshToken'), isFalse);
    });
  });
}
