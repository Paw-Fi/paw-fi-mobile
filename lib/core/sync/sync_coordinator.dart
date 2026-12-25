import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/queued_request_limit.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef LocalMutationDispatcher =
    Future<void> Function(LocalMutationOutboxData mutation);

typedef LocalMutationCancelledHandler =
    Future<void> Function(LocalMutationOutboxData mutation, Object error);
typedef LocalMutationNeedsReviewHandler =
    Future<void> Function(LocalMutationOutboxData mutation, Object error);

bool isKeyedTransactionSave(Object? functionName, Object? body) =>
    (functionName == 'save-expense' || functionName == 'save-income') &&
    body is Map &&
    body['idempotencyKey'] is String &&
    (body['idempotencyKey'] as String).trim().isNotEmpty;

/// Signals that replay reached the server but cannot ever succeed by retrying.
class NonRetryableLocalMutationException implements Exception {
  const NonRetryableLocalMutationException(
    this.message, {
    this.originalError,
    this.originalStackTrace,
  });

  final String message;
  final Object? originalError;
  final StackTrace? originalStackTrace;

  @override
  String toString() => message;
}

/// A local dependency has not reached its canonical server identity yet.
/// Requeue without consuming a retry attempt.
class DeferredLocalMutationException implements Exception {
  const DeferredLocalMutationException();
}

/// A stale user edit must remain durable until it is explicitly reviewed.
class ManualReviewLocalMutationException implements Exception {
  const ManualReviewLocalMutationException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The signed-in session could not authenticate even after one refresh.
/// Keep the mutation queued without consuming an attempt and pause the outbox
/// until the session changes.
class SessionUnavailableLocalMutationException implements Exception {
  const SessionUnavailableLocalMutationException(
    this.message, {
    this.rejectedToken,
  });

  final String message;

  /// The access token the server or GoTrue rejected; null without a session.
  final String? rejectedToken;

  @override
  String toString() => message;
}

/// Server-side failures that persist for this many attempts (about 8.5 minutes
/// of backoff) are shown as not synced. The mutation keeps retrying.
const transactionSyncAttentionAttempts = 8;

/// True when a queued transaction write has exhausted its normal retry budget
/// on a server response or an unanswered request rather than an offline
/// connection. It depends only on the attempt history, not on whether the
/// write is waiting, sending or paused.
bool transactionSyncNeedsAttention({
  required int attemptCount,
  required String? lastError,
}) =>
    attemptCount >= transactionSyncAttentionAttempts &&
    lastError != null &&
    // A server's answer (a statement timeout or gateway error too) is never
    // an offline connection, whatever its text says. The stored error keeps
    // only its text, so the answer is recognised by its exception type.
    (_serverAnswerErrorTypes.any(lastError.startsWith) ||
        // The request was sent but the server never answered.
        lastError.startsWith('TimeoutException') ||
        !ErrorHandler.isTransportFailure(lastError));

const _serverAnswerErrorTypes = [
  'FunctionException(',
  'FunctionsHttpException(',
  'FunctionsRelayException(',
  'PostgrestException(',
];

/// Manual edits, deletes (of a series too) and batch edits replay the same request under the
/// same mutation ID, so they never roll back for an infrastructure failure.
bool isDurableManualTransactionWrite(LocalMutationOutboxData mutation) =>
    mutation.entityType == 'transaction' &&
    const {
      'update_transaction',
      'delete_transaction',
      'batch_update_transaction',
      'delete_recurring_template',
      localUnconfirmedSaveDeleteOperation,
    }.contains(mutation.operation);

/// Wallet and transfer writes (creates, edits, archive, restore, deletes):
/// like manual transaction edits, an offline, unanswered or server-failed
/// attempt keeps them queued, and only the server's explicit rejection of the
/// request may roll them back.
///
/// A balance change is not one of them: it sets an absolute target that the
/// server turns into an adjustment against the ledger when it lands, so a
/// retry hours later would absorb the transactions made since. It keeps the
/// bounded attempt budget, after which it is undone and the user is told.
bool isDurableWalletWrite(LocalMutationOutboxData mutation) {
  if (mutation.entityType != 'wallet' ||
      mutation.operation != 'invoke_function') {
    return false;
  }
  try {
    final payload = jsonDecode(mutation.payloadJson);
    return payload is! Map ||
        payload['functionName'] != 'update-wallet-balance';
  } on FormatException {
    return true;
  }
}

/// Only an explicit client-side rejection may end a durable manual write,
/// whether the outbox sent it or the screen that made it did.
/// Authentication, timeouts and throttling are not rejections of the request.
bool isClientRejection(Object error) =>
    error is ArgumentError ||
    (error is FunctionException &&
        error.status >= 400 &&
        error.status < 500 &&
        !const {401, 408, 425, 429}.contains(error.status));

/// `delete-recurring-template` answered that the series is already deleted: on
/// another device, or by an attempt whose reply was lost. The delete is done.
bool isRecurringSeriesAlreadyDeleted(FunctionException error) {
  final details = error.details;
  return error.status == 404 &&
      details is Map &&
      details['code'] == 'NOT_FOUND';
}

/// A save sent from its screen that was refused because the user left its
/// Space. The outbox still has it and settles it: it holds the draft for
/// review, or removes one that was stored before they left. The screen must
/// not undo it, which would lose the entry.
bool isSpaceSaveRefusal(Object error, String? householdId) {
  if (error is! FunctionException) return false;
  final details = error.details;
  final code = details is Map ? details['code'] : null;
  return isSavedNotAccessibleReply(error.status, code) ||
      isSpaceAccessSaveRefusal(error.status, code?.toString(), {
        'householdId': householdId,
      });
}

class SyncCoordinator {
  const SyncCoordinator({
    required this.database,
    required this.dispatchMutation,
    this.onMutationCancelled,
    this.onMutationCancelledWithStack,
    this.onMutationNeedsReview,
    this.onMutationSynced,
    this.beforeNextMutation,
    this.recurringActorId,
    this.isPaused,
    this.isAwaitingSession,
    this.onSessionUnavailable,
    this.onMutationSyncDelayed,
    DateTime Function()? now,
    this.maxAttempts = transactionSyncAttentionAttempts,
    this.requestTimeLimit = queuedRequestTimeLimit,
  }) : _now = now;

  final MonekoDatabase database;
  final LocalMutationDispatcher dispatchMutation;
  final LocalMutationCancelledHandler? onMutationCancelled;
  final Future<void> Function(LocalMutationOutboxData, Object, StackTrace)?
  onMutationCancelledWithStack;
  final LocalMutationNeedsReviewHandler? onMutationNeedsReview;
  final Future<void> Function(LocalMutationOutboxData)? onMutationSynced;
  final Future<void> Function()? beforeNextMutation;
  final String? Function()? recurringActorId;
  final bool Function()? isPaused;

  /// True while the outbox waits for a session other than the one that failed
  /// to authenticate. The drainer does not schedule retries in this state.
  final bool Function()? isAwaitingSession;
  final void Function(SessionUnavailableLocalMutationException error)?
  onSessionUnavailable;

  /// Called after each failed attempt of a transaction write that needs
  /// attention; the app announces each mutation once.
  final Future<void> Function(LocalMutationOutboxData mutation, Object error)?
  onMutationSyncDelayed;
  final DateTime Function()? _now;
  final int maxAttempts;

  /// How long each request sent for a queued change may stay unanswered. The
  /// change then stays queued and is sent again.
  final Duration requestTimeLimit;

  DateTime get _currentTime => (_now ?? DateTime.now)().toUtc();

  /// Sends queued mutations; [only] this one when given.
  Future<int> drainOutbox({int maxMutations = 20, String? only}) =>
      database.runOutboxDrain(() => _drain(maxMutations, only));

  bool _acceptsMutation(LocalMutationOutboxData mutation) {
    if (recurringActorId == null ||
        !_isDurableRecurringOccurrenceMutation(mutation) &&
            !isDurableHouseholdSettlementMutation(mutation)) {
      return true;
    }
    final actor = recurringActorId!();
    return actor != null &&
        actor.isNotEmpty &&
        recurringOutboxMutationActor(mutation) == actor;
  }

  Future<List<LocalMutationOutboxData>> getSchedulableMutations() async =>
      (await database.getSchedulableOutboxMutations())
          .where(_acceptsMutation)
          .toList(growable: false);

  bool get _isHeld =>
      database.activeResetOwner != null ||
      isPaused?.call() == true ||
      isAwaitingSession?.call() == true;

  Future<int> _drain(int maxMutations, String? only) async {
    var syncedCount = 0;
    // Changes put back to wait in this drain. Each is tried once per drain
    // and is never in the way of the changes behind it; a later change of
    // the same item still waits for it (see the database's server order).
    final postponed = <String>{};

    for (var index = 0; index < maxMutations; index++) {
      if (_isHeld) break;
      final mutation = await database.nextRetryableMutation(
        _currentTime,
        accepts: recurringActorId == null && only == null && postponed.isEmpty
            ? null
            : (mutation) =>
                  (only == null || mutation.clientMutationId == only) &&
                  !postponed.contains(mutation.clientMutationId) &&
                  _acceptsMutation(mutation),
      );
      if (mutation == null) break;
      (Object, StackTrace)? preflightFailure;
      if (beforeNextMutation != null &&
          (mutation.entityType == 'ai_input' ||
              _isDurableAiCaptureTransaction(mutation))) {
        try {
          await beforeNextMutation!();
        } catch (error, stack) {
          // Claim only to schedule a retry; a recorded Stop can still win.
          preflightFailure = (error, stack);
        }
      }
      final didMarkSyncing = await database.markMutationSyncingIfPayloadMatches(
        clientMutationId: mutation.clientMutationId,
        expectedPayloadJson: mutation.payloadJson,
      );
      if (!didMarkSyncing) continue;

      try {
        if (_isHeld || !_acceptsMutation(mutation)) {
          await database.deferMutationIfPayloadMatches(
            clientMutationId: mutation.clientMutationId,
            expectedPayloadJson: mutation.payloadJson,
          );
          break;
        }
        if (preflightFailure case (final error, final stack)) {
          Error.throwWithStackTrace(error, stack);
        }
        final revision = database.transactionSessionRevision;
        final requests = QueuedRequestLimit(requestTimeLimit);
        try {
          await requests.run(() => dispatchMutation(mutation));
        } catch (error, stackTrace) {
          if (revision != database.transactionSessionRevision) break;
          // Whatever a library made of it, a request that got no answer in
          // time fails this attempt as exactly that. What the dispatcher
          // decided itself stands.
          final unanswered = requests.unanswered;
          if (unanswered != null &&
              error is! TimeoutException &&
              error is! DeferredLocalMutationException &&
              error is! SessionUnavailableLocalMutationException &&
              error is! ManualReviewLocalMutationException &&
              error is! NonRetryableLocalMutationException) {
            Error.throwWithStackTrace(unanswered, stackTrace);
          }
          rethrow;
        }
        if (revision != database.transactionSessionRevision) break;
        final didMarkSynced = await database.markMutationSyncedIfPayloadMatches(
          clientMutationId: mutation.clientMutationId,
          expectedPayloadJson: mutation.payloadJson,
        );
        if (didMarkSynced) {
          syncedCount += 1;
          await onMutationSynced?.call(mutation);
        }
      } catch (error, stackTrace) {
        if (error is DeferredLocalMutationException) {
          await database.deferMutationIfPayloadMatches(
            clientMutationId: mutation.clientMutationId,
            expectedPayloadJson: mutation.payloadJson,
          );
          postponed.add(mutation.clientMutationId);
          continue;
        }
        if (error is SessionUnavailableLocalMutationException) {
          // Authentication is not a property of this write. Keep it and the
          // writes behind it in order until a usable session exists.
          await database.deferMutationIfPayloadMatches(
            clientMutationId: mutation.clientMutationId,
            expectedPayloadJson: mutation.payloadJson,
          );
          onSessionUnavailable?.call(error);
          break;
        }
        final nextAttempt = mutation.attemptCount + 1;
        // No change to its month is accepted while this copy waits, so it may
        // not retry forever: only failures the server answered count, and at
        // the limit the user reviews it.
        final isPocketsCopy =
            mutation.operation == 'save_pockets_month' &&
            isQueuedPocketsCopy(mutation.payloadJson);
        final isUncounted = isPocketsCopy && _isUnanswered(error);
        final isCopyAtLimit =
            isPocketsCopy &&
            !isUncounted &&
            error is! NonRetryableLocalMutationException &&
            error is! ManualReviewLocalMutationException &&
            nextAttempt >= maxAttempts;
        if (error is ManualReviewLocalMutationException || isCopyAtLimit) {
          final markedForReview = await database
              .markMutationNeedsReviewIfPayloadMatches(
                clientMutationId: mutation.clientMutationId,
                expectedPayloadJson: mutation.payloadJson,
                error: isCopyAtLimit ? pocketMonthReviewError(error) : error,
              );
          if (markedForReview) {
            await onMutationNeedsReview?.call(mutation, error);
          }
          continue;
        }
        // Offline and transient failures of these writes stay queued instead
        // of being cancelled after a fixed number of attempts.
        final retryableWrite = switch (mutation) {
          // Server errors, timeouts and unusable replies may follow a committed
          // write. Replaying the same patch is safe; rolling it back is not.
          _
              when isDurableManualTransactionWrite(mutation) ||
                  isDurableWalletWrite(mutation) =>
            !isClientRejection(error),
          // Its dispatcher settles a refused batch; anything else is retried.
          LocalMutationOutboxData(entityType: importBatchEntityType) => true,
          // A keyed save also stays queued when its reply was missing or
          // unusable; the server may already have committed it.
          LocalMutationOutboxData(
            entityType: 'transaction',
            operation: 'create',
          ) =>
            ErrorHandler.isRetryable(error) || _hasKeyedSaveRequest(mutation),
          _ =>
            _isCategoryLearningMutation(mutation) &&
                ErrorHandler.isRetryable(error),
        };
        if (error is NonRetryableLocalMutationException ||
            (!isDurableHouseholdSettlementMutation(mutation) &&
                !_isDurableRecurringOccurrenceMutation(mutation) &&
                !_isDurableAiCaptureTransaction(mutation) &&
                mutation.entityType != 'ai_input' &&
                !retryableWrite &&
                mutation.operation != 'save_pockets_month' &&
                mutation.operation != 'assign_pocket_category' &&
                mutation.operation != 'set_pocket_assignments' &&
                // No answer in time says nothing about the change: the
                // server may have stored it, or never have seen it. Of the
                // wallet writes only a balance change gets here, and it
                // keeps its limit (see isDurableWalletWrite).
                (error is! TimeoutException ||
                    mutation.entityType == 'wallet') &&
                nextAttempt >= maxAttempts)) {
          final didCancel = await database
              .markMutationCancelledIfPayloadMatches(
                clientMutationId: mutation.clientMutationId,
                expectedPayloadJson: mutation.payloadJson,
                error: error,
              );
          if (didCancel) {
            if (onMutationCancelledWithStack != null) {
              await onMutationCancelledWithStack!(mutation, error, stackTrace);
            } else {
              await onMutationCancelled?.call(mutation, error);
            }
          }
        } else {
          final didMarkFailed = await database
              .markMutationFailedIfPayloadMatches(
                clientMutationId: mutation.clientMutationId,
                expectedPayloadJson: mutation.payloadJson,
                error: error,
                retryAfter: _currentTime.add(
                  isUncounted
                      ? _nextUncountedRetryDelay(mutation)
                      : retryDelayForAttempt(nextAttempt),
                ),
                countAttempt: !isUncounted,
              );
          if (didMarkFailed &&
              _tracksSyncAttention(mutation) &&
              transactionSyncNeedsAttention(
                attemptCount: nextAttempt,
                lastError: error.toString(),
              )) {
            await onMutationSyncDelayed?.call(mutation, error);
          }
        }
      }
    }

    return syncedCount;
  }

  /// The server never considered this Pocket save (an RPC): offline, the
  /// answer lost on the way, or the session not accepted (PGRST30x), which
  /// renewing it resolves.
  static bool _isUnanswered(Object error) => error is PostgrestException
      ? error.code?.startsWith('PGRST30') == true
      : ErrorHandler.isRetryable(error);

  /// Backs off without an attempt count: twice the delay before this attempt,
  /// within the limits of [retryDelayForAttempt].
  static Duration _nextUncountedRetryDelay(LocalMutationOutboxData mutation) {
    final previous =
        mutation.retryAfter?.difference(mutation.updatedAt).inSeconds ?? 1;
    return Duration(seconds: (previous * 2).clamp(2, 300));
  }

  static bool _tracksSyncAttention(LocalMutationOutboxData mutation) {
    if (mutation.entityType == importBatchEntityType) return true;
    if (mutation.entityType != 'transaction') return false;
    if (mutation.operation == 'delete_recurring_template') return true;
    // The delete of the payment can be waiting behind it.
    if (MonekoDatabase.changesFutureRecurringAmounts(mutation)) return true;
    try {
      final payload = jsonDecode(mutation.payloadJson);
      return payload is Map<String, dynamic> &&
          MonekoDatabase.isManualTransactionOperation(
            mutation.operation,
            payload,
          );
    } on FormatException {
      return false;
    }
  }

  static bool _isCategoryLearningMutation(LocalMutationOutboxData mutation) =>
      mutation.entityType == localCategoryPreferenceEntityType ||
      mutation.entityType == localRememberedDescriptionEntityType ||
      mutation.entityType == localCategoryRuleEntityType;

  // A missing acknowledgement can follow a committed save. Replay the original
  // key until the endpoint returns the row or explicitly rejects the request.
  static bool _hasKeyedSaveRequest(LocalMutationOutboxData mutation) {
    try {
      final payload = jsonDecode(mutation.payloadJson);
      return payload is Map &&
          isKeyedTransactionSave(
            payload['functionName'],
            payload['requestBody'],
          );
    } on FormatException {
      return false;
    }
  }

  static bool _isDurableAiCaptureTransaction(LocalMutationOutboxData mutation) {
    if (mutation.entityType != 'transaction' ||
        mutation.operation != 'create') {
      return false;
    }
    try {
      final payload = jsonDecode(mutation.payloadJson);
      return payload is Map &&
          payload['aiCaptureId'] is String &&
          (payload['aiCaptureId'] as String).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static bool _isDurableRecurringOccurrenceMutation(
    LocalMutationOutboxData mutation,
  ) =>
      (mutation.entityType == 'recurring_occurrence' &&
          mutation.operation == 'invoke_function') ||
      mutation.entityType == 'transaction' &&
          const {
            localRecurringOccurrenceConfirmationMutationOperation,
            'update_recurring_occurrence',
            'unconfirm_recurring_occurrence',
            'skip_recurring_occurrence',
          }.contains(mutation.operation);

  static Duration retryDelayForAttempt(int attempt) {
    final safeAttempt = math.max(1, attempt);
    // Settlement attempts retry indefinitely. Avoid constructing a gigantic
    // integer after a long offline period once the delay has reached its cap.
    final seconds = safeAttempt >= 9 ? 300 : math.min(300, 1 << safeAttempt);
    return Duration(seconds: seconds);
  }
}

String? recurringOutboxMutationActor(LocalMutationOutboxData mutation) {
  try {
    final payload = jsonDecode(mutation.payloadJson);
    if (payload is! Map) return null;
    final body = payload['requestBody'];
    final outer = payload['userId'];
    final inner = body is Map ? body['userId'] : null;
    if (outer != null && inner != null && outer != inner) return null;
    final actor = outer ?? inner;
    return actor is String && actor.isNotEmpty ? actor : null;
  } on FormatException {
    return null;
  }
}
