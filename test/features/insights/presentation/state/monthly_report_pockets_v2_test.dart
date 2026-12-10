import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/insights/presentation/state/monthly_report_provider.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';

void main() {
  final month = DateTime(2026, 12, 1);
  const rates = CurrencyRateTable(baseCurrency: 'USD', rates: {'USD': 1.0});
  ExpenseEntry expense(String id, String category) => ExpenseEntry(
    id: id,
    date: DateTime(2026, 12, 5),
    createdAt: month,
    amountCents: 1000,
    currency: 'USD',
    category: category,
  );
  PocketEnvelope pocket({String calculationMode = 'legacy'}) => PocketEnvelope(
    id: 'env-food',
    name: 'Food',
    budgetAmountCents: 10000,
    spent: 20,
    currency: 'USD',
    rolloverGroupId: 'food',
    calculationMode: calculationMode,
    lastUpdated: month,
  );
  final transactions = [
    expense('a', 'groceries'),
    expense('b', 'travel'),
    expense('c', 'groceries'),
  ];

  test('legacy Pockets keep category drill-down rows', () {
    final inputs = buildMonthlyReportBudgetInputsForTesting(
      [pocket()],
      currencyCode: 'USD',
      rates: rates,
      aggregateSpentByEnvelopeId: const {},
      transactions: transactions,
      envelopeCategories: const {
        'env-food': ['groceries'],
      },
    );
    expect(inputs.single.sourceTransactionIds, ['a', 'c']);
  });

  test('V2 Pocket drill-down rows follow explicit decisions', () {
    final inputs = buildMonthlyReportBudgetInputsForTesting(
      [pocket(calculationMode: 'v2')],
      currencyCode: 'USD',
      rates: rates,
      aggregateSpentByEnvelopeId: const {},
      transactions: transactions,
      envelopeCategories: const {
        'env-food': ['groceries'],
      },
      assignments: PocketAssignmentIndex.from(const [
        PocketAssignment(
          expenseId: 'b',
          pocketId: 'food',
          state: PocketAssignmentState.include,
        ),
        PocketAssignment(
          expenseId: 'c',
          pocketId: 'food',
          state: PocketAssignmentState.exclude,
        ),
      ]),
    );
    expect(inputs.single.sourceTransactionIds, ['a', 'b']);
    expect(inputs.single.spent, 20, reason: 'spending comes from the Pocket');
  });
}
