import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/analytics/onboarding_flow_analytics_service.dart';
import 'package:moneko/core/app/app.dart';
import 'package:moneko/core/app/router.dart';
import 'package:moneko/core/notifications/notification_badge_service.dart';
import 'package:moneko/core/services/widget_session_provider.dart';
import 'package:moneko/features/app_lock/data/app_lock_config.dart';
import 'package:moneko/features/app_lock/data/app_lock_repository.dart';
import 'package:moneko/features/app_lock/domain/app_lock_passcode_hasher.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/app_lock/presentation/pages/app_lock_page.dart';
import 'package:moneko/features/app_version/presentation/providers/version_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/profile/presentation/providers/financial_reset_provider.dart';
import 'package:moneko/features/subscription/data/models/subscription_details.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_management_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _Subscription extends SubscriptionManagementNotifier {
  @override
  Future<SubscriptionDetails?> build() async => null;

  @override
  Future<void> refresh() async {}
}

class _Analytics implements OnboardingFlowAnalyticsService {
  @override
  Future<void> handleLifecycleState(AppLifecycleState state) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Badge implements NotificationBadgeService {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Store implements AppLockKeyValueStore {
  @override
  Future<void> delete(String key) async {}

  @override
  Future<String?> read(String key) async => null;

  @override
  Future<void> write(String key, String value) async {}
}

class _NoBiometrics implements AppLockBiometricService {
  @override
  Future<bool> authenticate() async => false;

  @override
  Future<AppLockBiometricAvailability> getAvailability() async =>
      const AppLockBiometricAvailability(
        canAuthenticate: false,
        types: [],
        platform: TargetPlatform.iOS,
      );
}

class _LockController extends AppLockController {
  _LockController(AppLockTimeout timeout)
    : super(
        userId: 'owner',
        repository: AppLockRepository(store: _Store()),
        hasher: AppLockPasscodeHasher(
          saltBytesFactory: () => List<int>.filled(16, 1),
        ),
        biometricService: _NoBiometrics(),
        isEnabledFlagSet: true,
        setEnabledFlag: (_) async {},
      ) {
    state = AppLockState(
      status: AppLockStatus.unlocked,
      config: AppLockConfig(
        userId: 'owner',
        passcodeHashBase64: '',
        saltBase64: '',
        hashVersion: 1,
        biometricEnabled: false,
        lockTimeout: timeout,
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });

  final amount = find.text('1,234.00');

  Future<void> openApp(WidgetTester tester, AppLockTimeout timeout) async {
    tester.binding.defaultBinaryMessenger.allMessagesHandler =
        (channel, handler, message) =>
            handler?.call(message) ??
            // Every plugin answers with nothing.
            Future.value(
              channel.startsWith('flutter/')
                  ? null
                  : const StandardMethodCodec().encodeSuccessEnvelope(null),
            );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.allMessagesHandler = null,
    );
    final preferences = await SharedPreferences.getInstance();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, __) =>
              const Scaffold(body: Center(child: Text('1,234.00'))),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          sharedPreferencesProvider.overrideWithValue(preferences),
          routerProvider.overrideWithValue(router),
          homeWidgetSessionSyncProvider.overrideWithValue(null),
          notificationBadgeServiceProvider.overrideWithValue(_Badge()),
          onboardingFlowAnalyticsServiceProvider.overrideWithValue(
            _Analytics(),
          ),
          subscriptionManagementProvider.overrideWith(_Subscription.new),
          isUpdateRequiredProvider.overrideWith((ref) async => false),
          versionConfigProvider.overrideWith((ref) async => null),
          resetRecoveryProvider('owner').overrideWith((ref) async* {
            yield ResetRecovery.ready;
          }),
          appLockControllerProvider.overrideWith(
            (ref) => _LockController(timeout),
          ),
        ],
        child: const App(),
      ),
    );
    await tester.pump();
    // Past the start-up work, such as the version check.
    await tester.pump(const Duration(seconds: 3));
    expect(amount.hitTestable(), findsOneWidget);
  }

  void become(WidgetTester tester, AppLifecycleState state) =>
      tester.binding.handleAppLifecycleStateChanged(state);

  testWidgets('amounts are covered as soon as the app loses focus', (
    tester,
  ) async {
    await openApp(tester, AppLockTimeout.values.last);

    become(tester, AppLifecycleState.inactive);
    await tester.pump();
    expect(amount.hitTestable(), findsNothing);

    // Only losing focus is not leaving: nothing to unlock.
    become(tester, AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byType(AppLockPage), findsNothing);
    expect(amount.hitTestable(), findsOneWidget);
  });

  testWidgets('amounts stay covered while the lock screen slides in', (
    tester,
  ) async {
    await openApp(tester, AppLockTimeout.immediately);

    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      become(tester, state);
    }
    for (var frame = 0; frame < 25; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(amount.hitTestable(), findsNothing, reason: 'frame $frame');
    }
    expect(find.byType(AppLockPage), findsOneWidget);
  });
}
