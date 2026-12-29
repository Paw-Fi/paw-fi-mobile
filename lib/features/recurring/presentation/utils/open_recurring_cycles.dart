import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/pending_reminder_history_provider.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/utils/recurring_occurrence_schedule.dart';
import 'package:uuid/uuid.dart';

/// The other cycles of [transaction] due up to today that are neither paid nor
/// skipped, here or on the server, oldest first.
///
/// The server's list decides. Without it (offline, or a series that has not
/// synced yet) the schedule does, less every cycle this device knows is closed.
Future<List<DateTime>> readOtherOpenRecurringCycles(
  WidgetRef ref, {
  required String userId,
  required RecurringTransaction transaction,
  required DateTime confirmedDate,
  required DateTime userNow,
}) async {
  final today = DateTime(userNow.year, userNow.month, userNow.day);
  final confirmedKey = formatDateOnlyYmd(confirmedDate);
  bool isOtherDue(DateTime date) =>
      !date.isAfter(today) && formatDateOnlyYmd(date) != confirmedKey;

  final scheduled = getOccurrencesList(
    transaction,
    userNow,
  ).where(isOtherDue).toList(growable: false);
  // Paid cycles are excluded from the schedule: nothing is left to look up.
  if (scheduled.isEmpty) return const [];

  final databaseFuture = ref.read(localDatabaseProvider.future);
  final repository = await ref.read(recurringReadRepositoryProvider.future);
  final database = await databaseFuture;

  List<RecurringOccurrenceSummary>? ledger;
  if (Uuid.isValidUUID(fromString: transaction.id)) {
    try {
      ledger = await repository
          .fetchAllOccurrences(userId: userId, recurringId: transaction.id)
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // The payment is saved either way; use what this device knows.
    }
  }
  final known = <String, RecurringOccurrenceSummary>{};
  for (final item
      in ledger ??
          await repository.readKnownOccurrences(
            userId: userId,
            recurringId: transaction.id,
          )) {
    known.putIfAbsent(
      formatDateOnlyYmd(item.scheduledOccurrenceDate),
      () => item,
    );
  }
  final deletedPayments = repository.deletedTransactionIds([
    for (final item in known.values)
      if (item.isConfirmed) ?item.actualTransactionId,
  ]);
  bool isOpen(RecurringOccurrenceSummary item) =>
      item.status == 'pending' ||
      // Its payment was deleted here: due again, or skipped again. The date of
      // a payment recorded before the series was never due.
      (item.isConfirmed &&
          deletedPayments.contains(item.actualTransactionId) &&
          !item.wasSkippedBeforeConfirmation &&
          item.confirmationSource != 'linked');

  final closed = {
    for (final MapEntry(:key, :value) in known.entries)
      if (!isOpen(value)) key,
    for (final payment
        in await database.getTransactionsByScheduledOccurrenceRange(
          userId: userId,
          householdId: transaction.householdId,
          parentRecurringId: transaction.id,
          startDate: DateTime(1),
          endDate: today,
        ))
      if (payment.scheduledOccurrenceDate case final date?)
        formatDateOnlyYmd(date),
    // Skips that have not reached the server.
    for (final MapEntry(:key, :value) in (await readPendingOccurrenceIntents(
      database,
      userId: userId,
      recurringId: transaction.id,
    )).entries)
      if (!isOpen(value)) key,
  };
  final dates = ledger == null
      ? scheduled
      : [
          for (final item in known.values)
            if (isOtherDue(item.scheduledOccurrenceDate))
              item.scheduledOccurrenceDate,
        ];
  return [
    for (final date in dates)
      if (!closed.contains(formatDateOnlyYmd(date))) date,
  ]..sort();
}
