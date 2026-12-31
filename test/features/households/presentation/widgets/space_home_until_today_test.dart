import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/pages/transactions_page.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/financial_month_start_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';
import 'package:moneko/features/home/presentation/widgets/animated_amount_text.dart';
import 'package:moneko/features/home/presentation/widgets/customizable_dashboard/dashboard_config.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/entities/household_summary.dart';
import 'package:moneko/features/households/domain/entities/shared_budget.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/pages/household_member_details_page.dart';
import 'package:moneko/features/households/presentation/providers/household_derived_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/widgets/group_fairness_meter.dart';
import 'package:moneko/features/households/presentation/widgets/household_dashboard_lazy_widgets.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _space = '00000000-0000-0000-0000-000000000002';
final _stamp = DateTime(2026, 4, 18);

class _Repository extends Fake implements HouseholdRepository {}

class _Members extends HouseholdMembersNotifier {
  _Members() : super(_Repository(), _space);
  @override
  Future<void> load() async {
    state = AsyncData([
      for (final (id, name) in [('u1', 'Zoe'), ('u2', 'Max')])
        HouseholdMember(
          id: id,
          householdId: _space,
          userId: id,
          role: HouseholdRole.member,
          joinedAt: _stamp,
          createdAt: _stamp,
          updatedAt: _stamp,
          userName: name,
        ),
    ]);
  }
}

SharedBudget _budget(
  String name,
  BudgetPeriod period,
  int amountCents, {
  String? owner,
}) => SharedBudget(
  id: '$name $period $owner',
  householdId: _space,
  name: name,
  period: period,
  currency: 'EUR',
  amountCents: amountCents,
  warnThreshold: .8,
  alertThreshold: 1,
  isActive: true,
  budgetType: owner == null ? BudgetType.household : BudgetType.personal,
  userId: owner,
  countSplitPortionOnly: false,
  createdAt: _stamp,
  updatedAt: _stamp,
);

class _Budgets extends HouseholdBudgetsNotifier {
  _Budgets(this.budgets) : super(_Repository(), _space);
  final List<SharedBudget> budgets;
  @override
  Future<void> load() async => state = AsyncData(budgets);
}

class _Recurring extends RecurringTransactionsNotifier {
  _Recurring(super.ref, super.householdId) {
    state = RecurringTransactionsState(
      data: const AsyncData([]),
      hasLoadedOnce: true,
    );
  }
}

class _Store extends HomePeriodSelectionStore {
  @override
  Future<HomePeriodSelectionState?> load(String userId) async => null;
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
  int cents, {
  String user = 'u1',
  String? split,
  bool refund = false,
}) => ExpenseEntry.fromJson({
  'id': id,
  'user_id': user,
  'household_id': _space,
  'date': date,
  'created_at': '2026-04-18T09:00:00Z',
  'amount_cents': cents,
  'currency': 'EUR',
  'category': 'groceries',
  'type': refund ? 'income' : 'expense',
  'split_group_id': split,
  if (refund) 'analytics_spending_multiplier': -1,
  if (refund) 'analytics_counts_toward_income': false,
  if (refund) 'analytics_is_final': true,
});

// The financial month starts on the 17th and runs until 16 May.
const _sharedLater = '00000000-0000-0000-0000-0000000000aa';
final _rows = [
  _row('january', '2026-01-05', 30000),
  _row('past', '2026-04-18', 10000),
  _row('today', '2026-04-20', 5000, user: 'u2'),
  _row('tomorrow', '2026-04-21', 2000, user: 'u2'),
  _row('refund', '2026-04-25', 1000, refund: true),
  _row('later', '2026-05-02', 80000, split: _sharedLater),
];
final _splits = [
  ExpenseSplitGroup(
    id: _sharedLater,
    householdId: _space,
    expenseId: 'later',
    payerUserId: 'u1',
    splitType: SplitType.equal,
    currency: 'EUR',
    totalAmountCents: 80000,
    createdAt: _stamp,
    updatedAt: _stamp,
    splitLines: [
      for (final user in ['u1', 'u2'])
        ExpenseSplitLine(
          id: 'line-$user',
          splitGroupId: _sharedLater,
          userId: user,
          amountCents: 40000,
          isSettled: false,
          createdAt: _stamp,
          updatedAt: _stamp,
        ),
    ],
  ),
];

List<Override> _overrides(
  DateTime Function() clock, {
  List<ExpenseEntry> unsent = const [],
  List<SharedBudget>? budgets,
}) => [
  currentUserIdProvider.overrideWithValue('u1'),
  homePeriodClockProvider.overrideWithValue(clock),
  appPreferredTimezoneProvider.overrideWithValue(null),
  homePeriodFinancialMonthStartDayProvider.overrideWithValue(17),
  homeFilterProvider.overrideWith(
    (ref) => HomeFilterNotifier()..setSelectedCurrency('EUR'),
  ),
  currencyRateTableProvider.overrideWith(
    (ref) async =>
        const CurrencyRateTable(baseCurrency: 'EUR', rates: {'EUR': 1}),
  ),
  // The feed holds the days it is asked for.
  dashboardCalendarTransactionsProvider.overrideWith(
    (ref, query) async => [
      for (final row in _rows)
        if (!row.date.isBefore(query.startDate!) &&
            !row.date.isAfter(query.endDate!))
          row,
    ],
  ),
  dashboardLocalOverlayTransactionsProvider.overrideWith((ref, q) => unsent),
  householdDashboardSplitsProvider.overrideWith((ref, q) => AsyncData(_splits)),
  householdMembersProvider.overrideWith((ref, id) => _Members()),
  householdBudgetsProvider.overrideWith(
    (ref, id) => _Budgets(
      budgets ?? [_budget('Together', BudgetPeriod.monthly, 100000)],
    ),
  ),
  recurringTransactionsProvider.overrideWith((ref, id) => _Recurring(ref, id)),
  recurringOccurrenceProjectionResolutionProvider.overrideWith(
    (ref, q) => const RecurringOccurrenceProjectionResolution(),
  ),
];

final _summary = householdDerivedSummaryProvider(
  HouseholdSummaryParams(
    householdId: _space,
    currency: 'EUR',
    startDate: DateTime(2026, 4, 17).toIso8601String(),
    endDate: DateTime(2026, 5, 16).toIso8601String(),
  ),
);

({int spent, int count, int budgetSpent, int budgetLeft, Map<String, int> by})
_figures(HouseholdSummary summary) => (
  spent: summary.totals.totalExpensesCents,
  count: summary.totals.transactionCount,
  budgetSpent: summary.budgets.single.spentCents,
  budgetLeft: summary.budgets.single.remainingCents,
  by: {
    for (final member in summary.memberContributions)
      member.userId: member.totalSpentCents,
  },
);

List<String> shownAmounts(WidgetTester tester) => [
  for (final text in tester.widgetList<AnimatedAmountText>(
    find.byType(AnimatedAmountText),
  ))
    if (text.symbol.isNotEmpty)
      '${text.symbol.trim()}${text.value.toStringAsFixed(0)}',
];

void main() {
  setUpAll(() async {
    // Member avatars read the signed-in user.
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://space.test',
      anonKey: 'test',
      authOptions: const FlutterAuthClientOptions(detectSessionInUri: false),
      httpClient: MockClient((request) async => http.Response('[]', 200)),
    );
  });

  Future<HouseholdSummary> read(ProviderContainer container) async {
    final subscription = container.listen(_summary, (_, __) {});
    for (var i = 0; i < 20 && !subscription.read().hasValue; i++) {
      await container.pump();
      await Future<void>.delayed(Duration.zero);
    }
    return subscription.read().requireValue!;
  }

  test("a Space's spent, budget and members stop at today", () async {
    var now = DateTime(2026, 4, 20, 12);
    final container = ProviderContainer(overrides: _overrides(() => now));
    addTearDown(container.dispose);
    var figures = _figures(await read(container));
    expect(figures.spent, 15000);
    expect(figures.count, 2);
    expect(figures.budgetSpent, 15000);
    expect(figures.budgetLeft, 85000);
    expect(figures.by, {'u1': 10000, 'u2': 5000});

    // The app stays open past midnight: no loading in between.
    now = DateTime(2026, 4, 21, 0, 1);
    container.invalidate(homeTodayProvider);
    figures = _figures(container.read(_summary).requireValue!);
    expect(figures.spent, 17000);
    expect(figures.by, {'u1': 10000, 'u2': 7000});

    // A refund counts from its own day.
    now = DateTime(2026, 4, 25);
    container.invalidate(homeTodayProvider);
    expect(_figures(container.read(_summary).requireValue!).spent, 16000);
  });

  test('a finished month is complete', () async {
    final container = ProviderContainer(
      overrides: _overrides(() => DateTime(2026, 6, 2)),
    );
    addTearDown(container.dispose);
    final figures = _figures(await read(container));
    expect(figures.spent, 96000);
    expect(figures.count, 5);
    expect(figures.budgetLeft, 4000);
    expect(figures.by, {'u1': 49000, 'u2': 47000});
  });

  test('an entry that is not sent yet counts from its own day', () async {
    final container = ProviderContainer(
      overrides: _overrides(
        () => DateTime(2026, 4, 20, 12),
        unsent: [
          _row('optimistic_today', '2026-04-20', 700),
          _row('optimistic_tomorrow', '2026-04-21', 900),
        ],
      ),
    );
    addTearDown(container.dispose);
    expect(_figures(await read(container)).spent, 15700);
  });

  test(
    'every budget counts its own period, by type, name and period',
    () async {
      final container = ProviderContainer(
        overrides: _overrides(
          // A Monday.
          () => DateTime(2026, 4, 20, 12),
          budgets: [
            _budget('外食', BudgetPeriod.weekly, 20000),
            _budget('外食', BudgetPeriod.monthly, 100000),
            _budget('Trips', BudgetPeriod.yearly, 500000),
            _budget('Mine', BudgetPeriod.daily, 1000, owner: 'u1'),
            _budget('Trips', BudgetPeriod.yearly, 1000, owner: 'u1'),
            _budget('Not mine', BudgetPeriod.monthly, 1000, owner: 'u2'),
          ],
        ),
      );
      addTearDown(container.dispose);
      final summary = await read(container);
      expect(
        [for (final b in summary.budgets) (b.name, b.period, b.amountCents)],
        [
          ('外食', BudgetPeriod.weekly, 20000),
          ('外食', BudgetPeriod.monthly, 100000),
          ('Trips', BudgetPeriod.yearly, 500000),
          ('Mine', BudgetPeriod.daily, 1000),
          ('Trips', BudgetPeriod.yearly, 1000),
        ],
      );
      expect(
        [for (final b in summary.budgets.take(4)) b.spentCents],
        [5000, 15000, 45000, 0],
      );
      // Home's own figure keeps its range.
      expect(summary.totals.totalExpensesCents, 15000);
    },
  );

  testWidgets('the Space cards show and open the days they count', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime(2026, 4, 20, 12);
    final routes = _Routes();
    final household = Household(
      id: _space,
      name: 'Shared',
      ownerId: 'u1',
      currency: 'EUR',
      createdAt: DateTime(2026, 1),
      updatedAt: DateTime(2026, 1),
    );
    const config = DashboardWidgetConfig(
      id: 'card',
      type: DashboardWidgetType.whereTheMoneyWent,
      order: 0,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._overrides(() => now),
          homePeriodSelectionStoreProvider.overrideWithValue(_Store()),
          financialMonthStartDayStateProvider.overrideWithValue(
            const AsyncData(17),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          navigatorObservers: [routes],
          home: Scaffold(
            body: ListView(
              children: [
                LazyHouseholdBudgetOverviewCard(
                  household: household,
                  config: config,
                  selectedCurrency: 'EUR',
                  referenceNow: now,
                ),
                LazyHouseholdMemberSpendingCard(
                  household: household,
                  config: config,
                  selectedCurrency: 'EUR',
                  referenceNow: now,
                  includeBudgetsInSummary: true,
                ),
                LazyHouseholdFairnessCard(
                  household: household,
                  config: config,
                  selectedCurrency: 'EUR',
                  referenceNow: now,
                  includeBudgetsInSummary: true,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    // Total and budget spent, budget left, then both members.
    expect(shownAmounts(tester), ['€150', '€150', '€850', '€100', '€50']);
    expect(find.text('Together · Monthly'), findsOneWidget);
    expect(
      {
        for (final member
            in tester
                .widget<GroupFairnessMeter>(find.byType(GroupFairnessMeter))
                .summary
                .memberContributions)
          member.userId: member.totalSpentCents,
      },
      {'u1': 10000, 'u2': 5000},
    );

    // Reads the page a tap opens without building it.
    final context = tester.element(find.byType(ListView));
    Widget opened() =>
        (routes.last! as MaterialPageRoute<dynamic>).builder(context);
    void tap(Finder inside) => tester
        .widgetList<GestureDetector>(
          find.ancestor(of: inside, matching: find.byType(GestureDetector)),
        )
        .first
        .onTap!();
    tap(find.byType(AnimatedProgressBar).first);
    final list = opened() as TransactionsPage;
    expect(list.initialStartDate, DateTime(2026, 4, 17));
    expect(list.initialEndDate, DateTime(2026, 4, 20));
    tap(find.text('Zoe').first);
    final member = opened() as HouseholdMemberDetailsPage;
    expect(member.initialStartDate, DateTime(2026, 4, 17));
    expect(member.initialEndDate, DateTime(2026, 4, 20));
    await tester.pumpWidget(const SizedBox());
  });
}
