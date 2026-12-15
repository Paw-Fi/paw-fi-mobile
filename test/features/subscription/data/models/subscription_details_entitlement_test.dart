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
      invoices: const [],
      daysUntilNextPayment: daysUntilNextPayment,
    );
  }

  group('SubscriptionDetails.fromJson', () {
    test('parses a complete get-subscription payload', () {
      final parsed = SubscriptionDetails.fromJson({
        'subscription': {
          'id': 'sub-9',
          'user_id': 'user-9',
          'plan': 'yearly',
          'status': 'trialing',
          'current_period_end': '2027-01-01T00:00:00Z',
        },
        'features': [
          {'name': 'ai_insights', 'description': 'AI', 'enabled': true},
          {'enabled': null},
        ],
        'payment_method': {
          'id': 'pm_1',
          'brand': 'visa',
          'last4': '4242',
          'exp_month': 12,
          'exp_year': 2030,
        },
        'invoices': [
          {
            'id': 'in_1',
            'amount_paid': 49,
            'currency': 'eur',
            'status': 'paid',
            'created': '2026-11-01T10:00:00Z',
            'hosted_invoice_url': 'https://example.test/in_1',
            'pdf': 'https://example.test/in_1.pdf',
          },
        ],
        'days_until_next_payment': 17,
      });

      expect(parsed.subscription?.id, 'sub-9');
      expect(parsed.subscription?.currentPeriodEnd, DateTime.utc(2027, 1, 1));
      expect(parsed.isTrialing, isTrue);
      expect(parsed.hasActiveSubscription, isTrue);
      expect(parsed.features, hasLength(2));
      expect(parsed.features![0].name, 'ai_insights');
      expect(parsed.features![0].description, 'AI');
      expect(parsed.features![0].enabled, isTrue);
      // A malformed feature row fails closed instead of crashing.
      expect(parsed.features![1].name, 'unknownFeature');
      expect(parsed.features![1].enabled, isFalse);
      expect(parsed.paymentMethod?.displayName, 'VISA •••• 4242');
      expect(parsed.paymentMethod?.expMonth, 12);
      expect(parsed.paymentMethod?.expYear, 2030);
      expect(parsed.invoices.single.amountPaid, 49.0);
      expect(parsed.invoices.single.formattedAmount, 'EUR 49.00');
      expect(parsed.invoices.single.created, DateTime.utc(2026, 11, 1, 10));
      expect(parsed.invoices.single.pdf, 'https://example.test/in_1.pdf');
      expect(parsed.daysUntilNextPayment, 17);
    });

    test('an empty payload is a free plan with no invoices', () {
      final parsed = SubscriptionDetails.fromJson(const {});

      expect(parsed.subscription, isNull);
      expect(parsed.features, isNull);
      expect(parsed.paymentMethod, isNull);
      expect(parsed.invoices, isEmpty);
      expect(parsed.daysUntilNextPayment, isNull);
      expect(parsed.isFree, isTrue);
      expect(parsed.hasActiveSubscription, isFalse);
      expect(parsed.isLifetime, isFalse);
      expect(parsed.renewalInfo(l10n), isNull);
    });

    test('payment method and invoice defaults fail safe on missing fields', () {
      final method = PaymentMethod.fromJson(const {});
      expect(method.id, '');
      expect(method.displayName, 'UNKNOWN •••• 0000');
      expect(method.expMonth, 0);
      expect(method.expYear, 0);

      final before = DateTime.now();
      final invoice = Invoice.fromJson(const {'created': 'not-a-date'});
      expect(invoice.id, '');
      expect(invoice.amountPaid, 0.0);
      expect(invoice.formattedAmount, 'USD 0.00');
      expect(invoice.status, 'unknown');
      expect(invoice.created.isBefore(before), isFalse);

      final noDate = Invoice.fromJson(const {'amount_paid': 9.999});
      expect(noDate.formattedAmount, 'USD 10.00');
      expect(noDate.created.isBefore(before), isFalse);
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
        expect(candidate.isFree, isTrue);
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

    test('status flags match case-insensitively', () {
      expect(details(status: 'Canceled').isCanceled, isTrue);
      expect(details(status: 'PAST_DUE').isPastDue, isTrue);
      expect(details(status: 'Active').isActive, isTrue);
      expect(details(status: 'active').isTrialing, isFalse);
      expect(details(plan: 'Lifetime').isLifetime, isTrue);
      expect(details(withSubscription: false).isActive, isFalse);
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

  group('statusDisplayName', () {
    test('free plans always read as the free plan', () {
      expect(
        details(plan: null, status: 'active').statusDisplayName(l10n),
        l10n.freePlan,
      );
      expect(
        details(plan: 'free', status: 'past_due').statusDisplayName(l10n),
        l10n.freePlan,
      );
    });

    test('maps paid statuses to their localized labels', () {
      expect(details(status: 'active').statusDisplayName(l10n), l10n.active);
      expect(
        details(plan: 'lifetime', status: 'active').statusDisplayName(l10n),
        l10n.activeLifetime,
      );
      expect(
        details(status: 'canceled').statusDisplayName(l10n),
        l10n.canceled,
      );
      expect(details(status: 'past_due').statusDisplayName(l10n), l10n.pastDue);
      expect(details(status: 'trialing').statusDisplayName(l10n), l10n.trial);
    });

    test('falls back to the raw status, then to unknown', () {
      expect(
        details(status: 'incomplete').statusDisplayName(l10n),
        'incomplete',
      );
      expect(details(status: null).statusDisplayName(l10n), l10n.unknown);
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
        l10n.accessEndsInDays(6),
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
