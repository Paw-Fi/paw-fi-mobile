import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/utils/recurring_occurrence_schedule.dart';

String recurringSlotKey(String recurringId, DateTime date) =>
    '$recurringId|${formatDateOnlyYmd(date)}';

/// [transaction] with the slots whose payment was deleted no longer excluded.
RecurringTransaction withReopenedSlots(
  RecurringTransaction transaction,
  Iterable<LocalReopenedRecurringSlot> slots,
) {
  final rule = transaction.recurrenceRule;
  if (rule == null) return transaction;
  final dates = {
    for (final slot in slots)
      if (slot.recurringId == transaction.id && !slot.isPaidAgain)
        formatDateOnlyYmd(slot.date),
  };
  final excluded = rule.excludedDates
      .where((date) => !dates.contains(formatDateOnlyYmd(date)))
      .toList(growable: false);
  return excluded.length == rule.excludedDates.length
      ? transaction
      : transaction.copyWith(
          recurrenceRule: rule.copyWith(excludedDates: excluded),
        );
}

/// Series summaries (computed by the server while the payments existed) as
/// they are once the payments of [slots] are deleted: due again, or upcoming
/// when the slot was paid early.
///
/// [read] is the server's answer before local changes: its series exclude the
/// slots whose payments it still counts. [countedHere] is what changes made on
/// this device add to the month total, by slot ([recurringSlotKey]). [slots]
/// includes the ones paid again.
List<RecurringSeriesSummary> withReopenedSummaries(
  List<RecurringSeriesSummary> items,
  List<LocalReopenedRecurringSlot> slots, {
  required Iterable<RecurringTransaction> read,
  Map<String, int> countedHere = const {},
  required DateTime Function() userNow,
}) {
  if (slots.isEmpty) return items;
  final counted = {
    for (final series in read)
      for (final date in series.recurrenceRule?.excludedDates ?? const [])
        recurringSlotKey(series.id, date),
  };
  final now = userNow();
  final today = DateTime(now.year, now.month, now.day);
  return [
    for (final item in items)
      slots
          .where((slot) => slot.recurringId == item.transaction.id)
          .fold(
            item,
            (summary, slot) => _reopen(
              summary,
              slot,
              now,
              today,
              countsPayment: counted.contains(
                recurringSlotKey(slot.recurringId, slot.date),
              ),
              countedHere:
                  countedHere[recurringSlotKey(slot.recurringId, slot.date)] ??
                  0,
            ),
          ),
  ];
}

RecurringSeriesSummary _reopen(
  RecurringSeriesSummary summary,
  LocalReopenedRecurringSlot slot,
  DateTime now,
  DateTime today, {
  required bool countsPayment,
  required int countedHere,
}) {
  final before = summary.transaction;
  final reopened = withReopenedSlots(before, [slot]);
  final wasCounted = identical(reopened, before);
  final isThisMonth =
      slot.date.year == today.year && slot.date.month == today.month;
  // The month total no longer has the deleted payment's own amount: the
  // server's share, or what this device had added before any sync. Paid again,
  // the local share is the new payment's.
  final monthDelta =
      summary.currentMonthConfirmedAmountDeltaCents -
      (!isThisMonth
          ? 0
          : countsPayment
          ? slot.amountCents - (before.amount * 100).round()
          : slot.isPaidAgain
          ? 0
          : countedHere);
  if (slot.isPaidAgain) {
    return RecurringSeriesSummary(
      transaction: before,
      nextOccurrenceDate: summary.nextOccurrenceDate,
      latestActionableOccurrenceDate: summary.latestActionableOccurrenceDate,
      actionableCount: summary.actionableCount,
      currentMonthConfirmedAmountDeltaCents: monthDelta,
    );
  }
  final isDue = canConfirmOccurrenceAt(reopened, slot.date, now);
  final latest = summary.latestActionableOccurrenceDate;
  final next = summary.nextOccurrenceDate;
  final nextActionable = isDue && (latest == null || slot.date.isAfter(latest))
      ? slot.date
      : latest;
  final nextOccurrence =
      !slot.date.isBefore(today) && (next == null || slot.date.isBefore(next))
      ? slot.date
      : next;
  return RecurringSeriesSummary(
    transaction: reopened.copyWith(
      serverNextOccurrenceDate: nextOccurrence,
      serverLatestActionableOccurrenceDate: nextActionable,
    ),
    nextOccurrenceDate: nextOccurrence,
    latestActionableOccurrenceDate: nextActionable,
    actionableCount: summary.actionableCount + (isDue && !wasCounted ? 1 : 0),
    currentMonthConfirmedAmountDeltaCents: monthDelta,
  );
}

/// The ledger without the payments of deleted transactions. A slot that was
/// skipped before it was paid is skipped again.
List<RecurringOccurrenceSummary> withoutDeletedPayments(
  List<RecurringOccurrenceSummary> items,
  Set<String> Function(Iterable<String> transactionIds) deletedTransactionIds,
) {
  final deleted = deletedTransactionIds([
    for (final item in items)
      if (item.isConfirmed) ?item.actualTransactionId,
  ]);
  if (deleted.isEmpty) return items;
  return [
    for (final item in items)
      if (!item.isConfirmed || !deleted.contains(item.actualTransactionId))
        item
      else if (item.wasSkippedBeforeConfirmation)
        skippedAgain(item),
  ];
}

RecurringOccurrenceSummary skippedAgain(RecurringOccurrenceSummary paid) =>
    RecurringOccurrenceSummary(
      id: paid.id,
      recurringId: paid.recurringId,
      scheduledOccurrenceDate: paid.scheduledOccurrenceDate,
      status: 'skipped',
      confirmationSource: 'user',
      actualTransactionId: null,
      paidDate: null,
      amountCents: null,
      currency: null,
      confirmedAt: null,
      confirmedByUserId: null,
      createdAt: paid.createdAt,
      updatedAt: paid.updatedAt,
      effectiveReminder: paid.effectiveReminder,
      effectiveCategory: paid.effectiveCategory,
      effectiveAccountId: paid.effectiveAccountId,
      effectiveNotes: paid.effectiveNotes,
      effectiveMerchant: paid.effectiveMerchant,
    );
