import 'package:moneko/core/utils/calendar_days.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';

List<DateTime> mergeRecurringHistoryOccurrenceDates({
  required Iterable<DateTime> occurrences,
  DateTime? futureReference,
}) {
  final seenDates = <String>{};
  final mergedDates = <DateTime>[];

  void addIfMissing(DateTime occurrence) {
    if (seenDates.add(formatDateOnlyYmd(occurrence))) {
      mergedDates.add(occurrence);
    }
  }

  if (futureReference != null) addIfMissing(futureReference);
  for (final occurrence in occurrences.toList(growable: false).reversed) {
    addIfMissing(occurrence);
  }
  return mergedDates;
}

List<DateTime> getOccurrencesList(
  RecurringTransaction transaction,
  DateTime userNow,
) {
  if (transaction.recurrenceRule == null) return [transaction.date];

  final rule = transaction.recurrenceRule!;
  if (rule.unusableInterval != null) return [];
  final interval = rule.interval ?? 1;
  final effectiveInterval = interval <= 0 ? 1 : interval;
  final dates = <DateTime>[];
  final endLimit = DateTime(userNow.year, userNow.month, userNow.day + 90);
  final excluded = rule.excludedDates.map(formatDateOnlyYmd).toSet();
  for (var ordinal = 1; ; ordinal++) {
    if (rule.occurrenceCount != null && ordinal > rule.occurrenceCount!) break;
    final date = RecurrenceRule.finalSlotDate(
      rule.anchorDate,
      rule.frequency,
      effectiveInterval,
      ordinal,
    );
    if (date == null ||
        date.isAfter(endLimit) ||
        (rule.endDate != null && date.isAfter(rule.endDate!))) {
      break;
    }
    if (!excluded.contains(formatDateOnlyYmd(date))) dates.add(date);
  }
  return dates;
}

DateTime confirmationOpensAt(
  RecurringTransaction transaction,
  DateTime scheduledOccurrenceDate,
) {
  final rule = transaction.recurrenceRule;
  if (rule?.reminderEnabled != true) return scheduledOccurrenceDate;

  final value = rule?.reminderValue ?? 0;
  if (value <= 0) return scheduledOccurrenceDate;

  return switch (rule?.reminderUnit?.toLowerCase()) {
    'days' => addCalendarDays(scheduledOccurrenceDate, -value),
    'hours' => scheduledOccurrenceDate.subtract(Duration(hours: value)),
    _ => scheduledOccurrenceDate,
  };
}

bool canConfirmOccurrenceAt(
  RecurringTransaction transaction,
  DateTime scheduledOccurrenceDate,
  DateTime userNow,
) {
  if (!transaction.isManuallyConfirmable) return false;
  final userWallNow = DateTime(
    userNow.year,
    userNow.month,
    userNow.day,
    userNow.hour,
    userNow.minute,
    userNow.second,
    userNow.millisecond,
    userNow.microsecond,
  );
  return !userWallNow.isBefore(
    confirmationOpensAt(transaction, scheduledOccurrenceDate),
  );
}

bool isNextFutureRecurringOccurrence({
  required RecurringTransaction transaction,
  required DateTime scheduledOccurrenceDate,
  required DateTime userNow,
}) {
  final userToday = DateTime(userNow.year, userNow.month, userNow.day);
  final normalizedScheduledDate = DateTime(
    scheduledOccurrenceDate.year,
    scheduledOccurrenceDate.month,
    scheduledOccurrenceDate.day,
  );
  return normalizedScheduledDate.isAfter(userToday) &&
      isServerNextRecurringOccurrence(
        transaction: transaction,
        scheduledOccurrenceDate: normalizedScheduledDate,
      );
}

bool isServerNextRecurringOccurrence({
  required RecurringTransaction transaction,
  required DateTime scheduledOccurrenceDate,
}) {
  final nextOccurrence = transaction.serverNextOccurrenceDate;
  if (nextOccurrence == null) return false;
  return formatDateOnlyYmd(nextOccurrence) ==
      formatDateOnlyYmd(scheduledOccurrenceDate);
}

bool canSubmitRecurringOccurrenceConfirmationAt({
  required RecurringTransaction transaction,
  required DateTime scheduledOccurrenceDate,
  required DateTime paidDate,
  required DateTime userNow,
  bool allowNextPreconfirmation = false,
}) {
  if (!transaction.isManuallyConfirmable) return false;
  final userToday = DateTime(userNow.year, userNow.month, userNow.day);
  final normalizedPaidDate = DateTime(
    paidDate.year,
    paidDate.month,
    paidDate.day,
  );
  final isNextFutureOccurrence =
      allowNextPreconfirmation &&
      isNextFutureRecurringOccurrence(
        transaction: transaction,
        scheduledOccurrenceDate: scheduledOccurrenceDate,
        userNow: userNow,
      );
  return (isNextFutureOccurrence || !normalizedPaidDate.isAfter(userToday)) &&
      (isNextFutureOccurrence ||
          canConfirmOccurrenceAt(
            transaction,
            scheduledOccurrenceDate,
            userNow,
          ));
}
