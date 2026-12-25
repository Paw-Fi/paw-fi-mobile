import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/navigation/widgets/trial_reminder_banner.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/data/models/subscription_product.dart';
import 'package:moneko/features/subscription/presentation/providers/iap_controller_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_management_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_products_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'mia', email: 'mia@example.com');
}

class _Subscription extends SubscriptionNotifier {
  _Subscription(this.status, this.end);

  final String status;
  final Duration end;

  @override
  Future<Subscription?> build() async => Subscription.fromJson({
    'id': 'subscription',
    'user_id': 'mia',
    'provider': 'stripe',
    'plan': 'plus',
    'status': status,
    'current_period_end': DateTime.now().add(end).toIso8601String(),
    'created_at': '2026-01-01T00:00:00Z',
  });
}

class _Products extends SubscriptionProductsNotifier {
  @override
  Future<List<SubscriptionProduct>> build() async => const [];
}

void main() {
  Future<ProviderContainer> show(
    WidgetTester tester,
    String status,
    Duration end,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          sharedPreferencesProvider.overrideWithValue(preferences),
          subscriptionNotifierProvider.overrideWith(
            () => _Subscription(status, end),
          ),
          subscriptionProductsProvider.overrideWith(_Products.new),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: Column(
              children: [
                TrialReminderBannerGate(),
                ExpiredSubscriptionBannerGate(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(
      tester.element(find.byType(TrialReminderBannerGate)),
    );
  }

  for (final (status, end, shows, asks) in [
    ('active', const Duration(days: 300), false, false),
    ('trialing', const Duration(days: 20), false, false),
    ('trialing', const Duration(days: 2), true, false),
    ('canceled', const Duration(days: -2), false, false),
    ('active', const Duration(days: -2), true, true),
  ]) {
    testWidgets('$status, ${end.inDays} days: banner $shows, prices $asks', (
      tester,
    ) async {
      final container = await show(tester, status, end);

      expect(find.byType(Text).evaluate().isNotEmpty, shows);
      // Only the banner that names a price needs the shop, and none needs the
      // invoices: both would be asked at every start of the app.
      expect(container.exists(subscriptionProductsProvider), asks);
      expect(container.exists(iapControllerProvider), asks);
      expect(container.exists(subscriptionManagementProvider), isFalse);
    });
  }
}
