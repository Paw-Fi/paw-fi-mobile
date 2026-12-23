import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';

final pendingRecurringSeriesLifecycleProvider = FutureProvider.autoDispose
    .family<Set<String>, String>((ref, userId) async {
      ref.watch(recurringReadRefreshSignalProvider);
      if (userId.isEmpty) return const {};
      final database = await ref.watch(localDatabaseProvider.future);
      final ids = <String>{};
      for (final row in await database.getActiveOutboxMutations()) {
        if (row.entityType != 'recurring_occurrence' ||
            row.operation != 'invoke_function') {
          continue;
        }
        final payload = _decodeLifecyclePayload(row.payloadJson);
        if (payload is! Map ||
            payload['userId'] != userId ||
            payload['functionName'] != 'recurring-lifecycle') {
          continue;
        }
        final body = payload['requestBody'];
        if (body is Map &&
            const {'stop', 'replace'}.contains(body['operation'])) {
          ids.add(row.entityId);
        }
      }
      return ids;
    });

/// A reminder is not a ledger transaction: its durable intent is the outbox row.
final pendingReminderHistoryProvider = FutureProvider.autoDispose
    .family<
      Map<String, RecurringOccurrenceSummary>,
      ({String userId, String recurringId})
    >((ref, scope) async {
      ref.watch(recurringReadRefreshSignalProvider);
      return readPendingOccurrenceIntents(
        await ref.watch(localDatabaseProvider.future),
        userId: scope.userId,
        recurringId: scope.recurringId,
      );
    });

/// The queued payments, skips and reminder changes of a series, by scheduled
/// date. A payment the user deleted again before it synced is left out.
Future<Map<String, RecurringOccurrenceSummary>> readPendingOccurrenceIntents(
  MonekoDatabase database, {
  required String userId,
  required String recurringId,
}) async {
  final intents = <String, RecurringOccurrenceSummary>{};
  for (final row in await database.getActiveOutboxMutations()) {
    if (row.operation ==
        localRecurringOccurrenceConfirmationMutationOperation) {
      final payment = await database.getTransactionByIdOrClientRecordId(
        row.entityId,
      );
      final date = payment?.scheduledOccurrenceDate;
      if (payment == null ||
          date == null ||
          payment.userId != userId ||
          payment.parentRecurringId != recurringId) {
        continue;
      }
      intents[formatDateOnlyYmd(date)] = RecurringOccurrenceSummary(
        id: 'optimistic-recurring-occurrence-${row.clientMutationId}',
        recurringId: recurringId,
        scheduledOccurrenceDate: date,
        status: 'confirmed',
        confirmationSource: 'user',
        actualTransactionId: payment.id,
        paidDate: payment.date,
        amountCents: payment.amountCents,
        currency: payment.currency,
        confirmedAt: payment.recurringConfirmedAt,
        confirmedByUserId: userId,
        createdAt: payment.createdAt,
        updatedAt: payment.updatedAt,
      );
      continue;
    }
    if (row.entityId != recurringId) continue;
    final skip = row.operation == 'skip_recurring_occurrence';
    final lifecycle =
        row.entityType == 'recurring_occurrence' &&
        row.operation == 'invoke_function';
    if (!skip && !lifecycle) continue;
    final payload = _decodeLifecyclePayload(row.payloadJson);
    if (payload is! Map ||
        payload['userId'] != userId ||
        payload['functionName'] !=
            (skip ? 'skip-recurring-occurrence' : 'recurring-lifecycle')) {
      continue;
    }
    final body = payload['requestBody'];
    if (body is! Map || body['recurringId'] != recurringId) continue;
    final operation = body['operation'];
    if (!skip &&
        operation != 'undoReminder' &&
        operation != 'editReminder' &&
        operation != 'completeReminder') {
      continue;
    }
    final key = body['scheduledOccurrenceDate'];
    final date = key is String ? DateTime.tryParse(key) : null;
    if (date == null || formatDateOnlyYmd(date) != key) continue;
    final undo = operation == 'undoReminder';
    intents[key as String] = RecurringOccurrenceSummary.fromJson({
      'id': 'optimistic-recurring-occurrence-${row.clientMutationId}',
      'recurring_id': recurringId,
      'scheduled_occurrence_date': key,
      'status': skip
          ? 'skipped'
          : undo
          ? 'pending'
          : 'completed_no_transaction',
      if (!skip) 'is_reminder': true,
      if (!skip && !undo) 'completion_date': body['completionDate'],
      if (!skip && !undo && body['notes'] is String)
        'completion_notes': body['notes'],
    });
  }
  return intents;
}

Object? _decodeLifecyclePayload(String input) {
  try {
    return jsonDecode(input);
  } on FormatException {
    return null;
  }
}
