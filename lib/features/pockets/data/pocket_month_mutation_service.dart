import 'dart:convert';

import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef PocketMonthRpcInvoker = Future<Object?> Function(
  String functionName,
  Map<String, dynamic> params,
);

class PocketMonthWriteResult {
  const PocketMonthWriteResult({
    required this.budgetId,
    required this.revision,
    required this.canonicalPocketIds,
    this.carryRefused = false,
  });

  final String? budgetId;
  final int revision;
  final Map<String, String> canonicalPocketIds;

  /// The plan was saved without its carry-over edit.
  final bool carryRefused;
}

class PocketMonthRevisionConflict implements Exception {
  const PocketMonthRevisionConflict({
    required this.expectedRevision,
    required this.currentRevision,
  });

  final int expectedRevision;
  final int? currentRevision;

  @override
  String toString() => currentRevision == null
      ? 'Pocket plan changed on another device; refresh before saving again.'
      : 'Pocket plan changed on another device '
          '(expected revision $expectedRevision, current $currentRevision).';
}

const pocketNameTakenCode = 'POCKET_NAME_TAKEN';

/// A new or renamed Pocket has the name of another Pocket of the month. Like a
/// conflict, nothing was saved and the plan is held for the user.
class PocketMonthNameTaken extends PocketMonthRevisionConflict {
  const PocketMonthNameTaken({required super.expectedRevision})
      : super(currentRevision: null);

  @override
  String toString() => pocketNameTakenCode;
}

class PocketMonthRevisionResponseError implements Exception {
  const PocketMonthRevisionResponseError(this.message);

  final String message;

  @override
  String toString() => message;
}

class PocketMonthRevisionUnavailable implements Exception {
  const PocketMonthRevisionUnavailable();

  @override
  String toString() =>
      'Pocket plan revision is unavailable; refresh before saving.';
}

bool isTerminalPocketDatabaseError(Object error) =>
    error is PostgrestException &&
    const {
      '22023',
      '22P02',
      '23502',
      '23503',
      '23505',
      '23514',
      '42501',
      'P0001'
    }.contains(error.code);

// PostgREST decodes these gateway errors before handing the exception to the
// client. The original HTTP status is no longer available on that exception.
bool isTransientPocketDatabaseError(Object error) =>
    error is PostgrestException &&
    const {'PGRST000', 'PGRST001', 'PGRST002', 'PGRST003'}.contains(error.code);

class PocketMonthWriteRejected implements Exception {
  const PocketMonthWriteRejected(this.message);
  final String message;
  @override
  String toString() => message;
}

class PocketMonthWriteDeferred implements Exception {
  const PocketMonthWriteDeferred();

  @override
  String toString() => 'Pocket save is queued for its original account.';
}

/// Marks a queued copy of last month's Pockets made across currencies. A
/// view showing one currency does not show it, so no change made there may
/// replace it while it waits to sync or is held for review.
const pocketsCopyAcrossCurrenciesKey = 'copiedAcrossCurrencies';

/// Marks a copy of last month's Pockets into one currency's plan that may
/// stay queued. The server may already hold it (its answer was lost), so no
/// later change may replace it while it waits: sent against the month before
/// the copy, that change comes back as a conflict and a Pocket deleted in it
/// stays.
const pocketsCopyKey = 'copiedFromMonth';

/// Whether the queued month save is a copy of last month's Pockets.
bool isQueuedPocketsCopy(String payloadJson) {
  try {
    final payload = jsonDecode(payloadJson);
    return payload is Map &&
        (payload[pocketsCopyAcrossCurrenciesKey] == true ||
            payload[pocketsCopyKey] == true);
  } on FormatException {
    return false;
  }
}

/// Whether [snapshot] was queued by an older version from a view of several
/// currencies that held another currency's plan too: its total is the
/// converted sum of them, not the total of its own currency.
bool isMixedCurrencyPocketSnapshot(Map<String, dynamic> snapshot) {
  final selected = snapshot['selectedCurrencies'];
  final before = snapshot['rollbackState'];
  if (selected is! List || selected.length < 2 || before is! Map) return false;
  String code(Object? value) => value?.toString().trim().toUpperCase() ?? '';
  final currency = code(snapshot['currency']);
  final budgets = before['native_budget_by_currency'];
  final pockets = before['saved'];
  return (budgets is Map &&
          budgets.entries.any((entry) =>
              code(entry.key) != currency &&
              entry.value is num &&
              entry.value != 0)) ||
      (pockets is List &&
          pockets
              .whereType<Map>()
              .any((pocket) => code(pocket['currency']) != currency));
}

/// Marks a queued month save whose empty category lists the user chose. Older
/// versions also stored an empty list when they could not read a Pocket's
/// categories.
const pocketEmptyCategoriesKnownKey = 'emptyCategoriesKnown';

/// [payload] as it may be applied: without the mark, an empty category list
/// can mean "not read", so it is left out and the Pocket keeps its links.
/// Categories somebody meant to clear stay, and can be cleared again.
Map<String, dynamic> withoutUnknownPocketCategories(
  Map<String, dynamic> payload,
) {
  final pockets = payload['pockets'];
  if (payload[pocketEmptyCategoriesKnownKey] == true || pockets is! List) {
    return payload;
  }
  bool isUnknown(Object? pocket) =>
      pocket is Map &&
      pocket['categories'] is List &&
      (pocket['categories'] as List).isEmpty;
  if (!pockets.any(isUnknown)) return payload;
  return {
    ...payload,
    'pockets': [
      for (final pocket in pockets)
        isUnknown(pocket)
            ? ({...(pocket as Map)}..remove('categories'))
            : pocket,
    ],
  };
}

String pocketMonthReviewError(Object error) => jsonEncode({
      'code': error is PocketMonthRevisionConflict
          ? 'REVISION_CONFLICT'
          : error is PocketMonthRevisionUnavailable
              ? 'REVISION_UNAVAILABLE'
              : 'ACK_UNKNOWN',
      'message': error.toString(),
    });

bool pocketMonthReviewAllowsRollback(String? storedError) {
  try {
    final decoded = jsonDecode(storedError ?? '');
    return decoded is Map &&
        const {'REVISION_CONFLICT', 'REVISION_UNAVAILABLE'}
            .contains(decoded['code']);
  } catch (_) {
    return false;
  }
}

bool pocketMonthReviewNeedsAcknowledgement(String? storedError) {
  try {
    final decoded = jsonDecode(storedError ?? '');
    return decoded is Map && decoded['code'] == 'ACK_UNKNOWN';
  } catch (_) {
    return false;
  }
}

/// Reuse the exact original request and idempotency key after the user chooses
/// recovery. A conflict proves it was not committed; a receipt supplies the
/// canonical IDs even when a later writer has already changed the plan.
Future<PocketMonthWriteResult?> recoverPocketMonthAcknowledgement({
  required String clientMutationId,
  required Map<String, dynamic> payload,
  PocketMonthRpcInvoker? invokeRpc,
}) async {
  try {
    return await savePocketMonthSnapshot(
      userId: payload['userId'] as String,
      scope: payload['scope'] as String,
      householdId: payload['householdId'] as String?,
      periodMonth: payload['periodMonth'] as String,
      currency: payload['currency'] as String,
      expectedRevision: (payload['expectedServerRevision'] as num?)?.toInt(),
      mutationId: '$clientMutationId:${payload['mutationRevision']}',
      snapshot: payload,
      invokeRpc: invokeRpc,
    );
  } on PocketMonthRevisionConflict {
    return null;
  }
}

/// Saves the month. The server refuses a whole save (22023) when a carry-over
/// edit in it is not allowed (its month has ended, or rollover is off): the
/// plan is then sent without it. The ID stays the same, as a refused save
/// leaves no receipt and a lost answer to the second one is found this way.
Future<PocketMonthWriteResult> savePocketMonthSnapshot({
  required String userId,
  required String scope,
  required String? householdId,
  required String periodMonth,
  required String currency,
  required int? expectedRevision,
  required String mutationId,
  required Map<String, dynamic> snapshot,
  PocketMonthRpcInvoker? invokeRpc,
}) async {
  if (isMixedCurrencyPocketSnapshot(snapshot)) {
    throw const PocketMonthWriteRejected(
      'Pocket plan was edited in a view of several currencies.',
    );
  }
  if (expectedRevision == null) {
    throw const PocketMonthRevisionUnavailable();
  }

  final params = <String, dynamic>{
    'p_user_id': userId,
    'p_scope': scope,
    'p_household_id': householdId,
    'p_period_month': periodMonth,
    'p_currency': currency.trim().toUpperCase(),
    'p_expected_revision': expectedRevision,
    'p_mutation_id': mutationId,
    'p_snapshot': snapshot['carryOverridesOnly'] == true
        ? {
            'carryOverridesOnly': true,
            'budgetId': snapshot['budgetId'],
            'pockets': snapshot['pockets'],
          }
        : snapshot,
  };
  Object? response;
  try {
    response = invokeRpc == null
        ? await supabase.rpc('save_pockets_month_v1', params: params)
        : await invokeRpc('save_pockets_month_v1', params);
  } on PostgrestException catch (error) {
    if (error.code == 'PGRST202' || error.code == '42883') {
      throw const PocketMonthRevisionUnavailable();
    }
    if (error.message.contains(pocketNameTakenCode)) {
      throw PocketMonthNameTaken(expectedRevision: expectedRevision);
    }
    final pockets = (snapshot['pockets'] as List?)?.cast<Map>() ?? const [];
    if (error.code == '22023' &&
        snapshot['carryOverridesOnly'] != true &&
        pockets.any((pocket) => pocket.containsKey('carryOverrideCents'))) {
      final saved = await savePocketMonthSnapshot(
        userId: userId,
        scope: scope,
        householdId: householdId,
        periodMonth: periodMonth,
        currency: currency,
        expectedRevision: expectedRevision,
        mutationId: mutationId,
        snapshot: {
          ...snapshot,
          'pockets': [
            for (final pocket in pockets)
              {...pocket}..remove('carryOverrideCents'),
          ],
        },
        invokeRpc: invokeRpc,
      );
      return PocketMonthWriteResult(
        budgetId: saved.budgetId,
        revision: saved.revision,
        canonicalPocketIds: saved.canonicalPocketIds,
        carryRefused: true,
      );
    }
    if (isTerminalPocketDatabaseError(error)) {
      throw PocketMonthWriteRejected(error.message);
    }
    rethrow;
  }
  if (response is! Map) {
    throw const PocketMonthRevisionResponseError(
        'Pocket save RPC returned an invalid response.');
  }

  final result = Map<String, dynamic>.from(response);
  if (result['success'] != true && result['code'] == 'REVISION_CONFLICT') {
    final rawCurrentRevision = result['currentRevision'];
    final currentRevision = rawCurrentRevision is num &&
            rawCurrentRevision.isFinite &&
            rawCurrentRevision == rawCurrentRevision.toInt() &&
            rawCurrentRevision >= 0
        ? rawCurrentRevision.toInt()
        : null;
    throw PocketMonthRevisionConflict(
      expectedRevision: expectedRevision,
      currentRevision: currentRevision,
    );
  }
  if (result['success'] != true) {
    throw StateError(
      result['error']?.toString() ?? 'Pocket save was rejected by the server.',
    );
  }

  final rawRevision = result['revision'];
  final revision = rawRevision is num &&
          rawRevision.isFinite &&
          rawRevision == rawRevision.toInt() &&
          rawRevision > expectedRevision
      ? rawRevision.toInt()
      : null;
  final rawBudgetId = result['budgetId'];
  final budgetId = rawBudgetId is String ? rawBudgetId.trim() : '';
  if (snapshot['carryOverridesOnly'] == true &&
      result['carryOverridesOnly'] != true) {
    throw const PocketMonthRevisionResponseError(
      'Pocket carry-over acknowledgement is unavailable.',
    );
  }
  final rawIds = result['canonicalPocketIds'];
  if (revision == null || budgetId.isEmpty || rawIds is! Map) {
    throw const PocketMonthRevisionResponseError(
      'Pocket save returned an incomplete revision acknowledgement; refresh before saving again.',
    );
  }

  final canonicalPocketIds = rawIds
      .map((key, value) => MapEntry(key.toString(), value.toString().trim()));
  final rawPockets = snapshot['pockets'];
  final missingCanonicalIds = rawPockets is List &&
      rawPockets.whereType<Map>().any((pocket) {
        final id = pocket['id']?.toString() ?? '';
        return id.startsWith('optimistic-') &&
            (canonicalPocketIds[id]?.isNotEmpty != true);
      });
  if (missingCanonicalIds ||
      canonicalPocketIds.values.any((id) => id.isEmpty)) {
    throw const PocketMonthRevisionResponseError(
      'Pocket save did not return canonical Pocket identifiers; refresh before saving again.',
    );
  }

  return PocketMonthWriteResult(
    budgetId: budgetId,
    revision: revision,
    canonicalPocketIds: canonicalPocketIds,
  );
}
