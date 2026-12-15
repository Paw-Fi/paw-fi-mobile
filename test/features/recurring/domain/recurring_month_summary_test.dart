import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/recurring_month_summary.dart';

void main() {
  group('calculateRecurringMonthlyCommittedAmount', () {
    test('uses the confirmed current-month amount delta', () {
      final summary = RecurringSeriesSummary(
        transaction: _monthlyTransaction(amount: 500),
        nextOccurrenceDate: DateTime(2026, 8, 7),
        latestActionableOccurrenceDate: null,
        currentMonthConfirmedAmountDeltaCents: -500,
      );

      expect(calculateRecurringMonthlyCommittedAmount(summary), 495);
    });

    test(
      'uses the template monthly amount when no occurrence is confirmed',
      () {
        final summary = RecurringSeriesSummary(
          transaction: _monthlyTransaction(amount: 500),
          nextOccurrenceDate: DateTime(2026, 8, 7),
          latestActionableOccurrenceDate: null,
        );

        expect(calculateRecurringMonthlyCommittedAmount(summary), 500);
      },
    );

    test('preserves the monthly equivalents for each supported cadence', () {
      const expected = {
        ('daily', 5): 120 * (30.0 / 5),
        ('weekly', 5): 120 * (4.333333333333333 / 5),
        ('biweekly', 1): 120 * 2.1666666666666667,
        ('monthly', 3): 120 / 3,
        ('yearly', 1): 120 / 12,
        ('yearly', 2): 120 / 24,
      };
      final date = DateTime(2026, 8, 7);
      for (final entry in expected.entries) {
        final (frequency, interval) = entry.key;
        final summary = RecurringSeriesSummary(
          transaction: _monthlyTransaction(amount: 120).copyWith(
            recurrenceRule: RecurrenceRule(
              frequency: frequency,
              interval: interval,
              anchorDate: date,
            ),
          ),
          nextOccurrenceDate: date,
          latestActionableOccurrenceDate: null,
        );
        expect(calculateRecurringMonthlyCommittedAmount(summary), entry.value);
      }
    });
  });
}

RecurringTransaction _monthlyTransaction({required double amount}) {
  return RecurringTransaction(
    id: 'recurring-1',
    date: DateTime(2026, 1, 7),
    category: 'Bills',
    amount: amount,
    currency: 'SGD',
    ownerType: 'me',
    privacyScope: 'full',
    recurrenceRule: RecurrenceRule(
      frequency: 'monthly',
      anchorDate: DateTime(2026, 1, 7),
    ),
    type: 'expense',
    attachments: const [],
    createdAt: DateTime.utc(2026, 1, 1),
  );
}
