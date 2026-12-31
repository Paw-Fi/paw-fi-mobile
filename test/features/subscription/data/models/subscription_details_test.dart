import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/data/models/subscription_details.dart';
import 'package:moneko/l10n/app_localizations_en.dart';

void main() {
  final l10n = AppLocalizationsEn();

  SubscriptionDetails details({
    required DateTime currentPeriodEnd,
    DateTime? commitmentEnd,
  }) {
    return SubscriptionDetails(
      subscription: Subscription(
        id: 'sub-1',
        userId: 'user-1',
        provider: 'app_store',
        plan: 'plus',
        status: 'active',
        currentPeriodEnd: currentPeriodEnd,
        cancelAtPeriodEnd: true,
        commitmentMonths: commitmentEnd == null ? null : 12,
        commitmentEnd: commitmentEnd,
        createdAt: DateTime.now(),
      ),
    );
  }

  test('scheduled commitment cancellation displays the commitment end', () {
    final currentPeriodEnd = DateTime.now().add(const Duration(days: 20));
    final commitmentEnd = DateTime.now().add(const Duration(days: 200));

    expect(
      details(
        currentPeriodEnd: currentPeriodEnd,
        commitmentEnd: commitmentEnd,
      ).renewalInfo(l10n),
      l10n.accessEndsInDays(200),
    );
  });

  test('scheduled non-commitment cancellation falls back to period end', () {
    final currentPeriodEnd = DateTime.now().add(const Duration(days: 20));

    expect(
      details(currentPeriodEnd: currentPeriodEnd).renewalInfo(l10n),
      l10n.accessEndsInDays(20),
    );
  });

  test('a started day counts as a whole day left', () {
    String? info(String status, Duration left, {bool cancels = false}) =>
        SubscriptionDetails(
          subscription: Subscription(
            id: 'sub-1',
            userId: 'user-1',
            plan: 'plus',
            status: status,
            currentPeriodEnd: DateTime.now().add(left),
            cancelAtPeriodEnd: cancels,
            createdAt: DateTime.now(),
          ),
        ).renewalInfo(l10n);

    const hours = Duration(hours: 5);
    const twoDays = Duration(days: 2);
    const past = Duration(minutes: -5);
    expect(info('trialing', hours), 'Trial ends in 1 day');
    expect(info('trialing', twoDays), 'Trial ends in 2 days');
    expect(info('trialing', past), l10n.trialEnded);
    expect(info('active', hours, cancels: true), 'Access ends in 1 day');
    expect(info('active', twoDays, cancels: true), 'Access ends in 2 days');
    expect(info('active', past, cancels: true), l10n.subscriptionEnded);
    expect(info('canceled', hours), 'Access ends in 1 day');
    expect(info('canceled', twoDays), 'Access ends in 2 days');
    expect(info('canceled', past), l10n.subscriptionEnded);
  });
}
