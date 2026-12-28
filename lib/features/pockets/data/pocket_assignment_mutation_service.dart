import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';

/// Outbox contract for explicit Pocket membership decisions (Pockets V2).
///
/// One durable slot per (user, transaction, Pocket): a newer decision for the
/// same pair replaces a queued one, so retries and overlapping taps converge
/// on the latest choice. Each decision carries a unique request mutation id,
/// which the server uses as its idempotency receipt.
const String pocketAssignmentEntityType = 'pocket_assignment';
const String pocketAssignmentOperation = 'set_pocket_assignments';

const Set<String> _pendingStatuses = {
  localMutationStatusQueued,
  localMutationStatusSyncing,
  localMutationStatusFailed,
};

String pocketAssignmentOutboxId({
  required String userId,
  required String expenseRef,
  required String pocketId,
}) => 'pocket-assignment:$userId:$expenseRef:$pocketId';

/// Builds the queued payload. [clientSaveKey] identifies a transaction that
/// was created offline and has no server id yet; the server resolves it
/// through its transaction save receipts.
Map<String, dynamic> buildPocketAssignmentPayload({
  required String userId,
  required String expenseId,
  String? clientSaveKey,
  required String pocketId,
  required PocketAssignmentState state,
  required PocketAssignmentState previousState,
  required int localRevision,
}) {
  final slot = pocketAssignmentOutboxId(
    userId: userId,
    expenseRef: expenseId,
    pocketId: pocketId,
  );
  return {
    'userId': userId,
    'expenseId': expenseId,
    if (clientSaveKey != null && clientSaveKey.trim().isNotEmpty)
      'clientSaveKey': clientSaveKey.trim(),
    'pocketId': pocketId,
    'state': state.name,
    'previousState': previousState.name,
    'localRevision': localRevision,
    'requestMutationId': '$slot:$localRevision',
  };
}

/// One durable slot per (user, transaction) for every Pocket decision of
/// that transaction (restores, inclusions, removals, exclusions). Decisions of
/// one expense do not commute under the single-Pocket rule (an inclusion
/// moves the expense, a restore clears every decision), so they travel as one
/// ordered batch: a newer decision is merged into a queued one
/// ([mergePocketMembershipChanges]) and the server applies the batch
/// atomically. Earlier releases queued one slot per (expense, Pocket)
/// ([pocketAssignmentOutboxId]); those rows are still read and dispatched.
String pocketPolicyOutboxId({
  required String userId,
  required String expenseRef,
}) => 'pocket-policy:$userId:$expenseRef';

/// One change of a membership batch: `{pocketId, state}` or
/// `{membershipPolicy: 'automatic'}`.
Map<String, dynamic> pocketDecisionChange(
  String pocketId,
  PocketAssignmentState state,
) => {'pocketId': pocketId, 'state': state.name};

const Map<String, dynamic> pocketRestoreChange = {
  'membershipPolicy': 'automatic',
};

/// [existing] with [change] applied as the user's latest decision, in the
/// order the server applies them (a restore first, then Pocket changes):
/// a restore replaces everything queued before it; a Pocket change replaces
/// the queued change for that Pocket; an inclusion also drops queued
/// inclusions in other Pockets (one explicit Pocket).
List<Map<String, dynamic>> mergePocketMembershipChanges(
  Iterable<Map<String, dynamic>> existing,
  Map<String, dynamic> change,
) {
  if (change['membershipPolicy'] == 'automatic') return [pocketRestoreChange];
  final pocketId = change['pocketId'];
  final isInclusion = change['state'] == PocketAssignmentState.include.name;
  return [
    for (final item in existing)
      if (item['membershipPolicy'] == 'automatic' ||
          (item['pocketId'] != pocketId &&
              !(isInclusion &&
                  item['state'] == PocketAssignmentState.include.name)))
        item,
    change,
  ];
}

/// Queued membership batch for one transaction.
Map<String, dynamic> buildPocketMembershipPayload({
  required String userId,
  required String expenseId,
  String? clientSaveKey,
  required List<Map<String, dynamic>> changes,
  required int localRevision,
  ExpenseEntry? expense,
}) {
  final slot = pocketPolicyOutboxId(userId: userId, expenseRef: expenseId);
  return {
    'userId': userId,
    'expenseId': expenseId,
    if (clientSaveKey != null && clientSaveKey.trim().isNotEmpty)
      'clientSaveKey': clientSaveKey.trim(),
    'changes': changes,
    // The Pocket month can show an expense before it exists in the local
    // transaction cache. Keep just the fields needed to project its spend.
    if (expense != null)
      'spendSnapshot': {
        'id': expense.id,
        'household_id': expense.householdId,
        'date': expense.date.toIso8601String(),
        'amount_cents': expense.amountCents,
        'analytics_spending_multiplier': expense.effectiveSpendingMultiplier,
        'currency': expense.currency,
        'category': expense.category,
      },
    'localRevision': localRevision,
    'requestMutationId': '$slot:$localRevision',
  };
}

Map<String, ExpenseEntry> pocketDecisionSpendSnapshots(
  Iterable<LocalMutationOutboxData> mutations, {
  required String userId,
}) {
  final snapshots = <String, ExpenseEntry>{};
  for (final mutation in mutations) {
    if (mutation.operation != pocketAssignmentOperation) continue;
    final payload = _decode(mutation.payloadJson);
    final expenseId = payload['expenseId'];
    final snapshot = payload['spendSnapshot'];
    if (payload['userId'] != userId ||
        expenseId is! String ||
        snapshot is! Map ||
        snapshot['id'] != expenseId) {
      continue;
    }
    snapshots[expenseId] = ExpenseEntry.fromJson(
      Map<String, dynamic>.from(snapshot),
    );
  }
  return snapshots;
}

Map<String, int> cancelledPocketDecisionRevisions(
  Iterable<LocalMutationOutboxData> mutations, {
  required String userId,
}) {
  final cancelled = <String, int>{};
  for (final mutation in mutations) {
    if (mutation.operation != pocketAssignmentOperation ||
        mutation.status != localMutationStatusCancelled) {
      continue;
    }
    final payload = _decode(mutation.payloadJson);
    if (payload['userId'] != userId) continue;
    if (payload['expenseId'] case final String id) {
      if (payload['localRevision'] case final int revision) {
        cancelled[id] = revision;
      }
    }
  }
  return cancelled;
}

/// Changes of a queued membership payload (batch or single legacy change).
List<Map<String, dynamic>> pocketMembershipChangesOf(
  Map<String, dynamic> payload,
) {
  final changes = payload['changes'];
  if (changes is List) {
    return [
      for (final item in changes)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }
  if (payload['membershipPolicy'] == 'automatic') return [pocketRestoreChange];
  final pocketId = payload['pocketId']?.toString();
  final state = parsePocketAssignmentState(payload['state']);
  if (pocketId == null || state == null) return const [];
  return [pocketDecisionChange(pocketId, state)];
}

/// Queued "track automatically again" change for an explicit-only expense
/// (single-change form of earlier releases; kept for tests and old rows).
/// The server also clears every explicit decision of the expense.
Map<String, dynamic> buildPocketPolicyRestorePayload({
  required String userId,
  required String expenseId,
  String? clientSaveKey,
  required int localRevision,
}) {
  final slot = pocketPolicyOutboxId(userId: userId, expenseRef: expenseId);
  return {
    'userId': userId,
    'expenseId': expenseId,
    if (clientSaveKey != null && clientSaveKey.trim().isNotEmpty)
      'clientSaveKey': clientSaveKey.trim(),
    'membershipPolicy': 'automatic',
    'localRevision': localRevision,
    'requestMutationId': '$slot:$localRevision',
  };
}

/// Pending membership policies for [userId], oldest first: a queued keyed
/// expense save with a Pocket is explicit-only from the moment it is queued;
/// a queued restore makes an expense automatic again. A save held for review
/// (its Pocket could not accept it) stays explicit-only but has no pending
/// inclusion: it counts in no Pocket until corrected.
List<PocketMembershipPolicy> pendingPocketPoliciesFromOutbox(
  Iterable<LocalMutationOutboxData> mutations, {
  required String userId,
}) {
  final result = <PocketMembershipPolicy>[];
  for (final mutation in mutations) {
    final isCreate =
        mutation.entityType == 'transaction' && mutation.operation == 'create';
    if (!_pendingStatuses.contains(mutation.status) &&
        !(isCreate && mutation.status == localMutationStatusNeedsReview)) {
      continue;
    }
    final payload = _decode(mutation.payloadJson);
    if (isCreate) {
      final body = payload['requestBody'];
      if (payload['functionName'] != 'save-expense' ||
          body is! Map ||
          body['userId'] != userId ||
          (body['pocketId']?.toString().trim() ?? '').isEmpty) {
        continue;
      }
      final household = body['householdId']?.toString().trim();
      result.add(
        PocketMembershipPolicy(
          expenseId: mutation.entityId,
          isExplicitOnly: true,
          isPending: true,
          isHeld: mutation.status == localMutationStatusNeedsReview,
          date: DateTime.tryParse(body['date']?.toString() ?? ''),
          householdId: household == null || household.isEmpty
              ? null
              : household,
        ),
      );
      continue;
    }
    if (mutation.operation != pocketAssignmentOperation ||
        payload['userId'] != userId ||
        !pocketMembershipChangesOf(
          payload,
        ).any((change) => change['membershipPolicy'] == 'automatic')) {
      continue;
    }
    final expenseId = payload['expenseId']?.toString();
    if (expenseId == null || expenseId.isEmpty) continue;
    result.add(
      PocketMembershipPolicy(
        expenseId: expenseId,
        isExplicitOnly: false,
        isPending: true,
        revision: (payload['localRevision'] as num?)?.toInt() ?? 0,
      ),
    );
  }
  return result;
}

/// Pending local decisions for [userId], oldest first, as assignments that
/// override confirmed server rows.
List<PocketAssignment> pendingPocketAssignmentsFromOutbox(
  Iterable<LocalMutationOutboxData> mutations, {
  required String userId,
}) {
  final result = <PocketAssignment>[];
  for (final mutation in mutations) {
    if (!_pendingStatuses.contains(mutation.status)) continue;
    if (mutation.entityType == 'transaction' &&
        mutation.operation == 'create') {
      final pending = _pendingCreateInclusion(mutation, userId: userId);
      if (pending != null) result.add(pending);
      continue;
    }
    if (mutation.operation != pocketAssignmentOperation) continue;
    final payload = _decode(mutation.payloadJson);
    if (payload['userId'] != userId) continue;
    final expenseId = payload['expenseId']?.toString();
    if (expenseId == null) continue;
    for (final change in pocketMembershipChangesOf(payload)) {
      final state = parsePocketAssignmentState(change['state']);
      final pocketId = change['pocketId']?.toString();
      if (state == null || pocketId == null) continue;
      result.add(
        PocketAssignment(
          expenseId: expenseId,
          pocketId: pocketId,
          state: state,
          revision: (payload['localRevision'] as num?)?.toInt() ?? 0,
          isPending: true,
        ),
      );
    }
  }
  return result;
}

/// Sends one queued decision. Throws:
/// - [DeferredLocalMutationException] while the referenced offline
///   transaction has not reached the server (no attempt consumed);
/// - [NonRetryableLocalMutationException] for terminal rejections, which
///   cancels the row so the optimistic decision disappears on the next read;
/// - the original error for transport/server failures (retried).
Future<void> dispatchPocketAssignmentMutation(
  SupabaseClient client,
  Map<String, dynamic> payload,
) => dispatchPocketAssignmentRequest(
  (params) =>
      client.rpc('set_pocket_transaction_assignments_v1', params: params),
  payload,
);

/// Transport-independent dispatch used by [dispatchPocketAssignmentMutation]
/// and tests.
Future<void> dispatchPocketAssignmentRequest(
  Future<Object?> Function(Map<String, dynamic> params) callRpc,
  Map<String, dynamic> payload,
) async {
  final userId = payload['userId']?.toString();
  final requestMutationId = payload['requestMutationId']?.toString();
  final changes = pocketMembershipChangesOf(payload);
  final isValid =
      changes.isNotEmpty &&
      changes.every(
        (change) =>
            change['membershipPolicy'] == 'automatic' ||
            (change['pocketId'] != null &&
                parsePocketAssignmentState(change['state']) != null),
      );
  if (userId == null || requestMutationId == null || !isValid) {
    throw const NonRetryableLocalMutationException(
      'POCKET_ASSIGNMENT_INVALID_PAYLOAD',
    );
  }
  final expenseId = payload['expenseId']?.toString();
  final clientSaveKey = payload['clientSaveKey']?.toString();
  final reference = <String, dynamic>{
    if (clientSaveKey != null && clientSaveKey.isNotEmpty)
      'clientSaveKey': clientSaveKey
    else
      'expenseId': expenseId,
  };
  final Object? response;
  try {
    response = await callRpc({
      'p_user_id': userId,
      'p_mutation_id': requestMutationId,
      'p_changes': [
        for (final change in changes) {...reference, ...change},
      ],
    });
  } on PostgrestException catch (error) {
    // 22023: malformed or reused request; 42501: not the caller's decision.
    if (error.code == '22023' || error.code == '42501') {
      throw NonRetryableLocalMutationException(
        'POCKET_ASSIGNMENT_${error.code}',
      );
    }
    rethrow;
  }
  final result = response is Map
      ? Map<String, dynamic>.from(response)
      : const <String, dynamic>{};
  if (result['success'] == true) return;
  final code = result['code']?.toString() ?? 'UNKNOWN';
  if (code == 'TRANSACTION_PENDING' || result['retryable'] == true) {
    throw const DeferredLocalMutationException();
  }
  throw NonRetryableLocalMutationException('POCKET_ASSIGNMENT_$code');
}

/// The explicit inclusion requested by a queued keyed expense create.
PocketAssignment? _pendingCreateInclusion(
  LocalMutationOutboxData mutation, {
  required String userId,
}) {
  final payload = _decode(mutation.payloadJson);
  if (payload['functionName'] != 'save-expense') return null;
  final body = payload['requestBody'];
  if (body is! Map || body['userId'] != userId) return null;
  final pocketId = body['pocketId']?.toString().trim();
  if (pocketId == null || pocketId.isEmpty) return null;
  return PocketAssignment(
    expenseId: mutation.entityId,
    pocketId: pocketId,
    state: PocketAssignmentState.include,
    isPending: true,
  );
}

Map<String, dynamic> _decode(String payloadJson) {
  try {
    final decoded = jsonDecode(payloadJson);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : const {};
  } catch (_) {
    return const {};
  }
}
