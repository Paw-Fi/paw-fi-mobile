import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/data/models/subscription_details.dart';
import 'package:moneko/features/subscription/presentation/iap_restore_polling.dart';
import 'package:moneko/features/subscription/presentation/providers/iap_controller_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_management_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_products_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/shared/widgets/trial_welcome_dialog.dart';

const _kSubscriptionRefreshTimeout = Duration(seconds: 10);
const _kAppStoreRestoreTimeout = Duration(seconds: 16);
const _kTrialGrantTimeout = Duration(seconds: 20);

/// Whether the account has a running plan, as `get-subscription` counts it.
bool _hasRunningPlan(Subscription? subscription) => SubscriptionDetails(
  subscription: subscription,
  invoices: const [],
).hasActiveSubscription;

/// Finds an App Store purchase the server does not have as active yet, also one
/// shared through Family Sharing. True once the server confirmed it.
Future<bool> _restoreAppStoreSubscription(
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
            .read(subscriptionNotifierProvider.notifier)
            .refresh()
            .timeout(_kSubscriptionRefreshTimeout);
      },
      hasActiveSubscription: () =>
          isSameAccount() &&
          _hasRunningPlan(
            container.read(subscriptionNotifierProvider).valueOrNull,
          ),
      restoreError: () => isSameAccount()
          ? container.read(iapControllerProvider).valueOrNull?.lastError ?? ''
          : 'Signed out',
    );
  } catch (_) {
    return false;
  }
}

/// Enrols an account without any subscription record in the starting trial.
/// True when the account has a record in the end, false when it has none or
/// that is unknown.
///
/// [shouldRestorePurchases] is for accounts that may have bought before: a
/// purchase they already made comes before a trial.
Future<bool> ensurePostAuthTrial(
  ProviderContainer container, {
  bool shouldRestorePurchases = false,
}) async {
  final userId = container.read(authProvider).uid;
  if (userId.isEmpty) return false;

  // The account's record: AsyncData once the server answered, null in it when
  // the account has none.
  final record = container.listen(subscriptionNotifierProvider, (_, _) {});
  Future<void> ask() => container
      .read(subscriptionNotifierProvider.notifier)
      .refresh()
      .timeout(_kSubscriptionRefreshTimeout, onTimeout: () {});
  bool isSameAccount() => container.read(authProvider).uid == userId;

  try {
    await ask();
    if (_hasRunningPlan(record.read().valueOrNull)) return true;
    if (shouldRestorePurchases &&
        await _restoreAppStoreSubscription(container, userId)) {
      return true;
    }
    final known = record.read();
    if (!isSameAccount() || known is! AsyncData) return false;
    if (known.value != null) return true;

    try {
      await container
          .read(subscriptionManagementProvider.notifier)
          .grantPaywallReturnTrial()
          .timeout(_kTrialGrantTimeout);
    } catch (_) {
      // It may have worked all the same: the record tells.
    }
    await ask();
    if (!isSameAccount() || record.read().valueOrNull == null) return false;
    await container
        .read(sharedPreferencesProvider)
        .setBool(trialWelcomePendingKey(userId), true);
    return true;
  } catch (_) {
    return false;
  } finally {
    record.close();
  }
}
