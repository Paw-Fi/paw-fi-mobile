import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';

/// Views of the Recurring page, in tab order. They classify existing series by
/// their persisted type and reminder flag; they are not backend types.
enum RecurringClassification {
  all,
  bills,
  income,
  reminders;

  bool includes(RecurringTransaction transaction) {
    final isReminder = transaction.recurrenceRule?.isReminder == true;
    return switch (this) {
      RecurringClassification.all => true,
      RecurringClassification.bills =>
        !isReminder && transaction.type == 'expense',
      RecurringClassification.income =>
        !isReminder && transaction.type == 'income',
      RecurringClassification.reminders => isReminder,
    };
  }

  /// The kind a new item starts as when created from this view.
  RecurringItemKind get defaultKind => switch (this) {
    RecurringClassification.income => RecurringItemKind.income,
    RecurringClassification.reminders => RecurringItemKind.reminder,
    _ => RecurringItemKind.bills,
  };
}

/// What a recurring item is, as chosen in the recurring editor.
enum RecurringItemKind {
  bills('expense'),
  income('income'),
  reminder('reminder');

  const RecurringItemKind(this.sheetType);

  /// The `type` argument `showAddRecurringSheet` accepts for this kind.
  final String sheetType;
}

/// Kinds the recurring editor offers. A new item can be any kind. An existing
/// series keeps its persisted expense or income type, so it may only switch
/// between that financial kind and Reminder, and only where conversion is
/// allowed: not for split, bank-detected or stopped series, and not on a
/// frequency reminders cannot use.
List<RecurringItemKind> recurringItemKindOptions({
  required RecurringTransaction? existing,
  required bool conversionAllowed,
  required String frequency,
}) {
  final reminderFrequency = RecurrenceRule.lifecycleFrequencies.contains(
    frequency,
  );
  if (existing == null) {
    return [
      RecurringItemKind.bills,
      RecurringItemKind.income,
      if (reminderFrequency) RecurringItemKind.reminder,
    ];
  }
  final financial = existing.type == 'income'
      ? RecurringItemKind.income
      : RecurringItemKind.bills;
  if (existing.recurrenceRule?.isReminder == true) {
    return [if (conversionAllowed) financial, RecurringItemKind.reminder];
  }
  return [
    financial,
    if (conversionAllowed && reminderFrequency) RecurringItemKind.reminder,
  ];
}

/// Reminders with an unresolved occurrence due in [userNow]'s calendar month,
/// including ones whose schedule has since ended.
int countRemindersDueThisMonth(
  Iterable<RecurringSeriesSummary> summaries,
  DateTime userNow,
) {
  bool inMonth(DateTime? date) =>
      date != null && date.year == userNow.year && date.month == userNow.month;
  return summaries
      .where(
        (summary) =>
            RecurringClassification.reminders.includes(summary.transaction) &&
            (inMonth(summary.latestActionableOccurrenceDate) ||
                inMonth(summary.nextOccurrenceDate)),
      )
      .length;
}
