import 'package:moneko/core/l10n/l10n.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:moneko/features/app_lock/data/app_lock_config.dart';
import 'package:moneko/features/app_lock/data/app_lock_repository.dart';
import 'package:moneko/features/app_lock/domain/app_lock_passcode_hasher.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/app_lock/presentation/pages/app_lock_setup_page.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/households/domain/entities/former_space_balance.dart';
import 'package:moneko/features/households/presentation/providers/former_space_balances_provider.dart';
import 'package:moneko/features/profile/presentation/pages/settings_page.dart';
import 'package:moneko/features/profile/presentation/providers/notification_repair_provider.dart';
import 'package:moneko/features/households/data/services/device_registration_service.dart';
import 'package:moneko/shared/widgets/blocking_processing_dialog.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/data/models/subscription_details.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_management_provider.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/features/home/presentation/models/user_contact.dart';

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
  _TestAppLockController({bool configured = false})
    : super(
        userId: 'user_1',
        repository: AppLockRepository(store: _TestAppLockStore()),
        hasher: AppLockPasscodeHasher(),
        biometricService: const _TestBiometricService(),
        isEnabledFlagSet: false,
        setEnabledFlag: (_) async {},
      ) {
    if (configured) {
      state = const AppLockState(
        status: AppLockStatus.unlocked,
        config: AppLockConfig(
          userId: 'user_1',
          passcodeHashBase64: 'hash',
          saltBase64: 'salt',
          hashVersion: 1,
          biometricEnabled: false,
          lockTimeout: AppLockTimeout.immediately,
        ),
      );
    }
  }
}

class _FakeSubscriptionManagementNotifier
    extends SubscriptionManagementNotifier {
  _FakeSubscriptionManagementNotifier(this.details);

  final SubscriptionDetails? details;

  @override
  Future<SubscriptionDetails?> build() async => details;
}

final _freeSubscription = SubscriptionDetails(
  subscription: Subscription(
    id: 'sub_free',
    userId: 'user_1',
    plan: 'free',
    status: 'active',
    createdAt: DateTime.now(),
  ),
);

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
);

final _cardPlusSubscription = SubscriptionDetails(
  subscription: Subscription(
    id: 'sub_card',
    userId: 'user_1',
    provider: 'stripe',
    stripeSubscriptionId: 'sub_1',
    stripeCustomerId: 'cus_1',
    plan: 'plus',
    status: 'active',
    billingInterval: 'monthly',
    currentPeriodEnd: DateTime.now().add(const Duration(days: 30)),
    createdAt: DateTime.now(),
  ),
);

ProviderScope _settingsPageTestScope(
  SharedPreferences preferences, {
  SubscriptionDetails? subscriptionDetails,
  NotificationRepairController? notificationRepairController,
  MonekoDatabase? database,
  bool appLockConfigured = false,
  Locale? locale,
  UserContact? contact,
  List<FormerSpaceBalance> formerSpaceBalances = const [],
}) {
  return ProviderScope(
    overrides: [
      if (contact != null) appUserContactProvider.overrideWithValue(contact),
      formerSpaceBalancesProvider.overrideWith(
        (ref) async => formerSpaceBalances,
      ),
      if (database != null)
        localDatabaseProvider.overrideWith((_) async => database),
      if (notificationRepairController != null)
        notificationRepairProvider.overrideWith(
          (_) => notificationRepairController,
        ),
      authProvider.overrideWith(_TestAuth.new),
      sharedPreferencesProvider.overrideWithValue(preferences),
      appLockControllerProvider.overrideWith(
        (ref) => _TestAppLockController(configured: appLockConfigured),
      ),
      appLockBiometricServiceProvider.overrideWithValue(
        const _TestBiometricService(),
      ),
      subscriptionManagementProvider.overrideWith(
        () => _FakeSubscriptionManagementNotifier(
          subscriptionDetails ?? _activePlusSubscription,
        ),
      ),
    ],
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: locale == null
          ? null
          : AppLocalizations.localizationsDelegates,
      supportedLocales: locale == null
          ? const [Locale('en', 'US')]
          : AppLocalizations.supportedLocales,
      home: const SettingsPage(),
    ),
  );
}

void main() {
  late SharedPreferences preferences;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    // The start of the app asks for it first; without an answer it never ends.
    PackageInfo.setMockInitialValues(
      appName: 'Moneko',
      packageName: 'moneko',
      version: '1',
      buildNumber: '1',
      buildSignature: '',
    );
    preferences = await SharedPreferences.getInstance();
  });

  for (final (stored, shown) in [
    (null, '(GMT +00:00) UTC'),
    ('Unknown/Zone', '(GMT +00:00) UTC'),
    ('JST (GMT+09:00)', '(GMT +00:00) UTC'),
    ('Asia/Calcutta', '(GMT +05:30) Asia/Calcutta'),
    ('Japan', '(GMT +09:00) Japan'),
    ('UTC+5:30', '(GMT +05:30) UTC+05:30'),
  ]) {
    testWidgets('a loaded profile zone "$stored" shows as $shown', (
      tester,
    ) async {
      await tester.pumpWidget(
        _settingsPageTestScope(
          preferences,
          contact: UserContact(
            id: 'contact',
            verified: true,
            preferredTimezone: stored,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Timezone'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(shown), findsOneWidget);
    });
  }

  testWidgets('who left a Space sees and settles what is still open there', (
    tester,
  ) async {
    await tester.pumpWidget(
      _settingsPageTestScope(
        preferences,
        locale: const Locale('en'),
        formerSpaceBalances: const [
          FormerSpaceBalance(
            householdId: 'flat',
            householdName: 'Flat',
            otherUserId: 'ana',
            otherDisplayName: 'Ana',
            currency: 'EUR',
            netCents: 1250,
            snapshotToken: 'token',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Balances from Spaces you left'), findsOneWidget);
    expect(find.textContaining('You owe Ana'), findsOneWidget);
    expect(find.text('Mark as settled'), findsOneWidget);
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

  testWidgets(
    'Delete Account accepts the literal DELETE the German copy asks for',
    (tester) async {
      await tester.pumpWidget(
        _settingsPageTestScope(preferences, locale: const Locale('de')),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(SettingsPage));
      final l10n = context.l10n;
      expect(l10n.deleteAccountWarning, contains('DELETE'));
      final tile = find.text(l10n.settingsDeleteAccountButton);
      await tester.scrollUntilVisible(
        tile,
        500,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text(l10n.settingsDeleteAccountTitle), findsOneWidget);
      // This account subscribes through the App Store, which keeps charging
      // after the deletion: it reads that first, in its own language.
      expect(
        find.text(
          '${l10n.deleteAccountStoreSubscriptionWarning}\n\n'
          '${l10n.deleteAccountWarning}',
        ),
        findsOneWidget,
      );
      // The field hint must show the word the copy names, not a translation.
      expect(find.text('DELETE'), findsOneWidget);

      await tester.enterText(find.byType(EditableText).last, 'DELETE');
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.settingsDeleteAccountButton).last);
      await tester.pump();
      await tester.pump();

      expect(
        find.text(l10n.settingsDeleteAccountConfirmValidation),
        findsNothing,
      );
      // Deletion proceeds to the RPC; the test has no Supabase client, so it
      // reports the delete failure rather than the confirmation refusal.
      await tester.pumpAndSettle();
      expect(find.textContaining(l10n.failedToDelete), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    },
  );

  for (final (account, details, sentence) in [
    (
      'an account that pays Moneko by card',
      _cardPlusSubscription,
      (AppLocalizations l10n) => l10n.deleteAccountSubscriptionEndsWarning,
    ),
    ('a free account', _freeSubscription, null),
  ]) {
    testWidgets('Delete Account tells $account what happens to its plan', (
      tester,
    ) async {
      await tester.pumpWidget(
        _settingsPageTestScope(
          preferences,
          subscriptionDetails: details,
          locale: const Locale('en'),
        ),
      );
      await tester.pumpAndSettle();
      final l10n = tester.element(find.byType(SettingsPage)).l10n;
      final tile = find.text(l10n.settingsDeleteAccountButton);
      await tester.scrollUntilVisible(
        tile,
        500,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();

      expect(
        find.text(
          sentence == null
              ? l10n.deleteAccountWarning
              : '${sentence(l10n)}\n\n${l10n.deleteAccountWarning}',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(l10n.deleteAccountStoreSubscriptionWarning),
        findsNothing,
      );

      await tester.tap(find.text(l10n.cancel));
      await tester.pumpAndSettle();
      expect(find.text(l10n.settingsDeleteAccountTitle), findsNothing);
    });
  }

  testWidgets('a free user can turn off an existing App Lock', (tester) async {
    await tester.pumpWidget(
      _settingsPageTestScope(
        preferences,
        subscriptionDetails: _freeSubscription,
        appLockConfigured: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('App Lock'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    final appLockSwitch = find.byType(AdaptiveSwitch).first;
    final switchWidget = tester.widget<AdaptiveSwitch>(appLockSwitch);
    expect(switchWidget.value, isTrue);
    expect(switchWidget.onChanged, isNotNull);

    await tester.tap(appLockSwitch);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final setupPage = tester.widget<AppLockSetupPage>(
      find.byType(AppLockSetupPage),
    );
    expect(setupPage.mode, AppLockSetupMode.disable);
  });

  testWidgets('a free user still cannot turn App Lock on', (tester) async {
    await tester.pumpWidget(
      _settingsPageTestScope(
        preferences,
        subscriptionDetails: _freeSubscription,
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('App Lock'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    final switchWidget = tester.widget<AdaptiveSwitch>(
      find.byType(AdaptiveSwitch).first,
    );
    expect(switchWidget.value, isFalse);
    expect(switchWidget.onChanged, isNull);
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
