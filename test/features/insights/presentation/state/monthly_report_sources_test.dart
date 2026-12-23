import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/insights/presentation/state/monthly_report_provider.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_models.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.test');
}

class _NoTransactions extends TransactionsFeedService {
  @override
  Future<List<ExpenseEntry>> fetchAllPages(TransactionsFeedQuery query) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Pockets extends StateNotifier<PocketsState> implements PocketsNotifier {
  _Pockets(super.state, this.onLoad);

  final PocketsState Function() onLoad;

  @override
  Future<void> load({bool bypassCache = false, bool force = false}) async {
    state = onLoad();
  }

  void show(PocketsState next) => state = next;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Recurring extends RecurringTransactionsNotifier {
  _Recurring(super.ref, super.householdId, this.series, {bool loaded = false}) {
    if (loaded) unawaited(loadRecurringTransactions('owner'));
  }

  final List<RecurringTransaction> series;

  @override
  Future<void> loadRecurringTransactions(
    String userId, {
    int limit = 250,
    bool forceRefresh = false,
  }) async {
    state = state.copyWith(data: AsyncValue.data(series), hasLoadedOnce: true);
  }
}

final _today = DateTime.now();
final _tomorrow = DateTime(_today.year, _today.month, _today.day + 1);

PocketsState _loadedPockets(DateTime month, int budgetCents) =>
    PocketsState.initial().copyWith(
      isLoading: false,
      periodMonth: month,
      editing: [
        PocketEnvelope(
          id: 'food-${month.month}',
          name: 'Food',
          currency: 'USD',
          budgetAmountCents: budgetCents,
          spent: 0,
          lastUpdated: month,
        ),
      ],
    );

PocketsState _failedPockets() =>
    PocketsState.initial().copyWith(isLoading: false, error: 'read failed');

RecurringTransaction _daily() => RecurringTransaction(
  id: 'rent',
  date: _tomorrow,
  category: 'rent',
  amount: 25,
  currency: 'USD',
  ownerType: 'me',
  privacyScope: 'full',
  recurrenceRule: RecurrenceRule(
    frequency: 'daily',
    anchorDate: _tomorrow,
    endDate: _tomorrow,
  ),
  type: 'expense',
  attachments: const [],
  createdAt: DateTime(2026, 1, 1),
);

/// The report over its real provider, with only its sources replaced.
void main() {
  late MonekoDatabase db;
  late SharedPreferences prefs;

  // A cycle that starts today keeps tomorrow inside the period on any date.
  final startDay = _today.day > 28 ? 28 : _today.day;
  MonthlyReportQuery query(MonthlyReportRange range) =>
      MonthlyReportQuery(monthStart: _today, range: range);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    db = MonekoDatabase.inMemory();
  });
  tearDown(() => db.close());

  ProviderContainer app({
    required PocketsState Function(DateTime month) pockets,
    PocketsState Function(DateTime month)? reloaded,
    List<RecurringTransaction> series = const [],
    Future<List<RecurringOccurrenceTimelineItem>> Function()? occurrences,
  }) {
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authProvider.overrideWith(_Auth.new),
        localDatabaseProvider.overrideWith((ref) async => db),
        financialMonthStartDayProvider.overrideWithValue(startDay),
        householdScopeProvider.overrideWithValue(
          const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: {},
          ),
        ),
        selectedHomeCurrencyCodeProvider.overrideWithValue('USD'),
        transactionsFeedServiceProvider.overrideWithValue(_NoTransactions()),
        dashboardLocalOverlayTransactionsProvider.overrideWith(
          (ref, query) => const [],
        ),
        currencyRateTableProvider.overrideWith(
          (ref) async =>
              const CurrencyRateTable(baseCurrency: 'USD', rates: {'USD': 1}),
        ),
        pocketsProvider.overrideWith((ref, params) {
          final month = params.periodMonth!;
          return _Pockets(pockets(month), () => (reloaded ?? pockets)(month));
        }),
        recurringTransactionsProvider.overrideWith(
          (ref, householdId) =>
              _Recurring(ref, householdId, series, loaded: occurrences != null),
        ),
        recurringOccurrenceTimelineProvider.overrideWith((ref, query) async {
          final items = await (occurrences?.call() ?? Future.value(const []));
          return [
            for (final RecurringOccurrenceTimelineItem item in items)
              if (!item.scheduledOccurrenceDate.isBefore(query.startDate)) item,
          ];
        }),
        walletsMonthSnapshotProvider.overrideWith(
          (ref, query) async => WalletsMonthSnapshot(
            monthStart: query.monthStart,
            monthEndExclusive: query.monthStart,
            incomeTotalCents: 0,
            spentTotalCents: 0,
            netWorthCents: 100000,
            walletBalances: const {},
          ),
        ),
        walletsHistoryProvider.overrideWith(
          (ref, query) async => const WalletsHistorySummary(
            availableMonths: [],
            netWorthSeries: [],
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<MonthlyFinancialReportSnapshot> settled(
    ProviderContainer container,
    MonthlyReportQuery query,
  ) async {
    final provider = monthlyFinancialReportProvider(query);
    container.listen(provider, (_, _) {});
    for (var i = 0; i < 200; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final value = container.read(provider);
      if (value.hasError) fail('${value.error}\n${value.stackTrace}');
      final snapshot = value.valueOrNull;
      if (!value.isLoading && snapshot != null && !snapshot.isRefreshing) {
        return snapshot;
      }
    }
    fail('the report never settled');
  }

  final month = query(MonthlyReportRange.month);

  RecurringOccurrenceTimelineItem slot(String status, {String? actualId}) =>
      RecurringOccurrenceTimelineItem(
        scheduledOccurrenceDate: _tomorrow,
        status: status,
        actualTransactionId: actualId,
      );

  test('an unpaid payment due tomorrow lowers the forecast', () async {
    final report = await settled(
      app(pockets: (m) => _loadedPockets(m, 50000), series: [_daily()]),
      month,
    );
    expect(report.report.upcomingObligations, hasLength(1));
    expect(report.report.overview.forecastedBalance, 975);
  });

  for (final (name, item) in [
    ('skipped', slot('skipped')),
    ('paid on another device', slot('confirmed', actualId: 'actual-1')),
  ]) {
    test('a payment $name is not forecast when a cached report refreshes '
        'before its occurrences load', () async {
      PocketsState pockets(DateTime m) => _loadedPockets(m, 50000);
      await settled(app(pockets: pockets, series: [_daily()]), month);

      final reopened = await settled(
        app(
          pockets: pockets,
          series: [_daily()],
          occurrences: () =>
              Future.delayed(const Duration(milliseconds: 40), () => [item]),
        ),
        month,
      );
      expect(reopened.report.upcomingObligations, isEmpty);
      expect(reopened.report.overview.forecastedBalance, 1000);
    });
  }

  test('a failed Pockets read keeps the same report\'s budgets after a '
      'restart, and invents none for another', () async {
    final loaded = await settled(
      app(pockets: (m) => _loadedPockets(m, 50000)),
      month,
    );
    expect(loaded.report.budgetPlan.totalBudgeted, 500);

    final restarted = app(pockets: (_) => _failedPockets());
    expect(
      (await settled(restarted, month)).report.budgetPlan.totalBudgeted,
      500,
    );
    expect(
      (await settled(
        restarted,
        query(MonthlyReportRange.sixMonths),
      )).report.budgetPlan.totalBudgeted,
      0,
    );
  });

  test(
    'pull to refresh retries an earlier month whose budgets failed',
    () async {
      final sixMonths = query(MonthlyReportRange.sixMonths);
      final selected = sixMonths
          .normalized(financialMonthStartDay: startDay)
          .monthStart;
      var failedOnce = false;
      final container = app(
        pockets: (m) {
          if (m != selected && !failedOnce) {
            failedOnce = true;
            return _failedPockets();
          }
          return _loadedPockets(m, 10000);
        },
        reloaded: (m) => _loadedPockets(m, 10000),
      );
      expect(
        (await settled(container, sixMonths)).report.budgetPlan.totalBudgeted,
        0,
      );

      await container
          .read(monthlyFinancialReportProvider(sixMonths).notifier)
          .refreshReport();
      expect(
        (await settled(container, sixMonths)).report.budgetPlan.totalBudgeted,
        600,
      );
    },
  );

  test('an earlier month that reloads by itself updates the report', () async {
    final sixMonths = query(MonthlyReportRange.sixMonths);
    final container = app(pockets: (m) => _loadedPockets(m, 10000));
    expect(
      (await settled(container, sixMonths)).report.budgetPlan.totalBudgeted,
      600,
    );
    final earlier = monthlyReportEarlierBudgetCyclesForTesting(
      PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: sixMonths
            .normalized(financialMonthStartDay: startDay)
            .monthStart,
        currency: 'USD',
        selectedCurrencies: container
            .read(homeFilterProvider)
            .normalizedSelectedCurrencies,
        financialMonthStartDay: startDay,
        includeUpcomingRecurring: false,
      ),
      range: MonthlyReportRange.sixMonths,
    ).first;
    (container.read(pocketsProvider(earlier).notifier) as _Pockets).show(
      _loadedPockets(earlier.periodMonth!, 30000),
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));

    expect(
      (await settled(container, sixMonths)).report.budgetPlan.totalBudgeted,
      800,
    );
  });
}
