import 'dart:convert';
import 'dart:math' as math;

import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/utils/error_handler.dart';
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
  const NonRetryableLocalMutationException(this.message);

  final String message;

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

class SyncCoordinator {
  const SyncCoordinator({
    required this.database,
    required this.dispatchMutation,
    this.onMutationCancelled,
    this.onMutationNeedsReview,
    this.onMutationSynced,
    this.beforeNextMutation,
    this.recurringActorId,
    this.isPaused,
    DateTime Function()? now,
    this.maxAttempts = 8,
  }) : _now = now;

  final MonekoDatabase database;
  final LocalMutationDispatcher dispatchMutation;
  final LocalMutationCancelledHandler? onMutationCancelled;
  final LocalMutationNeedsReviewHandler? onMutationNeedsReview;
  final Future<void> Function(LocalMutationOutboxData)? onMutationSynced;
  final Future<void> Function()? beforeNextMutation;
  final String? Function()? recurringActorId;
  final bool Function()? isPaused;
  final DateTime Function()? _now;
  final int maxAttempts;

  DateTime get _currentTime => (_now ?? DateTime.now)().toUtc();

  Future<int> drainOutbox({int maxMutations = 20}) =>
      database.runOutboxDrain(() => _drain(maxMutations));

  bool _acceptsMutation(LocalMutationOutboxData mutation) {
    if (recurringActorId == null ||
        !_isDurableRecurringOccurrenceMutation(mutation)) {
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

  Future<int> _drain(int maxMutations) async {
    var syncedCount = 0;

    for (var index = 0; index < maxMutations; index++) {
      if (database.activeResetOwner != null || isPaused?.call() == true) break;
      final mutation = await database.nextRetryableMutation(
        _currentTime,
        accepts: recurringActorId == null ? null : _acceptsMutation,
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
        if (database.activeResetOwner != null ||
            isPaused?.call() == true ||
            !_acceptsMutation(mutation)) {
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
        try {
          await dispatchMutation(mutation);
        } catch (_) {
          if (revision != database.transactionSessionRevision) break;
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
      } catch (error) {
        if (error is DeferredLocalMutationException) {
          await database.deferMutationIfPayloadMatches(
            clientMutationId: mutation.clientMutationId,
            expectedPayloadJson: mutation.payloadJson,
          );
          break;
        }
        if (error is ManualReviewLocalMutationException) {
          final markedForReview = await database
              .markMutationNeedsReviewIfPayloadMatches(
                clientMutationId: mutation.clientMutationId,
                expectedPayloadJson: mutation.payloadJson,
                error: error,
              );
          if (markedForReview) {
            await onMutationNeedsReview?.call(mutation, error);
          }
          continue;
        }
        final nextAttempt = mutation.attemptCount + 1;
        // Offline and transient failures of these writes stay queued instead
        // of being cancelled after a fixed number of attempts.
        final retryableWrite = switch (mutation) {
          LocalMutationOutboxData(
            entityType: 'transaction',
            operation: 'update_transaction',
          ) =>
            // Handler failures have bounded retries so they cannot permanently
            // block later edits. Authentication can recover with a new session.
            switch (error) {
              FunctionException(status: 401) => true,
              FunctionException(status: 500) => false,
              _ => ErrorHandler.isRetryable(error),
            },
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
                nextAttempt >= maxAttempts)) {
          final didCancel = await database
              .markMutationCancelledIfPayloadMatches(
                clientMutationId: mutation.clientMutationId,
                expectedPayloadJson: mutation.payloadJson,
                error: error,
              );
          if (didCancel) {
            await onMutationCancelled?.call(mutation, error);
          }
        } else {
          await database.markMutationFailedIfPayloadMatches(
            clientMutationId: mutation.clientMutationId,
            expectedPayloadJson: mutation.payloadJson,
            error: error,
            retryAfter: _currentTime.add(retryDelayForAttempt(nextAttempt)),
          );
        }
      }
    }

    return syncedCount;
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
