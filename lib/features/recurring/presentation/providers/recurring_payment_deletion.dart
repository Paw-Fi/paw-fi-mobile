import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/state.dart'
    show widgetSyncVersionProvider;
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/recurring/presentation/utils/reopened_recurring_slots.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_cache_store.dart';

/// The confirmed recurring payments among transactions being deleted.
///
/// Deleting such a transaction makes its payment unpaid again. The server does
/// that together with the delete, so the app only shows it: no undo is sent.
/// The slots travel in the delete's payload ([payloadFields]) and stay open for
/// as long as the delete is queued ([MonekoDatabase.reopenedRecurringSlots]).
/// The date of a payment recorded before its series was never due and opens no
/// slot ([ExpenseEntry.isLinkedToRecurring]).
class RecurringPaymentDeletion {
  const RecurringPaymentDeletion._(this._payments);

  final List<({ExpenseEntry entry, RecurringOccurrenceSummary? skipped})>
  _payments;

  static Future<RecurringPaymentDeletion> of(
    Ref ref,
    List<ExpenseEntry> entries, {
    required String userId,
  }) async {
    final payments =
        <({ExpenseEntry entry, RecurringOccurrenceSummary? skipped})>[];
    try {
      final database = await ref.read(localDatabaseProvider.future);
      for (final shown in entries) {
        final entry = database.withStoredRecurringLink(shown);
        if (entry.isRecurring ||
            entry.parentRecurringId?.trim().isNotEmpty != true ||
            entry.scheduledOccurrenceDate == null) {
          continue;
        }
        payments.add((
          entry: entry,
          skipped: await _skippedBeforePayment(ref, entry, userId: userId),
        ));
      }
    } catch (_) {
      // Without the local store the delete itself cannot be queued either.
    }
    return RecurringPaymentDeletion._(payments);
  }

  bool get isEmpty => _payments.isEmpty;

  Map<String, dynamic> get payloadFields => {
    if (_payments.isNotEmpty)
      localReopenedRecurringSlotsField: [
        for (final payment in _payments)
          if (payment.skipped == null && !payment.entry.isLinkedToRecurring)
            LocalReopenedRecurringSlot(
              recurringId: payment.entry.parentRecurringId!.trim(),
              date: payment.entry.scheduledOccurrenceDate!,
              amountCents: payment.entry.amountCents,
            ).toJson(),
      ],
  };

  /// Call once the delete is queued.
  void show(Ref ref, String clientMutationId) {
    if (_payments.isEmpty) return;
    final occurrences = ref.read(
      recurringOccurrenceOptimisticProvider.notifier,
    );
    for (final (:entry, :skipped) in _payments) {
      if (skipped != null) {
        occurrences.upsert(mutationId: clientMutationId, occurrence: skipped);
      } else {
        occurrences.remove(
          mutationId: clientMutationId,
          recurringId: entry.parentRecurringId!.trim(),
          scheduledOccurrenceDate: entry.scheduledOccurrenceDate!,
        );
      }
    }
    publishRecurringPaymentDeletion(ref);
  }

  /// The server has the delete. From here the deleted transaction's own
  /// record keeps an older ledger copy from showing it as paid.
  ///
  /// [reopenedSlots]: known from the queued delete itself, for one made before
  /// this session.
  static void confirmed(
    Ref ref,
    String clientMutationId, {
    bool reopenedSlots = false,
    List<String> droppedEdits = const [],
  }) {
    final series = ref.read(recurringSeriesOptimisticProvider.notifier);
    droppedEdits.forEach(series.rollbackMutation);
    final wasShown = ref
        .read(recurringOccurrenceOptimisticProvider.notifier)
        .forgetMutation(clientMutationId);
    if (wasShown || reopenedSlots) publishRecurringPaymentDeletion(ref);
  }

  /// The delete was refused and its rows are restored. A newer change of the
  /// same slot is left alone.
  static void refused(Ref ref, String clientMutationId) {
    ref
        .read(recurringOccurrenceOptimisticProvider.notifier)
        .rollbackMutation(clientMutationId);
    publishRecurringPaymentDeletion(ref);
  }
}

/// Reads the series and occurrences again from the queued deletes.
void publishRecurringPaymentDeletion(Ref ref) {
  ref.read(recurringReopenedSlotsSignalProvider.notifier).state += 1;
  ref.read(recurringReadRefreshSignalProvider.notifier).state += 1;
  ref.read(walletsRecurringMutationSignalProvider.notifier).state += 1;
  ref.read(widgetSyncVersionProvider.notifier).state += 1;
}

/// The skipped slot a payment goes back to, or null when it goes back to
/// unpaid. Known from the occurrences this device has read.
Future<RecurringOccurrenceSummary?> _skippedBeforePayment(
  Ref ref,
  ExpenseEntry payment, {
  required String userId,
}) async {
  final recurringId = payment.parentRecurringId!.trim();
  final day = formatDateOnlyYmd(payment.scheduledOccurrenceDate!);
  final repository = await ref.read(recurringReadRepositoryProvider.future);
  final ledger = recurringOccurrenceLedgerPageProvider((
    userId: userId,
    recurringId: recurringId,
  ));
  final read = ref.exists(ledger) ? ref.read(ledger).valueOrNull : null;
  final known = [
    if (read != null) ...RecurringOccurrencePage.fromJson(read).items,
    ...await repository.readKnownOccurrences(
      userId: userId,
      recurringId: recurringId,
    ),
  ];
  for (final item in known) {
    if (formatDateOnlyYmd(item.scheduledOccurrenceDate) != day) continue;
    // A slot a file import skipped by itself goes back to unpaid.
    if (item.wasSkippedBeforeConfirmation ||
        item.isSkipped && item.confirmationSource != 'system') {
      return skippedAgain(item);
    }
    if (item.isConfirmed) return null;
  }
  return null;
}
