import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/pages/recurring_transactions_page.dart';
import 'package:moneko/features/recurring/presentation/widgets/recurring_monthly_breakdown_sheet.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_pill_tabs.dart';
import 'package:moneko/shared/widgets/transaction_category_avatar.dart';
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

  Finder sheetText(String label) =>
      find.descendant(of: find.byType(BottomSheet), matching: find.text(label));

  RecurringSeriesSummary series(
    String name,
    String frequency,
    double amount, {
    String currency = 'USD',
    int interval = 1,
    String? merchant,
    String? householdId,
  }) {
    final date = DateTime(2026, 12, 15);
    return RecurringSeriesSummary(
      transaction: RecurringTransaction(
        id: name,
        description: name,
        date: date,
        category: 'Bills',
        amount: amount,
        currency: currency,
        merchant: merchant,
        merchantStructuredName: merchant,
        householdId: householdId,
        ownerType: 'me',
        privacyScope: 'full',
        recurrenceRule: RecurrenceRule(
          frequency: frequency,
          interval: interval,
          anchorDate: date,
        ),
        type: 'expense',
        attachments: const [],
        createdAt: date,
      ),
      nextOccurrenceDate: date,
      latestActionableOccurrenceDate: null,
    );
  }

  Future<void> openBreakdown(
    WidgetTester tester,
    List<RecurringSeriesSummary> items, {
    Locale locale = const Locale('en'),
    double textScale = 1,
    String currencyCode = 'USD',
    double viewportWidth = 350,
  }) async {
    tester.view.physicalSize = Size(viewportWidth, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showRecurringMonthlyBreakdownSheet(
                context: context,
                title: 'Monthly Commitment',
                currencyCode: currencyCode,
                items: items,
                rateTable: const CurrencyRateTable(
                  baseCurrency: 'USD',
                  rates: {'USD': 1, 'EUR': 0.5},
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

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

  testWidgets('opens the breakdown on All and Bills for mixed schedules', (
    tester,
  ) async {
    await pumpRecurringPage(tester);
    final infoButton = find.byTooltip('Show monthly breakdown');
    expect(infoButton, findsOneWidget);

    await tester.tap(infoButton);
    await tester.pumpAndSettle();
    expect(sheetText('Every 2 weeks'), findsOneWidget);
    expect(sheetText(r'$500/2 weeks'), findsOneWidget);
    expect(sheetText('Monthly'), findsOneWidget);
    expect(sheetText('Yoga studio membership'), findsNothing);
    await tester.tap(sheetText('Every 2 weeks'));
    await tester.pumpAndSettle();
    expect(sheetText('Savings auto-transfer'), findsOneWidget);
    expect(sheetText(r'~$1,083.33/month'), findsOneWidget);
    expect(sheetText('Salary – Product Design Retainer'), findsNothing);

    Navigator.of(tester.element(sheetText('Every 2 weeks'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(tab('Bills & subscriptions'));
    await tester.pumpAndSettle();
    await tester.tap(infoButton);
    await tester.pumpAndSettle();
    expect(sheetText('Every 2 weeks'), findsOneWidget);
  });

  testWidgets('monthly-only income needs no breakdown button', (tester) async {
    await pumpRecurringPage(tester);
    await tester.ensureVisible(tab('Income'));
    await tester.tap(tab('Income'));
    await tester.pumpAndSettle();

    expect(find.text('Monthly Income'), findsOneWidget);
    expect(find.byTooltip('Show monthly breakdown'), findsNothing);
  });

  testWidgets('collapsed cadence totals reveal native rows with shared icons', (
    tester,
  ) async {
    await openBreakdown(tester, [
      series('Music', 'monthly', 10),
      series('Phone', 'yearly', 60, merchant: 'Phone provider'),
      series('Domain', 'yearly', 30, currency: 'EUR', householdId: 'space-1'),
    ], viewportWidth: 520);

    expect(sheetText('Monthly'), findsOneWidget);
    expect(sheetText('Yearly'), findsOneWidget);
    expect(sheetText(r'$10/month'), findsOneWidget);
    expect(sheetText(r'~$120/year'), findsOneWidget);
    expect(sheetText('Phone'), findsNothing);
    expect(sheetText('Music'), findsNothing);

    await tester.tap(sheetText('Yearly'));
    await tester.pumpAndSettle();

    expect(sheetText(r'~$10/month'), findsOneWidget);
    final phonePrice = sheetText(r'$60/year');
    final domainPrice = sheetText('30 EUR/year');
    expect(phonePrice, findsOneWidget);
    expect(domainPrice, findsOneWidget);
    expect(
      tester.getTopRight(phonePrice).dx,
      closeTo(tester.getTopRight(domainPrice).dx, 0.01),
    );
    final avatars = tester.widgetList<TransactionCategoryAvatar>(
      find.byType(TransactionCategoryAvatar),
    );
    expect(avatars, hasLength(2));
    expect(avatars.first.merchantStructuredName, 'Phone provider');
    expect(avatars.first.useCustomCategoryStyleOverrides, isTrue);
    expect(avatars.last.merchantStructuredName, isNull);
    expect(avatars.last.category, 'Bills');
    expect(avatars.last.useCustomCategoryStyleOverrides, isFalse);

    await tester.ensureVisible(sheetText('Yearly'));
    await tester.tap(sheetText('Yearly'));
    await tester.pumpAndSettle();
    expect(sheetText('Phone'), findsNothing);
    expect(find.byType(TransactionCategoryAvatar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long localized prices and titles fit a narrow row', (
    tester,
  ) async {
    const name =
        'Forfait familial de téléphonie mobile avec appels internationaux, '
        'données illimitées, itinérance, partage de connexion et assurance';
    await openBreakdown(
      tester,
      [series(name, 'monthly', 1234567890, currency: 'VND', interval: 3)],
      locale: const Locale('fr'),
      textScale: 2,
      currencyCode: 'VND',
    );
    await tester.tap(sheetText('Tous les 3 mois'));
    await tester.pumpAndSettle();

    final title = sheetText(name);
    final price = sheetText('1\u202f234\u202f567\u202f890\u00a0₫/3 mois');
    expect(tester.widget<Text>(title).maxLines, 3);
    expect(tester.widget<Text>(title).overflow, TextOverflow.ellipsis);
    expect(
      tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
      isTrue,
    );
    expect(price, findsOneWidget);
    expect(
      tester.getTopLeft(price).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(title).dy),
    );
    expect(
      tester.renderObject<RenderParagraph>(price).didExceedMaxLines,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });
}
