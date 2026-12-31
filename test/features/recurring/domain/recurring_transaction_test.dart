import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:moneko/features/recurring/presentation/utils/recurring_occurrence_schedule.dart';

void main() {
  test('reminder identity survives schedule cache serialization', () {
    final rule = RecurrenceRule.fromJson({
      'anchor_date': '2026-09-10',
      'frequency': 'monthly',
      'is_reminder': true,
      'projection_enabled': false,
    });
    final restored = RecurrenceRule.fromJson(rule.copyWith().toJson());
    expect(restored.isReminder, isTrue);
    expect(restored.projectionEnabled, isFalse);
  });
  test('counted monthly previews restore the anchor day after February', () {
    final anchor = DateTime(2028, 1, 31);
    expect(RecurrenceRule.finalSlotDate(anchor, 'monthly', 1, 1), anchor);
    expect(
      RecurrenceRule.finalSlotDate(anchor, 'monthly', 1, 2),
      DateTime(2028, 2, 29),
    );
    expect(
      RecurrenceRule.finalSlotDate(anchor, 'monthly', 1, 3),
      DateTime(2028, 3, 31),
    );
    expect(
      RecurrenceRule.finalSlotDate(anchor, 'yearly', 1, 2147483647),
      isNull,
    );
  });
  test('the inclusive final day is active but no later slot is skippable', () {
    final end = DateTime(2026, 8, 15);
    final anchor = DateTime(2026, 7, 15);
    final transaction = RecurringTransaction(
      id: 'recurring-id',
      date: anchor,
      category: 'Housing',
      amount: 100,
      currency: 'USD',
      ownerType: 'me',
      privacyScope: 'full',
      recurrenceRule: RecurrenceRule(
        frequency: 'monthly',
        anchorDate: anchor,
        endDate: end,
      ),
      type: 'expense',
      attachments: const [],
      createdAt: anchor,
    );

    expect(transaction.isActiveOn(DateTime(2026, 8, 15, 23)), isTrue);
    expect(transaction.isActiveOn(DateTime(2026, 8, 16)), isFalse);
    expect(transaction.getNextSkippableOccurrence(DateTime(2026, 8, 14)), end);
    expect(
      transaction.getNextSkippableOccurrence(DateTime(2026, 8, 16)),
      isNull,
    );
  });

  test('next occurrence advances past skipped monthly occurrence', () {
    final transaction = RecurringTransaction(
      id: 'recurring-id',
      date: DateTime(2026, 7, 15),
      category: 'Housing',
      amount: 100,
      currency: 'USD',
      ownerType: 'me',
      privacyScope: 'full',
      recurrenceRule: RecurrenceRule(
        frequency: 'monthly',
        anchorDate: DateTime(2026, 7, 15),
        excludedDates: [DateTime(2026, 8, 15)],
      ),
      type: 'expense',
      attachments: const [],
      createdAt: DateTime(2026, 7, 1),
    );

    expect(
      transaction.getNextOccurrence(DateTime(2026, 8, 1)),
      DateTime(2026, 9, 15),
    );
  });

  test('next occurrence advances past consecutive skipped occurrences', () {
    final transaction = RecurringTransaction(
      id: 'recurring-id',
      date: DateTime(2026, 7, 15),
      category: 'Housing',
      amount: 100,
      currency: 'USD',
      ownerType: 'me',
      privacyScope: 'full',
      recurrenceRule: RecurrenceRule(
        frequency: 'monthly',
        anchorDate: DateTime(2026, 7, 15),
        excludedDates: [DateTime(2026, 8, 15), DateTime(2026, 9, 15)],
      ),
      type: 'expense',
      attachments: const [],
      createdAt: DateTime(2026, 7, 1),
    );

    expect(
      transaction.getNextOccurrence(DateTime(2026, 8, 1)),
      DateTime(2026, 10, 15),
    );
  });

  test('zero recurrence interval falls back to one interval', () {
    final transaction = RecurringTransaction(
      id: 'recurring-id',
      date: DateTime(2026, 7, 15),
      category: 'Housing',
      amount: 100,
      currency: 'USD',
      ownerType: 'me',
      privacyScope: 'full',
      recurrenceRule: RecurrenceRule(
        frequency: 'monthly',
        anchorDate: DateTime(2026, 7, 15),
        interval: 0,
      ),
      type: 'expense',
      attachments: const [],
      createdAt: DateTime(2026, 7, 1),
    );

    expect(
      transaction.getNextOccurrence(DateTime(2026, 8, 1)),
      DateTime(2026, 8, 15),
    );
  });

  test('a stored interval that is not whole is never due, and read safely', () {
    RecurringTransaction series(Object? interval) =>
        RecurringTransaction.fromJson({
          'id': 'series',
          'date': '2026-01-10',
          'category': 'housing',
          'amount_cents': 90000,
          'currency': 'JPY',
          'type': 'expense',
          'created_at': '2026-01-10T00:00:00Z',
          'recurrence_rule': {
            'frequency': 'monthly',
            'anchor_date': '2026-01-10',
            'interval': interval,
          },
        });
    final now = DateTime(2026, 6, 1);
    for (final (stored, interval) in [
      (null, null),
      ('', null),
      (2, 2),
      (2.0, 2),
      ('3', 3),
    ]) {
      final item = series(stored);
      expect(item.recurrenceRule!.interval, interval, reason: '$stored');
      expect(item.isActiveOn(now), isTrue, reason: '$stored');
    }
    for (final stored in [1.5, '1.5', 'x']) {
      final item = series(stored);
      final rule = item.recurrenceRule!;
      expect(item.isActiveOn(now), isFalse, reason: '$stored');
      expect(item.getNextSkippableOccurrence(now), isNull);
      expect(getOccurrencesList(item, now), isEmpty);
      expect(rule.latestSlotOnOrBefore(now), isNull);
      expect(
        projectRecurringTransactionsAsExpenseEntries(
          recurringTransactions: [item],
          rangeStart: DateTime(2026),
          rangeEnd: now,
          includeUnconfirmedOccurrences: true,
        ),
        isEmpty,
      );
      // Written back as it is stored, until the user chooses another.
      expect(rule.copyWith().toJson()['interval'], stored);
      expect(rule.copyWith(interval: 2).toJson()['interval'], 2);
    }
  });
}
