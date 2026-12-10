import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/recurring_classification.dart';

RecurringTransaction _series({
  String id = 'series',
  String type = 'expense',
  bool isReminder = false,
  String frequency = 'monthly',
  String? splitGroupId,
  DateTime? stoppedAt,
}) => RecurringTransaction(
  id: id,
  date: DateTime(2026, 1, 1),
  category: 'rent',
  description: 'Rent',
  amount: isReminder ? 0 : 100,
  currency: 'EUR',
  ownerType: 'me',
  privacyScope: 'full',
  splitGroupId: splitGroupId,
  recurrenceRule: RecurrenceRule(
    frequency: frequency,
    anchorDate: DateTime(2026, 1, 1),
    isReminder: isReminder,
    stoppedAt: stoppedAt,
    endDate: stoppedAt,
  ),
  type: type,
  attachments: const [],
  createdAt: DateTime(2026, 1, 1),
);

void main() {
  test('each tab classifies by persisted type and the reminder flag', () {
    final bill = _series();
    final income = _series(type: 'income');
    final expenseReminder = _series(isReminder: true);
    final incomeReminder = _series(type: 'income', isReminder: true);
    final all = [bill, income, expenseReminder, incomeReminder];

    List<RecurringTransaction> tab(RecurringClassification classification) =>
        all.where(classification.includes).toList();

    expect(tab(RecurringClassification.all), all);
    expect(tab(RecurringClassification.bills), [bill]);
    expect(tab(RecurringClassification.income), [income]);
    expect(tab(RecurringClassification.reminders), [
      expenseReminder,
      incomeReminder,
    ]);
    expect(RecurringClassification.values.map((value) => value.defaultKind), [
      RecurringItemKind.bills,
      RecurringItemKind.bills,
      RecurringItemKind.income,
      RecurringItemKind.reminder,
    ]);
  });

  group('editor kinds', () {
    List<RecurringItemKind> options(
      RecurringTransaction? existing, {
      bool conversionAllowed = true,
      String frequency = 'monthly',
    }) => recurringItemKindOptions(
      existing: existing,
      conversionAllowed: conversionAllowed,
      frequency: frequency,
    );

    test('a new item can be any kind', () {
      expect(options(null), RecurringItemKind.values);
    });

    test('an existing series keeps its financial type', () {
      expect(options(_series()), [
        RecurringItemKind.bills,
        RecurringItemKind.reminder,
      ]);
      expect(options(_series(type: 'income')), [
        RecurringItemKind.income,
        RecurringItemKind.reminder,
      ]);
    });

    test('a reminder converts back to its persisted type', () {
      expect(options(_series(isReminder: true)), [
        RecurringItemKind.bills,
        RecurringItemKind.reminder,
      ]);
      expect(options(_series(type: 'income', isReminder: true)), [
        RecurringItemKind.income,
        RecurringItemKind.reminder,
      ]);
    });

    test('ineligible series offer only their current kind', () {
      expect(options(_series(), conversionAllowed: false), [
        RecurringItemKind.bills,
      ]);
      expect(options(_series(isReminder: true), conversionAllowed: false), [
        RecurringItemKind.reminder,
      ]);
      // Reminders need a frequency the server schedules slot by slot.
      expect(
        options(_series(frequency: 'semi_monthly'), frequency: 'semi_monthly'),
        [RecurringItemKind.bills],
      );
    });
  });

  test('due this month counts reminders with an unresolved occurrence', () {
    final now = DateTime(2026, 3, 18, 9);
    RecurringSeriesSummary summary(
      RecurringTransaction transaction, {
      DateTime? next,
      DateTime? latestActionable,
    }) => RecurringSeriesSummary(
      transaction: transaction,
      nextOccurrenceDate: next,
      latestActionableOccurrenceDate: latestActionable,
    );

    final summaries = [
      // Upcoming later this month.
      summary(_series(id: 'a', isReminder: true), next: DateTime(2026, 3, 25)),
      // Overdue earlier this month on a schedule that has since ended.
      summary(
        _series(id: 'b', isReminder: true, stoppedAt: DateTime(2026, 3, 5)),
        latestActionable: DateTime(2026, 3, 5),
      ),
      // Next month, or not a reminder: not counted.
      summary(_series(id: 'c', isReminder: true), next: DateTime(2026, 4, 2)),
      summary(_series(id: 'd'), next: DateTime(2026, 3, 20)),
      // Overdue from last month only.
      summary(
        _series(id: 'e', isReminder: true),
        latestActionable: DateTime(2026, 2, 27),
        next: DateTime(2026, 4, 27),
      ),
    ];

    expect(countRemindersDueThisMonth(summaries, now), 2);
  });
}
