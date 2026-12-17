/// How a Pocket decision names its transaction for
/// `set_pocket_transaction_assignments_v1`.
///
/// The server resolves only a stored transaction id, or, for a create that
/// has not reached it yet, the save key that `save-expense` / `save-income`
/// record in their save receipts. Any other local identity (projected
/// recurring rows, recurring occurrence confirmations that have not synced,
/// other local ids) cannot be resolved, so no decision is offered or queued
/// for it until the row syncs and carries its stored id.
library;

import 'dart:convert';

import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:uuid/uuid.dart';

/// Reference sent with a Pocket decision: the stored transaction id
/// (`expenseId`) or the save key of a pending create (`clientSaveKey`).
class PocketTransactionReference {
  const PocketTransactionReference.stored() : clientSaveKey = null;

  const PocketTransactionReference.pendingSave(String this.clientSaveKey);

  /// Null for a stored transaction.
  final String? clientSaveKey;
}

/// Edge Functions that write a save receipt for their idempotency key.
const _receiptSaveFunctions = {'save-expense', 'save-income'};

bool _isStoredTransactionId(String id) =>
    Uuid.isValidUUID(fromString: id, validationMode: ValidationMode.nonStrict);

String? _nonEmpty(Object? value) {
  final text = value?.toString().trim();
  return text == null || text.isEmpty ? null : text;
}

/// Whether a Pocket decision can be offered for [expense] on screen: a stored
/// transaction, or a local row written by a keyed save. A recurring
/// occurrence confirmation writes no save receipt, so its local row is not
/// offered. [resolvePocketTransactionReference] makes the final decision
/// against the outbox before anything is queued.
bool canReferencePocketTransaction(ExpenseEntry expense) =>
    _isStoredTransactionId(expense.id) ||
    (expense.parentRecurringId == null &&
        _nonEmpty(expense.idempotencyKey) != null);

/// The reference the server can resolve for [expense], or null when none
/// exists yet. A local id is referenceable only through the newest
/// `save-expense` / `save-income` create queued for it that was not
/// cancelled; its save key travels as `clientSaveKey`.
PocketTransactionReference? resolvePocketTransactionReference(
  ExpenseEntry expense,
  Iterable<LocalMutationOutboxData> outbox,
) {
  if (_isStoredTransactionId(expense.id)) {
    return const PocketTransactionReference.stored();
  }
  LocalMutationOutboxData? create;
  for (final mutation in outbox) {
    if (mutation.entityType == 'transaction' &&
        mutation.operation == 'create' &&
        mutation.entityId == expense.id) {
      create = mutation;
    }
  }
  if (create == null || create.status == localMutationStatusCancelled) {
    return null;
  }
  final Object? payload;
  try {
    payload = jsonDecode(create.payloadJson);
  } catch (_) {
    return null;
  }
  if (payload is! Map ||
      !_receiptSaveFunctions.contains(payload['functionName'])) {
    return null;
  }
  final body = payload['requestBody'];
  final key =
      (body is Map ? _nonEmpty(body['idempotencyKey']) : null) ??
      _nonEmpty(payload['idempotencyKey']) ??
      _nonEmpty(expense.idempotencyKey);
  return key == null ? null : PocketTransactionReference.pendingSave(key);
}
