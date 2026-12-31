import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/app/router.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/enums/date_range_filter.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/pages/category_details_page.dart';
import 'package:moneko/features/home/presentation/state/budget_companion_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/dashboard_snapshot_models.dart';
import 'package:moneko/features/home/presentation/state/dashboard_user_context_provider.dart';
import 'package:moneko/features/home/presentation/state/financial_month_start_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';
import 'package:moneko/features/home/presentation/widgets/customizable_dashboard/dashboard_config.dart';
import 'package:moneko/features/home/presentation/widgets/customizable_dashboard/widgets/where_the_money_went_widget.dart';
import 'package:moneko/features/home/presentation/widgets/dashboard_budget_header.dart';
import 'package:moneko/features/home/presentation/widgets/dashboard_lazy_widgets.dart';
import 'package:moneko/features/home/presentation/widgets/home_period_selector.dart';
import 'package:moneko/features/home/presentation/widgets/spending_breakdown_chart.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_derived_providers.dart';
import 'package:moneko/features/households/presentation/widgets/household_dashboard_lazy_widgets.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'u1', email: 'test@example.com');
}

class _Store extends HomePeriodSelectionStore {
  @override
  Future<HomePeriodSelectionState?> load(String userId) async => null;
}

class _Recurring extends RecurringTransactionsNotifier {
  _Recurring(super.ref, super.householdId) {
    state = RecurringTransactionsState(
      data: const AsyncData([]),
      hasLoadedOnce: true,
    );
  }
}

class _Routes extends NavigatorObserver {
  Route<dynamic>? last;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      last = route;
}

// A row as the server sends it: positive cents, the type gives the direction.
ExpenseEntry _row(
  String id,
  String date,
  int cents,
  String category, {
  String type = 'expense',
  int? spendingMultiplier,
}) => ExpenseEntry.fromJson({
  'id': id,
  'user_id': 'u1',
  'date': date,
  'created_at': '2026-04-18T09:00:00Z',
  'amount_cents': cents,
  'currency': 'EUR',
  'category': category,
  'type': type,
  if (spendingMultiplier != null)
    'analytics_spending_multiplier': spendingMultiplier,
  if (spendingMultiplier != null) 'analytics_counts_toward_income': false,
  if (spendingMultiplier != null) 'analytics_is_final': true,
});

// The financial month starts on the 17th and runs until 16 May.
final _rows = [
  _row('past', '2026-04-18', 10000, 'food & drinks'),
  _row('today', '2026-04-20', 5000, 'food & drinks'),
  _row('tomorrow', '2026-04-21', 2000, 'shopping'),
  _row('next-month', '2026-05-02', 80000, 'rent'),
];

DashboardScopeQuery _query(DateTime start, DateTime end) => DashboardScopeQuery(
  userId: 'u1',
  householdId: null,
  selectedCurrency: 'EUR',
  startDate: start,
  endDate: end,
);

BudgetCompanionRequest _request(
  DashboardScopeQuery query, {
  HomePeriodMode mode = HomePeriodMode.monthly,
}) => BudgetCompanionRequest(
  query: query,
  currency: 'EUR',
  mode: mode,
  pocketsScope: PocketsScopeParams(
    scope: PocketsScopeType.personal,
    periodMonth: query.startDate!,
    currency: 'EUR',
    financialMonthStartDay: 17,
  ),
);

final _cycle = _query(DateTime(2026, 4, 17), DateTime(2026, 5, 16));

ProviderContainer _container({
  required DateTime Function() clock,
  String? timezone,
  BudgetCompanionRequest? request,
  Future<List<ExpenseEntry>> Function()? feed,
  double pocketSpent = 970,
}) {
  final container = ProviderContainer(
    overrides: [
      authProvider.overrideWith(_Auth.new),
      homePeriodClockProvider.overrideWithValue(clock),
      appPreferredTimezoneProvider.overrideWithValue(timezone),
      budgetCompanionRequestProvider.overrideWithValue(
        request ?? _request(_cycle),
      ),
      includeUpcomingRecurringInPocketsProvider.overrideWith((ref) => false),
      selectedHomeCurrencyCodeProvider.overrideWithValue('EUR'),
      recurringTransactionsProvider.overrideWith(
        (ref, id) => _Recurring(ref, id),
      ),
      dashboardCalendarTransactionsProvider.overrideWith(
        (ref, q) => (feed ?? () async => _rows)(),
      ),
      dashboardLocalOverlayTransactionsProvider.overrideWith((ref, q) => []),
      recurringOccurrenceProjectionResolutionProvider.overrideWith(
        (ref, q) => const RecurringOccurrenceProjectionResolution(),
      ),
      // The Pocket month counts every entry of the cycle.
      budgetCompanionMonthlySummaryProvider.overrideWith(
        (ref, params) =>
            AsyncData(BudgetCompanionSummary(spent: pocketSpent, budget: 1000)),
      ),
    ],
  );
  addTearDown(container.dispose);
  container.listen(budgetCompanionDataProvider, (_, __) {});
  return container;
}

void main() {
  test(
    'entries dated later in the month do not count until their day',
    () async {
      var now = DateTime(2026, 4, 20, 12);
      final container = _container(clock: () => now);
      await container.pump();
      await container.pump();

      var data = container.read(budgetCompanionDataProvider);
      expect(data.summary.requireValue.spent, 150);
      expect(data.summary.requireValue.remaining, 850);
      expect(
        {for (final c in data.categories.requireValue) c.category: c.amount},
        {'food & drinks': 150},
      );

      // The app stays open past midnight.
      now = DateTime(2026, 4, 21, 0, 1);
      container.invalidate(homeTodayProvider);
      data = container.read(budgetCompanionDataProvider);
      expect(data.summary.requireValue.spent, 170);
      expect(
        {for (final c in data.categories.requireValue) c.category: c.amount},
        {'food & drinks': 150, 'shopping': 20},
      );
    },
  );

  test('a refund dated later does not lower spending yet', () async {
    final container = _container(
      clock: () => DateTime(2026, 4, 20, 12),
      feed: () async => [
        _row('past', '2026-04-18', 10000, 'shopping'),
        _row(
          'refund',
          '2026-04-25',
          4000,
          'shopping',
          type: 'income',
          spendingMultiplier: -1,
        ),
      ],
      pocketSpent: 60,
    );
    await container.pump();
    await container.pump();
    final data = container.read(budgetCompanionDataProvider);
    expect(data.summary.requireValue.spent, 100);
    expect(data.categories.requireValue.single.amount, 100);
  });

  test('income counts from its day on, a refund never', () async {
    var now = DateTime(2026, 4, 20, 12);
    final container = _container(
      clock: () => now,
      feed: () async => [
        ..._rows,
        _row('side-job', '2026-04-18', 30000, 'salary', type: 'income'),
        _row('interest', '2026-04-20', 1050, 'interest', type: 'income'),
        _row('salary', '2026-04-21', 200000, 'salary', type: 'income'),
        _row(
          'refund',
          '2026-04-18',
          4000,
          'shopping',
          type: 'income',
          spendingMultiplier: -1,
        ),
      ],
    );
    await container.pump();
    await container.pump();
    expect(
      container.read(budgetCompanionDataProvider).income,
      const AsyncData(310.5),
    );

    now = DateTime(2026, 4, 21, 0, 1);
    container.invalidate(homeTodayProvider);
    expect(
      container.read(budgetCompanionDataProvider).income.requireValue,
      2310.5,
    );
  });

  test('income stays unknown until the entries are read', () async {
    final feed = Completer<List<ExpenseEntry>>();
    final container = _container(
      clock: () => DateTime(2026, 4, 20, 12),
      feed: () => feed.future,
    );
    await container.pump();
    var income = container.read(budgetCompanionDataProvider).income;
    expect(income.isLoading, isTrue);
    expect(income.hasValue, isFalse);

    feed.completeError(StateError('offline'));
    await container.pump();
    await container.pump();
    final data = container.read(budgetCompanionDataProvider);
    income = data.income;
    expect(income.hasError, isTrue);
    expect(income.hasValue, isFalse);
    // The Pocket month still tells what was spent.
    expect(data.summary.requireValue.spent, 970);
  });

  test('today is the day in the profile time zone', () async {
    DateTime instant() => DateTime.utc(2026, 4, 20, 23, 30);
    for (final (timezone, spent) in [('UTC+02:00', 170.0), ('UTC', 150.0)]) {
      final container = _container(clock: instant, timezone: timezone);
      await container.pump();
      await container.pump();
      expect(
        container.read(budgetCompanionDataProvider).summary.requireValue.spent,
        spent,
        reason: timezone,
      );
    }
  });

  test('a finished month keeps the whole month and its Pocket total', () async {
    final container = _container(clock: () => DateTime(2026, 6, 2));
    await container.pump();
    await container.pump();
    final data = container.read(budgetCompanionDataProvider);
    expect(data.summary.requireValue.spent, 970);
    expect(data.categories.requireValue.first.category, 'rent');
    expect(data.categories.requireValue.first.amount, 800);
  });

  test('without later entries the Pocket total stays the source', () async {
    final container = _container(
      clock: () => DateTime(2026, 4, 20, 12),
      feed: () async => _rows.take(2).toList(),
      pocketSpent: 150.01,
    );
    await container.pump();
    await container.pump();
    expect(
      container.read(budgetCompanionDataProvider).summary.requireValue.spent,
      150.01,
    );
  });

  test(
    'the month total waits for the entries, a failed read still shows it',
    () async {
      final feed = Completer<List<ExpenseEntry>>();
      final container = _container(
        clock: () => DateTime(2026, 4, 20, 12),
        feed: () => feed.future,
      );
      await container.pump();
      expect(
        container.read(budgetCompanionDataProvider).summary.hasValue,
        isFalse,
      );
      expect(
        container.read(budgetCompanionDataProvider).summary.isLoading,
        isTrue,
      );
      feed.completeError(StateError('offline'));
      await container.pump();
      await container.pump();
      expect(
        container.read(budgetCompanionDataProvider).summary.requireValue.spent,
        970,
      );
    },
  );

  test("the running month's ring follows the header", () {
    final colors = AppTheme.lightTheme().colorScheme;
    final pockets = PocketsState.initial().copyWith(
      isLoading: false,
      periodMonth: DateTime(2026, 4),
      totalBudget: 1000,
      aggregateTotalSpent: 970,
    );
    expect(homeBudgetRingStatusForPockets(colors, pockets).percentage, 97);
    expect(
      homeBudgetRingStatusForPockets(
        colors,
        pockets,
        spentUntilToday: const AsyncData(150),
      ).percentage,
      15,
    );
    expect(
      homeBudgetRingStatusForPockets(
        colors,
        pockets,
        spentUntilToday: const AsyncLoading(),
      ).isUnknown,
      isTrue,
    );
  });

  testWidgets("the header's Spent opens the entries it counts", (tester) async {
    Object? extra;
    final container = _container(clock: () => DateTime(2026, 4, 20, 12));
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: LazyDashboardBudgetHeader()),
        ),
        GoRoute(
          path: '/entries',
          name: dashboardTransactionsRouteName,
          builder: (_, state) {
            extra = state.extra;
            return const SizedBox();
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: AppTheme.lightTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester
        .widget<DashboardBudgetHeader>(find.byType(DashboardBudgetHeader))
        .onSpentTap!();
    await tester.pumpAndSettle();
    expect(extra, {
      'start': DateTime(2026, 4, 17).toIso8601String(),
      'end': DateTime(2026, 4, 20).toIso8601String(),
      'householdId': null,
    });
  });

  for (final shared in [false, true]) {
    testWidgets(
      '${shared ? 'Space' : 'Personal'} category cards stop at today, Recent keeps later entries',
      (tester) async {
        tester.view.physicalSize = const Size(430, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final routes = _Routes();
        const spaceId = '00000000-0000-0000-0000-000000000002';
        final rows = [
          for (final row in _rows)
            shared ? row.copyWith(householdId: spaceId) : row,
        ];
        final now = DateTime(2026, 4, 20, 12);
        const config = DashboardWidgetConfig(
          id: 'card',
          type: DashboardWidgetType.whereTheMoneyWent,
          order: 0,
        );
        final household = Household(
          id: spaceId,
          name: 'Shared',
          ownerId: 'u1',
          currency: 'EUR',
          createdAt: DateTime(2026, 1),
          updatedAt: DateTime(2026, 1),
        );
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(preferences),
              dashboardUserContactProvider.overrideWith((ref) async => null),
              householdScopeProvider.overrideWithValue(
                HouseholdScope(
                  viewMode: shared ? ViewMode.household : ViewMode.personal,
                  selected: SelectedHouseholdState(
                    householdId: shared ? spaceId : null,
                  ),
                  portfolioHouseholdIds: const {},
                ),
              ),
              authProvider.overrideWith(_Auth.new),
              currentUserIdProvider.overrideWithValue('u1'),
              homePeriodSelectionStoreProvider.overrideWithValue(_Store()),
              homePeriodClockProvider.overrideWithValue(() => now),
              appPreferredTimezoneProvider.overrideWithValue(null),
              homePeriodFinancialMonthStartDayProvider.overrideWithValue(17),
              financialMonthStartDayStateProvider.overrideWithValue(
                const AsyncData(17),
              ),
              homeFilterProvider.overrideWith(
                (ref) => HomeFilterNotifier()..setSelectedCurrency('EUR'),
              ),
              recurringTransactionsProvider.overrideWith(
                (ref, id) => _Recurring(ref, id),
              ),
              recurringOccurrenceProjectionResolutionProvider.overrideWith(
                (ref, q) => const RecurringOccurrenceProjectionResolution(),
              ),
              dashboardLocalOverlayTransactionsProvider.overrideWith(
                (ref, q) => [],
              ),
              dashboardCalendarTransactionsProvider.overrideWith(
                (ref, q) async => rows,
              ),
              dashboardRecentTransactionsProvider.overrideWith(
                (ref, q) async => rows.reversed.toList(),
              ),
              householdDashboardProjectionProvider.overrideWith(
                (ref, q) => AsyncData(
                  HouseholdDashboardProjection(
                    actualExpenses: rows,
                    expensesWithRecurring: rows,
                    splits: const [],
                    recurringTransactions: const [],
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              navigatorObservers: [routes],
              home: Scaffold(
                body: Builder(
                  builder: (context) => ListView(
                    children: [
                      if (shared) ...[
                        LazyHouseholdSpendingBreakdownChartCard(
                          household: household,
                          config: config,
                          selectedCurrency: 'EUR',
                          referenceNow: now,
                        ),
                        LazyHouseholdWhereTheMoneyWentCard(
                          household: household,
                          config: config,
                          selectedCurrency: 'EUR',
                        ),
                      ] else ...[
                        LazyDashboardSpendingBreakdownCard(
                          config: config,
                          colorScheme: Theme.of(context).colorScheme,
                          userNow: now,
                        ),
                        LazyDashboardWhereTheMoneyWentCard(
                          config: config,
                          colorScheme: Theme.of(context).colorScheme,
                        ),
                        LazyDashboardRecentTransactionsCard(
                          colorScheme: Theme.of(context).colorScheme,
                          contact: null,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));

        List<String> ids(List<ExpenseEntry> entries) =>
            entries.map((entry) => entry.id).toList();
        expect(
          ids(
            tester
                .widget<CategoryPieChart>(find.byType(CategoryPieChart))
                .expenses,
          ),
          unorderedEquals(['past', 'today']),
        );
        expect(
          ids(
            tester
                .widget<WhereTheMoneyWentWidget>(
                  find.byType(WhereTheMoneyWentWidget),
                )
                .expenses,
          ),
          unorderedEquals(['past', 'today']),
        );
        if (!shared) expect(find.textContaining('800'), findsOneWidget);

        // A category opens the entries it counts. Reads the page without
        // building it.
        final row = find.descendant(
          of: find.byType(WhereTheMoneyWentWidget),
          matching: find.byType(GestureDetector),
        );
        tester.widget<GestureDetector>(row.last).onTap!();
        final page =
            (routes.last! as MaterialPageRoute<dynamic>).builder(
                  tester.element(find.byType(ListView).first),
                )
                as CategoryDetailsPage;
        expect(page.initialDateFilter, DateRangeFilter.custom);
        expect(page.initialStartDate, DateTime(2026, 4, 17));
        expect(page.initialEndDate, DateTime(2026, 4, 20));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
