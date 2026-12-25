import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/utils/calendar_date.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/insights/domain/monthly_financial_report.dart';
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

class _Transactions extends TransactionsFeedService {
  _Transactions(this.rows);

  final List<Map<String, dynamic>> rows;

  @override
  Future<List<ExpenseEntry>> fetchAllPages(TransactionsFeedQuery query) async =>
      rows.map(ExpenseEntry.fromJson).toList(growable: false);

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

/// A page row as the server sends it: a positive amount in cents, the type for
/// the direction, and the counting fields.
Map<String, dynamic> _row(
  String id,
  int amountCents, {
  String type = 'expense',
  String category = 'groceries',
  String? merchant,
  String analyticsClass = 'consumer_spend',
  int spendingMultiplier = 1,
  bool countsTowardIncome = false,
  String? bankAccountId,
  DateTime? date,
  String currency = 'USD',
  String? recurringId,
}) => {
  'id': id,
  'user_id': 'owner',
  'date': formatDateOnlyYmd(date ?? _today),
  'amount_cents': amountCents,
  'currency': currency,
  'category': category,
  'merchant': merchant,
  'created_at': _today.toUtc().toIso8601String(),
  'type': type,
  'bank_account_id': bankAccountId,
  'parent_recurring_id': recurringId,
  'analytics_class': analyticsClass,
  'analytics_is_final': true,
  'analytics_spending_multiplier': spendingMultiplier,
  'analytics_counts_toward_income': countsTowardIncome,
};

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
    List<Map<String, dynamic>> transactions = const [],
    bool hasNetWorth = true,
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
        transactionsFeedServiceProvider.overrideWithValue(
          _Transactions(transactions),
        ),
        dashboardLocalOverlayTransactionsProvider.overrideWith(
          (ref, query) => const [],
        ),
        currencyRateTableProvider.overrideWith(
          (ref) async => const CurrencyRateTable(
            baseCurrency: 'USD',
            rates: {'USD': 1, 'EUR': 1},
          ),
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
            hasNetWorth: hasNetWorth,
            walletBalances: const {},
          ),
        ),
        walletsHistoryProvider.overrideWith(
          (ref, query) async => WalletsHistorySummary(
            availableMonths: const [],
            netWorthSeries: [
              WalletNetWorthPoint(
                monthStart: DateTime(2020),
                netWorthCents: 40000,
              ),
            ],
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

  final movedAndSpent = [
    _row(
      'salary',
      300000,
      type: 'income',
      category: 'salary',
      analyticsClass: 'income',
      spendingMultiplier: 0,
      countsTowardIncome: true,
    ),
    _row('food', 10000, merchant: 'Grocer'),
    // A refund lowers its category's spending; it is not income.
    _row(
      'refund',
      4000,
      type: 'income',
      merchant: 'Grocer',
      analyticsClass: 'refund',
      spendingMultiplier: -1,
      bankAccountId: 'bank',
    ),
    // Both legs of a transfer between two wallets.
    _row(
      'transfer:move:out',
      50000,
      category: 'transfers',
      analyticsClass: 'transfer_out',
      spendingMultiplier: 0,
    ),
    _row(
      'transfer:move:in',
      50000,
      type: 'income',
      category: 'transfers',
      analyticsClass: 'transfer_in',
      spendingMultiplier: 0,
    ),
    // The bank reports a transfer and a card payment as plain rows.
    _row(
      'bank-transfer',
      70000,
      category: 'transfers',
      merchant: 'Savings',
      analyticsClass: 'transfer_out',
      spendingMultiplier: 0,
      bankAccountId: 'bank',
    ),
    _row(
      'card-payment',
      80000,
      category: 'debt payments',
      merchant: 'Card issuer',
      analyticsClass: 'debt_payment',
      spendingMultiplier: 0,
      bankAccountId: 'bank',
    ),
  ];

  test('transfers and card payments count nowhere and a refund lowers '
      'spending', () async {
    final snapshot = await settled(
      app(
        pockets: (m) => _loadedPockets(m, 50000),
        transactions: movedAndSpent,
      ),
      month,
    );
    final report = snapshot.report;
    expect(report.overview.income, 3000);
    expect(report.overview.spending, 60);
    expect(report.trendSummary.netCashFlow, 2940);
    expect(report.budgetPlan.totalSpent, 60);
    expect(report.budgetPlan.unbudgetedSpent, 60);
    expect(report.merchantConcentration.map((item) => item.name), ['Grocer']);
    expect(report.merchantConcentration.single.amount, 60);
    expect(report.merchantConcentration.single.spendingShare, 1);
  });

  test('what a Pocket counts is not unbudgeted, whatever its name', () async {
    final container = app(
      pockets: (m) {
        PocketEnvelope pocket(String name, String currency) => PocketEnvelope(
          id: name,
          name: name,
          currency: currency,
          budgetAmountCents: 50000,
          spent: 0,
          lastUpdated: m,
          calculationMode: 'v2',
        );
        return _loadedPockets(m, 0).copyWith(
          editing: [pocket('Food', 'USD'), pocket('Abroad', 'EUR')],
          envelopeCategories: {
            'Food': ['groceries', 'restaurants'],
            'Abroad': ['travel'],
          },
        );
      },
      transactions: [
        _row('food', 10000),
        _row('dinner', 2000, category: 'restaurants'),
        _row('hotel', 4000, category: 'travel', currency: 'EUR'),
        // The euro Pocket counts euros only.
        _row('train', 700, category: 'travel'),
        _row('bus', 500, category: 'transport'),
        // Same name as a Pocket, but no Pocket counts it.
        _row('snack', 300, category: 'food'),
      ],
    );
    container.read(homeFilterProvider.notifier).setSelectedCurrencies([
      'USD',
      'EUR',
    ]);
    final report = (await settled(container, month)).report;
    expect(report.budgetPlan.totalSpent, 175);
    expect(report.budgetPlan.unbudgetedSpent, 15);
  });

  group('price increase', () {
    final before = DateTime(_today.year, _today.month, _today.day - 5);
    RecurringTransaction gym() => RecurringTransaction(
      id: 'gym',
      date: _tomorrow,
      category: 'health',
      merchant: 'Gym',
      amount: 30,
      currency: 'USD',
      ownerType: 'me',
      privacyScope: 'full',
      recurrenceRule: RecurrenceRule(
        frequency: 'monthly',
        anchorDate: _tomorrow,
      ),
      type: 'expense',
      attachments: const [],
      createdAt: DateTime(2026, 1, 1),
    );
    Future<MonthlySubscriptionStatus> status(
      List<Map<String, dynamic>> transactions,
    ) async {
      final snapshot = await settled(
        app(
          pockets: (m) => _loadedPockets(m, 50000),
          series: [gym()],
          transactions: transactions,
        ),
        month,
      );
      return snapshot.report.subscriptions.items.single.status;
    }

    test('is not taken from another purchase', () async {
      expect(
        await status([
          _row('pharmacy', 800, category: 'health', date: before),
          _row('drink', 300, merchant: 'Gym', currency: 'EUR', date: before),
        ]),
        MonthlySubscriptionStatus.upcoming,
      );
      expect(
        await status([
          _row(
            'paid',
            3000,
            category: 'health',
            merchant: 'Gym',
            recurringId: 'gym',
            date: DateTime(before.year, before.month, before.day - 1),
          ),
          _row('drink', 300, merchant: 'Gym', date: before),
        ]),
        MonthlySubscriptionStatus.upcoming,
      );
    });

    test('is seen against the last payment', () async {
      expect(
        await status([
          _row(
            'paid',
            2500,
            category: 'health',
            date: before,
            recurringId: 'gym',
          ),
        ]),
        MonthlySubscriptionStatus.priceIncrease,
      );
      // Paid before the series was set up.
      expect(
        await status([_row('paid', 2500, merchant: 'Gym', date: before)]),
        MonthlySubscriptionStatus.priceIncrease,
      );
    });
  });

  test(
    'a planned transfer is not forecast, a planned loan payment is',
    () async {
      final snapshot = await settled(
        app(
          pockets: (m) => _loadedPockets(m, 50000),
          transactions: [
            _row(
              'transfer:planned:out',
              60000,
              category: 'transfers',
              analyticsClass: 'transfer_out',
              spendingMultiplier: 0,
              date: _tomorrow,
            ),
            _row(
              'transfer:planned:in',
              60000,
              type: 'income',
              category: 'transfers',
              analyticsClass: 'transfer_in',
              spendingMultiplier: 0,
              date: _tomorrow,
            ),
            _row(
              'loan',
              5000,
              category: 'debt payments',
              analyticsClass: 'debt_payment',
              spendingMultiplier: 0,
              date: _tomorrow,
            ),
          ],
        ),
        month,
      );
      final report = snapshot.report;
      expect(report.upcomingObligations.single.sourceTransactionId, 'loan');
      expect(report.safeToSpend.futureIncome, 0);
      expect(report.overview.forecastedBalance, 950);
      expect(report.overview.spending, 0);
    },
  );

  test('a report saved with the old totals is rebuilt, not shown', () async {
    ProviderContainer reopen() => app(
      pockets: (m) => _loadedPockets(m, 50000),
      transactions: movedAndSpent,
    );
    String key(String version) {
      final cycle = financialCycleForDate(_today, startDay: startDay);
      final start = formatFinancialPeriodDate(cycle.start);
      final end = formatFinancialPeriodDate(cycle.end);
      return 'monthly-report:$version:owner:personal:personal:$start:'
          'fmsd$startDay:month:$start:$end:USD:default:en';
    }

    await settled(reopen(), month);
    final saved = await db.getJsonCache(
      namespace: 'monthly_report',
      cacheKey: key('v12'),
    );
    expect(saved, isNotNull);
    await db.upsertJsonCache(
      namespace: 'monthly_report',
      cacheKey: key('v11'),
      payload: {
        ...saved!.payload,
        'overview': {...saved.payload['overview'] as Map, 'income': 3540.0},
      },
    );
    await db.deleteJsonCache(namespace: 'monthly_report', cacheKey: key('v12'));

    final firstShown = Completer<MonthlyFinancialReportSnapshot>();
    reopen().listen(monthlyFinancialReportProvider(month), (_, next) {
      final snapshot = next.valueOrNull;
      if (snapshot != null && !firstShown.isCompleted) {
        firstShown.complete(snapshot);
      }
    });
    expect((await firstShown.future).report.overview.income, 3000);
  });

  test('a wallet total that misses a bank wallet is no balance', () async {
    Future<MonthlyFinancialReportSnapshot> load({required bool hasNetWorth}) =>
        settled(
          app(
            pockets: (m) => _loadedPockets(m, 50000),
            hasNetWorth: hasNetWorth,
          ),
          month,
        );

    final known = (await load(hasNetWorth: true)).report;
    expect(known.overview.currentBalance, 1000);
    expect(known.netWorthTrend?.change, 600);

    final unknown = (await load(hasNetWorth: false)).report;
    final saved = roundTripMonthlyReportForTesting(unknown);
    for (final item in [unknown, saved]) {
      expect(item.overview.currentBalance, isNull);
      expect(item.overview.forecastedBalance, isNull);
      expect(item.netWorthTrend, isNull);
      expect(item.cashFlowHealth, isNull);
      expect(item.cashFlowForecast, isEmpty);
    }
  });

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
