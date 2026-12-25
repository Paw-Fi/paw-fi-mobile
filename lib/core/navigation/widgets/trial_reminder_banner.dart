import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/utils/date_formatter.dart';
import 'package:moneko/core/subscription/plan_access.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_management_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_products_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/iap_controller_provider.dart';
import 'package:moneko/features/subscription/presentation/subscription_checkout_shared.dart';

String _trialReminderDismissedMilestoneKey({
  required String userId,
  required int trialEndMs,
}) =>
    'trial_reminder_banner_dismissed_milestone:$userId:$trialEndMs';

String _expiredSubscriptionBannerDismissedKey(String userId) =>
    'expired_subscription_banner_dismissed:$userId';

int? _computeTrialDaysLeft(DateTime? trialEndAt) {
  if (trialEndAt == null) return null;

  final nowUtc = DateTime.now().toUtc();
  final endUtc = trialEndAt.toUtc();
  if (!endUtc.isAfter(nowUtc)) return null;

  final remaining = endUtc.difference(nowUtc);
  return (remaining.inMilliseconds / Duration.millisecondsPerDay).ceil();
}

int? _trialReminderMilestoneForDaysLeft(int? daysLeft) {
  if (daysLeft == null || daysLeft <= 0) return null;
  if (daysLeft <= 1) return 1;
  if (daysLeft <= 3) return 3;
  if (daysLeft <= 7) return 7;
  return null;
}

class TrialReminderBannerGate extends HookConsumerWidget {
  const TrialReminderBannerGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final previewState = ref.watch(previewModeProvider);
    final auth = ref.watch(authProvider);
    final subscriptionAsync = ref.watch(subscriptionNotifierProvider);
    final subscription = subscriptionAsync.valueOrNull;
    final isSubscriptionResolved =
        subscriptionAsync.hasValue || subscriptionAsync.hasError;
    final subscriptionManagementAsync =
        ref.watch(subscriptionManagementProvider);
    final managedSubscription =
        subscriptionManagementAsync.knownDetails?.subscription;

    final hasPaidAccessFromPrimary = (subscription?.isSubscribed ?? false) &&
        subscription?.status?.toLowerCase() != 'trialing';
    final hasPaidAccessFromManagement =
        (managedSubscription?.isSubscribed ?? false) &&
            managedSubscription?.status?.toLowerCase() != 'trialing';
    final hasConfirmedPaidAccess =
        hasPaidAccessFromPrimary || hasPaidAccessFromManagement;

    final trialSubscription = subscription?.status?.toLowerCase() == 'trialing'
        ? subscription
        : managedSubscription?.status?.toLowerCase() == 'trialing'
            ? managedSubscription
            : null;
    final trialEndsAt = trialSubscription?.currentPeriodEnd;
    final computedTrialDaysLeft = _computeTrialDaysLeft(trialEndsAt);
    final effectiveTrialDaysLeft = computedTrialDaysLeft;
    final trialReminderMilestone =
        _trialReminderMilestoneForDaysLeft(effectiveTrialDaysLeft);

    final trialEndMs = trialEndsAt?.toUtc().millisecondsSinceEpoch;
    final trialReminderDismissKey = auth.uid.isNotEmpty &&
            trialEndMs != null &&
            trialReminderMilestone != null
        ? _trialReminderDismissedMilestoneKey(
            userId: auth.uid,
            trialEndMs: trialEndMs,
          )
        : null;

    final trialReminderDismissedMilestone = useState<int?>(null);
    final hasResolvedTrialReminderVisibility = useState(false);

    useEffect(() {
      var disposed = false;
      hasResolvedTrialReminderVisibility.value = false;

      Future<void> resolveTrialReminderVisibility() async {
        if (trialReminderDismissKey == null || trialReminderMilestone == null) {
          if (disposed) return;
          trialReminderDismissedMilestone.value = null;
          hasResolvedTrialReminderVisibility.value = true;
          return;
        }

        final prefs = ref.read(sharedPreferencesProvider);
        final dismissedMilestone = prefs.getInt(trialReminderDismissKey);

        if (disposed) return;
        trialReminderDismissedMilestone.value = dismissedMilestone;
        hasResolvedTrialReminderVisibility.value = true;
      }

      unawaited(resolveTrialReminderVisibility());
      return () {
        disposed = true;
      };
    }, [trialReminderDismissKey, trialReminderMilestone]);

    useEffect(() {
      final lifecycle = AppLifecycleListener(
        onStateChange: (state) {
          if (state != AppLifecycleState.resumed || auth.uid.isEmpty) return;
          unawaited(ref.read(subscriptionNotifierProvider.notifier).refresh());
          unawaited(
              ref.read(subscriptionManagementProvider.notifier).refresh());
        },
      );
      return lifecycle.dispose;
    }, [auth.uid]);

    final shouldShowTrialReminderBanner = !previewState.isActive &&
        isSubscriptionResolved &&
        !hasConfirmedPaidAccess &&
        effectiveTrialDaysLeft != null &&
        trialReminderMilestone != null &&
        hasResolvedTrialReminderVisibility.value &&
        (trialReminderDismissedMilestone.value == null ||
            trialReminderMilestone < trialReminderDismissedMilestone.value!);

    if (!shouldShowTrialReminderBanner) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: _TrialEndingReminderBanner(
        trialEndsAt: trialEndsAt,
        onManageTap: () {
          unawaited(() async {
            await context.push('/plan-selection?mode=resubscribe');
            if (auth.uid.isEmpty) return;

            Future<void> refreshSubscriptionState() async {
              await ref.read(subscriptionNotifierProvider.notifier).refresh();
              await ref.read(subscriptionManagementProvider.notifier).refresh();
            }

            await refreshSubscriptionState();

            for (var attempt = 0; attempt < 3; attempt++) {
              final primary =
                  ref.read(subscriptionNotifierProvider).valueOrNull;
              final managed = ref
                  .read(subscriptionManagementProvider)
                  .knownDetails
                  ?.subscription;
              final hasPaidAccessFromPrimary =
                  (primary?.isSubscribed ?? false) &&
                      primary?.status?.toLowerCase() != 'trialing';
              final hasPaidAccessFromManagement =
                  (managed?.isSubscribed ?? false) &&
                      managed?.status?.toLowerCase() != 'trialing';

              if (hasPaidAccessFromPrimary || hasPaidAccessFromManagement) {
                break;
              }

              await Future<void>.delayed(const Duration(milliseconds: 800));
              await refreshSubscriptionState();
            }
          }());
        },
        onDismissTap: () {
          if (trialReminderDismissKey == null) {
            return;
          }

          final dismissedMilestone = trialReminderMilestone;
          trialReminderDismissedMilestone.value = dismissedMilestone;
          unawaited(() async {
            final prefs = ref.read(sharedPreferencesProvider);
            await prefs.setInt(
              trialReminderDismissKey,
              dismissedMilestone,
            );
          }());
        },
      ),
    );
  }
}

class ExpiredSubscriptionBannerGate extends HookConsumerWidget {
  const ExpiredSubscriptionBannerGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final previewState = ref.watch(previewModeProvider);
    final auth = ref.watch(authProvider);
    final subscriptionAsync = ref.watch(subscriptionNotifierProvider);
    final subscription = subscriptionAsync.valueOrNull;
    final isSubscriptionResolved =
        subscriptionAsync.hasValue || subscriptionAsync.hasError;
    final subscriptionManagementAsync =
        ref.watch(subscriptionManagementProvider);
    final managedSubscription =
        subscriptionManagementAsync.knownDetails?.subscription;
    final productsAsync = ref.watch(subscriptionProductsProvider);
    final iapStateAsync = ref.watch(iapControllerProvider);

    final expiredSubscription = hasExpiredSubscriptionAccess(subscription)
        ? subscription
        : hasExpiredSubscriptionAccess(managedSubscription)
            ? managedSubscription
            : null;
    final dismissKey = auth.uid.isNotEmpty
        ? _expiredSubscriptionBannerDismissedKey(auth.uid)
        : null;

    final hasDismissed = useState(false);
    final hasResolvedVisibility = useState(false);

    useEffect(() {
      var disposed = false;
      hasResolvedVisibility.value = false;

      Future<void> resolveVisibility() async {
        if (dismissKey == null) {
          if (disposed) return;
          hasDismissed.value = false;
          hasResolvedVisibility.value = true;
          return;
        }

        final prefs = ref.read(sharedPreferencesProvider);
        final dismissed = prefs.getBool(dismissKey) ?? false;

        if (disposed) return;
        hasDismissed.value = dismissed;
        hasResolvedVisibility.value = true;
      }

      unawaited(resolveVisibility());
      return () {
        disposed = true;
      };
    }, [dismissKey]);

    final shouldShowExpiredBanner = !previewState.isActive &&
        isSubscriptionResolved &&
        expiredSubscription != null &&
        dismissKey != null &&
        hasResolvedVisibility.value &&
        !hasDismissed.value;

    useEffect(() {
      final activeDismissKey = dismissKey;
      if (!shouldShowExpiredBanner || activeDismissKey == null) return null;

      unawaited(() async {
        final prefs = ref.read(sharedPreferencesProvider);
        await prefs.setBool(activeDismissKey, true);
      }());
      return null;
    }, [shouldShowExpiredBanner, dismissKey]);

    if (!shouldShowExpiredBanner) {
      return const SizedBox.shrink();
    }
    final visibleDismissKey = dismissKey;

    final useIap = shouldUseAppStoreCheckout(forceStripeCheckout: false);
    final plans = buildPlusPlanOptions(
      context: context,
      useIap: useIap,
      productsAsync: productsAsync,
      iapStateAsync: iapStateAsync,
    );
    final yearlyPlan =
        plans.where((p) => p.billingInterval == 'yearly').firstOrNull;
    final monthlyPrice = yearlyPlan?.priceDisplay;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: _ExpiredSubscriptionBanner(
        monthlyPrice: monthlyPrice,
        onManageTap: () {
          unawaited(() async {
            await context.push('/plan-selection?mode=resubscribe');
            if (auth.uid.isEmpty) return;
            await ref.read(subscriptionNotifierProvider.notifier).refresh();
            await ref.read(subscriptionManagementProvider.notifier).refresh();
          }());
        },
        onDismissTap: () {
          hasDismissed.value = true;
          unawaited(() async {
            final prefs = ref.read(sharedPreferencesProvider);
            await prefs.setBool(visibleDismissKey, true);
          }());
        },
      ),
    );
  }
}

class _TrialEndingReminderBanner extends StatelessWidget {
  const _TrialEndingReminderBanner({
    required this.trialEndsAt,
    required this.onManageTap,
    required this.onDismissTap,
  });

  final DateTime? trialEndsAt;
  final VoidCallback onManageTap;
  final VoidCallback onDismissTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isLargeText = MonekoTextScale.isAtLeast(context, 1.5);
    final formattedDate =
        trialEndsAt != null ? formatLocalizedDate(context, trialEndsAt!) : '';
    final message = context.l10n.trialActiveUntilDate(formattedDate);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      decoration: BoxDecoration(
        color: colorScheme.infoSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colorScheme.infoBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              message,
              maxLines: isLargeText ? null : 2,
              overflow:
                  isLargeText ? TextOverflow.visible : TextOverflow.ellipsis,
              style: TextStyle(
                color: colorScheme.info,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          TextButton(
            onPressed: onManageTap,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 30),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              foregroundColor: colorScheme.info,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
            child: Text(
              context.l10n.viewPlans,
              maxLines: isLargeText ? 2 : 1,
              overflow:
                  isLargeText ? TextOverflow.visible : TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            onPressed: onDismissTap,
            icon: Icon(
              Icons.close,
              size: 18,
              color: colorScheme.mutedForeground,
            ),
            tooltip: context.l10n.dismiss,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _ExpiredSubscriptionBanner extends StatelessWidget {
  const _ExpiredSubscriptionBanner({
    required this.onManageTap,
    required this.onDismissTap,
    this.monthlyPrice,
  });

  final VoidCallback onManageTap;
  final VoidCallback onDismissTap;
  final String? monthlyPrice;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isLargeText = MonekoTextScale.isAtLeast(context, 1.5);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      decoration: BoxDecoration(
        color: colorScheme.warningSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colorScheme.warningBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              context.l10n.expiredPlusBannerMessage(monthlyPrice ?? '…'),
              maxLines: isLargeText ? null : 2,
              overflow:
                  isLargeText ? TextOverflow.visible : TextOverflow.ellipsis,
              style: TextStyle(
                color: colorScheme.warning,
                fontSize: 13,
                height: 1.2,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          TextButton(
            onPressed: onManageTap,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 30),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              foregroundColor: colorScheme.warning,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
            child: Text(
              context.l10n.viewPlans,
              maxLines: isLargeText ? 2 : 1,
              overflow:
                  isLargeText ? TextOverflow.visible : TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            onPressed: onDismissTap,
            icon: Icon(
              Icons.close,
              size: 18,
              color: colorScheme.mutedForeground,
            ),
            tooltip: context.l10n.dismiss,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}
