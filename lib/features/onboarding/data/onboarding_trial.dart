import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/subscription/presentation/iap_restore_polling.dart';
import 'package:moneko/features/subscription/presentation/providers/iap_controller_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_management_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_products_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/shared/widgets/trial_welcome_dialog.dart';

const _kSubscriptionRefreshTimeout = Duration(seconds: 10);
const _kAppStoreRestoreTimeout = Duration(seconds: 16);
const _kTrialGrantTimeout = Duration(seconds: 20);

Future<bool?> _hasSubscriptionRow(String userId) async {
  try {
    final row = await supabase
        .from('subscriptions')
        .select('id')
        .eq('user_id', userId)
        .limit(1)
        .maybeSingle();
    return row != null;
  } catch (error) {
    return null;
  }
}

/// Finds an App Store purchase the server does not have as active yet, also one
/// shared through Family Sharing. True once the server confirmed it.
Future<bool> restoreAppStoreSubscriptionIfAvailable(
  ProviderContainer container,
  String userId,
) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return false;
  bool isSameAccount() => container.read(authProvider).uid == userId;
  try {
    await container
        .read(subscriptionProductsProvider.future)
        .timeout(_kSubscriptionRefreshTimeout);
    final iapState = await container
        .read(iapControllerProvider.future)
        .timeout(_kSubscriptionRefreshTimeout);
    if (!iapState.storeAvailable || !isSameAccount()) return false;

    return await restoreAndWaitForIapSubscription(
      restorePurchases: () => container
          .read(iapControllerProvider.notifier)
          .restorePurchases()
          .timeout(_kAppStoreRestoreTimeout),
      refreshSubscription: () async {
        if (!isSameAccount()) return;
        await container
            .read(subscriptionManagementProvider.notifier)
            .refresh()
            .timeout(_kSubscriptionRefreshTimeout);
        await container
            .read(subscriptionNotifierProvider.notifier)
            .refresh()
            .timeout(_kSubscriptionRefreshTimeout);
      },
      hasActiveSubscription: () =>
          isSameAccount() &&
          (container
                  .read(subscriptionManagementProvider)
                  .knownDetails
                  ?.hasActiveSubscription ??
              false),
      restoreError: () => isSameAccount()
          ? container.read(iapControllerProvider).valueOrNull?.lastError ?? ''
          : 'Signed out',
    );
  } catch (_) {
    return false;
  }
}

/// Enrols an account without any subscription record in the starting trial.
///
/// [shouldRestorePurchases] is for accounts that skip the page which prepares
/// a new account: a purchase they already made comes before a trial.
Future<bool> ensurePostAuthTrial(
  ProviderContainer container, {
  bool shouldRestorePurchases = false,
}) async {
  final userId = container.read(authProvider).uid;
  if (userId.isEmpty) return false;

  try {
    await container
        .read(subscriptionManagementProvider.notifier)
        .refresh()
        .timeout(_kSubscriptionRefreshTimeout, onTimeout: () {});
    await container
        .read(subscriptionNotifierProvider.notifier)
        .refresh()
        .timeout(_kSubscriptionRefreshTimeout, onTimeout: () {});

    final subscriptionDetails = container
        .read(subscriptionManagementProvider)
        .knownDetails;
    if (subscriptionDetails?.hasActiveSubscription ?? false) {
      return true;
    }
    if (shouldRestorePurchases &&
        await restoreAppStoreSubscriptionIfAvailable(container, userId)) {
      return true;
    }
    if (container.read(authProvider).uid != userId) return false;

    final hasSubscription = await _hasSubscriptionRow(userId);
    if (hasSubscription == true) return true;
    if (hasSubscription == null) return false;

    await container
        .read(subscriptionManagementProvider.notifier)
        .grantPaywallReturnTrial()
        .timeout(_kTrialGrantTimeout);
    await container
        .read(subscriptionManagementProvider.notifier)
        .refresh()
        .timeout(_kSubscriptionRefreshTimeout);
    await container
        .read(subscriptionNotifierProvider.notifier)
        .refresh()
        .timeout(_kSubscriptionRefreshTimeout);

    final granted = await _hasSubscriptionRow(userId) == true;
    if (granted) {
      final prefs = container.read(sharedPreferencesProvider);
      await prefs.setBool(trialWelcomePendingKey(userId), true);
    }
    return granted;
  } catch (error) {
    return await _hasSubscriptionRow(userId) == true;
  }
}
