import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';

void main() {
  group('Subscription - Model Creation', () {
    test('creates subscription with all required fields', () {
      final now = DateTime(2024, 1, 1);
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        createdAt: now,
      );

      expect(subscription.id, 'sub_1');
      expect(subscription.userId, 'user_1');
      expect(subscription.createdAt, now);
      expect(subscription.stripeSubscriptionId, null);
      expect(subscription.plan, null);
      expect(subscription.status, null);
      expect(subscription.isSystemGrantedTrial, false);
    });

    test('creates subscription with all optional fields', () {
      final now = DateTime(2024, 1, 1);
      final periodEnd = DateTime(2024, 2, 1);
      final nextPayment = DateTime(2024, 2, 1);

      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        stripeSubscriptionId: 'stripe_sub_123',
        stripeCustomerId: 'cus_123',
        plan: 'premium',
        status: 'active',
        currentPeriodEnd: periodEnd,
        nextPaymentDate: nextPayment,
        cancelAtPeriodEnd: false,
        boundToUserId: 'user_2',
        boundToHouseholdId: 'hh_1',
        createdAt: now,
        updatedAt: now,
      );

      expect(subscription.stripeSubscriptionId, 'stripe_sub_123');
      expect(subscription.stripeCustomerId, 'cus_123');
      expect(subscription.plan, 'premium');
      expect(subscription.status, 'active');
      expect(subscription.currentPeriodEnd, periodEnd);
      expect(subscription.nextPaymentDate, nextPayment);
      expect(subscription.cancelAtPeriodEnd, false);
      expect(subscription.boundToUserId, 'user_2');
      expect(subscription.boundToHouseholdId, 'hh_1');
    });
  });

  group('Subscription - JSON Serialization', () {
    test('fromJson parses subscription correctly', () {
      final json = {
        'id': 'sub_1',
        'user_id': 'user_1',
        'stripe_subscription_id': 'stripe_sub_123',
        'stripe_customer_id': 'cus_123',
        'plan': 'premium',
        'status': 'active',
        'current_period_end': '2024-02-01T00:00:00.000Z',
        'next_payment_date': '2024-02-01T00:00:00.000Z',
        'cancel_at_period_end': false,
        'bound_to_user_id': 'user_2',
        'bound_to_household_id': 'hh_1',
        'is_system_granted_trial': true,
        'created_at': '2024-01-01T00:00:00.000Z',
        'updated_at': '2024-01-01T00:00:00.000Z',
      };

      final subscription = Subscription.fromJson(json);

      expect(subscription.id, 'sub_1');
      expect(subscription.userId, 'user_1');
      expect(subscription.stripeSubscriptionId, 'stripe_sub_123');
      expect(subscription.plan, 'premium');
      expect(subscription.status, 'active');
      expect(subscription.currentPeriodEnd, DateTime.utc(2024, 2, 1));
      expect(subscription.nextPaymentDate, DateTime.utc(2024, 2, 1));
      expect(subscription.cancelAtPeriodEnd, false);
      expect(subscription.isSystemGrantedTrial, true);
    });

    test('fromJson handles null optional fields', () {
      final json = {
        'id': 'sub_1',
        'user_id': 'user_1',
        'created_at': '2024-01-01T00:00:00.000Z',
      };

      final subscription = Subscription.fromJson(json);

      expect(subscription.stripeSubscriptionId, null);
      expect(subscription.plan, null);
      expect(subscription.status, null);
      expect(subscription.currentPeriodEnd, null);
      expect(subscription.nextPaymentDate, null);
      expect(subscription.cancelAtPeriodEnd, null);
      expect(subscription.updatedAt, null);
      expect(subscription.isSystemGrantedTrial, false);
    });

    test(
        'classifies the exact legacy automatic trial when the server flag is omitted',
        () {
      final subscription = Subscription.fromJson({
        'id': 'sub_1',
        'user_id': 'user_1',
        'provider': 'stripe',
        'plan': 'plus',
        'status': 'trialing',
        'stripe_subscription_id': null,
        'stripe_customer_id': null,
        'store_product_id': null,
        'bound_to_user_id': null,
        'bound_to_household_id': null,
        'created_at': '2024-01-01T00:00:00.000Z',
      });

      expect(subscription.isSystemGrantedTrial, true);
      expect(subscription.isActiveStripeManagedSubscription, false);
    });

    test('keeps an explicit server false fail-closed', () {
      final subscription = Subscription.fromJson({
        'id': 'sub_1',
        'user_id': 'user_1',
        'provider': 'stripe',
        'plan': 'plus',
        'status': 'trialing',
        'current_period_end': '2030-01-08T00:00:00.000Z',
        'is_system_granted_trial': false,
        'stripe_subscription_id': null,
        'stripe_customer_id': null,
        'store_product_id': null,
        'bound_to_user_id': null,
        'bound_to_household_id': null,
        'created_at': '2024-01-01T00:00:00.000Z',
      });

      expect(subscription.isSystemGrantedTrial, false);
      expect(subscription.isActiveStripeManagedSubscription, true);
    });

    test('fromJson handles invalid date strings gracefully', () {
      final json = {
        'id': 'sub_1',
        'user_id': 'user_1',
        'current_period_end': 'invalid-date',
        'created_at': '2024-01-01T00:00:00.000Z',
      };

      final subscription = Subscription.fromJson(json);

      expect(subscription.currentPeriodEnd, null);
    });

    test('fromJson defaults createdAt to now if invalid', () {
      final json = {
        'id': 'sub_1',
        'user_id': 'user_1',
        'created_at': 'invalid-date',
      };

      final subscription = Subscription.fromJson(json);

      expect(subscription.createdAt, isNotNull);
      expect(
          subscription.createdAt
              .isBefore(DateTime.now().add(const Duration(seconds: 1))),
          true);
    });

    test('toJson serializes subscription correctly', () {
      final now = DateTime(2024, 1, 1);
      final periodEnd = DateTime(2024, 2, 1);

      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        stripeSubscriptionId: 'stripe_sub_123',
        stripeCustomerId: 'cus_123',
        plan: 'premium',
        status: 'active',
        currentPeriodEnd: periodEnd,
        nextPaymentDate: periodEnd,
        cancelAtPeriodEnd: false,
        boundToUserId: 'user_2',
        boundToHouseholdId: 'hh_1',
        createdAt: now,
        updatedAt: now,
      );

      final json = subscription.toJson();

      expect(json['id'], 'sub_1');
      expect(json['user_id'], 'user_1');
      expect(json['stripe_subscription_id'], 'stripe_sub_123');
      expect(json['plan'], 'premium');
      expect(json['status'], 'active');
      expect(json['current_period_end'], '2024-02-01T00:00:00.000');
      expect(json['cancel_at_period_end'], false);
      expect(json['is_system_granted_trial'], false);
    });
  });

  group('Subscription - Stripe purchase guard', () {
    test('allows App Store checkout for the verified system-granted trial', () {
      final now = DateTime.now();
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'stripe',
        plan: 'plus',
        status: 'trialing',
        currentPeriodEnd: now.add(const Duration(days: 7)),
        isSystemGrantedTrial: true,
        createdAt: now,
      );

      expect(subscription.isSystemGrantedTrial, true);
      expect(subscription.isActiveStripeManagedSubscription, false);
    });

    test('blocks a genuine Stripe trial', () {
      final now = DateTime.now();
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'stripe',
        plan: 'plus',
        status: 'trialing',
        stripeSubscriptionId: 'sub_paid',
        stripeCustomerId: 'cus_paid',
        currentPeriodEnd: now.add(const Duration(days: 7)),
        isSystemGrantedTrial: false,
        createdAt: now,
      );

      expect(subscription.isSystemGrantedTrial, false);
      expect(subscription.isActiveStripeManagedSubscription, true);
    });

    test('blocks an unclassified Stripe trial', () {
      final now = DateTime.now();
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'stripe',
        plan: 'plus',
        status: 'trialing',
        currentPeriodEnd: now.add(const Duration(days: 7)),
        createdAt: now,
      );

      expect(subscription.isSystemGrantedTrial, false);
      expect(subscription.isActiveStripeManagedSubscription, true);
    });

    test('does not exempt household-bound access', () {
      final now = DateTime.now();
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'stripe',
        plan: 'plus',
        status: 'trialing',
        boundToUserId: 'owner_1',
        boundToHouseholdId: 'household_1',
        currentPeriodEnd: now.add(const Duration(days: 7)),
        isSystemGrantedTrial: false,
        createdAt: now,
      );

      expect(subscription.isSystemGrantedTrial, false);
      expect(subscription.isActiveStripeManagedSubscription, true);
    });

    test('a shared plan that has ended does not stand in the way', () {
      // The trial of the Space's owner ended without a notice: the member's
      // copy of it stays, still bound.
      bool blocks(Duration untilEnd) => Subscription(
            id: 'sub_1',
            userId: 'user_1',
            provider: 'stripe',
            plan: 'plus',
            status: 'trialing',
            boundToUserId: 'owner_1',
            boundToHouseholdId: 'household_1',
            currentPeriodEnd: DateTime.now().add(untilEnd),
            createdAt: DateTime.now(),
          ).isActiveStripeManagedSubscription;

      expect(blocks(const Duration(days: -1)), false);
      expect(blocks(const Duration(days: 1)), true);
    });

    test('blocks exactly what the server refuses after Apple charged', () {
      bool blocks(String plan, String status) => Subscription(
            id: 'sub_1',
            userId: 'user_1',
            provider: 'stripe',
            plan: plan,
            status: status,
            stripeSubscriptionId: 'sub_old',
            // A renewal or trial end Stripe has not told us about yet.
            currentPeriodEnd: DateTime.now().subtract(const Duration(days: 1)),
            createdAt: DateTime.now(),
          ).isActiveStripeManagedSubscription;

      for (final status in ['active', 'trialing', 'past_due']) {
        expect(blocks('plus', status), true, reason: status);
      }
      for (final status in ['paused', 'canceled', 'unpaid', 'incomplete']) {
        expect(blocks('plus', status), false, reason: status);
      }
      expect(blocks('free', 'active'), false);
    });
  });

  group('Subscription - App Store purchase confirmation', () {
    test('confirms the matching active App Store product', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'app_store',
        storeProductId: 'yearly',
        plan: 'plus',
        status: 'active',
        currentPeriodEnd: DateTime.now().add(const Duration(days: 30)),
        createdAt: DateTime.now(),
      );

      expect(subscription.confirmsAppStorePurchase('yearly'), true);
    });

    test('rejects an unchanged automatic trial', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'stripe',
        plan: 'plus',
        status: 'trialing',
        currentPeriodEnd: DateTime.now().add(const Duration(days: 7)),
        isSystemGrantedTrial: true,
        createdAt: DateTime.now(),
      );

      expect(subscription.confirmsAppStorePurchase('yearly'), false);
    });

    test('rejects a different App Store product', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'app_store',
        storeProductId: 'monthly',
        plan: 'plus',
        status: 'active',
        currentPeriodEnd: DateTime.now().add(const Duration(days: 30)),
        createdAt: DateTime.now(),
      );

      expect(subscription.confirmsAppStorePurchase('yearly'), false);
    });

    test('rejects an expired matching App Store product', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'app_store',
        storeProductId: 'yearly',
        plan: 'plus',
        status: 'active',
        currentPeriodEnd: DateTime.now().subtract(const Duration(minutes: 1)),
        createdAt: DateTime.now(),
      );

      expect(subscription.confirmsAppStorePurchase('yearly'), false);
    });
  });

  group('Subscription - provider detection', () {
    test('treats App Store ownership metadata as IAP when provider is missing',
        () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'plus',
        status: 'active',
        billingInterval: 'monthly',
        appStoreInAppOwnershipType: 'FAMILY_SHARED',
        createdAt: DateTime(2024, 1, 1),
      );

      expect(subscription.isIap, true);
    });

    test('treats family shared App Store ownership as family sharing', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'plus',
        status: 'active',
        billingInterval: 'monthly',
        appStoreInAppOwnershipType: 'FAMILY_SHARED',
        createdAt: DateTime(2024, 1, 1),
      );

      expect(subscription.isAppStoreFamilyShared, true);
    });
  });

  group('Subscription - isSubscribed Logic', () {
    // Mirrors backend `user_has_plus_entitlement` / `hasPlusEntitlement`: a
    // missing or free plan is never Plus, whatever the status.
    for (final plan in [null, 'free']) {
      for (final status in ['trialing', 'active', 'past_due']) {
        test('returns false for $status with plan $plan', () {
          final now = DateTime.now();
          final subscription = Subscription(
            id: 'sub_1',
            userId: 'user_1',
            plan: plan,
            status: status,
            currentPeriodEnd: now.add(const Duration(days: 14)),
            createdAt: now,
          );

          expect(subscription.isSubscribed, false);
        });
      }
    }

    test('returns true for a lifetime plan in a valid past_due window', () {
      final now = DateTime.now();
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'lifetime',
        status: 'past_due',
        currentPeriodEnd: now.add(const Duration(days: 1)),
        createdAt: now,
      );

      expect(subscription.isSubscribed, true);
    });

    test('returns false for canceled status', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'premium',
        status: 'canceled',
        stripeSubscriptionId: 'stripe_sub_123',
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, false);
    });

    test('returns true for lifetime plan with active status', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'lifetime',
        status: 'active',
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, true);
    });

    test('returns false for lifetime plan without active status', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'lifetime',
        status: 'pending',
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, false);
    });

    test('returns true for trialing status', () {
      final now = DateTime.now();
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'premium',
        status: 'trialing',
        currentPeriodEnd: now.add(const Duration(days: 14)),
        createdAt: now,
      );

      expect(subscription.isSubscribed, true);
    });

    test('returns true for active status with household binding', () {
      final now = DateTime.now();
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'family',
        status: 'active',
        boundToUserId: 'user_2',
        currentPeriodEnd: now.add(const Duration(days: 30)),
        createdAt: now,
      );

      expect(subscription.isSubscribed, true);
    });

    test('returns true for active status with stripe subscription', () {
      final now = DateTime.now();
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'premium',
        status: 'active',
        stripeSubscriptionId: 'stripe_sub_123',
        currentPeriodEnd: now.add(const Duration(days: 30)),
        createdAt: now,
      );

      expect(subscription.isSubscribed, true);
    });

    test('returns false for active status with free plan', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'free',
        status: 'active',
        stripeSubscriptionId: 'stripe_sub_123',
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, false);
    });

    test(
        'returns false for active status without stripe subscription or binding',
        () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'premium',
        status: 'active',
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, false);
    });

    test('returns false for null status', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'premium',
        stripeSubscriptionId: 'stripe_sub_123',
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, false);
    });

    test('returns false for pending status', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'premium',
        status: 'pending',
        stripeSubscriptionId: 'stripe_sub_123',
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, false);
    });

    test('returns false for incomplete status', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'premium',
        status: 'incomplete',
        stripeSubscriptionId: 'stripe_sub_123',
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, false);
    });
  });

  group('Subscription - isFreePlan', () {
    test('returns true for free plan', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'free',
        createdAt: DateTime.now(),
      );

      expect(subscription.isFreePlan, true);
    });

    test('returns true for null plan', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        createdAt: DateTime.now(),
      );

      expect(subscription.isFreePlan, true);
    });

    test('returns false for premium plan', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'premium',
        createdAt: DateTime.now(),
      );

      expect(subscription.isFreePlan, false);
    });

    test('returns false for lifetime plan', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'lifetime',
        createdAt: DateTime.now(),
      );

      expect(subscription.isFreePlan, false);
    });
  });

  group('Subscription - Edge Cases', () {
    test('handles subscription with expired period', () {
      final pastDate = DateTime(2023, 1, 1);
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'premium',
        status: 'active',
        stripeSubscriptionId: 'stripe_sub_123',
        currentPeriodEnd: pastDate,
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, false);
      expect(subscription.currentPeriodEnd!.isBefore(DateTime.now()), true);
    });

    test('handles subscription with future period', () {
      final now = DateTime.now();
      final futureDate = now.add(const Duration(days: 365));
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'premium',
        status: 'active',
        stripeSubscriptionId: 'stripe_sub_123',
        currentPeriodEnd: futureDate,
        nextPaymentDate: futureDate,
        createdAt: now,
      );

      expect(subscription.isSubscribed, true);
      expect(subscription.currentPeriodEnd!.isAfter(now), true);
    });

    test('handles subscription with cancelAtPeriodEnd true', () {
      final now = DateTime.now();
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'premium',
        status: 'active',
        stripeSubscriptionId: 'stripe_sub_123',
        cancelAtPeriodEnd: true,
        currentPeriodEnd: now.add(const Duration(days: 30)),
        createdAt: now,
      );

      expect(subscription.isSubscribed, true);
      expect(subscription.cancelAtPeriodEnd, true);
    });

    test('handles household-bound subscription', () {
      final now = DateTime.now();
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'family',
        status: 'active',
        boundToUserId: 'owner_user',
        boundToHouseholdId: 'hh_1',
        currentPeriodEnd: now.add(const Duration(days: 30)),
        createdAt: now,
      );

      expect(subscription.isSubscribed, true);
      expect(subscription.boundToHouseholdId, 'hh_1');
    });

    test('handles subscription with all null optional fields', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, false);
      expect(subscription.isFreePlan, true);
      expect(subscription.stripeSubscriptionId, null);
      expect(subscription.status, null);
    });
  });

  group('Subscription - Subscription Logic Scenarios', () {
    test('Case 1: No subscription (free user)', () {
      // This would be represented by null in the provider
      // but if a row exists with no stripe_subscription_id
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'free',
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, false);
      expect(subscription.isFreePlan, true);
    });

    test('Case 2: Active paid subscription', () {
      final now = DateTime.now();
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'premium',
        status: 'active',
        stripeSubscriptionId: 'stripe_sub_123',
        currentPeriodEnd: now.add(const Duration(days: 30)),
        createdAt: now,
      );

      expect(subscription.isSubscribed, true);
      expect(subscription.isFreePlan, false);
    });

    test('Case 3: Lifetime subscription', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'lifetime',
        status: 'active',
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, true);
      expect(subscription.isFreePlan, false);
    });

    test('Case 4: Trial period', () {
      final now = DateTime.now();
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'premium',
        status: 'trialing',
        stripeSubscriptionId: 'stripe_sub_123',
        currentPeriodEnd: now.add(const Duration(days: 14)),
        createdAt: now,
      );

      expect(subscription.isSubscribed, true);
      expect(subscription.isFreePlan, false);
    });

    test('Case 5: Household member with shared access', () {
      final now = DateTime.now();
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'family',
        status: 'active',
        boundToUserId: 'owner_user',
        boundToHouseholdId: 'hh_1',
        currentPeriodEnd: now.add(const Duration(days: 30)),
        createdAt: now,
      );

      expect(subscription.isSubscribed, true);
    });

    test('Case 6: Cancelled subscription', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'premium',
        status: 'canceled',
        stripeSubscriptionId: 'stripe_sub_123',
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, false);
    });

    test('Case 7: Subscription set to cancel at period end', () {
      final now = DateTime.now();
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        plan: 'premium',
        status: 'active',
        stripeSubscriptionId: 'stripe_sub_123',
        cancelAtPeriodEnd: true,
        currentPeriodEnd: now.add(const Duration(days: 30)),
        createdAt: now,
      );

      // Still subscribed until period ends
      expect(subscription.isSubscribed, true);
      expect(subscription.cancelAtPeriodEnd, true);
    });
  });

  group('Subscription - IAP (In-App Purchase) Logic', () {
    test(
        'App Store subscription with active status and valid expiry returns true',
        () {
      final now = DateTime.now();
      final futureDate = now.add(const Duration(days: 30));

      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'app_store',
        plan: 'monthly',
        status: 'active',
        currentPeriodEnd: futureDate,
        createdAt: now,
      );

      expect(subscription.isSubscribed, true);
      expect(subscription.isIap, true);
    });

    test(
        'Play Store subscription with active status and valid expiry returns true',
        () {
      final now = DateTime.now();
      final futureDate = now.add(const Duration(days: 365));

      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'play_store',
        plan: 'yearly',
        status: 'active',
        currentPeriodEnd: futureDate,
        createdAt: now,
      );

      expect(subscription.isSubscribed, true);
      expect(subscription.isIap, true);
    });

    test('App Store subscription with expired date returns false', () {
      final now = DateTime.now();
      final pastDate = now.subtract(const Duration(days: 1));

      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'app_store',
        plan: 'monthly',
        status: 'active',
        currentPeriodEnd: pastDate,
        createdAt: now,
      );

      expect(subscription.isSubscribed, false);
    });

    test('App Store lifetime subscription with active status returns true', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'app_store',
        plan: 'lifetime',
        status: 'active',
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, true);
      expect(subscription.isIap, true);
    });

    test(
        'App Store subscription without currentPeriodEnd (non-lifetime) returns false (fail-safe)',
        () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'app_store',
        plan: 'monthly',
        status: 'active',
        currentPeriodEnd:
            null, // Missing expiry date - should fail-safe to false
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, false);
    });

    test(
        'Play Store subscription without currentPeriodEnd (non-lifetime) returns false (fail-safe)',
        () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'play_store',
        plan: 'yearly',
        status: 'active',
        currentPeriodEnd:
            null, // Missing expiry date - should fail-safe to false
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, false);
    });

    test('App Store subscription with canceled status returns false', () {
      final futureDate = DateTime.now().add(const Duration(days: 30));

      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'app_store',
        plan: 'monthly',
        status: 'canceled',
        currentPeriodEnd: futureDate,
        createdAt: DateTime.now(),
      );

      expect(subscription.isSubscribed, false);
    });

    test(
        'App Store subscription in billing grace period returns true until grace expiry',
        () {
      final now = DateTime.now();
      final graceExpiry = now.add(const Duration(days: 3));

      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'app_store',
        plan: 'yearly',
        status: 'past_due',
        currentPeriodEnd: graceExpiry,
        createdAt: now,
      );

      expect(subscription.isSubscribed, true);
    });

    test('isIap returns true for app_store provider', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'app_store',
        createdAt: DateTime.now(),
      );

      expect(subscription.isIap, true);
    });

    test('isIap returns true for play_store provider', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'play_store',
        createdAt: DateTime.now(),
      );

      expect(subscription.isIap, true);
    });

    test('isIap returns false for stripe provider', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'stripe',
        createdAt: DateTime.now(),
      );

      expect(subscription.isIap, false);
    });

    test('isIap returns false for null provider', () {
      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        createdAt: DateTime.now(),
      );

      expect(subscription.isIap, false);
    });

    test('App Store subscription edge case: expiry exactly now', () {
      final now = DateTime.now();

      final subscription = Subscription(
        id: 'sub_1',
        userId: 'user_1',
        provider: 'app_store',
        plan: 'monthly',
        status: 'active',
        currentPeriodEnd: now,
        createdAt: now,
      );

      // Should return false because isAfter(now) is false when times are equal
      expect(subscription.isSubscribed, false);
    });
  });
}
