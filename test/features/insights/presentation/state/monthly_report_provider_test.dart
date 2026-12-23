import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/insights/domain/monthly_financial_report.dart';
import 'package:moneko/features/insights/presentation/state/monthly_report_provider.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';

ExpenseEntry _entry(String id, DateTime date) => ExpenseEntry(
      id: id,
      userId: 'user-1',
      date: date,
      amountCents: 1000,
      createdAt: date,
      type: 'expense',
      category: 'food',
      currency: 'USD',
    );

void main() {
  group('buildMonthlyReportBudgetInputsForTesting', () {
    test('omits budgets when the pockets backend is unavailable', () {
      final inputs = buildMonthlyReportBudgetInputsForTesting(
        [
          PocketEnvelope(
            id: 'env-food',
            name: 'Food',
            budgetAmountCents: 40000,
            spent: 100,
            currency: 'EUR',
            lastUpdated: DateTime(2026, 5, 1),
          ),
        ],
        sourceError:
            'Function public.user_financial_month_start_day(uuid) does not exist',
        currencyCode: 'EUR',
        rates: const CurrencyRateTable(
          baseCurrency: 'USD',
          rates: {'USD': 1, 'EUR': 1},
        ),
        aggregateSpentByEnvelopeId: const {},
      );

      expect(inputs, isEmpty);
    });

    test('uses rollover-adjusted available budget for report budget health',
        () {
      final inputs = buildMonthlyReportBudgetInputsForTesting(
        [
          PocketEnvelope(
            id: 'env-food',
            name: 'Food',
            budgetAmountCents: 40000,
            spent: 425,
            currency: 'EUR',
            rolloverEnabled: true,
            rolloverFromPreviousCents: 5000,
            availableBudgetCents: 45000,
            remainingCents: 2500,
            lastUpdated: DateTime(2026, 5, 1),
          ),
        ],
        currencyCode: 'EUR',
        rates: const CurrencyRateTable(
          baseCurrency: 'USD',
          rates: {'USD': 1, 'EUR': 1},
        ),
        aggregateSpentByEnvelopeId: const {},
      );

      expect(inputs.single.budgetAmount, 450);
      expect(inputs.single.spent, 425);
    });

    test('converts available budgets for multi-currency report selections', () {
      final inputs = buildMonthlyReportBudgetInputsForTesting(
        [
          PocketEnvelope(
            id: 'env-food',
            name: 'Food',
            budgetAmountCents: 40000,
            spent: 200,
            currency: 'USD',
            availableBudgetCents: 50000,
            remainingCents: 30000,
            lastUpdated: DateTime(2026, 5, 1),
          ),
        ],
        currencyCode: 'EUR',
        selectedCurrencies: const ['EUR', 'USD'],
        rates: const CurrencyRateTable(
          baseCurrency: 'USD',
          rates: {'USD': 1, 'EUR': 0.5},
        ),
        aggregateSpentByEnvelopeId: const {'env-food': 100},
      );

      expect(inputs.single.budgetAmount, 250);
      expect(inputs.single.spent, 100);
    });

    test('uses linked categories for pocket drilldown transaction ids', () {
      final inputs = buildMonthlyReportBudgetInputsForTesting(
        [
          PocketEnvelope(
            id: 'env-food',
            name: 'Food pocket',
            budgetAmountCents: 40000,
            spent: 100,
            currency: 'EUR',
            lastUpdated: DateTime(2026, 5, 1),
          ),
        ],
        currencyCode: 'EUR',
        rates: const CurrencyRateTable(
          baseCurrency: 'USD',
          rates: {'USD': 1, 'EUR': 1},
        ),
        aggregateSpentByEnvelopeId: const {},
        transactions: [
          _entry('groceries', DateTime(2026, 5, 2)).copyWith(
            category: 'Groceries',
            currency: 'EUR',
          ),
          _entry('transport', DateTime(2026, 5, 3)).copyWith(
            category: 'Transport',
            currency: 'EUR',
          ),
        ],
        envelopeCategories: const {
          'env-food': ['Groceries'],
        },
      );

      expect(inputs.single.sourceTransactionIds, ['groceries']);
    });
  });

  group('multi-cycle report budgets', () {
    const rates = CurrencyRateTable(
      baseCurrency: 'USD',
      rates: {'USD': 1, 'EUR': 1},
    );
    PocketsState cycleState(
      DateTime cycleStart,
      List<PocketEnvelope> pockets, {
      String? error,
    }) =>
        PocketsState.initial().copyWith(
          isLoading: false,
          periodMonth: cycleStart,
          saved: pockets,
          editing: pockets,
          error: error,
        );
    PocketEnvelope food(
      String id, {
      required int allocationCents,
      required double spent,
      int carryCents = 0,
    }) =>
        PocketEnvelope(
          id: id,
          name: 'Food',
          budgetAmountCents: allocationCents,
          spent: spent,
          currency: 'EUR',
          rolloverGroupId: 'food-lineage',
          rolloverEnabled: carryCents != 0,
          availableBudgetCents: allocationCents + carryCents,
          lastUpdated: DateTime(2026, 5, 1),
        );

    test('six months and a year budget every earlier cycle, oldest first', () {
      const selected = PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: null,
        currency: 'EUR',
        financialMonthStartDay: 25,
      );
      final anchored = selected.copyWith(periodMonth: DateTime(2026, 7, 25));

      final sixMonths = monthlyReportEarlierBudgetCyclesForTesting(
        anchored,
        range: MonthlyReportRange.sixMonths,
      );
      final year = monthlyReportEarlierBudgetCyclesForTesting(
        anchored,
        range: MonthlyReportRange.year,
      );

      expect(
        sixMonths.map((params) => params.periodMonth),
        [
          DateTime(2026, 2, 25),
          DateTime(2026, 3, 25),
          DateTime(2026, 4, 25),
          DateTime(2026, 5, 25),
          DateTime(2026, 6, 25),
        ],
      );
      expect(year, hasLength(11));
      expect(year.first.periodMonth, DateTime(2025, 8, 25));
      expect(year.every((params) => params.currency == 'EUR'), isTrue);
      for (final range in [MonthlyReportRange.week, MonthlyReportRange.month]) {
        expect(
          monthlyReportEarlierBudgetCyclesForTesting(anchored, range: range),
          isEmpty,
        );
      }
    });

    test('sums each cycle allocation and spending per Pocket lineage', () {
      final inputs = buildMonthlyReportRangeBudgetInputsForTesting(
        [
          (
            cycleStart: DateTime(2026, 5, 1),
            state: cycleState(DateTime(2026, 5, 1), [
              food('food-may', allocationCents: 30000, spent: 250),
            ]),
          ),
          (
            cycleStart: DateTime(2026, 6, 1),
            state: cycleState(DateTime(2026, 6, 1), [
              // Carry-over from May is not counted a second time.
              food(
                'food-june',
                allocationCents: 40000,
                spent: 300,
                carryCents: 5000,
              ),
            ]),
          ),
        ],
        currencyCode: 'EUR',
        rates: rates,
      );

      expect(inputs, hasLength(1));
      expect(inputs.single.name, 'Food');
      expect(inputs.single.budgetAmount, 700);
      expect(inputs.single.spent, 550);
    });

    test('leaves budgets out when any cycle could not load', () {
      final inputs = buildMonthlyReportRangeBudgetInputsForTesting(
        [
          (
            cycleStart: DateTime(2026, 5, 1),
            state: cycleState(
              DateTime(2026, 5, 1),
              const [],
              error: 'offline',
            ),
          ),
          (
            cycleStart: DateTime(2026, 6, 1),
            state: cycleState(DateTime(2026, 6, 1), [
              food('food-june', allocationCents: 40000, spent: 300),
            ]),
          ),
        ],
        currencyCode: 'EUR',
        rates: rates,
      );
      final neverLoaded = buildMonthlyReportRangeBudgetInputsForTesting(
        [
          (cycleStart: DateTime(2026, 5, 1), state: PocketsState.initial()),
          (
            cycleStart: DateTime(2026, 6, 1),
            state: cycleState(DateTime(2026, 6, 1), [
              food('food-june', allocationCents: 40000, spent: 300),
            ]),
          ),
        ],
        currencyCode: 'EUR',
        rates: rates,
      );

      expect(inputs, isEmpty);
      expect(neverLoaded, isEmpty);
    });
  });

  test('normalizes weekly recurring costs to a monthly average', () {
    final transaction = RecurringTransaction(
      id: 'weekly-class',
      date: DateTime(2026, 5, 2),
      category: 'Education',
      amount: 10,
      currency: 'EUR',
      ownerType: 'me',
      privacyScope: 'full',
      recurrenceRule: RecurrenceRule(
        frequency: 'weekly',
        anchorDate: DateTime(2026, 5, 2),
      ),
      type: 'expense',
      attachments: const [],
      createdAt: DateTime(2026, 5, 1),
    );

    expect(
      normalizedMonthlyRecurringAmountForTesting(transaction),
      closeTo(43.33, 0.01),
    );
  });

  test('partitions one bounded transaction load into report periods', () {
    final periods = partitionMonthlyReportTransactionsForTesting(
      [
        _entry('before-history', DateTime(2025, 10, 31)),
        _entry('historical-start', DateTime(2025, 11, 1)),
        _entry('previous-start', DateTime(2026, 4, 1)),
        _entry('previous-end', DateTime(2026, 4, 30)),
        _entry('current-start', DateTime(2026, 5, 1)),
        _entry('current-end', DateTime(2026, 5, 31, 18, 30)),
        _entry('after-current', DateTime(2026, 6, 1)),
      ],
      MonthlyReportPeriod(
        start: DateTime(2026, 5, 1),
        end: DateTime(2026, 5, 31),
        previousStart: DateTime(2026, 4, 1),
        previousEnd: DateTime(2026, 4, 30),
        historicalStart: DateTime(2025, 11, 1),
        compareMonthToDate: true,
      ),
    );

    expect(
      periods.current.map((entry) => entry.id),
      ['current-start', 'current-end'],
    );
    expect(
      periods.previous.map((entry) => entry.id),
      ['previous-start', 'previous-end'],
    );
    expect(
      periods.historical.map((entry) => entry.id),
      [
        'historical-start',
        'previous-start',
        'previous-end',
      ],
    );
  });

  test('week history clamps month-end dates instead of rolling forward', () {
    final period = monthlyReportPeriodForTesting(
      MonthlyReportQuery(
        monthStart: DateTime(2026, 8, 31),
        financialMonthStartDay: 31,
        range: MonthlyReportRange.week,
      ),
      now: DateTime(2026, 7, 14),
    );

    expect(period.start, DateTime(2026, 8, 31));
    expect(period.historicalStart, DateTime(2026, 2, 28));
  });

  test('completed monthly reports compare full financial periods', () {
    final completed = monthlyReportPeriodForTesting(
      MonthlyReportQuery(
        monthStart: DateTime(2026, 6, 25),
        financialMonthStartDay: 25,
      ),
      now: DateTime(2026, 7, 30),
    );
    final current = monthlyReportPeriodForTesting(
      MonthlyReportQuery(
        monthStart: DateTime(2026, 7, 25),
        financialMonthStartDay: 25,
      ),
      now: DateTime(2026, 7, 30),
    );

    expect(completed.compareMonthToDate, isFalse);
    expect(current.compareMonthToDate, isTrue);
  });

  test('cached reports preserve recurring and drilldown source metadata', () {
    final report = buildMonthlyFinancialReport(
      MonthlyReportInput(
        monthStart: DateTime(2026, 5),
        now: DateTime(2026, 5, 1),
        currencyCode: 'EUR',
        currentBalance: 1000,
        currentMonthTransactions: const [],
        previousMonthTransactions: const [],
        budgetItems: const [
          MonthlyReportBudgetInput(
            name: 'Food',
            budgetAmount: 500,
            spent: 100,
            sourceTransactionIds: ['food-row'],
          ),
        ],
        futureTransactions: [
          MonthlyReportTransactionInput(
            id: 'recurring-rent-20260510',
            date: DateTime(2026, 5, 10),
            amount: 500,
            type: 'expense',
            category: 'Rent',
            currencyCode: 'EUR',
            recurringId: 'rent',
          ),
        ],
        recurringItems: [
          MonthlyReportRecurringInput(
            id: 'weekly-class',
            name: 'Weekly class',
            amount: 10,
            monthlyAmount: 43.33,
            type: 'expense',
            currencyCode: 'EUR',
            nextDate: DateTime(2026, 5, 2),
          ),
        ],
      ),
    );

    final restored = roundTripMonthlyReportForTesting(report);

    expect(restored.budgetHealth.single.sourceTransactionIds, ['food-row']);
    expect(restored.subscriptions.items.single.monthlyAmount, 43.33);
    expect(restored.subscriptions.totalMonthlyAmount, 43.33);
    expect(restored.upcomingObligations.single.recurringId, 'rent');
    expect(
      restored.cashFlowForecast
          .firstWhere((point) => point.sourceTransactionId != null)
          .recurringId,
      'rent',
    );
  });

  test('report transactions keep actual recurring occurrence provenance', () {
    final actual = _entry('actual-rent', DateTime(2026, 5, 12)).copyWith(
      parentRecurringId: 'rent-template',
    );

    final input = monthlyReportTransactionInputForTesting(actual);

    expect(input.recurringId, 'rent-template');
  });

  test('a relevant change bypasses cached report snapshots', () {
    expect(shouldReadMonthlyReportCache(relevantChanges: 0), isTrue);
    expect(shouldReadMonthlyReportCache(relevantChanges: 1), isFalse);
  });

  group('report forecast of recurring payments', () {
    RecurringTransaction series(
      String id, {
      required String frequency,
      required DateTime anchor,
      DateTime? endDate,
      DateTime? stoppedAt,
      String type = 'expense',
    }) =>
        RecurringTransaction(
          id: id,
          date: anchor,
          category: id,
          amount: 25,
          currency: 'USD',
          ownerType: 'me',
          privacyScope: 'full',
          recurrenceRule: RecurrenceRule(
            frequency: frequency,
            anchorDate: anchor,
            endDate: endDate,
            stoppedAt: stoppedAt,
          ),
          type: type,
          attachments: const [],
          createdAt: DateTime(2026, 11, 1),
        );

    List<String> forecast({
      required List<RecurringTransaction> recurring,
      DateTime? periodStart,
      Iterable<ExpenseEntry> suppression = const <ExpenseEntry>[],
    }) =>
        monthlyReportFutureTransactionsForTesting(
          actualTransactions: const <ExpenseEntry>[],
          recurringTransactions: recurring,
          now: DateTime(2026, 12, 10, 9),
          periodStart: periodStart ?? DateTime(2026, 12, 1),
          periodEnd: DateTime(2026, 12, 31),
          currencyCode: 'USD',
          confirmedOccurrenceSuppressionEntries: suppression,
        )
            .map((entry) =>
                '${entry.parentRecurringId}:${entry.date.day}:${entry.type}')
            .toList();

    test('unpaid payments due after today in the period are forecast', () {
      expect(
        forecast(
          recurring: [
            series('rent', frequency: 'monthly', anchor: DateTime(2026, 1, 20)),
            series(
              'salary',
              frequency: 'monthly',
              anchor: DateTime(2026, 1, 25),
              type: 'income',
            ),
            series('paid', frequency: 'monthly', anchor: DateTime(2026, 1, 5)),
          ],
        ),
        ['rent:20:expense', 'salary:25:income'],
      );
    });

    test('confirmed or skipped slots, stopped and ended series are left out',
        () {
      expect(
        forecast(
          recurring: [
            series('gym', frequency: 'weekly', anchor: DateTime(2026, 12, 3)),
            series(
              'stopped',
              frequency: 'monthly',
              anchor: DateTime(2026, 1, 20),
              stoppedAt: DateTime(2026, 12, 1),
            ),
            series(
              'ended',
              frequency: 'monthly',
              anchor: DateTime(2026, 1, 20),
              endDate: DateTime(2026, 12, 15),
            ),
          ],
          suppression: buildConfirmedOccurrenceSuppressionEntries(
            recurringId: 'gym',
            confirmedScheduledDates: [DateTime(2026, 12, 17)],
          ),
        ),
        ['gym:24:expense', 'gym:31:expense'],
      );
    });

    test('a later week starts the forecast at its own first day', () {
      expect(
        forecast(
          recurring: [
            series('gym', frequency: 'weekly', anchor: DateTime(2026, 12, 3)),
          ],
          periodStart: DateTime(2026, 12, 21),
        ),
        ['gym:24:expense', 'gym:31:expense'],
      );
    });
  });
}
