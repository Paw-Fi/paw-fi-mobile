import 'package:moneko/core/core.dart';

class Subscription {
  final String id;
  final String userId;
  final String? stripeSubscriptionId;
  final String? stripeCustomerId;
  final String? provider; // stripe | app_store | play_store
  final String? storeProductId;
  final String? appStoreInAppOwnershipType;
  final String? plan;
  final String? status;
  final DateTime? currentPeriodEnd;
  final DateTime? nextPaymentDate;
  final bool? cancelAtPeriodEnd;
  final String? boundToUserId;
  final String? boundToHouseholdId;
  final String? billingInterval; // Added field
  final String? paymentInterval;
  final int? commitmentMonths;
  final DateTime? commitmentEnd;
  final bool isSystemGrantedTrial;
  final DateTime createdAt;
  final DateTime? updatedAt;

  Subscription({
    required this.id,
    required this.userId,
    this.stripeSubscriptionId,
    this.stripeCustomerId,
    this.provider,
    this.storeProductId,
    this.appStoreInAppOwnershipType,
    this.plan,
    this.status,
    this.currentPeriodEnd,
    this.nextPaymentDate,
    this.cancelAtPeriodEnd,
    this.boundToUserId,
    this.boundToHouseholdId,
    this.billingInterval, // Added param
    this.paymentInterval,
    this.commitmentMonths,
    this.commitmentEnd,
    this.isSystemGrantedTrial = false,
    required this.createdAt,
    this.updatedAt,
  });

  factory Subscription.fromJson(Map<String, dynamic> json) {
    return Subscription(
      id: json['id']?.toString() ?? '',
      userId: json['user_id']?.toString() ?? '',
      stripeSubscriptionId: json['stripe_subscription_id'] as String?,
      stripeCustomerId: json['stripe_customer_id'] as String?,
      provider: json['provider'] as String?,
      storeProductId: json['store_product_id'] as String?,
      appStoreInAppOwnershipType:
          json['app_store_in_app_ownership_type'] as String?,
      plan: json['plan'] as String?,
      status: json['status'] as String?,
      currentPeriodEnd: json['current_period_end'] != null
          ? DateTime.tryParse(json['current_period_end'].toString())
          : null,
      nextPaymentDate: json['next_payment_date'] != null
          ? DateTime.tryParse(json['next_payment_date'].toString())
          : null,
      cancelAtPeriodEnd: json['cancel_at_period_end'] as bool?,
      boundToUserId: json['bound_to_user_id'] as String?,
      boundToHouseholdId: json['bound_to_household_id'] as String?,
      billingInterval: json['billing_interval'] as String?, // Added mapping
      paymentInterval: json['payment_interval'] as String?,
      commitmentMonths: json['commitment_months'] as int?,
      commitmentEnd: json['commitment_end'] != null
          ? DateTime.tryParse(json['commitment_end'].toString())
          : null,
      // `get-subscription` is the authoritative source for this flag. Older
      // deployed Edge Function versions did not include it, however. Preserve
      // the same exact identifier-free trial classification only for those
      // omitted-field responses; an explicit `false` remains fail-closed.
      isSystemGrantedTrial: _isSystemGrantedTrialJson(json),
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
      updatedAt: json['updated_at'] != null
          ? DateTime.tryParse(json['updated_at'].toString())
          : null,
    );
  }

  static bool _isSystemGrantedTrialJson(Map<String, dynamic> json) {
    if (json.containsKey('is_system_granted_trial')) {
      return json['is_system_granted_trial'] == true;
    }

    String normalized(Object? value) => value is String
        ? value.trim().toLowerCase()
        : value?.toString().trim().toLowerCase() ?? '';
    bool hasIdentifier(Object? value) =>
        value is String && value.trim().isNotEmpty;

    return normalized(json['provider']) == 'stripe' &&
        normalized(json['plan']) == 'plus' &&
        normalized(json['status']) == 'trialing' &&
        !hasIdentifier(json['stripe_subscription_id']) &&
        !hasIdentifier(json['stripe_customer_id']) &&
        !hasIdentifier(json['store_product_id']) &&
        !hasIdentifier(json['bound_to_user_id']) &&
        !hasIdentifier(json['bound_to_household_id']);
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'user_id': userId,
      'stripe_subscription_id': stripeSubscriptionId,
      'stripe_customer_id': stripeCustomerId,
      'provider': provider,
      'store_product_id': storeProductId,
      'app_store_in_app_ownership_type': appStoreInAppOwnershipType,
      'plan': plan,
      'status': status,
      'current_period_end': currentPeriodEnd?.toIso8601String(),
      'next_payment_date': nextPaymentDate?.toIso8601String(),
      'cancel_at_period_end': cancelAtPeriodEnd,
      'bound_to_user_id': boundToUserId,
      'bound_to_household_id': boundToHouseholdId,
      'billing_interval': billingInterval, // Added mapping
      'payment_interval': paymentInterval,
      'commitment_months': commitmentMonths,
      'commitment_end': commitmentEnd?.toIso8601String(),
      'is_system_granted_trial': isSystemGrantedTrial,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt?.toIso8601String(),
    };
  }

  /// Plus entitlement, mirroring the backend authority
  /// (`user_has_plus_entitlement` / `hasPlusEntitlement`):
  /// 1. A missing or "free" plan is never entitled, whatever the status.
  /// 2. A lifetime plan with status "active" is entitled.
  /// 3. Status "trialing", "active" or "past_due" is entitled while
  ///    `current_period_end` is in the future.
  /// 4. Everything else (canceled, pending, incomplete, ...) is free.
  bool get isSubscribed {
    final normalizedPlan = plan?.trim().toLowerCase() ?? '';
    final normalizedStatus = status?.trim().toLowerCase() ?? '';
    appLog(
        'Checking isSubscribed: plan=$plan, status=$status, boundTo=$boundToUserId',
        name: 'Subscription');

    if (normalizedPlan.isEmpty || normalizedPlan == 'free') {
      return false;
    }

    if (normalizedPlan == 'lifetime' && normalizedStatus == 'active') {
      return true;
    }

    if (normalizedStatus != 'trialing' &&
        normalizedStatus != 'active' &&
        normalizedStatus != 'past_due') {
      return false;
    }

    final periodEnd = currentPeriodEnd;
    return periodEnd != null && periodEnd.isAfter(DateTime.now());
  }

  /// Whether the server refuses an App Store purchase until this subscription
  /// is canceled. Mirrors `verify-iap-purchase`, which looks at the status and
  /// not at the period end: Apple charges before the server can refuse. The row
  /// of a bound account is a copy of the owner's plan, which counts while it
  /// runs.
  bool get isActiveStripeManagedSubscription {
    return provider?.trim().toLowerCase() == 'stripe' &&
        plan?.trim().toLowerCase() != 'free' &&
        const {'active', 'trialing', 'past_due'}
            .contains(status?.trim().toLowerCase()) &&
        !isSystemGrantedTrial &&
        (boundToUserId == null || isSubscribed);
  }

  bool confirmsAppStorePurchase(String expectedStoreProductId) {
    return provider?.trim().toLowerCase() == 'app_store' &&
        storeProductId?.trim() == expectedStoreProductId.trim() &&
        isSubscribed;
  }

  /// Helper to check if user is on free plan
  bool get isFreePlan => plan == 'free' || plan == null;

  bool get isIap =>
      provider == 'app_store' ||
      provider == 'play_store' ||
      appStoreInAppOwnershipType != null;
  bool get isAppStoreFamilyShared =>
      (provider == null || provider == 'app_store') &&
      appStoreInAppOwnershipType == 'FAMILY_SHARED';
}
