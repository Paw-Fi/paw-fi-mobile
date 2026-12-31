import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/data/models/subscription_details.dart';
import 'package:moneko/l10n/app_localizations_en.dart';

void main() {
  final l10n = AppLocalizationsEn();

  SubscriptionDetails details({
    String? plan = 'plus',
    String? status = 'active',
    DateTime? currentPeriodEnd,
    DateTime? commitmentEnd,
    bool? cancelAtPeriodEnd,
    int? daysUntilNextPayment,
    bool withSubscription = true,
  }) {
    return SubscriptionDetails(
      subscription: withSubscription
          ? Subscription(
              id: 'sub-1',
              userId: 'user-1',
              plan: plan,
              status: status,
              currentPeriodEnd: currentPeriodEnd,
              commitmentEnd: commitmentEnd,
              cancelAtPeriodEnd: cancelAtPeriodEnd,
              createdAt: DateTime.utc(2026, 1, 1),
            )
          : null,
      daysUntilNextPayment: daysUntilNextPayment,
    );
  }

  group('SubscriptionDetails.fromJson', () {
    test('reads the plan out of a complete get-subscription payload', () {
      final parsed = SubscriptionDetails.fromJson({
        'subscription': {
          'id': 'sub-9',
          'user_id': 'user-9',
          'plan': 'yearly',
          'status': 'trialing',
          'current_period_end': '2027-01-01T00:00:00Z',
        },
        // An older server still sends what the app doesn't show.
        'features': [
          {'name': 'ai_insights', 'description': 'AI', 'enabled': true},
        ],
        'payment_method': {'id': 'pm_1', 'brand': 'visa', 'last4': '4242'},
        'invoices': [
          {'id': 'in_1', 'amount_paid': 49, 'currency': 'eur'},
        ],
        'days_until_next_payment': 17,
      });

      expect(parsed.subscription?.id, 'sub-9');
      expect(parsed.subscription?.currentPeriodEnd, DateTime.utc(2027, 1, 1));
      expect(parsed.hasActiveSubscription, isTrue);
      expect(parsed.daysUntilNextPayment, 17);
    });

    test('an empty payload is a free plan', () {
      final parsed = SubscriptionDetails.fromJson(const {});

      expect(parsed.subscription, isNull);
      expect(parsed.daysUntilNextPayment, isNull);
      expect(parsed.planDisplayName(l10n), l10n.free);
      expect(parsed.hasActiveSubscription, isFalse);
      expect(parsed.isLifetime, isFalse);
      expect(parsed.renewalInfo(l10n), isNull);
    });
  });

  group('entitlement flags', () {
    test('free or missing plans never grant an active subscription', () {
      for (final candidate in [
        details(withSubscription: false),
        details(plan: null),
        details(plan: 'FREE', status: 'active'),
        details(plan: 'free', status: 'trialing'),
      ]) {
        expect(candidate.hasActiveSubscription, isFalse);
      }
    });

    test('paid plans grant access only while active or trialing', () {
      expect(details(status: 'ACTIVE').hasActiveSubscription, isTrue);
      expect(details(status: 'Trialing').hasActiveSubscription, isTrue);
      expect(details(status: 'canceled').hasActiveSubscription, isFalse);
      expect(details(status: 'past_due').hasActiveSubscription, isFalse);
      expect(details(status: null).hasActiveSubscription, isFalse);
      expect(details(status: 'incomplete').hasActiveSubscription, isFalse);
    });

    test('lifetime is recognized in any spelling', () {
      expect(details(plan: 'Lifetime').isLifetime, isTrue);
      expect(details(plan: 'plus').isLifetime, isFalse);
    });
  });

  group('planDisplayName', () {
    test('maps each known plan to its localized label', () {
      expect(details(plan: null).planDisplayName(l10n), l10n.free);
      expect(details(plan: 'Free').planDisplayName(l10n), l10n.free);
      expect(details(plan: 'LIFETIME').planDisplayName(l10n), l10n.lifetime);
      expect(details(plan: 'plus').planDisplayName(l10n), l10n.plus);
      expect(details(plan: 'premium').planDisplayName(l10n), l10n.premium);
      expect(details(plan: 'monthly').planDisplayName(l10n), l10n.plusMonthly);
      expect(details(plan: 'yearly').planDisplayName(l10n), l10n.plusYearly);
    });

    test('shows an unrecognized plan identifier in upper case', () {
      expect(details(plan: 'family').planDisplayName(l10n), 'FAMILY');
    });
  });

  group('renewalInfo', () {
    test('lifetime and missing subscriptions have no renewal line', () {
      expect(
        details(plan: 'lifetime', daysUntilNextPayment: 10).renewalInfo(l10n),
        isNull,
      );
      expect(details(withSubscription: false).renewalInfo(l10n), isNull);
    });

    test('a running trial counts the remaining day inclusively', () {
      final trialEnd = DateTime.now().add(const Duration(days: 3, hours: 12));
      expect(
        details(
          status: 'trialing',
          currentPeriodEnd: trialEnd,
        ).renewalInfo(l10n),
        l10n.trialEndsInDays(4),
      );
    });

    test('a trial that ended days ago reports that it ended', () {
      final trialEnd = DateTime.now().subtract(const Duration(days: 3));
      expect(
        details(
          status: 'trialing',
          currentPeriodEnd: trialEnd,
        ).renewalInfo(l10n),
        l10n.trialEnded,
      );
    });

    test('a trial without an end date never claims a renewal', () {
      expect(
        details(status: 'trialing', daysUntilNextPayment: 5).renewalInfo(l10n),
        isNull,
      );
    });

    test('scheduled cancellation that already passed reports ended', () {
      expect(
        details(
          cancelAtPeriodEnd: true,
          currentPeriodEnd: DateTime.now().subtract(const Duration(days: 2)),
          daysUntilNextPayment: 9,
        ).renewalInfo(l10n),
        l10n.subscriptionEnded,
      );
    });

    test('active renewal reports days until the next payment', () {
      expect(
        details(daysUntilNextPayment: 12).renewalInfo(l10n),
        l10n.renewsInDays(12),
      );
      expect(
        details(
          cancelAtPeriodEnd: false,
          daysUntilNextPayment: 1,
        ).renewalInfo(l10n),
        l10n.renewsInDays(1),
      );
    });

    test('zero, negative or missing renewal days show no renewal line', () {
      expect(details(daysUntilNextPayment: 0).renewalInfo(l10n), isNull);
      expect(details(daysUntilNextPayment: -3).renewalInfo(l10n), isNull);
      expect(details().renewalInfo(l10n), isNull);
    });

    test('canceled subscriptions show remaining access, then ended', () {
      final end = DateTime.now().add(const Duration(days: 6, hours: 1));
      expect(
        details(status: 'canceled', currentPeriodEnd: end).renewalInfo(l10n),
        l10n.accessEndsInDays(7),
      );
      expect(
        details(
          status: 'canceled',
          currentPeriodEnd: DateTime.now().subtract(const Duration(days: 1)),
        ).renewalInfo(l10n),
        l10n.subscriptionEnded,
      );
      expect(details(status: 'canceled').renewalInfo(l10n), isNull);
    });

    test('past-due subscriptions have no renewal line', () {
      expect(
        details(
          status: 'past_due',
          currentPeriodEnd: DateTime.now().add(const Duration(days: 4)),
          daysUntilNextPayment: 4,
        ).renewalInfo(l10n),
        isNull,
      );
    });
  });
}
