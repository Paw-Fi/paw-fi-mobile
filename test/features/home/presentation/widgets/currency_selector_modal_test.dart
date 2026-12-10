import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moneko/features/home/data/services/currency_preference_service.dart';
import 'package:moneko/features/home/presentation/state/currency_preference_service_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_user_context_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/widgets/currency_selector_modal.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';

class _PlusSubscription extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => Subscription(
        id: 'subscription',
        userId: 'viewer',
        plan: 'lifetime',
        status: 'active',
        createdAt: DateTime(2026),
      );
}

Finder currencyRow(String code) => find.byKey(Key(code));

Finder withinCurrency(String code, Finder child) =>
    find.descendant(of: currencyRow(code), matching: child);

Finder currencyCheckbox(String code) =>
    withinCurrency(code, find.byIcon(Icons.check_box_rounded));

Future<CurrencyPreferenceService> openPicker(
  WidgetTester tester, {
  required List<String> currencies,
  required Future<Map<String, int>> counts,
}) async {
  SharedPreferences.setMockInitialValues({});
  final preferences = CurrencyPreferenceService(
    preferences: await SharedPreferences.getInstance(),
  );
  await preferences.setSpaceSelection('viewer', 'family', currencies);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      currencyPreferenceServiceProvider.overrideWithValue(preferences),
      activeCurrencyFilterSpaceProvider.overrideWithValue((
        scope: (userId: 'viewer', spaceId: 'family'),
        defaultCurrency: 'EUR',
      )),
      subscriptionNotifierProvider.overrideWith(_PlusSubscription.new),
      dashboardCurrencySummariesProvider.overrideWith((ref) async => []),
      dashboardCurrencyTransactionCountsProvider.overrideWith((ref) => counts),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () => showCurrencySelectorModal(
              context,
              ref,
              filterActiveSpace: true,
            ),
            child: const Text('Open picker'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('Open picker'));
  await tester.pumpAndSettle();
  return preferences;
}

void main() {
  testWidgets('removing the primary promotes the busiest included currency',
      (tester) async {
    final preferences = await openPicker(
      tester,
      currencies: ['EUR', 'GBP', 'CAD', 'USD'],
      counts:
          Future.value({'EUR': 38, 'GBP': 5, 'CAD': 7, 'USD': 20, 'JPY': 99}),
    );

    await tester.ensureVisible(currencyCheckbox('EUR'));
    await tester.tap(currencyCheckbox('EUR'));
    await tester.pumpAndSettle();
    expect(withinCurrency('USD', find.text('Primary')), findsOneWidget);
    expect(currencyCheckbox('EUR'), findsNothing);
    expect(currencyCheckbox('JPY'), findsNothing);
    expect(preferences.getSpaceSelection('viewer', 'family'),
        ['EUR', 'GBP', 'CAD', 'USD']);

    final makePrimary = withinCurrency('CAD', find.text('Make Primary'));
    await tester.ensureVisible(makePrimary);
    await tester.tap(makePrimary);
    await tester.pumpAndSettle();
    expect(withinCurrency('CAD', find.text('Primary')), findsOneWidget);

    final usDollarRow = withinCurrency('USD', find.text('USD'));
    await tester.ensureVisible(usDollarRow);
    await tester.tap(usDollarRow);
    await tester.pumpAndSettle();
    expect(currencyCheckbox('USD'), findsNothing);
    expect(withinCurrency('CAD', find.text('Primary')), findsOneWidget);

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(preferences.getSpaceSelection('viewer', 'family'), ['CAD', 'GBP']);
  });

  testWidgets('ties use selection order and late counts keep the draft primary',
      (tester) async {
    final counts = Completer<Map<String, int>>();
    await openPicker(
      tester,
      currencies: ['EUR', 'GBP', 'CAD', 'USD'],
      counts: counts.future,
    );

    final euroRow = withinCurrency('EUR', find.text('EUR'));
    await tester.ensureVisible(euroRow);
    await tester.tap(euroRow);
    await tester.pumpAndSettle();
    expect(withinCurrency('GBP', find.text('Primary')), findsOneWidget);

    counts.complete({'GBP': 1, 'CAD': 20, 'USD': 20});
    await tester.pumpAndSettle();
    expect(withinCurrency('GBP', find.text('Primary')), findsOneWidget);

    await tester.ensureVisible(currencyCheckbox('GBP'));
    await tester.tap(currencyCheckbox('GBP'));
    await tester.pumpAndSettle();
    expect(withinCurrency('CAD', find.text('Primary')), findsOneWidget);

    await tester.ensureVisible(currencyCheckbox('CAD'));
    await tester.tap(currencyCheckbox('CAD'));
    await tester.pumpAndSettle();
    expect(withinCurrency('USD', find.text('Primary')), findsOneWidget);
    expect(
      withinCurrency(
        'USD',
        find.byTooltip('At least one currency must stay visible.'),
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(currencyCheckbox('USD'));
    await tester.tap(currencyCheckbox('USD'));
    await tester.pumpAndSettle();
    expect(currencyCheckbox('USD'), findsOneWidget);
    expect(withinCurrency('USD', find.text('Primary')), findsOneWidget);
  });
}
