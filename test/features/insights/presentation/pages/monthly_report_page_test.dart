import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/financial_month_start_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/insights/domain/monthly_financial_report.dart';
import 'package:moneko/features/insights/presentation/pages/monthly_report_page.dart';
import 'package:moneko/features/insights/presentation/state/monthly_report_provider.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuthNotifier extends Auth {
  @override
  AppUser build() {
    return const AppUser(uid: 'u1', email: 'u1@example.com');
  }
}

class _TestSubscriptionNotifier extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => null;
}

class _PendingMonthlyReportNotifier extends MonthlyReportNotifier {
  @override
  Future<MonthlyFinancialReportSnapshot> build(MonthlyReportQuery arg) {
    return Completer<MonthlyFinancialReportSnapshot>().future;
  }
}

class _LoadedMonthlyReportNotifier extends MonthlyReportNotifier {
  _LoadedMonthlyReportNotifier(this.report);

  final MonthlyFinancialReport report;

  @override
  Future<MonthlyFinancialReportSnapshot> build(MonthlyReportQuery arg) async {
    return MonthlyFinancialReportSnapshot(report: report, lastSyncedAt: null);
  }
}

void main() {
  Widget buildTestApp(Widget child, {Locale? locale}) {
    return MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );
  }

  testWidgets('period navigator exposes exact range and navigation bounds',
      (tester) async {
    final currentQuery = MonthlyReportQuery(
      monthStart: DateTime(2026, 7, 25),
      financialMonthStartDay: 25,
    );
    var previousTaps = 0;
    var nextTaps = 0;
    var pickerTaps = 0;

    await tester.pumpWidget(buildTestApp(
      MonthlyReportPeriodNavigator(
        query: currentQuery,
        currentQuery: currentQuery,
        now: DateTime(2026, 7, 30),
        onPrevious: () => previousTaps += 1,
        onNext: () => nextTaps += 1,
        onSelectPeriod: () => pickerTaps += 1,
      ),
    ));

    expect(find.text('Jul 25 – Aug 24'), findsOneWidget);
    expect(find.text('Current period'), findsOneWidget);

    await tester.tap(find.byTooltip('Previous period'));
    await tester.tap(find.text('Jul 25 – Aug 24'));
    await tester.tap(find.byTooltip('Next period'));

    expect(previousTaps, 1);
    expect(pickerTaps, 1);
    expect(nextTaps, 0);

    final semantics = tester.ensureSemantics();
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    semantics.dispose();
  });

  testWidgets('archive lists current plus twelve previous report periods',
      (tester) async {
    final currentQuery = MonthlyReportQuery(
      monthStart: DateTime(2026, 7, 25),
      financialMonthStartDay: 25,
    );
    MonthlyReportQuery? selected;

    await tester.pumpWidget(buildTestApp(
      SizedBox(
        height: 700,
        child: MonthlyReportArchiveSheet(
          queries: monthlyReportArchiveQueries(currentQuery: currentQuery),
          selectedQuery: shiftMonthlyReportQuery(currentQuery, -1),
          currentQuery: currentQuery,
          now: DateTime(2026, 7, 30),
          onSelected: (query) => selected = query,
        ),
      ),
    ));

    expect(find.text('Current'), findsOneWidget);
    expect(find.text('Jul 25 – Aug 24'), findsOneWidget);
    expect(find.text('Jun 25 – Jul 24'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);

    await tester.tap(find.text('Jun 25 – Jul 24'));

    expect(selected?.monthStart, DateTime(2026, 6, 25));
  });

  testWidgets('loading state displays curious mascot and progress feedback',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final query = MonthlyReportQuery(
      monthStart: DateTime(2026, 7, 25),
      financialMonthStartDay: 25,
    );

    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authProvider.overrideWith(_FakeAuthNotifier.new),
        householdScopeProvider.overrideWith(
          (ref) => const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: <String>{},
          ),
        ),
        subscriptionNotifierProvider
            .overrideWith(_TestSubscriptionNotifier.new),
        financialMonthStartDayProvider.overrideWithValue(25),
        monthlyFinancialReportProvider
            .overrideWith(_PendingMonthlyReportNotifier.new),
      ],
      child: buildTestApp(
        MonthlyReportPage(initialQuery: query),
      ),
    ));

    await tester.pump();

    expect(find.byType(Image), findsOneWidget);
    final imageWidget = tester.widget<Image>(find.byType(Image));
    expect(
      (imageWidget.image as AssetImage).assetName,
      'lib/assets/gifs/moneko-curious.gif',
    );
    expect(find.text('Building monthly report'), findsOneWidget);
    expect(
      find.text('Checking budgets, trends, and upcoming commitments.'),
      findsOneWidget,
    );
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('a past month without a balance shows a dash, never 0',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authProvider.overrideWith(_FakeAuthNotifier.new),
        householdScopeProvider.overrideWith(
          (ref) => const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: <String>{},
          ),
        ),
        subscriptionNotifierProvider
            .overrideWith(_TestSubscriptionNotifier.new),
        financialMonthStartDayProvider.overrideWithValue(1),
        monthlyFinancialReportProvider.overrideWith(
          () => _LoadedMonthlyReportNotifier(
            buildMonthlyFinancialReport(MonthlyReportInput(
              monthStart: DateTime(2026, 5),
              now: DateTime(2026, 7, 10),
              currencyCode: 'USD',
              currentBalance: null,
              currentMonthTransactions: [
                MonthlyReportTransactionInput(
                  id: 'food',
                  date: DateTime(2026, 5, 3),
                  amount: 200,
                  type: 'expense',
                  category: 'Food',
                  currencyCode: 'USD',
                ),
              ],
              previousMonthTransactions: const [],
              budgetItems: const [],
              recurringItems: const [],
              futureTransactions: const [],
            )),
          ),
        ),
      ],
      child: buildTestApp(
        MonthlyReportPage(
          initialQuery: MonthlyReportQuery(monthStart: DateTime(2026, 5)),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Closing balance'), findsOneWidget);
    expect(tester.widget<Text>(find.text('—')).semanticsLabel, isNotEmpty);
  });

  testWidgets('in Urdu, the signs of coming amounts stay on the left',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    // Set by the app with its language.
    final previousLocale = Intl.defaultLocale;
    Intl.defaultLocale = 'ur';
    addTearDown(() => Intl.defaultLocale = previousLocale);
    // Coming amounts are only shown for a month that is still running.
    final today = DateTime.now();

    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authProvider.overrideWith(_FakeAuthNotifier.new),
        householdScopeProvider.overrideWith(
          (ref) => const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: <String>{},
          ),
        ),
        subscriptionNotifierProvider
            .overrideWith(_TestSubscriptionNotifier.new),
        financialMonthStartDayProvider.overrideWithValue(1),
        monthlyFinancialReportProvider.overrideWith(
          () => _LoadedMonthlyReportNotifier(
            buildMonthlyFinancialReport(MonthlyReportInput(
              monthStart: DateTime(2026, 7),
              now: DateTime(2026, 7, 10),
              currencyCode: 'PKR',
              currentBalance: 1000,
              currentMonthTransactions: const [],
              previousMonthTransactions: const [],
              budgetItems: const [],
              recurringItems: const [],
              futureTransactions: [
                for (final (type, amount) in [
                  ('income', 5000.0),
                  ('expense', 700.0),
                ])
                  MonthlyReportTransactionInput(
                    id: type,
                    date: DateTime(2026, 7, 25),
                    amount: amount,
                    type: type,
                    category: 'تنخواہ',
                    currencyCode: 'PKR',
                  ),
              ],
            )),
          ),
        ),
      ],
      child: buildTestApp(
        MonthlyReportDetailPage(
          kind: MonthlyReportDetailKind.recurring,
          query: MonthlyReportQuery(
            monthStart: DateTime(today.year, today.month),
          ),
        ),
        locale: const Locale('ur'),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    // The left-to-right mark in front of the sign.
    final income = find.text('\u200e+${formatCurrency(5000, 'PKR')}');
    final expense = find.text(formatCurrency(-700, 'PKR'));
    await tester.scrollUntilVisible(expense, 200);
    expect(income, findsOneWidget);
    expect(expense, findsOneWidget);
    expect(tester.widget<Text>(expense).data, startsWith('\u200e-'));
  });

  testWidgets('only the current month is compared with last month',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final today = DateTime.now();
    final month = DateTime(today.year, today.month);
    MonthlyReportTransactionInput food(DateTime date, double amount) =>
        MonthlyReportTransactionInput(
          id: 'food-${date.month}',
          date: date,
          amount: amount,
          type: 'expense',
          category: 'groceries',
          currencyCode: 'EUR',
        );

    Future<void> pump(MonthlyReportDetailKind kind, MonthlyReportQuery query) =>
        tester.pumpWidget(ProviderScope(
          key: UniqueKey(),
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            authProvider.overrideWith(_FakeAuthNotifier.new),
            householdScopeProvider.overrideWith(
              (ref) => const HouseholdScope(
                viewMode: ViewMode.personal,
                selected: SelectedHouseholdState(),
                portfolioHouseholdIds: <String>{},
              ),
            ),
            subscriptionNotifierProvider
                .overrideWith(_TestSubscriptionNotifier.new),
            financialMonthStartDayProvider.overrideWithValue(1),
            monthlyFinancialReportProvider.overrideWith(
              () => _LoadedMonthlyReportNotifier(
                buildMonthlyFinancialReport(MonthlyReportInput(
                  monthStart: DateTime(2026, 7),
                  now: DateTime(2026, 7, 10),
                  currencyCode: 'EUR',
                  currentBalance: 1000,
                  currentMonthTransactions: [food(DateTime(2026, 7), 300)],
                  previousMonthTransactions: [food(DateTime(2026, 6), 100)],
                  budgetItems: const [],
                  recurringItems: const [],
                  futureTransactions: const [],
                )),
              ),
            ),
          ],
          child: buildTestApp(MonthlyReportDetailPage(
            kind: kind,
            query: query,
          )),
        ));

    for (final kind in [
      MonthlyReportDetailKind.spending,
      MonthlyReportDetailKind.categories,
    ]) {
      for (final (query, isThisMonth) in [
        (MonthlyReportQuery(monthStart: month), true),
        (
          MonthlyReportQuery(
            monthStart: month,
            range: MonthlyReportRange.week,
          ),
          false
        ),
        (
          MonthlyReportQuery(
            monthStart: month,
            range: MonthlyReportRange.year,
          ),
          false
        ),
        (
          MonthlyReportQuery(monthStart: DateTime(today.year, today.month - 2)),
          false
        ),
      ]) {
        await pump(kind, query);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        Finder shown(String text) => find.textContaining(
              RegExp(text, caseSensitive: false),
              skipOffstage: false,
            );
        expect(shown('last month'), isThisMonth ? findsWidgets : findsNothing,
            reason: '$kind $query');
        expect(
            shown('previous period'), isThisMonth ? findsNothing : findsWidgets,
            reason: '$kind $query');
      }
    }
  });
}
