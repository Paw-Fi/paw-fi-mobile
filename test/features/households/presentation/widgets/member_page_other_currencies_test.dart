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
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/financial_month_start_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';
import 'package:moneko/features/home/presentation/widgets/animated_amount_text.dart';
import 'package:moneko/features/home/presentation/widgets/customizable_dashboard/dashboard_config.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/entities/shared_budget.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/pages/household_member_details_page.dart';
import 'package:moneko/features/households/presentation/providers/household_derived_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/widgets/household_dashboard_lazy_widgets.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/transaction_list_tile.dart';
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

class _Budgets extends HouseholdBudgetsNotifier {
  _Budgets() : super(_Repository(), _space);
  @override
  Future<void> load() async => state = const AsyncData(<SharedBudget>[]);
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

ExpenseEntry _row(
  String id,
  int cents,
  String currency, {
  required String user,
  String? split,
}) => ExpenseEntry.fromJson({
  'id': id,
  'user_id': user,
  'household_id': _space,
  'date': '2026-04-18',
  'created_at': '2026-04-18T09:00:00Z',
  'amount_cents': cents,
  'currency': currency,
  'category': 'groceries',
  'merchant': id,
  'type': 'expense',
  'split_group_id': split,
});

// One euro is two dollars. Max: 50.00 EUR, 46.90 USD (23.45 EUR) and half of
// a shared 20.00 USD (5.00 EUR): 78.45 EUR. Zoe: 100.00 EUR and the other
// half: 105.00 EUR.
const _sharedDollars = '00000000-0000-0000-0000-0000000000bb';
final _rows = [
  _row('Market', 10000, 'EUR', user: 'u1'),
  _row('Bakery', 5000, 'EUR', user: 'u2'),
  _row('Diner', 4690, 'USD', user: 'u2'),
  _row('Cinema', 2000, 'USD', user: 'u1', split: _sharedDollars),
];
final _splits = [
  ExpenseSplitGroup(
    id: _sharedDollars,
    householdId: _space,
    expenseId: 'Cinema',
    payerUserId: 'u1',
    splitType: SplitType.equal,
    currency: 'USD',
    totalAmountCents: 2000,
    createdAt: _stamp,
    updatedAt: _stamp,
    splitLines: [
      for (final user in ['u1', 'u2'])
        ExpenseSplitLine(
          id: 'line-$user',
          splitGroupId: _sharedDollars,
          userId: user,
          amountCents: 1000,
          isSettled: false,
          createdAt: _stamp,
          updatedAt: _stamp,
        ),
    ],
  ),
];
const _rates = CurrencyRateTable(
  baseCurrency: 'EUR',
  rates: {'EUR': 1, 'USD': 2},
);

List<Override> _overrides(List<String> selectedCurrencies) => [
  currentUserIdProvider.overrideWithValue('u1'),
  homePeriodClockProvider.overrideWithValue(() => DateTime(2026, 4, 20)),
  appPreferredTimezoneProvider.overrideWithValue(null),
  homeFilterProvider.overrideWith(
    (ref) => HomeFilterNotifier()
      ..setSelectedCurrency('EUR')
      ..setSelectedCurrencies(selectedCurrencies),
  ),
  currencyRateTableProvider.overrideWith((ref) async => _rates),
  // The feed holds the currencies that are selected.
  dashboardCalendarTransactionsProvider.overrideWith(
    (ref, query) async => [
      for (final row in _rows)
        if (selectedCurrencies.contains(row.currency)) row,
    ],
  ),
  dashboardLocalOverlayTransactionsProvider.overrideWith((ref, q) => const []),
  householdDashboardSplitsProvider.overrideWith((ref, q) => AsyncData(_splits)),
  householdMembersProvider.overrideWith((ref, id) => _Members()),
  householdBudgetsProvider.overrideWith((ref, id) => _Budgets()),
  recurringTransactionsProvider.overrideWith((ref, id) => _Recurring(ref, id)),
  recurringOccurrenceProjectionResolutionProvider.overrideWith(
    (ref, q) => const RecurringOccurrenceProjectionResolution(),
  ),
  homePeriodSelectionStoreProvider.overrideWithValue(_Store()),
  homePeriodFinancialMonthStartDayProvider.overrideWithValue(17),
  financialMonthStartDayStateProvider.overrideWithValue(const AsyncData(17)),
];

List<String> _shownAmounts(WidgetTester tester) => [
  for (final text in tester.widgetList<AnimatedAmountText>(
    find.byType(AnimatedAmountText),
  ))
    if (text.symbol.isNotEmpty)
      '${text.symbol.trim()}${text.value.toStringAsFixed(2)}',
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

  /// Shows the member card and returns the page that a tap on Max opens.
  Future<HouseholdMemberDetailsPage> openMax(
    WidgetTester tester,
    List<String> selectedCurrencies,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final routes = _Routes();
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(selectedCurrencies),
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          navigatorObservers: [routes],
          home: Scaffold(
            body: ListView(
              children: [
                LazyHouseholdMemberSpendingCard(
                  household: Household(
                    id: _space,
                    name: 'Shared',
                    ownerId: 'u1',
                    currency: 'EUR',
                    createdAt: DateTime(2026, 1),
                    updatedAt: DateTime(2026, 1),
                  ),
                  config: const DashboardWidgetConfig(
                    id: 'card',
                    type: DashboardWidgetType.whereTheMoneyWent,
                    order: 0,
                  ),
                  selectedCurrency: 'EUR',
                  referenceNow: DateTime(2026, 4, 20, 12),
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

    // Reads the page a tap opens without building it.
    final context = tester.element(find.byType(ListView));
    tester
        .widgetList<GestureDetector>(
          find.ancestor(
            of: find.text('Max').first,
            matching: find.byType(GestureDetector),
          ),
        )
        .first
        .onTap!();
    return (routes.last! as MaterialPageRoute<dynamic>).builder(context)
        as HouseholdMemberDetailsPage;
  }

  testWidgets(
    "a member's page counts the other currencies like the member card",
    (tester) async {
      final page = await openMax(tester, ['EUR', 'USD']);
      // The card: Zoe, then Max, both currencies in euros.
      expect(_shownAmounts(tester), ['€105.00', '€78.45']);

      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(['EUR', 'USD']),
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: page,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // The page: the same total, and a row for each of Max's three entries
      // in the currency it was paid in.
      expect(find.text('€78.45'), findsWidgets);
      expect(
        {
          for (final row in tester.widgetList<TransactionListTile>(
            find.byType(TransactionListTile),
          ))
            row.transactionId: '${row.amount} ${row.currency}',
        },
        {'Bakery': '50.0 EUR', 'Diner': '46.9 USD', 'Cinema': '10.0 USD'},
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    "with one currency selected the page keeps to it, like the card",
    (tester) async {
      final page = await openMax(tester, ['EUR']);
      expect(_shownAmounts(tester), ['€100.00', '€50.00']);
      expect(page.currencyRates, isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
