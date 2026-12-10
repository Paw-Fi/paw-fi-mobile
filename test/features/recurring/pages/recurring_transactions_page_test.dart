import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/recurring/pages/recurring_transactions_page.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_pill_tabs.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(
        url: 'http://localhost',
        anonKey: 'anon',
        authOptions: const FlutterAuthClientOptions(
          localStorage: EmptyLocalStorage(),
        ),
      );
    } catch (_) {}
  });

  Finder tab(String label) => find.descendant(
    of: find.byType(MonekoPillTabs),
    matching: find.text(label),
  );

  Future<void> pumpRecurringPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          // Preview mode serves curated recurring data without backend reads.
          previewModeProvider.overrideWith(
            (ref) => PreviewModeNotifier(initiallyActive: true),
          ),
          currencyRateTableProvider.overrideWith(
            (ref) async => const CurrencyRateTable(
              baseCurrency: 'USD',
              rates: CurrencyRates.rates,
            ),
          ),
          homeFilterProvider.overrideWith(
            (ref) => HomeFilterNotifier()..setSelectedCurrency('USD'),
          ),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RecurringTransactionsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('opens on All with an overview and switches classification', (
    tester,
  ) async {
    await pumpRecurringPage(tester);

    for (final label in ['All', 'Bills & subscriptions', 'Income']) {
      expect(tab(label), findsOneWidget);
    }
    expect(
      tester.getSemantics(tab('All')),
      containsSemantics(isSelected: true, isButton: true),
    );
    // All combines both financial totals and the reminder count in one
    // card, without a heading.
    expect(find.text('Monthly overview'), findsNothing);
    expect(find.text('Monthly Commitment'), findsOneWidget);
    expect(find.text('Monthly Income'), findsOneWidget);
    expect(find.text('0 active reminders'), findsOneWidget);

    await tester.ensureVisible(tab('Income'));
    await tester.tap(tab('Income'));
    await tester.pumpAndSettle();
    expect(find.text('Monthly Income'), findsOneWidget);
    expect(find.text('Monthly Commitment'), findsNothing);
    expect(find.textContaining('active income source'), findsOneWidget);

    await tester.ensureVisible(tab('Reminders'));
    await tester.tap(tab('Reminders'));
    await tester.pumpAndSettle();
    // The preview has no reminders, so the tab offers to add one.
    expect(find.text('No reminders'), findsOneWidget);
    expect(find.text('Add reminder'), findsOneWidget);
  });

  testWidgets('the overview reminder count opens the Reminders tab', (
    tester,
  ) async {
    await pumpRecurringPage(tester);

    await tester.tap(find.text('0 active reminders'));
    await tester.pumpAndSettle();

    expect(
      tester.getSemantics(tab('Reminders')),
      containsSemantics(isSelected: true, isButton: true),
    );
    expect(find.text('No reminders'), findsOneWidget);
    expect(find.text('Monthly Commitment'), findsNothing);
  });
}
