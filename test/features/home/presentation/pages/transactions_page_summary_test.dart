import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/enums/date_range_filter.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/pages/transactions_page.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/utils/converted_transaction_summary.dart';
import 'package:moneko/features/home/presentation/widgets/transactions_period_summary.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/transaction_list_tile.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _completeRates = CurrencyRateTable(
  baseCurrency: 'USD',
  rates: {'USD': 1, 'EUR': 0.8},
);
const _incompleteRates = CurrencyRateTable(
  baseCurrency: 'USD',
  rates: {'EUR': 0.8},
);
final _rates =
    StateProvider<FutureOr<CurrencyRateTable>>((ref) => _completeRates);
final _start = DateTime(2024, 3, 10);
final _end = DateTime(2024, 3, 12);

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'u1', email: 'test@example.com');
}

class _Wallets extends ScopedWalletsNotifier {
  @override
  Future<List<WalletEntity>> build() async => [];
}

class _Recurring extends RecurringTransactionsNotifier {
  _Recurring(super.ref, super.householdId) {
    state = RecurringTransactionsState(
      data: const AsyncData([]),
      hasLoadedOnce: true,
    );
  }
}

class _Feed extends TransactionsFeedService {
  _Feed();

  final summaries = <TransactionsFeedQuery>[];
  Completer<void>? nextPageRelease;
  final rows = [
    ExpenseEntry(
      id: 'expense',
      userId: 'u1',
      date: _start,
      createdAt: _start,
      amountCents: 1000,
      type: 'expense',
      category: 'food',
      currency: 'EUR',
    ),
    ExpenseEntry(
      id: 'income',
      userId: 'u1',
      date: _start,
      createdAt: _start,
      amountCents: 5000,
      type: 'income',
      category: 'salary',
      currency: 'USD',
    ),
  ];

  List<ExpenseEntry> _matches(TransactionsFeedQuery query) => rows.where((row) {
        return (query.normalizedType == 'all' ||
                query.normalizedType == row.type) &&
            (query.normalizedCurrencies?.contains(row.currency) ?? true) &&
            !(query.startDate?.isAfter(row.date) ?? false) &&
            !(query.endDate?.isBefore(row.date) ?? false);
      }).toList();

  @override
  Future<TransactionsFeedPageResult> fetchPage(TransactionsFeedQuery query,
      {TransactionsFeedCursor? cursor}) async {
    final release = nextPageRelease;
    nextPageRelease = null;
    if (release != null) await release.future;
    return TransactionsFeedPageResult(
        items: _matches(query), hasMore: false, nextCursor: null);
  }

  @override
  Future<TransactionsFeedSummary> fetchSummary(
      TransactionsFeedQuery query) async {
    summaries.add(query);
    final matches = _matches(query);
    final nativeTotals = [
      for (final code in {'EUR', 'USD'})
        if (matches.any((row) => row.currency == code))
          summarizeTransactionsInCurrency(
            matches.where((row) => row.currency == code).toList(),
            targetCurrency: code,
            rates: _completeRates,
          ).currencyTypeTotals.single,
    ];
    final expenses = nativeTotals.where((row) => row.expenseTotal != 0);
    return TransactionsFeedSummary(
      transactionCount: matches.length,
      incomeTotal: nativeTotals.fold(0, (sum, row) => sum + row.incomeTotal),
      expenseTotal: nativeTotals.fold(0, (sum, row) => sum + row.expenseTotal),
      hasMultipleCurrencies: nativeTotals.length > 1,
      categorySummaries: const [],
      yearlyPeriodTotals: const {},
      currencyTypeTotals: nativeTotals,
      currencyCategorySummaries: [
        for (final row in expenses)
          TransactionsFeedCurrencyCategorySummary(
            currency: row.currency,
            category: 'food',
            amount: row.expenseTotal,
            transactionCount: 1,
          ),
      ],
      currencyPeriodTotals: [
        for (final row in expenses)
          TransactionsFeedCurrencyPeriodTotal(
            currency: row.currency,
            bucketStart: _start,
            amount: row.expenseTotal,
          ),
      ],
    );
  }
}

Future<ProviderContainer> _mount(
  WidgetTester tester,
  _Feed feed, {
  Locale locale = const Locale('en'),
  double scale = 1,
  FutureOr<CurrencyRateTable> initialRates = _completeRates,
}) async {
  tester.view.physicalSize = const Size(320, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(overrides: [
    authProvider.overrideWith(_Auth.new),
    sharedPreferencesProvider.overrideWithValue(prefs),
    analyticsProvider.overrideWith(AnalyticsNotifier.new),
    householdScopeProvider.overrideWithValue(const HouseholdScope(
      viewMode: ViewMode.personal,
      selected: SelectedHouseholdState(),
      portfolioHouseholdIds: {},
    )),
    homeFilterProvider.overrideWith((ref) => HomeFilterNotifier()
      ..setSelectedCurrency('EUR')
      ..setSelectedCurrencies(['EUR', 'USD'])),
    financialMonthStartDayProvider.overrideWith((ref) => 1),
    scopedWalletsProvider.overrideWith(_Wallets.new),
    userCategoryListsProvider
        .overrideWith((ref) async => const UserCategoryLists(
              expenseCategories: ['food'],
              incomeCategories: ['salary'],
            )),
    transactionsFeedServiceProvider.overrideWithValue(feed),
    _rates.overrideWith((ref) => initialRates),
    currencyRateTableProvider.overrideWith((ref) async => ref.watch(_rates)),
    recurringTransactionsProvider.overrideWith(_Recurring.new),
    recurringOccurrenceProjectionResolutionProvider.overrideWith(
      (ref, query) => const RecurringOccurrenceProjectionResolution(),
    ),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: AppTheme.darkTheme(),
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: true,
        ),
        child: child!,
      ),
      home: TransactionsPage(
          enableDateFilter: true,
          initialDateFilter: DateRangeFilter.custom,
          initialStartDate: _start,
          initialEndDate: _end),
    ),
  ));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  final summary = find.byType(TransactionsPeriodSummary);
  Finder total(String text) =>
      find.descendant(of: summary, matching: find.text(text));

  testWidgets('pull-to-refresh can finish after Transactions closes',
      (tester) async {
    final feed = _Feed();
    await _mount(tester, feed);
    final release = Completer<void>();
    feed.nextPageRelease = release;

    final refresh = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pump();
    expect(feed.nextPageRelease, isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    release.complete();
    await expectLater(refresh, completes);
  });

  testWidgets('another member\'s transfer cannot be selected or swiped away',
      (tester) async {
    final feed = _Feed()
      ..rows.addAll([
        for (final (index, owner) in ['partner', 'u1'].indexed)
          ExpenseEntry(
            id: 'transfer:t$index:out',
            userId: owner,
            date: _start,
            createdAt: _start,
            amountCents: 1000 + index,
            type: 'expense',
            category: 'transfers',
            currency: 'EUR',
          ),
      ]);
    await _mount(tester, feed);
    tester.view.physicalSize = const Size(320, 3000);
    await tester.pumpAndSettle();
    for (final (id, canDelete) in [
      ('transfer:t0:out', false),
      ('transfer:t1:out', true),
    ]) {
      final row = find.byKey(ValueKey(id));
      expect(tester.widget<Slidable>(row).enabled, canDelete);
      await tester.longPress(row);
      await tester.pumpAndSettle();
      expect(
          find.text('1 Selected'), canDelete ? findsOneWidget : findsNothing);
    }
  });

  testWidgets('filters real feed, converts totals, and keeps native rows',
      (tester) async {
    final feed = _Feed();
    final container = await _mount(tester, feed);
    expect(total('€40'), findsOneWidget);
    expect(total('€10'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.filter_list_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Type: Income'));
    await tester.pumpAndSettle();
    expect(total('€40'), findsOneWidget);
    expect(total('Total Spent'), findsNothing);
    expect(find.byType(PieChart), findsNothing);
    expect(feed.summaries.last.normalizedType, 'income');
    expect(feed.summaries.last.normalizedCurrencies, ['EUR', 'USD']);
    expect(feed.summaries.last.formattedStartDate, '2024-03-10');
    expect(
        tester
            .widget<TransactionListTile>(find.byType(TransactionListTile))
            .currency,
        'USD');

    container.read(_rates.notifier).state = _incompleteRates;
    await tester.pumpAndSettle();
    expect(total('Failed to load'), findsOneWidget);
    expect(total('€50'), findsNothing);
    expect(total('€0'), findsNothing);

    await tester.tap(find.byIcon(Icons.filter_list_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Type: All'));
    await tester.pumpAndSettle();
    expect(total('Failed to load'), findsOneWidget);
    expect(total('€10'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'withholds only cross-currency totals while rates load and marks stale quotes',
      (tester) async {
    final pending = Completer<CurrencyRateTable>();
    final container =
        await _mount(tester, _Feed(), initialRates: pending.future);
    expect(total('€10'), findsOneWidget);
    expect(total('€50'), findsNothing);
    expect(total('€40'), findsNothing);
    expect(total('Failed to load'), findsNothing);
    pending.complete(const CurrencyRateTable(
      baseCurrency: 'USD',
      rates: {'USD': 1, 'EUR': 0.8},
      isStale: true,
    ));
    await tester.pumpAndSettle();
    expect(total('≈ €40'), findsOneWidget);
    expect(total('≈ €10'), findsNothing);

    final refreshing = Completer<CurrencyRateTable>();
    container.read(_rates.notifier).state = refreshing.future;
    await tester.pumpAndSettle();
    expect(total('≈ €40'), findsOneWidget);
    refreshing.complete(_completeRates);
    await tester.pumpAndSettle();
    expect(total('€40'), findsOneWidget);
  });

  testWidgets(
      'mounts narrow RTL at 2x and can reach the chart and native tiles',
      (tester) async {
    await _mount(tester, _Feed(), locale: const Locale('ur'), scale: 2);
    final context = tester.element(summary);
    expect(Directionality.of(context), TextDirection.rtl);
    final l10n = AppLocalizations.of(context)!;
    final trend = find.byTooltip(l10n.spendingTrend);
    final scrollable = find
        .byWidgetPredicate((widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down)
        .first;
    await tester.scrollUntilVisible(trend, 220, scrollable: scrollable);
    await tester.pumpAndSettle();
    await tester.tap(trend);
    await tester.pumpAndSettle();
    expect(find.byType(LineChart), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('income')), 180,
        scrollable: scrollable);
    expect(tester.takeException(), isNull);
  });

  testWidgets('single foreign selection converts both summary and daily net',
      (tester) async {
    final feed = _Feed();
    final container = await _mount(tester, feed);
    container.read(homeFilterProvider.notifier).setSelectedCurrencies(['USD']);
    await tester.pumpAndSettle();
    expect(feed.summaries.last.normalizedCurrencies, ['USD']);
    expect(total('€40'), findsOneWidget);
    expect(total('€50'), findsNothing);
    final scrollable = find
        .byWidgetPredicate((widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down)
        .first;
    await tester.scrollUntilVisible(find.byKey(const ValueKey('income')), 180,
        scrollable: scrollable);
    expect(find.text('€40'), findsNWidgets(2));
    expect(find.text(r'+$50'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
