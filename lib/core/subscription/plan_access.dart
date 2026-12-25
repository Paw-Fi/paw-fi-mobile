import 'package:moneko/features/subscription/data/models/subscription.dart';

bool isSubscriptionPlanPubliclySelectable(String planId) {
  return planId.toLowerCase().trim() != 'premium';
}

bool hasExpiredSubscriptionAccess(Subscription? subscription) {
  if (subscription == null || subscription.isFreePlan) return false;

  final plan = subscription.plan?.toLowerCase().trim();
  final status = subscription.status?.toLowerCase().trim();
  if (plan == 'lifetime' && status == 'active') return false;
  if (status != 'trialing' && status != 'active' && status != 'past_due') {
    return false;
  }

  final currentPeriodEnd = subscription.currentPeriodEnd;
  return currentPeriodEnd == null || !currentPeriodEnd.isAfter(DateTime.now());
}

/// Access gate for Plus features. Valid trialing users are included; free or expired users are blocked.
bool hasPremiumFeatureAccess(Subscription? subscription) {
  if (subscription == null || !(subscription.isSubscribed)) return false;
  return true;
}
