import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/features/households/domain/entities/settlement_v2.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const Set<String> householdSettlementTerminalStatuses = <String>{
  'applied',
  'snapshot_conflict',
  'nothing_to_settle',
};

/// The settlement RPC refused a queued settlement; it was cancelled.
const householdSettlementRefusedCode = 'HOUSEHOLD_SETTLEMENT_REFUSED';

/// The settlement RPC no longer finds both people in the Space (the Space or
/// the other person's account was deleted): the payment is held for the user.
const householdSettlementUnavailableCode = 'HOUSEHOLD_SETTLEMENT_UNAVAILABLE';

/// The balance changed before a queued payment arrived, or nothing is owed any
/// more: the server recorded nothing, and the payment is held for the user.
const householdSettlementBalanceChangedCode =
    'HOUSEHOLD_SETTLEMENT_BALANCE_CHANGED';

/// An earlier build stored the payment without its owner, and the device
/// cannot prove whose it is: it is kept, but never sent.
const householdSettlementOwnerUnknownCode =
    'HOUSEHOLD_SETTLEMENT_OWNER_UNKNOWN';

/// Raised (P0001) while a split the settlement covers is between its write
/// steps; the same request succeeds once that split is finalized.
const _incompleteSplitGroupToken = 'settlement_data_incomplete_split_group';

/// True when the settlement RPC refused the request itself: its own checks
/// (P0001), invalid data (class 22) or a violated constraint (class 23).
/// Everything else keeps the attempt queued: a split still being written,
/// transient database codes, missing privilege or session, read-only or
/// system states, PostgREST codes and transport failures.
bool isHouseholdSettlementRefusal(Object error) {
  if (error is! PostgrestException) return false;
  final code = error.code?.trim().toUpperCase() ?? '';
  if (code == 'P0001') {
    return error.message.trim() != _incompleteSplitGroupToken;
  }
  return code.length == 5 && (code.startsWith('22') || code.startsWith('23'));
}

/// True when the refusal says that one of the two is not in the Space and
/// the pair has no history there either. Someone who only left it can still
/// settle, and a payment already recorded is answered with its result.
bool isHouseholdSettlementUnavailable(Object error) =>
    isHouseholdSettlementRefusal(error) &&
    error is PostgrestException &&
    (error.message.endsWith(': actor not member of household') ||
        error.message.endsWith(': member not member of household'));

Future<String> dispatchHouseholdSettlementMutation(
  SupabaseClient client,
  LocalMutationOutboxData mutation,
  Map<String, dynamic> rawPayload, {
  Future<void> Function(SettlementWriteResultV2)? onResult,
}) async {
  if (!isDurableHouseholdSettlementMutation(mutation)) {
    throw StateError('Mutation is not a durable household settlement');
  }
  final payload = LocalHouseholdSettlementMutationPayload.fromJson(rawPayload);
  if (payload.clientMutationId != mutation.clientMutationId ||
      payload.householdId != mutation.entityId) {
    throw StateError('Settlement mutation identity does not match its payload');
  }

  final Object? result;
  try {
    result = await client.rpc(
      'households_settle_amount_and_notify_v2',
      params: <String, dynamic>{
        'p_household_id': payload.householdId,
        'p_member_user_id': payload.memberUserId,
        'p_mode': payload.mode,
        'p_amount_cents': payload.amountCents,
        'p_currency': payload.currency,
        'p_settlement_note': payload.note,
        'p_expected_snapshot_token': payload.expectedSnapshotToken,
        'p_client_mutation_id': payload.clientMutationId,
      },
    );
  } on PostgrestException catch (error, stackTrace) {
    if (!isHouseholdSettlementRefusal(error)) rethrow;
    if (isHouseholdSettlementUnavailable(error)) {
      throw const ManualReviewLocalMutationException(
        householdSettlementUnavailableCode,
      );
    }
    // Nothing was recorded and the same request is refused again: cancel it
    // so the pending payment is undone and the user is told.
    throw NonRetryableLocalMutationException(
      householdSettlementRefusedCode,
      originalError: error,
      originalStackTrace: stackTrace,
    );
  }
  final resultMap = result is Map<String, dynamic>
      ? result
      : result is Map
          ? Map<String, dynamic>.from(result)
          : null;
  if (resultMap == null) {
    throw StateError(
      'Settlement RPC returned an unknown or malformed terminal status',
    );
  }
  final parsed = parseHouseholdSettlementWriteResult(
    resultMap,
    expectedClientMutationId: payload.clientMutationId,
    expectedAmountCents: payload.amountCents,
  );
  final status = resultMap['status']?.toString().trim().toLowerCase();
  if (status == null ||
      !householdSettlementTerminalStatuses.contains(status) ||
      (parsed.status == SettlementWriteStatusV2.applied &&
          status != 'applied')) {
    throw StateError(
      'Settlement RPC returned an unknown or malformed terminal status',
    );
  }
  await onResult?.call(parsed);
  return status;
}

Future<void> persistHouseholdSettlementAcknowledgement({
  required MonekoDatabase database,
  required String actorUserId,
  required LocalHouseholdSettlementMutationPayload payload,
  required SettlementWriteResultV2 result,
}) async {
  if (result.status != SettlementWriteStatusV2.applied) return;
  // Only a validated server acknowledgement determines express payment direction.
  final creditor =
      result.pairBalanceBeforeCents > 0 ? payload.memberUserId : actorUserId;
  final debtor =
      result.pairBalanceBeforeCents > 0 ? actorUserId : payload.memberUserId;
  await database.upsertJsonCache(
    namespace: localHouseholdSettlementAcknowledgementNamespace,
    cacheKey: '$actorUserId|${payload.householdId}|${payload.clientMutationId}',
    payload: {
      'id': result.settlementEventId,
      'client_mutation_id': payload.clientMutationId,
      'actor_user_id': actorUserId,
      'payer_user_id': creditor,
      'participant_user_id': debtor,
      'amount_cents': result.appliedAmountCents,
      'currency': payload.currency,
    },
  );
}

SettlementWriteResultV2 parseHouseholdSettlementWriteResult(
  Map<String, dynamic> result, {
  required String expectedClientMutationId,
  required int expectedAmountCents,
}) {
  final parsed = SettlementWriteResultV2.fromJson(result);
  if (parsed.clientMutationId != expectedClientMutationId ||
      parsed.requestedAmountCents != expectedAmountCents) {
    throw const FormatException(
      'Settlement write response does not match the durable request',
    );
  }
  return parsed;
}
