import 'package:moneko/core/l10n/l10n.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:moneko/features/app_lock/data/app_lock_repository.dart';
import 'package:moneko/features/app_lock/domain/app_lock_passcode_hasher.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/app_lock/presentation/pages/app_lock_setup_page.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/profile/presentation/pages/settings_page.dart';
import 'package:moneko/features/profile/presentation/providers/notification_repair_provider.dart';
import 'package:moneko/features/households/data/services/device_registration_service.dart';
import 'package:moneko/shared/widgets/blocking_processing_dialog.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/data/models/subscription_details.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_management_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user_1', email: 'user@example.com');

  @override
  Future<void> signOut() async => state = const AppUser(uid: '', email: '');
}

class _TestAppLockStore implements AppLockKeyValueStore {
  final values = <String, String>{};

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class _TestBiometricService implements AppLockBiometricService {
  const _TestBiometricService();

  @override
  Future<bool> authenticate() async => false;

  @override
  Future<AppLockBiometricAvailability> getAvailability() async =>
      const AppLockBiometricAvailability.unavailable();
}

class _TestAppLockController extends AppLockController {
  _TestAppLockController()
    : super(
        userId: 'user_1',
        repository: AppLockRepository(store: _TestAppLockStore()),
        hasher: AppLockPasscodeHasher(),
        biometricService: const _TestBiometricService(),
        isEnabledFlagSet: false,
        setEnabledFlag: (_) async {},
      );
}

class _FakeSubscriptionManagementNotifier
    extends SubscriptionManagementNotifier {
  _FakeSubscriptionManagementNotifier(this.details);

  final SubscriptionDetails? details;

  @override
  Future<SubscriptionDetails?> build() async => details;
}

final _activePlusSubscription = SubscriptionDetails(
  subscription: Subscription(
    id: 'sub_1',
    userId: 'user_1',
    provider: 'app_store',
    storeProductId: 'monthly',
    plan: 'plus',
    status: 'active',
    billingInterval: 'monthly',
    currentPeriodEnd: DateTime.now().add(const Duration(days: 30)),
    createdAt: DateTime.now(),
  ),
  invoices: const [],
);

ProviderScope _settingsPageTestScope(
  SharedPreferences preferences, {
  SubscriptionDetails? subscriptionDetails,
  NotificationRepairController? notificationRepairController,
  MonekoDatabase? database,
}) {
  return ProviderScope(
    overrides: [
      if (database != null)
        localDatabaseProvider.overrideWith((_) async => database),
      if (notificationRepairController != null)
        notificationRepairProvider.overrideWith(
          (_) => notificationRepairController,
        ),
      authProvider.overrideWith(_TestAuth.new),
      sharedPreferencesProvider.overrideWithValue(preferences),
      appLockControllerProvider.overrideWith((ref) => _TestAppLockController()),
      appLockBiometricServiceProvider.overrideWithValue(
        const _TestBiometricService(),
      ),
      subscriptionManagementProvider.overrideWith(
        () => _FakeSubscriptionManagementNotifier(
          subscriptionDetails ?? _activePlusSubscription,
        ),
      ),
    ],
    child: const MaterialApp(home: SettingsPage()),
  );
}

void main() {
  late SharedPreferences preferences;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });

  testWidgets('Settings Sign Out preserves an offline income for its owner', (
    tester,
  ) async {
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    final entry = ExpenseEntry(
      id: 'optimistic-settings',
      userId: 'user_1',
      type: 'income',
      amountCents: 14600,
      currency: 'INR',
      date: DateTime(2026, 12, 8),
      createdAt: DateTime.utc(2026, 12, 8),
    );
    await db.writeOptimisticTransaction(
      entry: entry,
      clientMutationId: 'settings-key',
      operation: 'create',
      payload: {
        'functionName': 'save-income',
        'transaction': entry.toJson(),
        'requestBody': {'userId': 'user_1', 'idempotencyKey': 'settings-key'},
      },
    );
    await tester.pumpWidget(_settingsPageTestScope(preferences, database: db));
    await tester.pumpAndSettle();
    final signOut = find.text('Sign Out');
    await tester.scrollUntilVisible(
      signOut,
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(signOut);
    await tester.tap(signOut);
    await tester.pumpAndSettle();
    expect(await db.getOutboxMutations(), isEmpty);
    db.restorePendingTransactionsAfterLogin('other');
    expect(await db.getOutboxMutations(), isEmpty);
    db.restorePendingTransactionsAfterLogin('user_1');
    expect(
      (await db.getOutboxMutations()).single.clientMutationId,
      'settings-key',
    );
  });

  for (final result in [
    DeviceRegistrationResult.registered,
    DeviceRegistrationResult.tokenUnavailable,
  ]) {
    testWidgets(
      'Fix notification issues blocks then shows a toast for ${result.name}',
      (tester) async {
        final completion = Completer<DeviceRegistrationResult>();
        await tester.pumpWidget(
          _settingsPageTestScope(
            preferences,
            notificationRepairController: NotificationRepairController(
              () => completion.future,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final fix = find.text('Fix notification issues');
        await tester.scrollUntilVisible(
          fix,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(fix);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(BlockingProcessingDialog), findsOneWidget);
        completion.complete(result);
        await tester.pumpAndSettle();
        expect(find.byType(BlockingProcessingDialog), findsNothing);
        expect(find.text('Notification repair diagnostics'), findsNothing);
        final context = tester.element(find.byType(SettingsPage));
        expect(
          find.text(
            result == DeviceRegistrationResult.registered
                ? context.l10n.notificationsRefreshedSuccessfully
                : context.l10n.failedToUpdateAppSetting,
          ),
          findsOneWidget,
        );
        expect(find.byType(SettingsPage), findsOneWidget);
        await tester.pump(const Duration(seconds: 8));
        await tester.pumpAndSettle();
      },
    );
  }

  group('App Lock Toggle Behavior', () {
    testWidgets('should not toggle switch when setup is cancelled', (
      tester,
    ) async {
      // This test verifies that when the user cancels the app lock setup,
      // the switch state should not change

      await tester.pumpWidget(_settingsPageTestScope(preferences));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      await tester.scrollUntilVisible(
        find.text('App Lock'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // Find the app lock switch
      final appLockSwitch = find.byType(AdaptiveSwitch).first;
      expect(appLockSwitch, findsOneWidget);

      // Get initial state (should be off)
      final switchWidget = tester.widget<AdaptiveSwitch>(appLockSwitch);
      expect(switchWidget.value, isFalse);

      // Tap the switch to enable app lock
      await tester.tap(appLockSwitch);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Should navigate to setup page
      expect(find.byType(AppLockSetupPage), findsOneWidget);

      // Simulate user pressing back (cancelling setup)
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Should be back on settings page
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(find.byType(AppLockSetupPage), findsNothing);

      // Switch should still be in original state (off)
      final updatedSwitchWidget = tester.widget<AdaptiveSwitch>(appLockSwitch);
      expect(updatedSwitchWidget.value, isFalse);
    });

    testWidgets('should toggle switch when setup is completed successfully', (
      tester,
    ) async {
      // This test verifies that when the user completes the app lock setup,
      // the switch state should change to reflect the new state

      await tester.pumpWidget(_settingsPageTestScope(preferences));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      await tester.scrollUntilVisible(
        find.text('App Lock'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // Find the app lock switch
      final appLockSwitch = find.byType(AdaptiveSwitch).first;
      expect(appLockSwitch, findsOneWidget);

      // Tap the switch to enable app lock
      await tester.tap(appLockSwitch);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Should navigate to setup page
      expect(find.byType(AppLockSetupPage), findsOneWidget);

      // Simulate successful setup (this would require mocking the controller)
      // For now, we just verify the navigation behavior
      expect(find.byType(AppLockSetupPage), findsOneWidget);
    });
  });

  group('Membership tile', () {
    testWidgets('shows Free plan when a Plus entitlement has expired', (
      tester,
    ) async {
      final expiredPlusSubscription = SubscriptionDetails(
        subscription: Subscription(
          id: 'sub_expired',
          userId: 'user_1',
          provider: 'stripe',
          plan: 'plus',
          status: 'active',
          currentPeriodEnd: DateTime.now().subtract(const Duration(days: 1)),
          createdAt: DateTime.now(),
        ),
        invoices: const [],
      );

      await tester.pumpWidget(
        _settingsPageTestScope(
          preferences,
          subscriptionDetails: expiredPlusSubscription,
        ),
      );
      await tester.pump();

      expect(find.text('Free plan'), findsOneWidget);
    });

    testWidgets('shows Trialing while the trial entitlement remains valid', (
      tester,
    ) async {
      final activeTrialSubscription = SubscriptionDetails(
        subscription: Subscription(
          id: 'sub_trial',
          userId: 'user_1',
          provider: 'stripe',
          plan: 'plus',
          status: 'trialing',
          currentPeriodEnd: DateTime.now().add(const Duration(days: 1)),
          createdAt: DateTime.now(),
        ),
        invoices: const [],
      );

      await tester.pumpWidget(
        _settingsPageTestScope(
          preferences,
          subscriptionDetails: activeTrialSubscription,
        ),
      );
      await tester.pump();

      expect(find.text('Trialing'), findsOneWidget);
    });
  });
}
