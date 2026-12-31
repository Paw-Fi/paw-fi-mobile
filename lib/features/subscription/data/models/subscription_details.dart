import 'package:moneko/l10n/app_localizations.dart';
import 'subscription.dart';

class SubscriptionDetails {
  final Subscription? subscription;
  final int? daysUntilNextPayment;

  SubscriptionDetails({
    this.subscription,
    this.daysUntilNextPayment,
  });

  factory SubscriptionDetails.fromJson(Map<String, dynamic> json) {
    return SubscriptionDetails(
      subscription: json['subscription'] != null
          ? Subscription.fromJson(json['subscription'] as Map<String, dynamic>)
          : null,
      daysUntilNextPayment: json['days_until_next_payment'] as int?,
    );
  }

  String planDisplayName(AppLocalizations l10n) {
    if (subscription?.plan == null ||
        subscription?.plan?.toLowerCase() == 'free') {
      return l10n.free;
    }

    switch (subscription!.plan!.toLowerCase()) {
      case 'lifetime':
        return l10n.lifetime;
      case 'plus':
        return l10n.plus;
      case 'premium':
        return l10n.premium;
      case 'monthly':
        return l10n.plusMonthly;
      case 'yearly':
        return l10n.plusYearly;
      default:
        return subscription!.plan!.toUpperCase();
    }
  }

  String? renewalInfo(AppLocalizations l10n) {
    if (subscription == null || isLifetime) {
      return null;
    }

    if (subscription!.status?.toLowerCase() == 'trialing' &&
        subscription!.currentPeriodEnd != null) {
      final trialEnd = subscription!.currentPeriodEnd!;
      final daysLeft = _daysUntil(trialEnd);

      if (daysLeft > 0) {
        return l10n.trialEndsInDays(daysLeft);
      } else {
        return l10n.trialEnded;
      }
    }

    if (subscription!.status?.toLowerCase() == 'active' &&
        subscription!.cancelAtPeriodEnd == true) {
      final accessEnd =
          subscription!.commitmentEnd ?? subscription!.currentPeriodEnd;
      if (accessEnd != null) {
        final daysLeft = _daysUntil(accessEnd);
        return daysLeft > 0
            ? l10n.accessEndsInDays(daysLeft)
            : l10n.subscriptionEnded;
      }
    }

    if (subscription!.status?.toLowerCase() == 'active' &&
        daysUntilNextPayment != null &&
        daysUntilNextPayment! > 0) {
      return l10n.renewsInDays(daysUntilNextPayment!);
    }

    if (subscription!.status?.toLowerCase() == 'canceled' &&
        subscription!.currentPeriodEnd != null) {
      final endDate = subscription!.currentPeriodEnd!;
      final daysLeft = _daysUntil(endDate);

      if (daysLeft > 0) {
        return l10n.accessEndsInDays(daysLeft);
      } else {
        return l10n.subscriptionEnded;
      }
    }

    return null;
  }

  /// A started day counts as a whole one; 0 or less once [end] has passed.
  int _daysUntil(DateTime end) =>
      (end.difference(DateTime.now()).inMilliseconds /
              Duration.millisecondsPerDay)
          .ceil();

  bool get hasActiveSubscription {
    if (subscription?.plan == null ||
        subscription?.plan?.toLowerCase() == 'free') {
      return false;
    }

    final status = subscription!.status?.toLowerCase();
    return status == 'active' || status == 'trialing';
  }

  bool get isLifetime {
    return subscription?.plan?.toLowerCase() == 'lifetime';
  }
}
