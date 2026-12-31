import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/config/storage_config.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/monitoring/ai_capture_diagnostics.dart';
import 'package:moneko/core/network/queued_request_limit.dart';
import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/core/sync/category_learning_outbox_dispatcher.dart';
import 'package:moneko/core/sync/household_settlement_outbox_dispatcher.dart';
import 'package:moneko/core/sync/mobile_sync_provider.dart';
import 'package:moneko/core/sync/mobile_sync_service.dart';
import 'package:moneko/core/sync/outbox_session_recovery.dart';
import 'package:moneko/features/households/data/services/shared_budget_identity.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/core/utils/calendar_date.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/core/utils/image_compressor.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/bank_payments/data/bank_payment_answer_dispatcher.dart';
import 'package:moneko/features/bank_payments/data/bank_payment_questions_repository.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_questions.dart';
import 'package:moneko/features/bank_payments/presentation/providers/bank_payment_questions_provider.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_cancellation_provider.dart';
import 'package:moneko/features/home/presentation/state/ai_receipt_confirmation_provider.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/entry_refresh.dart';
import 'package:moneko/features/home/presentation/state/state.dart'
    show widgetSyncVersionProvider;
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/households/data/services/device_registration_service.dart';
import 'package:moneko/features/households/presentation/providers/former_space_balances_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/utils/pending_settlement_payment.dart';
import 'package:moneko/features/households/domain/entities/settlement_v2.dart';
import 'package:moneko/features/recurring/data/recurring_read_repository.dart'
    show RecurringSuggestionAnswer;
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_payment_deletion.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart'
    show
        recurringReminderRequestId,
        recurringReminderRequestIdMaxLength,
        recurringTransactionsProvider;
import 'package:moneko/features/import/data/import_recurring_plan.dart';
import 'package:moneko/features/home/presentation/state/dashboard_user_context_provider.dart';
import 'package:moneko/features/home/presentation/utils/transaction_edit_intent.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_details_provider.dart';
import 'package:moneko/features/pockets/data/pocket_assignment_mutation_service.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_cache_store.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:moneko/core/app/user_financial_cache_cleanup.dart';

final queuedReceiptTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 12),
);

/// Bounds manual edit/delete replies so one stalled request cannot hold the
/// serialized outbox. Both endpoints are safe to replay.
final manualTransactionRequestTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 60),
);

/// What the server answered for an import batch the import screen waits for.
typedef ImportBatchReport = ({ImportChunk? chunk, bool isAlreadySaved});

/// The import batches the open import screen waits for, by mutation ID. It
/// reports them itself; without it the outbox does.
final importBatchReportsProvider = Provider<ImportBatchReports>(
  ImportBatchReports.new,
);

class ImportBatchReports {
  ImportBatchReports(this._ref) {
    _ref.onDispose(() => _isDisposed = true);
  }

  final Ref _ref;
  var _isDisposed = false;
  final _reports = <String, ImportBatchReport?>{};
  final _notices = <String, AppMutationErrorEvent>{};

  /// Null until [id] is answered.
  ImportBatchReport? operator [](String id) => _reports[id];

  void awaitAnswers(Iterable<String> ids) {
    for (final id in ids) {
      _reports[id] = null;
    }
  }

  /// The import screen told the user the answers of [ids].
  void markShown(Iterable<String> ids) {
    ids.forEach(_reports.remove);
    ids.forEach(_notices.remove);
  }

  /// From here on the outbox reports [ids], also what the screen never told.
  void stopAwaiting(Iterable<String> ids) {
    ids.forEach(_reports.remove);
    final untold = [
      for (final id in ids)
        if (_notices.remove(id) case final notice?) notice,
    ];
    // The screen may be closing: no provider can change now.
    scheduleMicrotask(() {
      if (_isDisposed) return;
      for (final notice in untold) {
        _ref.read(appMutationErrorProvider.notifier).state = notice;
      }
    });
  }

  bool _report(String id, {ImportChunk? chunk, bool isAlreadySaved = false}) {
    if (!_reports.containsKey(id)) return false;
    _reports[id] = (
      chunk: chunk ?? _reports[id]?.chunk,
      isAlreadySaved: isAlreadySaved,
    );
    return true;
  }
}

/// False when no import screen waits for [mutation].
bool _reportImportBatch(
  Ref ref,
  LocalMutationOutboxData mutation, {
  ImportChunk? chunk,
  bool isAlreadySaved = false,
}) => ref
    .read(importBatchReportsProvider)
    ._report(
      mutation.clientMutationId,
      chunk: chunk,
      isAlreadySaved: isAlreadySaved,
    );

/// Tells the user [notice], unless the import screen that waits for it does.
void _announceImportBatch(Ref ref, AppMutationErrorEvent notice) {
  final reports = ref.read(importBatchReportsProvider);
  if (reports._reports.containsKey(notice.id)) {
    reports._notices[notice.id] = notice;
    return;
  }
  ref.read(appMutationErrorProvider.notifier).state = notice;
}

/// Tells the user once that a payment stored by an earlier build is not sent,
/// because nobody can be proven to have recorded it. It stays listed until
/// they dismiss it.
void _announceSettlementWithoutOwner(Ref ref, MonekoDatabase database) {
  final userId = ref.read(authProvider).uid;
  if (userId.isEmpty || !database.hasNewSettlementWithoutOwner) return;
  database.hasNewSettlementWithoutOwner = false;
  final settlements = database.getSettlementsWithoutOwner(userId);
  if (settlements.isEmpty) return;
  ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
    id: settlements.first.clientMutationId,
    feature: householdSettlementHeldFeature,
    code: householdSettlementOwnerUnknownCode,
    ownerId: userId,
  );
}

final mobileOutboxSupabaseClientProvider = Provider<SupabaseClient>(
  (ref) => supabase,
);

final FutureProvider<SyncCoordinator>
mobileOutboxSyncCoordinatorProvider = FutureProvider<SyncCoordinator>((
  ref,
) async {
  final database = await ref.watch(localDatabaseProvider.future);
  var active = true;
  final sessionPause = OutboxSessionPause(
    () => supabase.auth.currentSession?.accessToken,
  );
  StreamSubscription<AuthState>? sessionResume;
  final announcedSyncDelays = <String>{};
  ref.onDispose(() {
    active = false;
    sessionResume?.cancel();
  });
  _announceSettlementWithoutOwner(ref, database);
  Future<void> onCancelled(
    LocalMutationOutboxData mutation,
    Object error, [
    StackTrace? stackTrace,
  ]) async {
    // The import screen is open and says so itself.
    if (_reportImportBatch(
      ref,
      mutation,
      isAlreadySaved:
          error is NonRetryableLocalMutationException &&
          error.message == savedNotAccessibleCode,
    )) {
      return;
    }
    await _handleCancelledMobileMutation(
      ref,
      database,
      mutation,
      error: error,
      stackTrace: stackTrace,
    );
  }

  return SyncCoordinator(
    database: database,
    recurringActorId: () => active ? ref.read(authProvider).uid : null,
    isPaused: () =>
        !active ||
        ref.read(userFinancialCacheCleanupInProgressProvider) ||
        database.activeTransactionOwner == '',
    isAwaitingSession: () => sessionPause.isPaused,
    onSessionUnavailable: (error) {
      sessionPause.pause(error.rejectedToken);
      sessionResume?.cancel();
      // Resume as soon as GoTrue holds a session other than the one that
      // failed, for example after its next refresh or a new sign-in.
      sessionResume = supabase.auth.onAuthStateChange.listen((_) {
        if (!active || sessionPause.isPaused) return;
        sessionResume?.cancel();
        sessionResume = null;
        unawaited(
          ref.read(mobileOutboxDrainerProvider).drain().catchError((Object _) {
            return 0;
          }),
        );
      });
    },
    onMutationSyncDelayed: (mutation, _) async {
      // Alternating offline and server failures must not repeat the notice.
      if (!active || !announcedSyncDelays.add(mutation.clientMutationId)) {
        return;
      }
      ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
        id: '${mutation.clientMutationId}:sync_delayed',
        feature: transactionSyncDelayedFeature,
        ownerId: MonekoDatabase.transactionMutationOwner(
          _decodePayload(mutation.payloadJson),
        ),
      );
    },
    beforeNextMutation: () async {
      try {
        await ref.read(aiInputCancellationProvider).reconcile();
      } catch (error, stackTrace) {
        logAiCaptureStage(
          'outbox_stop_check_failed',
          error: error,
          stackTrace: stackTrace,
        );
        rethrow;
      }
    },
    dispatchMutation: (mutation) =>
        _dispatchMobileMutation(ref, database, mutation),
    onMutationSynced: (mutation) async {
      if (!active) return;
      if (isCategoryLearningMutation(mutation)) {
        handleSyncedCategoryLearningMutation(ref, mutation);
        return;
      }
      if (mutation.entityType == 'recurring_occurrence') {
        final payload = _decodePayload(mutation.payloadJson);
        if (payload['functionName'] == 'recurring-lifecycle' &&
            payload['userId'] == ref.read(authProvider).uid) {
          await _removeAnsweredSuggestion(ref, mutation);
          ref
              .read(recurringOccurrenceOptimisticProvider.notifier)
              .commitMutation(mutation.clientMutationId);
          ref.read(recurringReadRefreshSignalProvider.notifier).state += 1;
          final operation = _mapValue(payload['requestBody'])?['operation'];
          if (const {
            'stop',
            'replace',
            'acceptSuggestion',
          }.contains(operation)) {
            final scope = payload['householdId']?.toString();
            unawaited(
              ref
                  .read(recurringTransactionsProvider(scope).notifier)
                  .refresh(payload['userId'] as String),
            );
            _publishRecurringMutationSurfaces(ref);
          }
          if (operation == 'acceptSuggestion') {
            // The payments it linked to the new series.
            unawaited(ref.read(serverSavedRowsPullProvider)());
          }
        }
        return;
      }
      if (mutation.operation == pocketAssignmentOperation) {
        final payload = _decodePayload(mutation.payloadJson);
        if (payload['userId'] == ref.read(authProvider).uid) {
          ref.invalidate(pocketDetailsProvider);
          ref.read(pocketsRefreshSignalProvider.notifier).state++;
          ref.read(widgetSyncVersionProvider.notifier).state++;
        }
        return;
      }
      if (mutation.operation == 'save_pockets_month') {
        final payload = _decodePayload(mutation.payloadJson);
        if (payload['userId'] == ref.read(authProvider).uid) {
          ref.read(pocketsRefreshSignalProvider.notifier).state++;
          ref.read(widgetSyncVersionProvider.notifier).state++;
        }
      }
      if (!isDurableHouseholdSettlementMutation(mutation)) return;
      _releaseSettlementOverlay(ref, mutation);
      ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
        id: mutation.clientMutationId,
        feature: householdSettlementCompletedFeature,
        ownerId: MonekoDatabase.transactionMutationOwner(
          _decodePayload(mutation.payloadJson),
        ),
      );
    },
    onMutationCancelled: onCancelled,
    onMutationCancelledWithStack: onCancelled,
    onMutationNeedsReview: (mutation, error) async {
      if (isDurableHouseholdSettlementMutation(mutation)) {
        _releaseSettlementOverlay(ref, mutation);
        ref
            .read(appMutationErrorProvider.notifier)
            .state = AppMutationErrorEvent(
          id: mutation.clientMutationId,
          feature: householdSettlementHeldFeature,
          code: error.toString(),
          ownerId: MonekoDatabase.transactionMutationOwner(
            _decodePayload(mutation.payloadJson),
          ),
        );
        return;
      }
      if (mutation.entityType == importBatchEntityType ||
          mutation.entityType == 'transaction' &&
              mutation.operation == 'create') {
        final code = error.toString();
        // The draft stays local and queued for review; no page counts it any
        // more.
        ref.read(transactionsFeedRefreshSignalProvider.notifier).state++;
        ref.read(dashboardRefreshSignalProvider.notifier).state++;
        ref.read(pocketsRefreshSignalProvider.notifier).state++;
        ref.read(walletsRecurringMutationSignalProvider.notifier).state++;
        _announceImportBatch(
          ref,
          AppMutationErrorEvent(
            id: mutation.clientMutationId,
            feature: pocketSaveRejectedFeature,
            ownerId: MonekoDatabase.transactionMutationOwner(
              _decodePayload(mutation.payloadJson),
            ),
            code:
                isPocketSaveRejectionCode(code) ||
                    code == spaceAccessRevokedCode ||
                    code == saveRefusedCode ||
                    code == importRowsNotSavedCode
                ? code
                : null,
          ),
        );
        return;
      }
      if (mutation.entityType != 'pockets_month' &&
          mutation.entityType != 'pocket_category') {
        return;
      }
      ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
        id: mutation.clientMutationId,
        feature: 'pockets',
        originalError: error,
      );
      ref.read(pocketsRefreshSignalProvider.notifier).state++;
    },
  );
});

/// Saves held for review because their explicitly selected Pocket could not
/// accept them. Nothing the user entered or captured is lost: the draft is
/// corrected (date or Pocket) and queued again, or discarded.
final pocketSaveReviewProvider = Provider<PocketSaveReview>(
  PocketSaveReview.new,
);

class PocketSaveReview {
  PocketSaveReview(this._ref);

  final Ref _ref;

  /// A held save of an AI capture, so its activity row opens the review.
  Future<LocalMutationOutboxData?> findForCapture(String captureId) async {
    final userId = _ref.read(authProvider).uid;
    if (userId.isEmpty) return null;
    final database = await _ref.read(localDatabaseProvider.future);
    for (final mutation in await database.getReviewedTransactionCreates(
      userId,
    )) {
      if (_decodePayload(mutation.payloadJson)['aiCaptureId'] == captureId) {
        return mutation;
      }
    }
    return null;
  }

  Future<LocalMutationOutboxData?> find({
    String? transactionId,
    String? clientMutationId,
  }) async {
    final userId = _ref.read(authProvider).uid;
    if (userId.isEmpty) return null;
    final database = await _ref.read(localDatabaseProvider.future);
    for (final mutation in await database.getReviewedTransactionCreates(
      userId,
    )) {
      if (mutation.clientMutationId == clientMutationId ||
          (transactionId != null && mutation.entityId == transactionId)) {
        return mutation;
      }
    }
    return null;
  }

  /// The end of a held series, which it cannot start after. Null when it has
  /// none, or a number of times from which the server works out its end.
  static DateTime? lastStartDate(Map<String, dynamic> requestBody) {
    final rule = _mapValue(requestBody['recurrence_rule']);
    return rule == null || rule['occurrence_count'] != null
        ? null
        : DateTime.tryParse(rule['end_date']?.toString() ?? '');
  }

  /// Queues the corrected draft again with the same save key (the rejected
  /// attempt stored nothing). [pocket] null saves it without a Pocket:
  /// automatic tracking, as if none had been chosen.
  Future<bool> retry(
    LocalMutationOutboxData mutation, {
    required DateTime date,
    required AiInputPocket? pocket,
    bool toPersonal = false,
  }) async {
    final database = await _ref.read(localDatabaseProvider.future);
    final payload = _decodePayload(mutation.payloadJson);
    final body = Map<String, dynamic>.from(
      _mapValue(payload['requestBody']) ?? const <String, dynamic>{},
    );
    if (mutation.entityType == importBatchEntityType) {
      // Every row keeps its key. Personal has neither the Space's wallets nor
      // its series. A batch already moved there is sent again as it is.
      final requeued = await database.requeueReviewedTransactionCreate(
        clientMutationId: mutation.clientMutationId,
        expectedPayloadJson: mutation.payloadJson,
        payload: !toPersonal || payload['reviewedToPersonal'] == true
            ? payload
            : {
                'userId': payload['userId'],
                'reviewedToPersonal': true,
                'requestBody': {
                  ...body
                    ..remove('householdId')
                    ..remove('isPortfolio')
                    ..remove('recurringSeries'),
                  'transactions': [
                    for (final row in body['transactions'] as List)
                      {...row as Map<String, dynamic>, 'accountId': null}
                        ..remove('recurringImport'),
                  ],
                },
              },
        entry: null,
      );
      if (requeued) _publish();
      return requeued;
    }
    final day = DateTime(date.year, date.month, date.day);
    if (lastStartDate(body)?.isBefore(day) == true) {
      throw ArgumentError.value(date, 'date', 'After the end of the series');
    }
    final previous = DateTime.tryParse(body['date']?.toString() ?? '');
    final shift = previous == null
        ? Duration.zero
        : Duration(
            days: day
                .difference(
                  DateTime(previous.year, previous.month, previous.day),
                )
                .inDays,
          );
    body['date'] = formatDateOnlyYmd(day);
    // A series starts on its first date.
    final rule = _mapValue(body['recurrence_rule']);
    if (rule != null && shift != Duration.zero) {
      body['recurrence_rule'] = {...rule, 'anchor_date': body['date']};
    }
    final createdAt = DateTime.tryParse(
      body['clientCreatedAt']?.toString() ?? '',
    );
    if (createdAt != null) {
      body['clientCreatedAt'] = createdAt.add(shift).toUtc().toIso8601String();
    }
    if (pocket == null) {
      body.remove('pocketId');
    } else {
      body['pocketId'] = pocket.id;
    }
    // Some save paths queue only the request; the draft's row is stored
    // locally under the same id.
    final transaction =
        _mapValue(payload['transaction']) ??
        (await database.getTransactionByIdOrClientRecordId(
          mutation.entityId,
        ))?.toJson();
    if (toPersonal) {
      // The user chose Personal for a draft whose Space they left: drop the
      // Space, its wallet and its split; the wallet stays explicitly unset.
      for (final field in const [
        'householdId',
        'isPortfolio',
        'payerUserId',
        'customSplits',
      ]) {
        body.remove(field);
      }
      body['accountId'] = null;
      if (transaction != null) {
        for (final field in const [
          'household_id',
          'wallet_id',
          'account_id',
          'account_name',
          'account_icon',
          'account_color',
          'shared_member_ids',
          'split_group_id',
        ]) {
          if (transaction.containsKey(field)) transaction[field] = null;
        }
      }
    }
    final entry = transaction == null
        ? null
        : ExpenseEntry.fromJson(Map<String, dynamic>.from(transaction));
    if (entry == null) return false;
    final corrected = entry.copyWith(
      date: day,
      createdAt: entry.createdAt.add(shift),
    );
    final next = <String, dynamic>{
      ...payload,
      'requestBody': body,
      'transaction': corrected.toJson(),
      if (toPersonal) 'reviewedToPersonal': true,
    }..remove('pocketSelection');
    if (pocket != null) next['pocketSelection'] = pocket.toJson();
    final requeued = await database.requeueReviewedTransactionCreate(
      clientMutationId: mutation.clientMutationId,
      expectedPayloadJson: mutation.payloadJson,
      payload: next,
      entry: corrected,
    );
    if (requeued) _publish();
    return requeued;
  }

  Future<bool> discard(LocalMutationOutboxData mutation) async {
    final current = await find(clientMutationId: mutation.clientMutationId);
    if (current == null || current.payloadJson != mutation.payloadJson) {
      return false;
    }
    final database = await _ref.read(localDatabaseProvider.future);
    await database.rollbackOptimisticTransaction(
      optimisticId: mutation.entityId,
      clientMutationId: mutation.clientMutationId,
      error: 'Discarded by the user',
    );
    await _handleCancelledMobileMutation(
      _ref,
      database,
      mutation,
      silent: true,
    );
    _publish();
    return true;
  }

  void _publish() {
    _ref.read(transactionsFeedRefreshSignalProvider.notifier).state++;
    _ref.read(dashboardRefreshSignalProvider.notifier).state++;
    _ref.read(pocketsRefreshSignalProvider.notifier).state++;
    _ref.read(widgetSyncVersionProvider.notifier).state++;
  }
}

bool _isMobileOutboxDrainScheduled = false;
bool _mobileOutboxDrainRequested = false;
Future<int>? _mobileOutboxDrainInFlight;

final Provider<MobileOutboxDrainer> mobileOutboxDrainerProvider =
    Provider<MobileOutboxDrainer>((ref) {
      ref.watch(authProvider.select((auth) => auth.uid));
      final drainer = MobileOutboxDrainer(
        () => ref.read(mobileOutboxSyncCoordinatorProvider.future),
      );
      ref.onDispose(drainer.dispose);
      return drainer;
    });

class MobileOutboxDrainer {
  MobileOutboxDrainer(this._readCoordinator, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final Future<SyncCoordinator> Function() _readCoordinator;
  final DateTime Function() _now;
  Timer? _retryTimer;
  bool _disposed = false;

  Future<int> drain({int maxMutations = 20}) async {
    if (_disposed) return 0;
    _retryTimer?.cancel();
    final result = await _drainMobileOutboxWithReader(
      _readCoordinator,
      maxMutations: maxMutations,
    );
    if (_disposed) return result;
    final coordinator = await _readCoordinator();
    if (coordinator.database.activeResetOwner != null) return result;
    // A rejected session resumes from its own auth listener. Polling the same
    // token would only repeat the rejection.
    if (coordinator.isAwaitingSession?.call() == true) return result;
    final mutations = await coordinator.getSchedulableMutations();
    if (_disposed) return result;
    _retryTimer?.cancel();
    final delay = resolveNextMobileOutboxRetryDelay(mutations, now: _now());
    if (delay != null) {
      // A deferred dependency can leave a queued row immediately eligible.
      // Keep its retries bounded instead of spinning a zero-delay timer.
      _retryTimer = Timer(
        delay > Duration.zero ? delay : const Duration(seconds: 1),
        () {
          unawaited(
            drain(maxMutations: maxMutations).catchError((
              Object error,
              StackTrace stackTrace,
            ) {
              logAiCaptureStage(
                'outbox_retry_drain_failed',
                error: error,
                stackTrace: stackTrace,
              );
              return 0;
            }),
          );
        },
      );
    }
    return result;
  }

  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
  }
}

Duration? resolveNextMobileOutboxRetryDelay(
  Iterable<LocalMutationOutboxData> mutations, {
  required DateTime now,
}) {
  DateTime? nextRetryAt;
  for (final mutation in mutations) {
    final DateTime? retryAfter;
    if (mutation.status == localMutationStatusSyncing) {
      retryAfter = mutation.updatedAt.add(localMutationSyncLease);
    } else if (mutation.status == localMutationStatusQueued ||
        mutation.status == localMutationStatusFailed) {
      retryAfter = mutation.retryAfter;
    } else {
      continue;
    }

    if (retryAfter == null || !retryAfter.isAfter(now)) {
      return Duration.zero;
    }
    if (nextRetryAt == null || retryAfter.isBefore(nextRetryAt)) {
      nextRetryAt = retryAfter;
    }
  }

  if (nextRetryAt == null) return null;
  return nextRetryAt.difference(now);
}

String? pocketEnvelopeReplayConflictTarget(String envelopeId) {
  return envelopeId.startsWith('optimistic-') ? 'budget_id,name' : null;
}

void scheduleMobileOutboxDrain(
  ProviderContainer container, {
  int maxMutations = 20,
  Duration initialDelay = Duration.zero,
}) {
  if (_isMobileOutboxDrainScheduled) {
    _mobileOutboxDrainRequested = true;
    return;
  }
  _isMobileOutboxDrainScheduled = true;

  Future<void>(() async {
    try {
      if (initialDelay > Duration.zero) {
        await Future<void>.delayed(initialDelay);
      }

      final syncedCount = await _drainMobileOutboxWithContainer(
        container,
        maxMutations: maxMutations,
      );
      logAiCaptureStage('outbox_drain_finished', itemCount: syncedCount);
    } catch (error, stackTrace) {
      logAiCaptureStage(
        'outbox_drain_failed',
        error: error,
        stackTrace: stackTrace,
      );
      // Main shell lifecycle sync remains the fallback if the container is
      // disposed or the local database/provider graph is unavailable.
    } finally {
      _isMobileOutboxDrainScheduled = false;
      if (_mobileOutboxDrainRequested) {
        _mobileOutboxDrainRequested = false;
        scheduleMobileOutboxDrain(container, maxMutations: maxMutations);
      }
    }
  });
}

Future<int> drainMobileOutbox(Ref ref, {int maxMutations = 20}) async {
  return ref
      .read(mobileOutboxDrainerProvider)
      .drain(maxMutations: maxMutations);
}

Future<int> _drainMobileOutboxWithContainer(
  ProviderContainer container, {
  required int maxMutations,
}) {
  return container
      .read(mobileOutboxDrainerProvider)
      .drain(maxMutations: maxMutations);
}

Future<int> _drainMobileOutboxWithReader(
  Future<SyncCoordinator> Function() readCoordinator, {
  required int maxMutations,
}) {
  final inFlight = _mobileOutboxDrainInFlight;
  if (inFlight != null) return inFlight;

  final run = () async {
    try {
      final coordinator = await readCoordinator();
      return await coordinator.drainOutbox(maxMutations: maxMutations);
    } finally {
      _mobileOutboxDrainInFlight = null;
    }
  }();
  _mobileOutboxDrainInFlight = run;
  return run;
}

/// The stored values a queued edit was made from, under the columns it
/// changes. update-expense keeps a group of fields that someone changed since
/// as it is instead of overwriting the newer value (see the backend's
/// shared/transaction-edit-baseline.ts). Sent only when the edit's
/// originalEntry is the server's confirmed row (`baselineConfirmed`): the row
/// was synced when the edit was queued, or the previous queued edit of the
/// same transaction has been confirmed since. Otherwise null, and the server
/// applies the edit as before.
@visibleForTesting
Map<String, dynamic>? transactionEditBaseline(
  Map<String, dynamic> payload,
  Map<String, dynamic> updates,
) {
  if (payload['baselineConfirmed'] != true) return null;
  return _editBaselineFrom(
    _mapValue(payload['baselineEntry']) ?? _mapValue(payload['originalEntry']),
    updates,
  );
}

/// [transactionEditBaseline] for each row of a queued batch edit.
@visibleForTesting
Map<String, Map<String, dynamic>>? transactionBatchEditBaselines(
  Map<String, dynamic> payload,
  Map<String, dynamic> updates,
) {
  final originals = payload['originalEntries'];
  if (payload['baselineConfirmed'] != true || originals is! List) return null;
  final baselines = <String, Map<String, dynamic>>{};
  for (final original in originals.whereType<Map>()) {
    final id = original['id'];
    final baseline = _editBaselineFrom(
      Map<String, dynamic>.from(original),
      updates,
    );
    if (id is String && baseline != null) baselines[id] = baseline;
  }
  return baselines.isEmpty ? null : baselines;
}

/// Fields the server keeps or drops together. A baseline names the partner
/// of a field the edit writes, so an amount edit is not applied after the
/// currency changed elsewhere (the server ignores an unchanged requested
/// value, so a partner never blocks an edit by itself).
const _editBaselinePartners = <String, List<String>>{
  'amount_cents': ['currency'],
  'currency': ['amount_cents'],
  'date': ['created_at'],
  'created_at': ['date'],
};

Map<String, dynamic>? _editBaselineFrom(
  Map<String, dynamic>? original,
  Map<String, dynamic> updates,
) {
  if (original == null) return null;
  final columns = <String>{};
  for (final key in updates.keys) {
    final column = switch (key) {
      'householdId' => 'household_id',
      'accountId' => 'account_id',
      _ => key,
    };
    columns
      ..add(column)
      ..addAll(_editBaselinePartners[column] ?? const <String>[]);
  }
  final baseline = <String, dynamic>{};
  for (final column in columns) {
    if (!original.containsKey(column)) continue;
    final value = original[column];
    // An instant is compared as one; send it with its offset.
    baseline[column] = column == 'created_at' && value is String
        ? (DateTime.tryParse(value)?.toUtc().toIso8601String() ?? value)
        : value;
  }
  return baseline.isEmpty ? null : baseline;
}

bool _hasEntries(Object? value) => value is List && value.isNotEmpty;

/// Part of a queued edit was not applied because the transaction changed
/// elsewhere after it was made; the stored row is now shown.
void _noticeKeptNewerValues(
  Ref ref,
  LocalMutationOutboxData mutation,
  Map<String, dynamic> payload,
) {
  ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
    id: '${mutation.clientMutationId}:kept-newer',
    feature: transactionEditKeptNewerFeature,
    ownerId: payload['userId'] as String?,
  );
}

Future<void> _dispatchMobileMutation(
  Ref ref,
  MonekoDatabase database,
  LocalMutationOutboxData mutation,
) async {
  // A wallet created on this device is sent under the ID the server stored.
  // The ordering keeps a write naming it behind its create; one whose create
  // was refused is refused here, as the server would refuse the local ID.
  final walletReferences = await database.resolveLocalWalletReferences(
    mutation,
  );
  switch (walletReferences.status) {
    case LocalWalletReferenceStatus.pending:
      throw const DeferredLocalMutationException();
    case LocalWalletReferenceStatus.refused:
      throw const NonRetryableLocalMutationException(localWalletNotCreatedCode);
    case LocalWalletReferenceStatus.ready:
      break;
  }
  final payload =
      walletReferences.payload ?? _decodePayload(mutation.payloadJson);
  final sessionRevision = database.transactionSessionRevision;
  final manual =
      mutation.entityType == 'transaction' &&
      MonekoDatabase.isManualTransactionOperation(mutation.operation, payload);
  final ownerAtDispatch = MonekoDatabase.transactionMutationOwner(payload);
  final manualTimeout = ref.read(manualTransactionRequestTimeoutProvider);
  void checkManualSession() {
    if (!manual || database.activeTransactionOwner == null) return;
    final actor = ref.read(authProvider).uid;
    final sdkOwner = supabase.auth.currentSession?.user.id;
    if (actor.isEmpty ||
        actor != ownerAtDispatch ||
        (sdkOwner != null && sdkOwner != actor) ||
        database.activeTransactionOwner != actor ||
        database.transactionSessionRevision != sessionRevision) {
      throw StateError('Transaction session changed');
    }
  }

  checkManualSession();

  // Manual edits, deletes and batch edits run as the owner that queued them.
  Future<Map<String, dynamic>> invokeManualFunction(
    String functionName,
    Map<String, dynamic> body,
  ) => invokeWithSessionRecovery(
    auth: supabase.auth,
    ownerId: ownerAtDispatch,
    checkSession: checkManualSession,
    invoke: (accessToken) => _invokeMutationFunction(
      functionName,
      body,
      accessToken: accessToken,
      timeout: manualTimeout,
    ),
  );

  switch (mutation.operation) {
    case importBatchEntityType:
      await _dispatchImportBatch(ref, database, mutation, payload);
      return;
    case localHouseholdSettlementMutationOperation:
      if (!isDurableHouseholdSettlementMutation(mutation)) {
        throw StateError('Settlement operation has the wrong entity type');
      }
      final actorUserId = ref.read(authProvider).uid;
      final settlementPayload =
          LocalHouseholdSettlementMutationPayload.fromJson(payload);
      final client = ref.read(mobileOutboxSupabaseClientProvider);
      final sessionOwner = client.auth.currentSession?.user.id;
      if (settlementPayload.userId != actorUserId ||
          (sessionOwner != null && sessionOwner != actorUserId)) {
        throw StateError('Settlement session changed');
      }
      await dispatchHouseholdSettlementMutation(
        client,
        mutation,
        payload,
        onResult: (result) {
          if (result.status != SettlementWriteStatusV2.applied) {
            throw const ManualReviewLocalMutationException(
              householdSettlementBalanceChangedCode,
            );
          }
          return persistHouseholdSettlementAcknowledgement(
            database: database,
            actorUserId: actorUserId,
            payload: settlementPayload,
            result: result,
          );
        },
      );
      return;
    case 'create':
      final queuedBody = _mapValue(payload['requestBody']);
      final queuedTransaction = _mapValue(payload['transaction']);
      final isLedgerCreate =
          mutation.entityType == 'transaction' &&
          (payload['functionName'] == 'save-expense' ||
              payload['functionName'] == 'save-income');
      final owner = queuedBody?['userId'] ?? queuedTransaction?['user_id'];
      void checkOwner() {
        checkManualSession();
        if (!isLedgerCreate) return;
        final actor = ref.read(authProvider).uid;
        final session = supabase.auth.currentSession;
        if (actor.isEmpty ||
            actor != owner ||
            (session != null && session.user.id != actor) ||
            (queuedTransaction?['user_id'] != null &&
                queuedTransaction?['user_id'] != actor)) {
          throw StateError('Transaction owner is not active');
        }
      }
      checkOwner();
      final aiCaptureId = payload['aiCaptureId'];
      final manualReceipt =
          aiCaptureId == null &&
          payload['functionName'] == 'save-expense' &&
          isKeyedTransactionSave(payload['functionName'], queuedBody);
      var missingReceipt = false;
      Map<String, dynamic>? requestBody;
      try {
        requestBody = await _requestBodyWithQueuedReceipt(
          queuedBody,
          payload,
          checkOwner: checkOwner,
          timeout: ref.read(queuedReceiptTimeoutProvider),
        );
      } catch (error) {
        if (!manualReceipt ||
            (error is! PathNotFoundException &&
                error is! UnusableImageException)) {
          rethrow;
        }
        // The original save may already have committed with a receipt. Replay
        // the key and let the canonical row, not the local file, decide that.
        missingReceipt = true;
        requestBody = queuedBody;
      }
      // Older transaction sheets stored the default save time without a zone.
      // The local row and outbox enqueue time were both persisted in UTC.
      final timestamp = requestBody?['clientCreatedAt'];
      if (mutation.entityType == 'transaction' &&
          (payload['functionName'] == 'save-expense' ||
              payload['functionName'] == 'save-income') &&
          timestamp is String &&
          _legacyLocalCreateTimestamp.hasMatch(timestamp) &&
          queuedTransaction?['created_at'] == timestamp &&
          queuedTransaction?['id'] == mutation.entityId) {
        final row = await database.getTransactionByIdOrClientRecordId(
          mutation.entityId,
        );
        // After an edit or removal, the original row clock may be unavailable.
        // Use the UTC instant recorded when the create was enqueued.
        final createdAt =
            row != null && row.clientMutationId == mutation.clientMutationId
            ? row.createdAt
            : mutation.createdAt;
        requestBody!['clientCreatedAt'] = createdAt.toUtc().toIso8601String();
      }
      if (aiCaptureId is String) {
        logAiCaptureStage('outbox_child_selected', captureId: aiCaptureId);
        await ref.read(aiInputCancellationProvider).reconcile();
        checkOwner();
        final canDispatch = await database.beginAiTransactionDispatch(mutation);
        logAiCaptureStage(
          'outbox_dispatch_gate',
          captureId: aiCaptureId,
          accepted: canDispatch,
        );
        if (!canDispatch) return;
      }
      checkOwner();
      final Map<String, dynamic> responseBody;
      Future<Map<String, dynamic>> invokeCreate(String? accessToken) =>
          _invokeMutationFunction(
            payload['functionName']?.toString(),
            requestBody,
            aiCaptureId: aiCaptureId is String ? aiCaptureId : null,
            accessToken: accessToken,
            reviewedToPersonal: payload['reviewedToPersonal'] == true,
          );
      try {
        responseBody = isLedgerCreate
            ? await invokeWithSessionRecovery(
                auth: supabase.auth,
                ownerId: owner is String ? owner : null,
                checkSession: checkOwner,
                invoke: invokeCreate,
              )
            : await invokeCreate(null);
      } on NonRetryableLocalMutationException {
        checkOwner();
        rethrow;
      } on ManualReviewLocalMutationException {
        checkOwner();
        rethrow;
      }
      if (mutation.entityType == 'transaction') {
        final savedPayload = _extractSavedEntryPayload(responseBody);
        if (savedPayload == null ||
            savedPayload['id'] is! String ||
            (savedPayload['id'] as String).trim().isEmpty ||
            (isLedgerCreate &&
                !_hasCanonicalLedgerFields(
                  savedPayload,
                  owner,
                  queuedBody,
                  response: responseBody,
                  income: payload['functionName'] == 'save-income',
                  replay: responseBody['duplicate'] == true,
                ))) {
          if (aiCaptureId is String) {
            logAiCaptureStage('save_missing_row', captureId: aiCaptureId);
          }
          throw StateError(
            'Transaction create sync succeeded without a saved transaction payload',
          );
        }
        final queuedEntry = queuedTransaction == null
            ? null
            : ExpenseEntry.fromJson(queuedTransaction);
        final parsedSavedEntry = ExpenseEntry.fromJson(savedPayload);
        final matchingQueuedMerchantDomain =
            parsedSavedEntry.merchantId != null &&
                parsedSavedEntry.merchantId == queuedEntry?.merchantId
            ? queuedEntry?.merchantDomain
            : null;
        final matchingQueuedMerchantLogoUrl =
            parsedSavedEntry.merchantId != null &&
                parsedSavedEntry.merchantId == queuedEntry?.merchantId
            ? queuedEntry?.merchantLogoUrl
            : null;
        final savedEntry = parsedSavedEntry.copyWith(
          merchantDomain:
              parsedSavedEntry.merchantDomain ?? matchingQueuedMerchantDomain,
          merchantLogoUrl:
              parsedSavedEntry.merchantLogoUrl ?? matchingQueuedMerchantLogoUrl,
          clientRecordId: mutation.entityId,
          clientMutationId: mutation.clientMutationId,
          idempotencyKey:
              _metadataFromPayload(payload)['idempotencyKey']?.toString() ??
              mutation.clientMutationId,
        );
        checkManualSession();
        // The explicit Pocket as the server confirmed it, for the receipt.
        final confirmedPocketId = confirmedSavePocketId(
          responseBody,
          queuedBody?['pocketId'],
        );
        if (confirmedPocketId != null) {
          recordConfirmedSavePocket(
            ref,
            localId: mutation.entityId,
            pocketId: confirmedPocketId,
          );
        }
        final reconciledEntry = await database.replaceOptimisticTransaction(
          optimisticId: mutation.entityId,
          savedEntry: savedEntry,
          clientMutationId: mutation.clientMutationId,
          receiptNeedsReplacement: missingReceipt,
        );
        if (ref.read(authProvider).uid != owner) {
          await deleteQueuedReceiptIfUnused(database, mutation, payload);
          return;
        }
        if (missingReceipt &&
            reconciledEntry != null &&
            (reconciledEntry.receiptImageUrl?.isNotEmpty != true) &&
            (savedEntry.receiptImageUrl?.isNotEmpty != true)) {
          ref
              .read(appMutationErrorProvider.notifier)
              .state = AppMutationErrorEvent(
            id: mutation.clientMutationId,
            feature: 'receipt',
            ownerId: owner as String,
            transactionLabel:
                [
                      reconciledEntry.merchant ?? reconciledEntry.rawText,
                      '${reconciledEntry.currency} ${reconciledEntry.amount}',
                      reconciledEntry.date.toIso8601String().split('T').first,
                    ]
                    .whereType<String>()
                    .where((part) => part.trim().isNotEmpty)
                    .join(' · '),
          );
        }
        if (queuedEntry != null &&
            queuedEntry.householdId?.trim().isNotEmpty != true) {
          final analytics = ref.read(analyticsProvider.notifier);
          if (reconciledEntry != null &&
              reconciledEntry.householdId?.trim().isNotEmpty != true) {
            analytics.replaceOptimisticTransaction(
              mutation.entityId,
              reconciledEntry,
            );
          } else {
            analytics.removeOptimisticTransactionById(mutation.entityId);
          }
        }
        if (reconciledEntry != null) {
          reconcileSyncedHouseholdTransactionOverlays(
            expensesNotifier: ref.read(
              householdOptimisticExpensesProvider.notifier,
            ),
            splitsNotifier: ref.read(
              householdOptimisticSplitsProvider.notifier,
            ),
            optimisticId: mutation.entityId,
            optimisticHouseholdId:
                queuedTransaction?['household_id']?.toString() ??
                queuedTransaction?['householdId']?.toString(),
            savedEntry: reconciledEntry,
          );
        }
        ref
            .read(dashboardCurrencySummariesRefreshSignalProvider.notifier)
            .state++;
        ref
            .read(recurringSeriesOptimisticProvider.notifier)
            .rebind(mutation.entityId, savedEntry.id);
        _publishStoredEntry(ref, mutation.clientMutationId, [
          savedEntry,
          ?queuedEntry,
        ]);
      }
      await deleteQueuedReceiptIfUnused(database, mutation, payload);
      if (aiCaptureId is String) {
        logAiCaptureStage('save_reconciled', captureId: aiCaptureId);
      }
      return;
    case 'analyze_ai_input':
      // Analysis needs the foreground clarification UI and the full Home save contract.
      // Holding this row also lets financial mutations behind it continue syncing.
      await database.holdAiInputForForeground(mutation);
      return;
    case 'invoke_function':
      final functionName = payload['functionName']?.toString();
      final isLifecycle = functionName == 'recurring-lifecycle';
      final requestBody = isLifecycle
          ? reminderCompletionWithinReceiptLimit(
              _mapValue(payload['requestBody']),
              mutation,
            )
          : _mapValue(payload['requestBody']);
      final session = isLifecycle ? supabase.auth.currentSession : null;
      if (isLifecycle &&
          (session == null ||
              session.user.id != payload['userId'] ||
              session.user.id != ref.read(authProvider).uid)) {
        throw const DeferredLocalMutationException();
      }
      final transferId = requestBody?['transferId']?.toString();
      if ((functionName == 'update-wallet-transfer' ||
              functionName == 'delete-wallet-transfer') &&
          transferId?.startsWith(localWalletTransferIdPrefix) == true) {
        // Queued under the transfer's local ID after its create was stored:
        // put back in line under the stored ID, and sent from there.
        await _moveToStoredTransfer(
          ref,
          database,
          mutation,
          payload,
          transferId!,
        );
        return;
      }
      if (mutation.entityType == 'wallet' &&
          await _leavesOutOpeningBalance(
            ref,
            database,
            mutation,
            requestBody,
          )) {
        requestBody?.remove('openingBalanceCents');
      }
      // Older builds took the rate from a reply, as a number cut to fewer
      // decimals: the server would see somebody else's change. Both amounts it
      // follows from still are compared.
      if (requestBody?['baseline'] case final Map baseline
          when baseline['exchange_rate'] is num) {
        requestBody!['baseline'] = {...baseline}..remove('exchange_rate');
      }
      final responseBody = await _invokeMutationFunction(
        functionName,
        _withWalletMutationId(
          functionName,
          _withTransferClientRecordId(functionName, requestBody, mutation),
          mutation,
        ),
        accessToken: session?.accessToken,
      );
      final lifecycleOperation = requestBody?['operation'];
      if (session != null &&
          const {'stop', 'replace'}.contains(lifecycleOperation)) {
        // Persist a fresh authorized read, not a possibly historical replay receipt.
        final replacementId = _mapValue(
          responseBody['data'],
        )?['replacement_series_id'];
        await _cacheRecurringLifecycleSeries(
          database,
          actor: session.user.id,
          token: session.accessToken,
          seriesIds: {
            mutation.entityId,
            if (replacementId is String) replacementId,
          },
        );
      }
      if (mutation.entityType == 'wallet') {
        await _reconcileSyncedWalletMutation(
          ref,
          database,
          mutation,
          payload,
          responseBody,
        );
      }
      // A transfer edit that arrived after the transfer changed elsewhere
      // leaves the newer transfer, which the reconciliation above stored.
      if (functionName == 'update-wallet-transfer' &&
          responseBody['applied'] == false) {
        _noticeKeptNewerValues(ref, mutation, payload);
      }
      return;
    case 'save_pockets_month':
      final saved = await _refusedOnlyWithSession(
        () => _savePocketsMonth(payload, mutation, database),
      );
      if (saved.carryRefused) {
        ref
            .read(appMutationErrorProvider.notifier)
            .state = AppMutationErrorEvent(
          id: '${mutation.clientMutationId}:${payload['mutationRevision']}:carry',
          feature: pocketCarryNotSavedFeature,
          ownerId: payload['userId'] as String?,
        );
      }
      return;
    case pocketAssignmentOperation:
      // A decision for an expense whose create was cancelled can never be
      // applied; the server would answer TRANSACTION_PENDING forever.
      final pocketExpenseId = payload['expenseId']?.toString();
      if (payload['clientSaveKey'] != null &&
          pocketExpenseId != null &&
          await database.transactionCreateStatus(pocketExpenseId) ==
              localMutationStatusCancelled) {
        throw const NonRetryableLocalMutationException(
          'POCKET_ASSIGNMENT_NOT_FOUND',
        );
      }
      await _refusedOnlyWithSession(
        () => dispatchPocketAssignmentMutation(
          ref.read(mobileOutboxSupabaseClientProvider),
          payload,
        ),
      );
      return;
    case 'save_scenario_history':
      await _saveScenarioHistory(payload, mutation);
      return;
    case 'delete_scenario_history':
      await _deleteScenarioHistory(payload);
      return;
    case 'assign_pocket_category':
      // This is an additive, idempotent link, never a month replacement.
      // RLS checks the envelope and the server trigger advances its revision.
      await _refusedOnlyWithSession(() async {
        try {
          await _assignPocketCategory(payload);
        } catch (error) {
          if (isTerminalPocketDatabaseError(error)) {
            throw NonRetryableLocalMutationException(error.toString());
          }
          rethrow;
        }
      });
      return;
    case 'save_shared_budget':
      await _refusedOnlyWithSession(() => _saveSharedBudget(payload));
      return;
    case 'save_category_remap' ||
        'delete_category_remap' ||
        'set_preference' ||
        'update_preference' ||
        'delete_preference' ||
        'delete_remembered_description':
      await dispatchCategoryLearningMutation(
        ref.read(mobileOutboxSupabaseClientProvider),
        database,
        mutation,
        payload,
      );
      return;
    case 'update_transaction':
      final expenseId = payload['expenseId'] ?? mutation.entityId;
      final updates =
          _mapValue(payload['updates']) ?? const <String, dynamic>{};
      // An edit that changes nothing (queued by 6.0.0 as `updates: {}` with
      // only the Portfolio scope marker) is refused by update-expense as
      // empty. It is complete as it is: confirm the unchanged row.
      if (isNoOpTransactionEdit(
        updates: updates,
        extraBody: _mapValue(payload['extraBody']),
      )) {
        final original = _mapValue(payload['originalEntry']);
        if (original == null) {
          await database.markMutationSynced(mutation.clientMutationId);
        } else {
          await database.markOptimisticTransactionUpdateSynced(
            entry: ExpenseEntry.fromJson(original),
            clientMutationId: mutation.clientMutationId,
          );
        }
        _commitRecurringOptimisticMutation(ref, mutation.clientMutationId);
        return;
      }
      final baseline = transactionEditBaseline(payload, updates);
      final responseBody = await invokeManualFunction('update-expense', {
        ..._metadataFromPayload(payload),
        'userId': payload['userId'],
        'expenseId': expenseId,
        'updates': updates,
        'clientTimezoneOffsetMinutes': DateTime.now().timeZoneOffset.inMinutes,
        ...?_mapValue(payload['extraBody']),
        if (baseline != null) 'baseline': baseline,
      });
      checkManualSession();
      final savedPayload = _extractSavedEntryPayload(responseBody);
      if (savedPayload == null || savedPayload['id'] != expenseId) {
        throw StateError(
          'Transaction update response did not identify the edited transaction',
        );
      }
      // A field someone changed since this edit was made kept its newer
      // value on the server; the returned row is what is stored.
      final keptColumns = responseBody['conflicts'];
      final savedEntry = ExpenseEntry.fromJson(savedPayload);
      await database.markOptimisticTransactionUpdateSynced(
        entry: savedEntry,
        clientMutationId: mutation.clientMutationId,
        keptColumns: keptColumns is List
            ? keptColumns.map((column) => '$column')
            : const <String>[],
        applied: responseBody['applied'] != false,
      );
      final original = _mapValue(payload['originalEntry']);
      if (original == null) {
        _commitRecurringOptimisticMutation(ref, mutation.clientMutationId);
      } else {
        _publishStoredEntry(ref, mutation.clientMutationId, [
          savedEntry,
          ExpenseEntry.fromJson(original),
        ]);
      }
      _readWhatEditSettled(ref, payload);
      if (_hasEntries(responseBody['conflicts'])) {
        _noticeKeptNewerValues(ref, mutation, payload);
      }
      return;
    case 'batch_update_transaction':
      if (BankPaymentAnswer.of(mutation) case final answer?) {
        if (answer.userId != ref.read(authProvider).uid) {
          throw const DeferredLocalMutationException();
        }
        await _refusedOnlyWithSession(
          () => dispatchBankPaymentAnswer(
            ref.read(mobileOutboxSupabaseClientProvider),
            answer,
          ),
        );
        checkManualSession();
        await database.markOptimisticTransactionMetadataSynced(
          clientMutationId: mutation.clientMutationId,
        );
        await _readAnsweredBankPayments(ref, database, answer);
        return;
      }
      final batchUpdates =
          _mapValue(payload['updates']) ?? const <String, dynamic>{};
      final baselinesById = transactionBatchEditBaselines(
        payload,
        batchUpdates,
      );
      final responseBody =
          await invokeManualFunction('update-transactions-batch', {
            ..._metadataFromPayload(payload),
            'transactionIds': payload['transactionIds'],
            'householdId': payload['householdId'],
            'currencies': payload['currencies'],
            'updates': batchUpdates,
            'descriptorsById': payload['descriptorsById'],
            if (baselinesById != null) 'baselinesById': baselinesById,
          });
      checkManualSession();
      final responseData = responseBody['data'];
      if (responseData is! List) {
        throw StateError(
          'Batch transaction update sync succeeded without rows',
        );
      }
      final entries = responseData
          .whereType<Map>()
          .map(
            (entry) => ExpenseEntry.fromJson(Map<String, dynamic>.from(entry)),
          )
          .toList(growable: false);
      if (!batchTransactionResponseMatchesRequest(
        payload['transactionIds'],
        entries.map((entry) => entry.id),
      )) {
        throw StateError(
          'Batch transaction update sync returned incomplete rows',
        );
      }
      await database.markOptimisticTransactionBatchUpdateSynced(
        entries: entries,
        clientMutationId: mutation.clientMutationId,
      );
      ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
      ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
      _readWhatEditSettled(ref, payload);
      final conflictsById = responseBody['conflictsById'];
      if (conflictsById is Map && conflictsById.isNotEmpty) {
        _noticeKeptNewerValues(ref, mutation, payload);
      }
      return;
    case 'skip_recurring_occurrence':
      await _invokeMutationFunction(
        payload['functionName']?.toString(),
        _mapValue(payload['requestBody']),
      );
      await database.markOptimisticTransactionMetadataSynced(
        clientMutationId: mutation.clientMutationId,
      );
      _commitRecurringOptimisticMutation(ref, mutation.clientMutationId);
      return;
    case 'delete_transaction':
      // Queued under an entry's local ID after the entry was stored: put
      // back in line under the stored ID, and sent from there.
      if (await database.retargetStoredTransactionDelete(mutation)) return;
      await invokeManualFunction('delete-expense', {
        ..._metadataFromPayload(payload),
        'userId': payload['userId'],
        'expenseIds': payload['expenseIds'] ?? mutation.entityId,
      });
      checkManualSession();
      final droppedEdits = await database.markOptimisticTransactionDeleteSynced(
        clientMutationId: mutation.clientMutationId,
      );
      RecurringPaymentDeletion.confirmed(
        ref,
        mutation.clientMutationId,
        droppedEdits: droppedEdits,
        reopenedSlots: database.deletesRecurringPayment(mutation),
      );
      // A synced tombstone remains as a short-lived cache guard, but it is no
      // longer a local financial overlay. Re-evaluate mounted settlement
      // surfaces against the authoritative server snapshot immediately.
      ref.invalidate(householdPendingDeletedExpenseIdsProvider);
      ref.invalidate(householdPairwiseSettlementBalancesV2Provider);
      ref.invalidate(householdSettlementCalculationV3Provider);
      final deleted = payload['originalEntries'];
      if (deleted is List &&
          !concernsRecurring(
            deleted.whereType<Map>().map(
              (entry) =>
                  ExpenseEntry.fromJson(Map<String, dynamic>.from(entry)),
            ),
          )) {
        announceSavedEverydayEntries(ref.read);
      } else {
        ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
        ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
      }
      return;
    case localUnconfirmedSaveDeleteOperation:
      // A new entry was deleted on this device before any reply confirmed
      // its save. The save is never sent again; what the server stored under
      // its key, if anything, is deleted there. Both columns hold that key,
      // as in the server's own check (shared/saved-not-accessible.ts).
      final client = ref.read(mobileOutboxSupabaseClientProvider);
      if (client.auth.currentSession?.user.id != payload['userId']) {
        // Asked without the owner's own session the server shows nothing,
        // and the copy would stay. Wait for that session, as a delete does.
        throw StateError('Transaction owner is not signed in');
      }
      final stored = await Future.wait([
        for (final column in const ['idempotency_key', 'import_request_key'])
          client
              .from('expenses')
              .select('id')
              .eq('user_id', '${payload['userId']}')
              .eq(column, '${payload['saveKey']}'),
      ]);
      checkManualSession();
      final storedIds = {
        for (final rows in stored)
          for (final row in rows) '${row['id']}',
      }.toList(growable: false);
      if (storedIds.isEmpty) return;
      await invokeManualFunction('delete-expense', {
        'clientMutationId': mutation.clientMutationId,
        'userId': payload['userId'],
        'expenseIds': storedIds.join(','),
      });
      checkManualSession();
      // A copy this device fetched meanwhile leaves with it.
      await database.deleteTransactionsByIds(storedIds);
      ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
      ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
      return;
    case 'delete_recurring_template':
      // Queued under the series' local ID after the series was stored: put
      // back in line under the stored ID, and sent from there.
      if (await database.retargetStoredTransactionDelete(mutation)) return;
      final recurringId = payload['recurringId'] ?? mutation.entityId;
      // Still a local ID once its create is settled: the create was refused,
      // so the server has nothing to delete.
      if (!'$recurringId'.startsWith(localRecurringSeriesIdPrefix)) {
        try {
          await _invokeMutationFunction('delete-recurring-template', {
            ..._metadataFromPayload(payload),
            'userId': payload['userId'],
            'recurringId': recurringId,
          });
        } on FunctionException catch (error) {
          if (!isRecurringSeriesAlreadyDeleted(error)) rethrow;
        }
      }
      await database.markOptimisticTransactionDeleteSynced(
        clientMutationId: mutation.clientMutationId,
      );
      _commitRecurringOptimisticMutation(ref, mutation.clientMutationId);
      return;
    case 'update_recurring_occurrence':
      if (database.isEditOfDeletedPayment(mutation)) {
        // Deleted here while this edit waited. Naming only the series and the
        // date, it would change whatever payment the slot has now.
        throw const NonRetryableLocalMutationException(
          occurrenceNotConfirmedCode,
        );
      }
      final responseBody = await _invokeMutationFunction(
        payload['functionName']?.toString(),
        _mapValue(payload['requestBody']),
      );
      final savedPayload = _extractRecurringOccurrenceTransaction(responseBody);
      if (savedPayload == null) {
        throw StateError(
          'Recurring occurrence update sync succeeded without a transaction payload',
        );
      }
      final savedEntry = ExpenseEntry.fromJson(savedPayload);
      if (savedEntry.id != mutation.entityId &&
          syncRecordIdChecksum(mutation.entityId) != null) {
        // The payment was deleted and the slot paid again elsewhere: the edit
        // reached the new payment, and the old one is gone.
        await database.dropMissingRecurringPayment(
          mutation,
          restoreSeries: false,
        );
      }
      await database.markOptimisticTransactionUpdateSynced(
        entry: savedEntry,
        clientMutationId: mutation.clientMutationId,
      );
      _commitRecurringOptimisticMutation(ref, mutation.clientMutationId);
      return;
    case 'unconfirm_recurring_occurrence':
      await _invokeMutationFunction(
        payload['functionName']?.toString(),
        _mapValue(payload['requestBody']),
      );
      await database.markOptimisticTransactionDeleteSynced(
        clientMutationId: mutation.clientMutationId,
      );
      _commitRecurringOptimisticMutation(ref, mutation.clientMutationId);
      return;
    case localRecurringOccurrenceConfirmationMutationOperation:
      final responseBody = await _invokeRecurringOccurrenceConfirmation(
        _mapValue(payload['requestBody']),
        functionName: payload['functionName']?.toString(),
      );
      final savedPayload = _extractRecurringOccurrenceTransaction(responseBody);
      if (savedPayload == null) {
        throw StateError(
          'Recurring occurrence sync succeeded without an actual transaction payload',
        );
      }
      final reconciledEntry = await database.replaceOptimisticTransaction(
        optimisticId: mutation.entityId,
        savedEntry: ExpenseEntry.fromJson(savedPayload).copyWith(
          clientRecordId: mutation.entityId,
          clientMutationId: mutation.clientMutationId,
          idempotencyKey:
              _metadataFromPayload(payload)['idempotencyKey']?.toString() ??
              mutation.clientMutationId,
        ),
        clientMutationId: mutation.clientMutationId,
      );
      if (reconciledEntry != null) {
        ref
            .read(householdOptimisticSplitsProvider.notifier)
            .rebindSplitExpenseId(
              fromExpenseId: mutation.entityId,
              toExpenseId: reconciledEntry.id,
              canonicalSplitGroupId: reconciledEntry.splitGroupId,
            );
      }
      _commitRecurringOptimisticMutation(ref, mutation.clientMutationId);
      return;
    default:
      throw UnsupportedError(
        'Unsupported local mutation: ${mutation.operation}',
      );
  }
}

/// An edit or delete of a transfer is queued under the transfer's local ID
/// when its screen was opened before the create was stored. Queued before
/// that, it waits for the create and is moved to the stored ID with it. Queued
/// after it (older versions then kept it, and every change behind it, waiting
/// for good), it is moved here: to the ID this device remembers, otherwise to
/// the one the server holds under the create's client record ID. The server
/// refuses a local ID, so a change whose stored transfer cannot be found is
/// undone and its owner told, like any refused change.
Future<void> _moveToStoredTransfer(
  Ref ref,
  MonekoDatabase database,
  LocalMutationOutboxData mutation,
  Map<String, dynamic> payload,
  String localTransferId,
) async {
  final actor = ref.read(authProvider).uid;
  final create = await database.walletTransferCreateKey(localTransferId);
  // Older versions did not record whose change it is; its create did.
  final owner = switch (payload['userId']) {
    final String id when id.isNotEmpty => id,
    _ => create?.userId,
  };
  // Another account's change is neither sent nor undone from here.
  if (actor.isEmpty || (owner != null && owner != actor)) {
    throw const DeferredLocalMutationException();
  }
  if (create?.isPending == true) throw const DeferredLocalMutationException();
  var storedId = await database.storedWalletTransferId(localTransferId);
  String? storedFeeId;
  if (storedId == null && create != null) {
    // The creator's own transfer with that key: at most one.
    final rows = await ref
        .read(mobileOutboxSupabaseClientProvider)
        .from('account_transfers')
        .select('id, fee_expense_id')
        .eq('created_by_user_id', actor)
        .eq('client_record_id', create.clientRecordId)
        .limit(2)
        .timeout(const Duration(seconds: 30));
    if (ref.read(authProvider).uid != actor) {
      throw const DeferredLocalMutationException();
    }
    if (rows.length == 1) {
      storedId = rows.single['id'] as String?;
      storedFeeId = rows.single['fee_expense_id'] as String?;
    } else if (supabase.auth.currentSession == null) {
      // Asked without a session the server shows no transfer at all, stored
      // or not: the change waits for one.
      throw const SessionUnavailableLocalMutationException(
        'Asked without a session',
      );
    }
  }
  if (storedId == null ||
      !await database.retargetStoredWalletTransfer(
        localTransferId: localTransferId,
        storedTransferId: storedId,
        storedFeeId: storedFeeId,
        sending: mutation.clientMutationId,
      )) {
    throw const NonRetryableLocalMutationException(
      localWalletTransferNotStoredCode,
    );
  }
}

/// A transfer create queued before creates carried a client record ID
/// replays under its queue entry's ID, so a retry after a lost reply returns
/// the stored transfer instead of adding a second one.
Map<String, dynamic>? _withTransferClientRecordId(
  String? functionName,
  Map<String, dynamic>? requestBody,
  LocalMutationOutboxData mutation,
) {
  final key = requestBody?['clientRecordId'];
  if (functionName != 'create-wallet-transfer' ||
      requestBody == null ||
      (key is String && key.trim().isNotEmpty)) {
    return requestBody;
  }
  return {...requestBody, 'clientRecordId': mutation.entityId};
}

// save-wallet stores one wallet per clientMutationId, so a create replayed
// after a lost answer gets the wallet it already made. The id is this row's,
// the one the direct send used; writes queued by older builds without it
// get it here too. update-wallet-balance likewise sets a balance once per id,
// so a late replay cannot overwrite a newer change.
Map<String, dynamic>? _withWalletMutationId(
  String? functionName,
  Map<String, dynamic>? requestBody,
  LocalMutationOutboxData mutation,
) {
  final key = requestBody?['clientMutationId'];
  if ((functionName != 'save-wallet' &&
          functionName != 'update-wallet-balance') ||
      requestBody == null ||
      (key is String && key.trim().isNotEmpty)) {
    return requestBody;
  }
  return {...requestBody, 'clientMutationId': mutation.clientMutationId};
}

/// The server stored a new or changed entry; [states] are what it was and is.
/// Series and their payments are read again only when it is or was one.
void _publishStoredEntry(
  Ref ref,
  String mutationId,
  List<ExpenseEntry> states,
) {
  final isRecurring =
      concernsRecurring(states) ||
      ref.read(recurringSeriesOptimisticProvider.notifier).shows(mutationId) ||
      ref
          .read(recurringOccurrenceOptimisticProvider.notifier)
          .shows(mutationId);
  if (isRecurring) {
    _commitRecurringOptimisticMutation(ref, mutationId);
    return;
  }
  announceSavedEverydayEntries(ref.read);
  ref.read(widgetSyncVersionProvider.notifier).state += 1;
}

void _commitRecurringOptimisticMutation(Ref ref, String mutationId) {
  ref
      .read(recurringSeriesOptimisticProvider.notifier)
      .commitMutation(mutationId);
  ref
      .read(recurringOccurrenceOptimisticProvider.notifier)
      .commitMutation(mutationId);
  _publishRecurringMutationSurfaces(ref);
}

void _publishRecurringMutationSurfaces(Ref ref) {
  ref.read(recurringReadRefreshSignalProvider.notifier).state += 1;
  ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
  ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
  ref.read(walletsRecurringMutationSignalProvider.notifier).state += 1;
  ref.read(widgetSyncVersionProvider.notifier).state += 1;
  ref.invalidate(pocketDetailsProvider);
}

Future<void> _cacheRecurringLifecycleSeries(
  MonekoDatabase database, {
  required String actor,
  required String token,
  required Set<String> seriesIds,
}) async {
  final snapshots = <ExpenseEntry>[];
  for (final id in seriesIds) {
    final response = await supabase.functions
        .invoke(
          'recurring-read',
          body: {
            'operation': 'getSeries',
            'userId': actor,
            'recurringId': id,
            'reminderHistoryVersion': 1,
          },
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(const Duration(seconds: 30));
    final body = _mapValue(response.data);
    final row = _mapValue(body?['data']);
    if (body?['success'] != true ||
        row == null ||
        row['id'] != id ||
        row['is_recurring'] != true) {
      throw StateError(
        'Recurring lifecycle reconciliation returned an invalid series',
      );
    }
    final canonical = ExpenseEntry.fromJson(row);
    final previous = await database.getTransactionByIdOrClientRecordId(id);
    if (previous?.updatedAt != null &&
        (canonical.updatedAt == null ||
            previous!.updatedAt!.isAfter(canonical.updatedAt!))) {
      continue;
    }
    snapshots.add(canonical);
  }
  if (supabase.auth.currentSession?.user.id != actor) {
    throw const DeferredLocalMutationException();
  }
  await database.upsertTransactions(snapshots);
}

/// The key under which a queued wallet edit keeps the opening balances the
/// server may hold without anyone else having changed them.
const _knownOpeningBalances = 'knownOpeningBalances';

/// Wallet edits queued by an older build carry the opening balance shown on
/// screen, changed or not. Sending one would undo a balance change made since,
/// which is a change of the opening balance on the server. So it is sent only
/// when nobody changed the wallet after the edit was queued.
///
/// This device's own writes change the wallet too. Each such edit is therefore
/// checked before the first of them is sent, and from then on compared by the
/// opening balances it keeps under [_knownOpeningBalances].
///
/// True when [mutation], about to be sent, must leave its own out.
Future<bool> _leavesOutOpeningBalance(
  Ref ref,
  MonekoDatabase database,
  LocalMutationOutboxData mutation,
  Map<String, dynamic>? requestBody,
) async {
  final edits = await database.readUnconfirmedOpeningBalanceEdits(
    // A new default wallet also changes the previous one.
    walletId: requestBody?['isDefault'] == true ? null : mutation.entityId,
  );
  if (edits.isEmpty) return false;
  final stored = await _readStoredOpeningBalances(ref, {
    for (final edit in edits)
      if (!edit.entityId.startsWith(localWalletIdPrefix)) edit.entityId,
  });

  /// The opening balances to compare [edit] with, null when it must go.
  List<Object?>? knownFor(
    LocalMutationOutboxData edit,
    Map<String, dynamic> payload,
  ) {
    final wallet = stored[edit.entityId];
    if (wallet == null) return null;
    final known = payload[_knownOpeningBalances];
    final isUnchanged = known is List
        ? known.contains(wallet.openingBalanceCents)
        : !wallet.updatedAt.isAfter(edit.createdAt);
    if (!isUnchanged) return null;
    return known is List ? known : [wallet.openingBalanceCents];
  }

  final own = edits
      .where((edit) => edit.clientMutationId == mutation.clientMutationId)
      .firstOrNull;
  final leavesOut =
      own != null &&
      knownFor(own, _mapValue(jsonDecode(own.payloadJson))!) == null;
  final sent = leavesOut ? null : requestBody?['openingBalanceCents'];
  for (final edit in edits) {
    if (edit.clientMutationId == mutation.clientMutationId) continue;
    final isSameWallet = edit.entityId == mutation.entityId;
    final payload = _mapValue(jsonDecode(edit.payloadJson))!;
    final List<Object?>? known;
    if (edit.entityId.startsWith(localWalletIdPrefix)) {
      // Only the create can be sent before it: the server then holds its
      // opening balance.
      if (!isSameWallet) continue;
      known = const [];
    } else {
      // Not visible to this account: decided when the edit itself is sent.
      if (!stored.containsKey(edit.entityId)) continue;
      known = knownFor(edit, payload);
    }
    await database.rewriteWaitingMutationPayload(edit, {
      ...payload,
      if (known == null)
        'requestBody': {...?_mapValue(payload['requestBody'])}
          ..remove('openingBalanceCents')
      else
        _knownOpeningBalances: {
          ...known,
          if (isSameWallet && sent != null) sent,
        }.toList(),
    });
  }
  return leavesOut;
}

/// Opening balance and last change of each wallet on the server, without the
/// ones this account cannot see.
Future<Map<String, ({int openingBalanceCents, DateTime updatedAt})>>
_readStoredOpeningBalances(Ref ref, Set<String> walletIds) async {
  if (walletIds.isEmpty) return const {};
  final rows = await ref
      .read(mobileOutboxSupabaseClientProvider)
      .from('accounts')
      .select('id, opening_balance_cents, updated_at')
      .inFilter('id', walletIds.toList())
      .timeout(const Duration(seconds: 30));
  return {
    for (final row in rows)
      row['id'] as String: (
        openingBalanceCents: (row['opening_balance_cents'] as num? ?? 0)
            .toInt(),
        updatedAt: DateTime.parse(row['updated_at'] as String),
      ),
  };
}

Future<void> _reconcileSyncedWalletMutation(
  Ref ref,
  MonekoDatabase database,
  LocalMutationOutboxData mutation,
  Map<String, dynamic> payload,
  Map<String, dynamic> responseBody,
) async {
  if (payload['functionName'] == 'save-wallet') {
    // Writes queued with the wallet's local ID now name the stored wallet.
    final saved =
        _mapValue(responseBody['data']) ??
        _mapValue(responseBody['wallet']) ??
        _mapValue(responseBody['account']);
    final savedId = saved?['id'];
    if (savedId is String &&
        await database.retargetLocalWallet(
          localWalletId: mutation.entityId,
          serverWalletId: savedId,
        )) {
      ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
      ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
    }
  } else if (payload['functionName'] == 'create-wallet-transfer') {
    final savedTransfer = _mapValue(responseBody['data']);
    if (savedTransfer == null) {
      throw StateError('Transfer sync succeeded without a saved transfer');
    }
    await database.replaceOptimisticWalletTransfer(
      optimisticIds: walletTransferFeedEntryIds(mutation.entityId),
      savedEntries: buildWalletTransferFeedEntries(
        transferJson: savedTransfer,
        fallbackUserId: ref.read(authProvider).uid,
      ),
      clientMutationId: mutation.clientMutationId,
    );
    ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
  } else if (payload['functionName'] == 'update-wallet-transfer') {
    final savedTransfer = _mapValue(responseBody['data']);
    if (savedTransfer == null) {
      throw StateError(
        'Transfer update sync succeeded without a saved transfer',
      );
    }
    await database.markOptimisticWalletTransferMutationSynced(
      clientMutationId: mutation.clientMutationId,
      isDelete: false,
      savedEntries: buildWalletTransferFeedEntries(
        transferJson: savedTransfer,
        fallbackUserId: ref.read(authProvider).uid,
      ),
      confirmedTransfer: savedTransfer,
      applied: responseBody['applied'] != false,
    );
    ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
    ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
  } else if (payload['functionName'] == 'delete-wallet-transfer') {
    await database.markOptimisticWalletTransferMutationSynced(
      clientMutationId: mutation.clientMutationId,
      isDelete: true,
    );
    ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
    ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
  }
  final walletIds = _walletIdsForMutation(
    mutation,
    payload,
    responseBody: responseBody,
  );
  await _clearWalletOptimisticState(ref, walletIds);
}

/// A refused edit restores the row it was made from. While the edit was
/// pending, the delta left that row alone and moved on: another device's
/// newer revision of it, or its removal, was skipped. Reading the rows again
/// keeps the restored copy from being older than the server's, and drops a
/// row the server no longer lists. Without an answer, the row's Space is
/// marked for the next sync to compare with the server.
Future<void> _reconcileRestoredTransactions(
  Ref ref,
  MonekoDatabase database,
  LocalMutationOutboxData mutation,
) async {
  if (mutation.entityType != 'transaction' ||
      (mutation.operation != 'update_transaction' &&
          mutation.operation != 'batch_update_transaction' &&
          mutation.operation != 'delete_recurring_template' &&
          mutation.operation != 'delete_transaction')) {
    return;
  }
  final owner = MonekoDatabase.transactionMutationOwner(
    _decodePayload(mutation.payloadJson),
  );
  if (owner == null) return;
  await reconcileRefusedTransactionEdits(
    ref,
    database,
    ownerId: owner,
    ids: mutation.entityId.split(','),
  );
}

/// See [_reconcileRestoredTransactions]; also used by edits sent directly
/// after their pending local write (recurring series edits), and after an
/// answer about bank payments, which the server replies to without its rows.
Future<void> reconcileRefusedTransactionEdits(
  Ref ref,
  MonekoDatabase database, {
  required String ownerId,
  required Iterable<String> ids,
  // Set when the rows were removed as missing on the server
  // ([MonekoDatabase.dropMissingRecurringPayment]) instead of restored.
  String? droppedByMutationId,
  Iterable<ExpenseEntry> dropped = const [],
}) async {
  final userId = ref.read(authProvider).uid;
  final serverIds = [
    for (final id in ids)
      if (syncRecordIdChecksum(id.trim()) != null) id.trim(),
  ];
  if (userId.isEmpty || ownerId != userId || serverIds.isEmpty) return;
  final listedAt = DateTime.now().toUtc();
  try {
    final reply = await ref
        .read(mobileOutboxSupabaseClientProvider)
        .rpc(
          mobileSyncRowsRpcName,
          params: {
            'p_user_id': userId,
            'p_kind': LocalSyncScopeKind.transactions.name,
            'p_ids': serverIds,
          },
        );
    // Only a well-formed listing may remove a row.
    final listing = reply is Map ? reply['rows'] : null;
    if (listing is! List) {
      throw const FormatException('Transaction rows reply has no rows');
    }
    final rows = [
      for (final row in listing.whereType<Map>())
        ExpenseEntry.fromJson(Map<String, dynamic>.from(row)),
    ];
    if (ref.read(authProvider).uid != userId) return;
    final listed = {for (final row in rows) row.id};
    if (droppedByMutationId != null) {
      database.forgetDroppedTransactions(droppedByMutationId, listed);
    }
    // Stored revisions are kept when newer; pending local work is untouched.
    await database.upsertTransactions(rows);
    await database.deleteSyncedTransactions(
      serverIds.where((id) => !listed.contains(id)),
      writtenBefore: listedAt,
    );
  } catch (_) {
    if (ref.read(authProvider).uid != userId) return;
    for (final id in serverIds) {
      final row =
          await database.getTransactionByIdOrClientRecordId(id) ??
          dropped.where((entry) => entry.id == id).firstOrNull;
      if (row == null) continue;
      database.markSyncScope(
        userId: userId,
        scopeKey: localScopeKey(userId: userId, householdId: row.householdId),
        kind: LocalSyncScopeKind.transactions,
        isComplete: false,
      );
    }
  }
}

/// The server settled the answer to a suggested series. Null for any other
/// command.
Future<RecurringSuggestionAnswer?> _removeAnsweredSuggestion(
  Ref ref,
  LocalMutationOutboxData mutation,
) async {
  final answer = RecurringSuggestionAnswer.of(mutation);
  if (answer != null) {
    final repository = await ref.read(recurringReadRepositoryProvider.future);
    await repository.removeSuggestion(answer);
  }
  return answer;
}

/// An edit that says what a payment of a bank is may settle a question about
/// it, and the other half of a transfer counts as it does.
void _readWhatEditSettled(Ref ref, Map<String, dynamic> payload) {
  final updates = _mapValue(payload['updates']) ?? const <String, dynamic>{};
  final decidesBankPayment =
      const ['category', 'analytics_class'].any(updates.containsKey) &&
      [payload['originalEntry'], ...?(payload['originalEntries'] as List?)]
          .map(_mapValue)
          .nonNulls
          .any((entry) => ExpenseEntry.fromJson(entry).isBankPayment);
  if (decidesBankPayment) _readWhatWasSettled(ref);
}

void _readWhatWasSettled(Ref ref) {
  unawaited(ref.read(bankPaymentQuestionsProvider.notifier).refresh());
  unawaited(ref.read(serverSavedRowsPullProvider)());
}

/// The server has the answer: its question is gone, and only the server knows
/// how the payments it was about, or matched with, count now.
Future<void> _readAnsweredBankPayments(
  Ref ref,
  MonekoDatabase database,
  BankPaymentAnswer answer,
) async {
  if (answer.value != null) {
    final repository = await ref.read(
      bankPaymentQuestionsRepositoryProvider.future,
    );
    await repository.removeAnswered(answer);
  }
  await _readBankPaymentsAgain(ref, database, answer);
}

/// The payments themselves by their ID: while the answer waited, the sync left
/// them alone and moved on.
Future<void> _readBankPaymentsAgain(
  Ref ref,
  MonekoDatabase database,
  BankPaymentAnswer answer,
) async {
  await reconcileRefusedTransactionEdits(
    ref,
    database,
    ownerId: answer.userId,
    ids: answer.expenseIds,
  );
  if (answer.userId != ref.read(authProvider).uid) return;
  ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
  ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
  _readWhatWasSettled(ref);
}

/// The server has no payment for the slot a queued edit or undo names: it was
/// deleted or undone elsewhere. Unlike other refusals this one never restores
/// the copy the change was made from; the payment and its series are read
/// again. Returns whether the user should be told: not when they deleted the
/// payment on this device.
Future<bool> _dropMissingRecurringPayment(
  Ref ref,
  MonekoDatabase database,
  LocalMutationOutboxData mutation,
) async {
  final isUnexpected = await database.dropMissingRecurringPayment(mutation);
  final payload = _decodePayload(mutation.payloadJson);
  final owner = recurringOutboxMutationActor(mutation);
  final recurringId = _mapValue(payload['requestBody'])?['recurringId'];
  final originals =
      [payload['originalEntry'], ...?(payload['originalEntries'] as List?)]
          .whereType<Map>()
          .map((row) => ExpenseEntry.fromJson(Map<String, dynamic>.from(row)));
  if (owner != null) {
    await reconcileRefusedTransactionEdits(
      ref,
      database,
      ownerId: owner,
      ids: [
        for (final entry in originals) entry.id,
        if (recurringId is String) recurringId,
      ],
      droppedByMutationId: mutation.clientMutationId,
      dropped: originals,
    );
  }
  if (mutation.operation == 'unconfirm_recurring_occurrence') {
    // What the user asked for already holds: keep showing it.
    ref
        .read(recurringSeriesOptimisticProvider.notifier)
        .commitMutation(mutation.clientMutationId);
    ref
        .read(recurringOccurrenceOptimisticProvider.notifier)
        .commitMutation(mutation.clientMutationId);
  }
  return isUnexpected;
}

/// A settlement attempt is resolved (recorded or refused): it no longer
/// overlays the balances, which are read again from the server.
void _releaseSettlementOverlay(Ref ref, LocalMutationOutboxData mutation) {
  final actorUserId = ref.read(authProvider).uid;
  final payload = LocalHouseholdSettlementMutationPayload.fromJson(
    _decodePayload(mutation.payloadJson),
  );
  final payment = pendingSettlementPaymentRecord(
    currentUserId: actorUserId,
    memberUserId: payload.memberUserId,
    mode: payload.mode,
    amountCents: payload.amountCents,
    currency: payload.currency,
    clientMutationId: payload.clientMutationId,
  );
  if (payment != null) {
    ref
        .read(optimisticSettlementPaymentsProvider.notifier)
        .removePayment(mutation.entityId, payment);
  }
  ref.invalidate(pendingHouseholdSettlementPaymentsProvider(mutation.entityId));
  ref
      .read(
        householdRemoteMutationRefreshSignalProvider(
          mutation.entityId,
        ).notifier,
      )
      .state++;
  ref.invalidate(householdPairwiseSettlementBalancesV2Provider);
  ref.invalidate(householdSettlementCalculationV3Provider);
  ref.invalidate(openSettlementsProvider);
  ref.invalidate(formerSpaceBalancesProvider);
}

Future<void> _handleCancelledMobileMutation(
  Ref ref,
  MonekoDatabase database,
  LocalMutationOutboxData mutation, {
  Object? error,
  StackTrace? stackTrace,
  // A cancellation the user asked for (discarding a held save): no error.
  bool silent = false,
}) async {
  final diagnosticError = error is NonRetryableLocalMutationException
      ? error.originalError ?? error
      : error;
  if (error is NonRetryableLocalMutationException) {
    stackTrace = error.originalStackTrace ?? stackTrace;
  }
  if (isCategoryLearningMutation(mutation)) {
    await handleCancelledCategoryLearningMutation(ref, database, mutation);
    return;
  }
  if (BankPaymentAnswer.of(mutation) case final answer?) {
    await database.markTransactionMutationExhausted(mutation: mutation);
    await _readBankPaymentsAgain(ref, database, answer);
    if (answer.userId != ref.read(authProvider).uid) return;
    ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
      id: mutation.clientMutationId,
      feature: bankPaymentAnswerRefusedFeature,
      ownerId: answer.userId,
    );
    return;
  }
  if (isDurableHouseholdSettlementMutation(mutation)) {
    // The settlement was refused and nothing was recorded: the balance
    // returns to the server's and the user is told.
    _releaseSettlementOverlay(ref, mutation);
    if (silent) return;
    ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
      id: mutation.clientMutationId,
      feature: householdSettlementRefusedFeature,
      ownerId: MonekoDatabase.transactionMutationOwner(
        _decodePayload(mutation.payloadJson),
      ),
      originalError: diagnosticError,
      stackTrace: stackTrace,
      diagnostics: {
        'operation': mutation.operation,
        'entityType': mutation.entityType,
        'householdId': mutation.entityId,
      },
    );
    return;
  }
  if (mutation.entityType == pocketAssignmentEntityType) {
    // The optimistic decision is derived from pending outbox rows, so the
    // cancelled row stops applying on the next read (exact rollback). Only
    // report it when the slot was not already replaced by a newer decision.
    final payload = _decodePayload(mutation.payloadJson);
    if (payload['userId'] != ref.read(authProvider).uid) return;
    ref.invalidate(pocketDetailsProvider);
    ref.read(pocketsRefreshSignalProvider.notifier).state += 1;
    ref.read(widgetSyncVersionProvider.notifier).state += 1;
    ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
      id: mutation.clientMutationId,
      feature: 'pockets',
      originalError: diagnosticError,
      ownerId: payload['userId'] as String?,
      stackTrace: stackTrace,
      diagnostics: {
        'operation': mutation.operation,
        'entityType': mutation.entityType,
      },
    );
    return;
  }
  if (mutation.entityType == 'pocket_category') {
    // A refused category link ("add this category to a Pocket") is a failed
    // Pocket change, not a transaction: drop the projected link from every
    // cached month and report it as such ("Failed to update budget").
    final payload = _decodePayload(mutation.payloadJson);
    final userId = payload['userId']?.toString() ?? '';
    if (userId.isEmpty || userId != ref.read(authProvider).uid) return;
    await clearPocketsCachesForUser(ref, userId: userId);
    ref.invalidate(pocketsProvider);
    ref.invalidate(pocketDetailsProvider);
    ref.read(pocketsRefreshSignalProvider.notifier).state += 1;
    ref.read(widgetSyncVersionProvider.notifier).state += 1;
    ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
      id: mutation.clientMutationId,
      feature: 'pockets',
      originalError: diagnosticError,
      ownerId: userId,
      stackTrace: stackTrace,
      diagnostics: {
        'operation': mutation.operation,
        'entityType': mutation.entityType,
      },
    );
    return;
  }
  if (mutation.entityType == 'shared_budget') {
    final payload = _decodePayload(mutation.payloadJson);
    if (payload['userId'] != ref.read(authProvider).uid) return;
    ref.invalidate(householdBudgetsProvider);
    ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
      id: mutation.clientMutationId,
      feature: sharedBudgetErrorFeature,
      code: error is NonRetryableLocalMutationException ? error.message : null,
      originalError: diagnosticError,
      ownerId: payload['userId'] as String?,
      stackTrace: stackTrace,
      diagnostics: {
        'operation': mutation.operation,
        'entityType': mutation.entityType,
      },
    );
    return;
  }
  if (mutation.entityType == 'pockets_month') {
    final currentMutations = await database.getOutboxMutations();
    if (!cancelledPocketMutationStillOwnsOutbox(mutation, currentMutations)) {
      return;
    }
    final payload = _decodePayload(mutation.payloadJson);
    final userId = payload['userId']?.toString() ?? '';
    final restoreResult = await restorePocketsRollbackSnapshot(
      payload,
      database: database,
      mutation: mutation,
    );
    if (restoreResult == PocketsRollbackRestoreResult.stale) return;
    if (restoreResult == PocketsRollbackRestoreResult.unavailable &&
        userId.isNotEmpty) {
      await clearPocketsCachesForUser(ref, userId: userId);
    }
    ref.invalidate(pocketsProvider);
    ref.invalidate(pocketDetailsProvider);
    ref.read(pocketsRefreshSignalProvider.notifier).state += 1;
    ref.read(widgetSyncVersionProvider.notifier).state += 1;
    ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
      id: mutation.clientMutationId,
      feature: 'pockets',
      originalError: diagnosticError,
      ownerId: userId,
      stackTrace: stackTrace,
      diagnostics: {
        'operation': mutation.operation,
        'entityType': mutation.entityType,
      },
    );
    return;
  }
  if (mutation.entityType == 'recurring_occurrence' &&
      _decodePayload(mutation.payloadJson)['functionName'] ==
          'recurring-lifecycle') {
    if (recurringOutboxMutationActor(mutation) != ref.read(authProvider).uid) {
      return;
    }
    final answer = await _removeAnsweredSuggestion(ref, mutation);
    ref
        .read(recurringOccurrenceOptimisticProvider.notifier)
        .rollbackMutation(mutation.clientMutationId);
    ref.read(recurringReadRefreshSignalProvider.notifier).state += 1;
    // A dismissal the server refused has nothing left to dismiss.
    if (answer?.isAccept == false) return;
    ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
      id: mutation.clientMutationId,
      feature: answer == null ? 'recurring' : recurringSuggestionGoneFeature,
      // Another member's series the user may not stop or replace.
      code:
          error is NonRetryableLocalMutationException &&
              error.message == recurringSpaceRoleRequiredCode
          ? error.message
          : null,
      originalError: diagnosticError,
      ownerId: recurringOutboxMutationActor(mutation),
      stackTrace: stackTrace,
      diagnostics: {
        'operation': mutation.operation,
        'entityType': mutation.entityType,
      },
    );
    return;
  }
  if (mutation.entityType != 'wallet') {
    final isMissingPayment =
        error is NonRetryableLocalMutationException &&
        error.message == occurrenceNotConfirmedCode;
    if (isMissingPayment) {
      final isUnexpected = await _dropMissingRecurringPayment(
        ref,
        database,
        mutation,
      );
      // An amount for future payments was lost with it: always said.
      silent =
          silent ||
          !isUnexpected &&
              !MonekoDatabase.changesFutureRecurringAmounts(mutation);
    } else {
      await database.markTransactionMutationExhausted(mutation: mutation);
      if (error is NonRetryableLocalMutationException) {
        await _reconcileRestoredTransactions(ref, database, mutation);
        if (MonekoDatabase.changesFutureRecurringAmounts(mutation)) {
          // The local copy of the amount for future payments was undone.
          await reconcileRefusedTransactionEdits(
            ref,
            database,
            ownerId: recurringOutboxMutationActor(mutation) ?? '',
            ids: MonekoDatabase.recurringSeriesIdsOf(mutation),
          );
        }
      }
    }
    final actorUserId = ref.read(authProvider).uid;
    final payload = _decodePayload(mutation.payloadJson);
    if (mutation.entityType == 'transaction' &&
        mutation.operation == 'create') {
      final body = _mapValue(payload['requestBody']);
      if (body?['userId'] == actorUserId) {
        final householdId = body?['householdId'];
        if (householdId is String && householdId.isNotEmpty) {
          ref
              .read(householdOptimisticExpensesProvider.notifier)
              .removeExpense(householdId, mutation.entityId);
        }
        final series = recurringTransactionsProvider(householdId as String?);
        if (ref.exists(series) &&
            ref
                    .read(series)
                    .data
                    .valueOrNull
                    ?.any((row) => row.id == mutation.entityId) ==
                true) {
          ref.read(series.notifier).removeRecurring(mutation.entityId);
        }
      }
    }
    if (actorUserId.isNotEmpty) {
      await ref
          .read(analyticsProvider.notifier)
          .reconcileOptimisticTransactionsFromLocalCache(actorUserId);
    }
    await deleteQueuedReceiptIfUnused(
      database,
      mutation,
      _decodePayload(mutation.payloadJson),
    );
    if (!isMissingPayment ||
        mutation.operation != 'unconfirm_recurring_occurrence') {
      ref
          .read(recurringSeriesOptimisticProvider.notifier)
          .rollbackMutation(mutation.clientMutationId);
      ref
          .read(recurringOccurrenceOptimisticProvider.notifier)
          .rollbackMutation(mutation.clientMutationId);
    }
    ref
        .read(householdOptimisticSplitsProvider.notifier)
        .removeSplitByExpenseIdAcrossHouseholds(mutation.entityId);
    if (mutation.operation == 'delete_transaction') {
      publishRecurringPaymentDeletion(ref);
    }
    if (mutation.operation.contains('recurring')) {
      // Skip updates the mounted recurring notifier before it is queued. Once
      // a terminal failure restores SQLite, reload that scope from the
      // restored local-first source so the skipped occurrence cannot linger.
      ref.invalidate(recurringTransactionsProvider);
    }
    // A refused delete of an established series: the app now offers Stop.
    if (error is NonRetryableLocalMutationException &&
        error.message == recurringHasHistoryCode) {
      // Recurring reads are cached per acting user.
      final actor = payload['userId'];
      final recurringId = payload['recurringId'];
      if (actor is String && actor.isNotEmpty) {
        await rememberRecurringSeriesHistory(
          ref,
          userId: actor,
          recurringIds: {
            if (recurringId is String) recurringId,
            ...mutation.entityId.split(','),
          },
        );
      }
    }
    _publishRecurringMutationSurfaces(ref);
    final pocketRejection =
        error is NonRetryableLocalMutationException &&
            isPocketSaveRejectionCode(error.message)
        ? error.message
        : null;
    final refusal =
        error is NonRetryableLocalMutationException &&
            (isTransactionWriteRefusalCode(error.message) ||
                error.message == occurrenceNotConfirmedCode &&
                    !MonekoDatabase.changesFutureRecurringAmounts(mutation) ||
                error.message == recurringHasHistoryCode ||
                error.message == savedNotAccessibleCode)
        ? error.message
        : null;
    // A template edit (update-expense) of another member's series is
    // explained with the recurring copy.
    final writeRefusal =
        refusal == spaceRoleRequiredCode &&
            mutation.operation.contains('recurring')
        ? recurringSpaceRoleRequiredCode
        : refusal;
    if (pocketRejection != null || silent) {
      ref.read(pocketsRefreshSignalProvider.notifier).state += 1;
    }
    if (silent) return;
    ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
      id: mutation.clientMutationId,
      feature: pocketRejection != null
          ? pocketSaveRejectedFeature
          : switch (mutation.operation) {
              'update_transaction' => transactionEditErrorFeature,
              final operation when operation.contains('recurring') =>
                'recurring',
              _ => 'transaction',
            },
      code: pocketRejection ?? writeRefusal,
      ownerId: MonekoDatabase.transactionMutationOwner(payload),
      originalError: diagnosticError,
      stackTrace: stackTrace,
      diagnostics: {
        'operation': mutation.operation,
        'entityType': mutation.entityType,
        'functionName': payload['functionName'],
        'attemptCount': mutation.attemptCount,
        'householdId':
            payload['householdId'] ??
            _mapValue(payload['requestBody'])?['householdId'],
        'scopeType': payload['scope'],
      },
    );
    return;
  }
  final payload = _decodePayload(mutation.payloadJson);
  if (payload['functionName'] == 'create-wallet-transfer') {
    await database.rollbackOptimisticWalletTransfer(
      optimisticIds: walletTransferFeedEntryIds(mutation.entityId),
      clientMutationId: mutation.clientMutationId,
      error: mutation.lastError ?? 'Transfer sync failed',
    );
    await database.cancelPendingWalletTransferDependencies(
      transferId: mutation.entityId,
      error: mutation.lastError ?? 'Transfer create failed',
    );
    ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
  } else if (payload['functionName'] == 'update-wallet-transfer' ||
      payload['functionName'] == 'delete-wallet-transfer') {
    await database.rollbackOptimisticWalletTransferMutation(
      originalEntries: _walletTransferOriginalEntries(payload),
      clientMutationId: mutation.clientMutationId,
      isDelete: payload['functionName'] == 'delete-wallet-transfer',
      error: mutation.lastError ?? 'Transfer sync failed',
    );
    ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
    ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
  }
  await _clearWalletOptimisticState(
    ref,
    _walletIdsForMutation(mutation, payload),
  );
  if (silent) return;
  // The server rejected the queued change and it was undone: say so even if
  // the screen that made it has closed.
  ref.read(appMutationErrorProvider.notifier).state = AppMutationErrorEvent(
    id: mutation.clientMutationId,
    feature: _walletTransferFunctions.contains(payload['functionName'])
        ? transferChangeErrorFeature
        : walletChangeErrorFeature,
    code: ErrorHandler.backendErrorCode(diagnosticError),
    ownerId: MonekoDatabase.transactionMutationOwner(payload),
    originalError: diagnosticError,
    stackTrace: stackTrace,
    diagnostics: {
      'operation': mutation.operation,
      'entityType': mutation.entityType,
      'functionName': payload['functionName'],
      'attemptCount': mutation.attemptCount,
    },
  );
}

const _walletTransferFunctions = {
  'create-wallet-transfer',
  'update-wallet-transfer',
  'delete-wallet-transfer',
};

bool cancelledPocketMutationStillOwnsOutbox(
  LocalMutationOutboxData cancelledMutation,
  Iterable<LocalMutationOutboxData> currentMutations,
) {
  return cancelledMutation.entityType == 'pockets_month' &&
      currentMutations.any(
        (current) =>
            current.clientMutationId == cancelledMutation.clientMutationId &&
            current.payloadJson == cancelledMutation.payloadJson &&
            current.status == localMutationStatusCancelled,
      );
}

bool batchTransactionResponseMatchesRequest(
  Object? requestedIds,
  Iterable<String> returnedIds,
) {
  if (requestedIds is! List) return false;
  final requested = requestedIds
      .map((id) => id?.toString().trim() ?? '')
      .where((id) => id.isNotEmpty)
      .toList(growable: false);
  final returned = returnedIds
      .map((id) => id.trim())
      .where((id) => id.isNotEmpty)
      .toList(growable: false);
  return requested.length == requestedIds.length &&
      requested.length == requested.toSet().length &&
      returned.length == returned.toSet().length &&
      requested.toSet().containsAll(returned) &&
      returned.toSet().containsAll(requested);
}

List<ExpenseEntry> _walletTransferOriginalEntries(
  Map<String, dynamic> payload,
) {
  final entries = payload['originalEntries'];
  if (entries is! List) return const [];
  return entries
      .whereType<Map>()
      .map((entry) => ExpenseEntry.fromJson(Map<String, dynamic>.from(entry)))
      .toList(growable: false);
}

Set<String> _walletIdsForMutation(
  LocalMutationOutboxData mutation,
  Map<String, dynamic> payload, {
  Map<String, dynamic>? responseBody,
}) {
  final requestBody = _mapValue(payload['requestBody']);
  final walletIds = <String>{mutation.entityId};
  final affectedWalletIds = payload['affectedWalletIds'];
  if (affectedWalletIds is List) {
    for (final value in affectedWalletIds) {
      final id = value?.toString().trim();
      if (id != null && id.isNotEmpty) walletIds.add(id);
    }
  }
  for (final key in const ['accountId', 'fromAccountId', 'toAccountId']) {
    final id = requestBody?[key]?.toString().trim();
    if (id != null && id.isNotEmpty) walletIds.add(id);
  }
  final savedWallet = _mapValue(responseBody?['data']);
  final savedWalletId = savedWallet?['id']?.toString().trim();
  if (savedWalletId != null && savedWalletId.isNotEmpty) {
    walletIds.add(savedWalletId);
  }
  return walletIds;
}

Future<void> _clearWalletOptimisticState(Ref ref, Set<String> walletIds) async {
  final overrides = ref.read(optimisticScopedAccountsOverridesProvider);
  if (overrides.isNotEmpty) {
    final nextOverrides = Map.of(overrides)
      ..removeWhere((id, _) => walletIds.contains(id));
    ref.read(optimisticScopedAccountsOverridesProvider.notifier).state =
        nextOverrides;
  }

  final userId = ref.read(authProvider).uid;
  if (userId.isNotEmpty) {
    await clearAllWalletsCachesForUser(ref, userId: userId);
  }
  ref.invalidate(scopedWalletsProvider);
  // Saves the list transfers use offline again.
  ref.invalidate(shortcutDestinationWalletsByHouseholdIdProvider);
  ref.invalidate(archivedScopedAccountsProvider);
  ref.invalidate(walletsPageStateProvider);
}

Future<void> _saveScenarioHistory(
  Map<String, dynamic> payload,
  LocalMutationOutboxData mutation,
) async {
  final userId = payload['userId']?.toString();
  final question = payload['question']?.toString();
  final answer = payload['answer']?.toString();
  if (userId == null || userId.isEmpty) {
    throw ArgumentError('Missing userId for scenario history sync');
  }
  if (question == null || question.isEmpty) {
    throw ArgumentError('Missing question for scenario history sync');
  }
  if (answer == null || answer.isEmpty) {
    throw ArgumentError('Missing answer for scenario history sync');
  }
  // Saves queued by an older version carry no client id: derive one from the
  // queued row, so every replay of it writes the same scenario.
  final queuedId = payload['scenarioId']?.toString();
  final scenarioId = queuedId == null || queuedId.isEmpty
      ? const Uuid().v5(Namespace.url.value, mutation.clientMutationId)
      : queuedId;
  final row = {
    'id': scenarioId,
    'user_id': userId,
    'household_id': payload['householdId'],
    'question': question,
    'answer': answer,
    'target_date': payload['targetDate'],
    'currency': payload['currency'],
    'mode': payload['mode']?.toString() ?? 'personal',
  };
  // This id may already be written: its answer was lost.
  await supabase
      .from('ai_scenario_history')
      .upsert(row, onConflict: 'id', ignoreDuplicates: true);
}

Future<void> _deleteScenarioHistory(Map<String, dynamic> payload) async {
  final scenarioId = payload['scenarioId']?.toString();
  if (scenarioId == null || scenarioId.isEmpty) {
    throw ArgumentError('Missing scenarioId for scenario history delete sync');
  }
  await supabase.from('ai_scenario_history').delete().eq('id', scenarioId);
  // For a stranger the database deletes nothing and still answers "done".
  if (supabase.auth.currentSession == null) {
    throw const SessionUnavailableLocalMutationException(
      'Answered without a session',
    );
  }
}

const _importBatchTimeLimit = Duration(minutes: 3);

/// Sends an import batch: always the same rows in the same order with the same
/// keys, so a repeated request saves nothing twice. What the answer means is
/// decided by its codes alone (see [ImportChunk.read]).
Future<void> _dispatchImportBatch(
  Ref ref,
  MonekoDatabase database,
  LocalMutationOutboxData mutation,
  Map<String, dynamic> payload,
) async {
  final body = _mapValue(payload['requestBody'])!;
  final owner = body['userId'] as String;
  void checkOwner() {
    if (ref.read(authProvider).uid != owner) {
      throw StateError('Transaction owner is not active');
    }
  }

  checkOwner();
  final outcomes = _mapValue(payload['outcomes']) ?? const {};
  final chunk = ImportChunk(
    rows: (body['transactions'] as List).cast<Map<String, dynamic>>(),
    series:
        (body['recurringSeries'] as List?)?.cast<Map<String, dynamic>>() ??
        const [],
    outcomes: {
      for (final MapEntry(:key, :value) in outcomes.entries)
        int.parse(key): ImportRowOutcome.values.byName(value as String),
    },
    saveFailures: payload['saveFailures'] as int? ?? 0,
  );

  Map<String, dynamic> bodyOf(ImportChunk chunk) => {
    ...body..remove('recurringSeries'),
    'transactions': chunk.rows,
    if (chunk.hasSeries) 'recurringSeries': chunk.requestSeries,
  };

  int skippedIn(ImportChunk chunk) =>
      chunk.count(ImportRowOutcome.skipped) +
      chunk.count(ImportRowOutcome.alreadyRecorded);

  // The same request again, now or from [retryAfter].
  Future<void> sendAgain(ImportChunk chunk, {DateTime? retryAfter}) =>
      database.updateSyncingImportBatch(
        mutation: mutation,
        retryAfter: retryAfter,
        payload: {
          ...payload,
          'requestBody': bodyOf(chunk),
          'outcomes': {
            for (final MapEntry(:key, :value) in chunk.outcomes.entries)
              '$key': value.name,
          },
          'saveFailures': chunk.saveFailures,
        },
      );

  // Holds the rows not stored yet for the user. The batch stays whole: tried
  // again, the server knows its stored rows by their keys, so a held row is
  // neither taken for its identical twin nor saved beside a copy of itself
  // that a later import stored. Rows that leave their Space for Personal go
  // alone, as normal transactions compared there for the first time.
  Future<void> holdRest(ImportChunk chunk, String reason) async {
    _reportImportBatch(ref, mutation, chunk: chunk);
    final isLeavingSpace =
        reason == spaceAccessRevokedCode &&
        payload['reviewedToPersonal'] != true;
    final settled = {
      for (final MapEntry(:key, :value) in chunk.outcomes.entries)
        if (chunk.isSettled(key)) '$key': value.name,
    };
    if (settled.length == chunk.rows.length) return;
    final held = await database.updateSyncingImportBatch(
      mutation: mutation,
      reviewReason: reason,
      payload: isLeavingSpace
          ? {
              'userId': payload['userId'],
              'requestBody': {
                ...body..remove('recurringSeries'),
                'transactions': [
                  for (final (index, row) in chunk.asNormalRows().rows.indexed)
                    if (!chunk.isSettled(index)) row,
                ],
              },
            }
          : {
              ...payload..remove('saveFailures'),
              'requestBody': bodyOf(chunk),
              'outcomes': settled,
              'skippedBefore': skippedIn(chunk),
            },
    );
    if (!held) return;
    ref.read(transactionsFeedRefreshSignalProvider.notifier).state++;
    _announceImportBatch(
      ref,
      AppMutationErrorEvent(
        id: mutation.clientMutationId,
        feature: pocketSaveRejectedFeature,
        code: reason,
      ),
    );
  }

  final notSavedReason = payload['reviewedToPersonal'] == true
      ? spaceAccessRevokedCode
      : importRowsNotSavedCode;
  final FunctionResponse response;
  try {
    response = await invokeWithSessionRecovery(
      auth: supabase.auth,
      ownerId: owner,
      checkSession: checkOwner,
      // A batch of rows may take longer than one change: its own limit.
      invoke: (accessToken) => QueuedRequestLimit(_importBatchTimeLimit)
          .run(
            () => supabase.functions.invoke(
              'save-transactions-batch',
              body: bodyOf(chunk),
              headers: accessToken == null
                  ? null
                  : {'Authorization': 'Bearer $accessToken'},
            ),
          )
          .timeout(_importBatchTimeLimit),
    );
  } on FunctionException catch (error, stackTrace) {
    final code = _mapValue(error.details)?['code'];
    if (isSavedNotAccessibleReply(error.status, code)) {
      _reportImportBatch(ref, mutation, chunk: chunk);
      throw NonRetryableLocalMutationException(
        savedNotAccessibleCode,
        originalError: error,
        originalStackTrace: stackTrace,
      );
    }
    if (!isClientRejection(error)) rethrow;
    if (code == importSeriesInvalidCode && chunk.hasSeries) {
      return sendAgain(chunk.asNormalRows());
    }
    if (code == importSeriesNoAccessCode ||
        isSpaceAccessSaveRefusal(error.status, code?.toString(), body)) {
      return holdRest(chunk, spaceAccessRevokedCode);
    }
    return holdRest(chunk, notSavedReason);
  }
  checkOwner();
  final reply = _mapValue(response.data);
  final (next, step) = chunk.read(reply);
  final saved = [
    if (reply?['results'] case final List results)
      for (final result in results)
        if (_mapValue(_mapValue(result)?['data']) case final row?
            when row['id'] is String && row['id'] != '')
          ExpenseEntry.fromJson(row),
  ];
  if (saved.isNotEmpty) {
    await database.upsertTransactions(saved);
    ref.read(transactionsFeedRefreshSignalProvider.notifier).state++;
    ref.read(dashboardRefreshSignalProvider.notifier).state++;
    ref.read(pocketsRefreshSignalProvider.notifier).state++;
    ref.read(widgetSyncVersionProvider.notifier).state++;
  }
  if (_hasEntries(reply?['recurringSeries'])) {
    unawaited(_pullImportedSeries(ref, owner));
  }
  switch (step) {
    case ImportChunkStep.resend:
      return sendAgain(next);
    case ImportChunkStep.retry when identical(next, chunk):
      throw StateError('Import batch was not acknowledged');
    case ImportChunkStep.retry:
      return sendAgain(
        next,
        retryAfter: DateTime.now().add(
          SyncCoordinator.retryDelayForAttempt(next.saveFailures),
        ),
      );
    case ImportChunkStep.noAccess:
      return holdRest(next, spaceAccessRevokedCode);
    case ImportChunkStep.done:
      // Refused rows stay stored until the user knows them.
      if (next.count(ImportRowOutcome.failed) > 0) {
        return holdRest(next, notSavedReason);
      }
      _reportImportBatch(ref, mutation, chunk: next);
      final skipped = skippedIn(next) - (payload['skippedBefore'] as int? ?? 0);
      if (skipped == 0) return;
      _announceImportBatch(
        ref,
        AppMutationErrorEvent(
          id: mutation.clientMutationId,
          feature: importDuplicatesSkippedFeature,
          ownerId: owner,
          message: '$skipped',
        ),
      );
  }
}

/// The series an import created or continued, and the stored payments it
/// linked, are not in the answer: they come with the next sync.
Future<void> _pullImportedSeries(Ref ref, String owner) async {
  try {
    final service = await ref.read(mobileSyncServiceProvider.future);
    // A pass already running may have read before this save.
    if (service.isSyncing) await service.sync(userId: owner);
    await service.sync(userId: owner);
    if (ref.read(authProvider).uid != owner) return;
    _publishRecurringMutationSurfaces(ref);
    ref.read(pocketsRefreshSignalProvider.notifier).state++;
  } catch (_) {
    // Offline: the next sync brings them.
  }
}

/// Rows the server saved itself (an import review) come the same way, also
/// when the page that asked for them is closed by then.
final serverSavedRowsPullProvider = Provider<Future<void> Function()>(
  (ref) => () async {
    try {
      await _pullImportedSeries(ref, ref.read(authProvider).uid);
    } catch (_) {
      // They are saved: a refresh that fails must not look like an error.
    }
  },
);

Future<Map<String, dynamic>> _invokeMutationFunction(
  String? functionName,
  Map<String, dynamic>? body, {
  String? aiCaptureId,
  String? accessToken,
  Duration? timeout,
  bool reviewedToPersonal = false,
}) async {
  final isAiCapture = aiCaptureId != null;
  if (functionName == null || functionName.isEmpty) {
    throw ArgumentError('Missing mutation function name');
  }
  if (body == null || body.isEmpty) {
    throw ArgumentError('Missing mutation payload for $functionName');
  }

  final isRecurringOccurrenceMutation = switch (functionName) {
    'confirm-recurring-occurrence' ||
    'save-recurring-occurrence-override' ||
    'skip-recurring-occurrence' ||
    'update-recurring-occurrence' ||
    'unconfirm-recurring-occurrence' ||
    'recurring-lifecycle' => true,
    _ => false,
  };
  final isKeyedCreate = isKeyedTransactionSave(functionName, body);
  Map<String, dynamic>? responseBody;
  try {
    if (isAiCapture) {
      logAiCaptureStage('save_request_$functionName', captureId: aiCaptureId);
    }
    final request = supabase.functions.invoke(
      functionName,
      body: body,
      headers: accessToken == null
          ? null
          : {'Authorization': 'Bearer $accessToken'},
    );
    // A lost response must not strand the shared drainer. Keyed saves can
    // safely retry even if the original request eventually commits.
    final limit = isKeyedCreate || functionName == 'recurring-lifecycle'
        ? const Duration(seconds: 60)
        : timeout;
    final response = await (limit == null ? request : request.timeout(limit));
    responseBody = _mapValue(response.data);
    if (isAiCapture) {
      logAiCaptureStage(
        'save_response',
        captureId: aiCaptureId,
        status: response.status,
        accepted: responseBody?['success'] == true,
      );
    }
  } on FunctionException catch (error, stackTrace) {
    if (isAiCapture) {
      logAiCaptureStage(
        'save_response',
        captureId: aiCaptureId,
        error: error,
        stackTrace: stackTrace,
      );
    }
    // The SDK throws for non-2xx responses before the domain code is checked.
    // Preserve retry semantics for auth, throttling, transport and server errors.
    final details = _mapValue(error.details);
    final code = details?['code']?.toString() ?? '';
    // The code (not the server's English text) lets the app explain it.
    if (_isProtectedSeriesDeleteError(functionName, code)) {
      throw NonRetryableLocalMutationException(
        recurringHasHistoryCode,
        originalError: error,
        originalStackTrace: stackTrace,
      );
    }
    // A settled expense or another member's expense the user may not manage:
    // final, so the queued write is cancelled and the row restored at once.
    final refusal = transactionWriteRefusalCode(
      functionName,
      error.status,
      code,
      reason: details?['reason']?.toString(),
    );
    if (refusal != null) {
      throw NonRetryableLocalMutationException(
        refusal,
        originalError: error,
        originalStackTrace: stackTrace,
      );
    }
    if ((isAiCapture || isKeyedCreate) &&
        isSavedNotAccessibleReply(error.status, code)) {
      throw NonRetryableLocalMutationException(
        savedNotAccessibleCode,
        originalError: error,
        originalStackTrace: stackTrace,
      );
    }
    if ((isAiCapture || isKeyedCreate) &&
        isSpaceAccessSaveRefusal(error.status, code, body)) {
      // The user left (or was removed from) the Space; nothing was saved.
      // Keep the draft for the user to save to Personal or discard: never
      // deleted, never filed as Personal on its own.
      throw const ManualReviewLocalMutationException(spaceAccessRevokedCode);
    }
    if ((isAiCapture || isKeyedCreate) &&
        isTerminalTransactionSaveRejection(error.status, details)) {
      final held = _heldSaveCode(code, body, reviewedToPersonal);
      if (held != null) throw ManualReviewLocalMutationException(held);
      throw NonRetryableLocalMutationException(
        details?['error']?.toString() ?? '$functionName failed',
        originalError: error,
        originalStackTrace: stackTrace,
      );
    }
    // A refused edit or delete is final: cancel it and restore the row now,
    // not after the durable-write retry budget runs out.
    if (const {'update-expense', 'delete-expense'}.contains(functionName) &&
        const {400, 403, 404}.contains(error.status) &&
        const {
          'VALIDATION_ERROR',
          'UNAUTHORIZED',
          'NOT_FOUND',
        }.contains(code)) {
      throw NonRetryableLocalMutationException(
        details?['error']?.toString() ?? 'Transaction edit rejected',
        originalError: error,
        originalStackTrace: stackTrace,
      );
    }
    if (!isRecurringOccurrenceMutation ||
        (error.status != 400 && error.status != 403) ||
        !_isTerminalRecurringOccurrenceCode(code)) {
      rethrow;
    }
    throw NonRetryableLocalMutationException(
      code == occurrenceNotConfirmedCode
          ? code
          : details?['error']?.toString() ?? '$functionName failed',
      originalError: error,
      originalStackTrace: stackTrace,
    );
  } catch (error, stackTrace) {
    if (isAiCapture) {
      logAiCaptureStage(
        'save_request',
        captureId: aiCaptureId,
        error: error,
        stackTrace: stackTrace,
      );
    }
    rethrow;
  }
  if (responseBody == null || responseBody['success'] != true) {
    final code = responseBody?['code']?.toString() ?? '';
    final status = responseBody?['status'];
    if (_isProtectedSeriesDeleteError(functionName, code)) {
      throw NonRetryableLocalMutationException(
        recurringHasHistoryCode,
        originalError: responseBody,
      );
    }
    if ((isAiCapture || isKeyedCreate) &&
        status is int &&
        isTerminalTransactionSaveRejection(status, responseBody)) {
      final held = _heldSaveCode(code, body, reviewedToPersonal);
      if (held != null) throw ManualReviewLocalMutationException(held);
      throw NonRetryableLocalMutationException(
        responseBody?['error']?.toString() ?? '$functionName failed',
        originalError: responseBody,
      );
    }
    if (isRecurringOccurrenceMutation &&
        _isTerminalRecurringOccurrenceCode(code)) {
      throw NonRetryableLocalMutationException(
        code == occurrenceNotConfirmedCode
            ? code
            : responseBody?['error']?.toString() ?? '$functionName failed',
        originalError: responseBody,
      );
    }
    // A multi-row delete whose every row was refused (not found or not
    // permitted) answers 200 with failedIds: final, like a refused single row.
    if (functionName == 'delete-expense' &&
        responseBody?['deletedCount'] == 0 &&
        responseBody?['failedIds'] is List) {
      throw NonRetryableLocalMutationException(
        responseBody?['error']?.toString() ?? 'Transaction delete refused',
        originalError: responseBody,
      );
    }
    throw Exception(
      responseBody?['error']?.toString() ?? '$functionName failed',
    );
  }
  return responseBody;
}

/// Why a finally refused create is held for the user to correct or discard;
/// null when it is removed.
String? _heldSaveCode(
  String code,
  Map<String, dynamic> body,
  bool reviewedToPersonal,
) {
  if (isPocketSaveRejectionCode(code)) return code;
  // The user chose Personal for a draft its Space refused: they still decide
  // what happens to it.
  if (reviewedToPersonal) return spaceAccessRevokedCode;
  // Saved once and deleted since, or a series: the entry form that corrects a
  // draft has no recurrence.
  if (code == 'TRANSACTION_DELETED' || body['isRecurring'] == true) return null;
  return saveRefusedCode;
}

/// Mobile 5.1.0 queued reminder completions with the receipt ID
/// 'reminder:<user and series occurrence key>:<micros>', 134 characters with
/// real IDs. recurring-lifecycle rejects every ID over the limit before
/// recording anything, so no such ID ever reached a receipt. A pending row of
/// that kind is sent under the current format, built from the row alone (its
/// series, slot and the original timestamp): every retry sends the same ID,
/// so a lost reply replays the recorded completion instead of conflicting
/// with it. IDs within the limit may already be on the server and are sent
/// unchanged; the row itself, including client_mutation_id, is not changed.
@visibleForTesting
Map<String, dynamic>? reminderCompletionWithinReceiptLimit(
  Map<String, dynamic>? body,
  LocalMutationOutboxData mutation,
) {
  final key = body?['idempotencyKey'];
  final recurringId = body?['recurringId'];
  final scheduledDate = body?['scheduledOccurrenceDate'];
  if (body == null ||
      body['operation'] != 'completeReminder' ||
      key is! String ||
      key.length <= recurringReminderRequestIdMaxLength ||
      recurringId is! String ||
      scheduledDate is! String) {
    return body;
  }
  final shortKey = recurringReminderRequestId(
    recurringId: recurringId,
    scheduledDate: scheduledDate,
    issuedAtMicros:
        int.tryParse(key.substring(key.lastIndexOf(':') + 1)) ??
        mutation.createdAt.microsecondsSinceEpoch,
  );
  return shortKey.length > recurringReminderRequestIdMaxLength
      ? body
      : {...body, 'idempotencyKey': shortKey};
}

bool _isTerminalRecurringOccurrenceCode(String code) =>
    code == 'VALIDATION_ERROR' ||
    (code.startsWith('OCCURRENCE_') && code != 'OCCURRENCE_FAILED');

bool _isProtectedSeriesDeleteError(String? functionName, String code) =>
    (functionName == 'delete-expense' ||
        functionName == 'delete-recurring-template') &&
    code == recurringHasHistoryCode;

Future<Map<String, dynamic>> _invokeRecurringOccurrenceConfirmation(
  Map<String, dynamic>? body, {
  String? functionName,
}) async {
  if (body == null || body.isEmpty) {
    throw ArgumentError('Missing recurring occurrence confirmation payload');
  }
  return _invokeMutationFunction(
    functionName ?? 'confirm-recurring-occurrence',
    body,
  );
}

final _legacyLocalCreateTimestamp = RegExp(
  r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}(?:\d{3})?$',
);

Future<Map<String, dynamic>?> _requestBodyWithQueuedReceipt(
  Map<String, dynamic>? requestBody,
  Map<String, dynamic> payload, {
  required void Function() checkOwner,
  required Duration timeout,
}) async {
  if (requestBody == null) return null;
  final localReceiptImagePath = payload['localReceiptImagePath']?.toString();
  if (localReceiptImagePath == null || localReceiptImagePath.isEmpty) {
    return requestBody;
  }
  if (requestBody['receiptImageUrl'] != null) return requestBody;

  final userId =
      requestBody['userId']?.toString() ?? payload['userId']?.toString();
  if (userId == null || userId.isEmpty) {
    throw ArgumentError('Missing userId for queued receipt upload');
  }
  final receiptUrl = await _uploadQueuedReceiptImage(
    localReceiptImagePath,
    userId,
    storageKey:
        payload['clientMutationId']?.toString() ??
        payload['idempotencyKey']?.toString() ??
        requestBody['idempotencyKey']?.toString(),
    checkOwner: checkOwner,
    timeout: timeout,
  );
  return <String, dynamic>{...requestBody, 'receiptImageUrl': receiptUrl};
}

// The feed parser has display defaults for partial reads. A save receipt must
// have enough canonical data to replace the durable local row without losing it.
bool _hasCanonicalLedgerFields(
  Map<String, dynamic> row,
  Object? owner,
  Map<String, dynamic>? request, {
  required Map<String, dynamic> response,
  required bool income,
  required bool replay,
}) {
  final cents = num.tryParse(row['amount_cents']?.toString() ?? '');
  final key = request?['idempotencyKey'];
  final type = row['type'];
  for (final source in [response, row]) {
    for (final field in ['idempotency_key', 'idempotencyKey']) {
      final echoedKey = source[field];
      if (echoedKey != null && echoedKey != key) return false;
    }
  }
  if (income
      ? type != 'income' && !(replay && type == 'expense')
      : type != null && type != 'expense' && !(replay && type == 'income')) {
    return false;
  }
  return row['user_id'] == owner &&
      cents != null &&
      cents.isFinite &&
      cents == cents.roundToDouble() &&
      row['currency'] is String &&
      (row['currency'] as String).trim().isNotEmpty &&
      DateTime.tryParse(row['date']?.toString() ?? '') != null &&
      DateTime.tryParse(row['created_at']?.toString() ?? '') != null;
}

bool isTerminalTransactionSaveRejection(
  int status,
  Map<String, dynamic>? body,
) {
  if (body?['success'] != false) return false;
  return switch (body?['code']) {
    'VALIDATION_ERROR' => status == 400 || status == 409 || status == 422,
    // An explicitly selected Pocket could not accept the expense; nothing
    // was saved (the database rolled the whole save back).
    final String code when isPocketSaveRejectionCode(code) => status == 409,
    'UNAUTHORIZED' => status == 403,
    'TRANSACTION_DELETED' => status == 410,
    // Historical ambiguous keys and unknown gateway errors are not evidence
    // that no ledger row was created.
    _ => false,
  };
}

Future<void> deleteQueuedReceiptIfUnused(
  MonekoDatabase database,
  LocalMutationOutboxData mutation,
  Map<String, dynamic> payload,
) async {
  final path = payload['localReceiptImagePath'];
  if (path is! String || path.isEmpty) {
    return;
  }
  if (await database.hasOtherPendingReceiptReference(
    path: path,
    clientMutationId: mutation.clientMutationId,
    expectedPayloadJson: mutation.payloadJson,
  )) {
    return;
  }
  await _deleteQueuedLocalFile(path);
}

Future<void> _deleteQueuedLocalFile(Object? path) async {
  final value = path?.toString().trim();
  if (value == null || value.isEmpty) return;

  try {
    final file = File(value);
    if (await file.exists()) {
      await file.delete();
    }
  } catch (_) {}
}

Future<String> _uploadQueuedReceiptImage(
  String localImagePath,
  String userId, {
  String? storageKey,
  required void Function() checkOwner,
  required Duration timeout,
}) async {
  final imageFile = File(localImagePath);
  // Unlike exists(), length distinguishes a missing path from other I/O errors.
  final compressedBytes = await (() async {
    await imageFile.length();
    return ImageCompressor.compressFile(
      imageFile,
      config: ImageCompressConfig.receipt,
    );
  })().timeout(timeout);
  if (!StorageConfig.isValidFileSize(compressedBytes.length)) {
    throw const UnusableImageException();
  }
  // Not the mutation's id or the time, which can be guessed. A retry gets the
  // same name and finds the file its earlier attempt uploaded.
  final fileName = StorageConfig.queuedReceiptFileName(
    storageKey,
    compressedBytes,
  );
  final path = 'receipts/$userId/$fileName';
  checkOwner();
  final bucket = supabase.storage.from('expense-receipts');
  final token = supabase.auth.currentSession?.accessToken;
  try {
    final response = await bucket
        .uploadBinary(
          path,
          compressedBytes,
          retryAttempts: 0,
          fileOptions: FileOptions(
            contentType: 'image/jpeg',
            cacheControl: '31536000',
            // expense-receipts has no UPDATE policy, so replacing an object is
            // refused. The path belongs to this owner and mutation.
            upsert: false,
            headers: token == null ? null : {'Authorization': 'Bearer $token'},
          ),
        )
        .timeout(timeout);
    if (response.isEmpty) throw StateError('Queued receipt upload failed');
  } on StorageException catch (error) {
    // Never overwrite an object a previous, ambiguously acknowledged create
    // may already reference. Only an explicit duplicate confirms it exists:
    // an earlier attempt of this mutation uploaded it, so reuse it. Only the
    // owner can write under receipts/<owner>/.
    if (error.error != 'Duplicate' && error.error != 'ResourceAlreadyExists') {
      rethrow;
    }
  }
  return bucket.getPublicUrl(path);
}

Map<String, dynamic>? _extractSavedEntryPayload(Map<String, dynamic> data) {
  final saved = data['data'] ?? data['expense'] ?? data['income'];
  if (saved is Map<String, dynamic>) return saved;
  if (saved is Map) return Map<String, dynamic>.from(saved);
  return null;
}

Map<String, dynamic>? _extractRecurringOccurrenceTransaction(
  Map<String, dynamic> response,
) {
  final data = _mapValue(response['data']);
  final transaction = _mapValue(data?['transaction']);
  if (transaction == null) return null;
  final splitGroupId = data?['split_group_id']?.toString().trim();
  return <String, dynamic>{
    ...transaction,
    if (splitGroupId != null && splitGroupId.isNotEmpty)
      'split_group_id': splitGroupId,
  };
}

Map<String, dynamic> _decodePayload(String payloadJson) {
  final decoded = jsonDecode(payloadJson);
  if (decoded is Map<String, dynamic>) return decoded;
  if (decoded is Map) return Map<String, dynamic>.from(decoded);
  throw const FormatException('Mutation payload is not a JSON object');
}

Map<String, dynamic>? _mapValue(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

Map<String, dynamic> _metadataFromPayload(Map<String, dynamic> payload) {
  return {
    if (payload['clientRecordId'] != null)
      'clientRecordId': payload['clientRecordId'],
    if (payload['clientMutationId'] != null)
      'clientMutationId': payload['clientMutationId'],
    if (payload['idempotencyKey'] != null)
      'idempotencyKey': payload['idempotencyKey'],
  };
}

Future<PocketMonthWriteResult> _savePocketsMonth(
  Map<String, dynamic> payload,
  LocalMutationOutboxData mutation,
  MonekoDatabase database,
) async {
  final userId = payload['userId']?.toString();
  final scope = payload['scope']?.toString() ?? 'personal';
  final householdId = payload['householdId']?.toString();
  final rawPeriodMonth = payload['periodMonth']?.toString();
  final currency = payload['currency']?.toString();
  final expectedRevision = (payload['expectedServerRevision'] as num?)?.toInt();
  final revision = payload['mutationRevision']?.toString();
  if (userId == null || userId.isEmpty) {
    throw ArgumentError('Missing userId for pockets sync');
  }
  if (rawPeriodMonth == null || rawPeriodMonth.isEmpty) {
    throw ArgumentError('Missing periodMonth for pockets sync');
  }
  final parsedPeriodMonth = DateTime.tryParse(rawPeriodMonth);
  if (parsedPeriodMonth == null) {
    throw ArgumentError('Invalid periodMonth for pockets sync');
  }
  if (currency == null || currency.isEmpty) {
    throw ArgumentError('Missing currency for pockets sync');
  }
  if (revision == null || revision.isEmpty || expectedRevision == null) {
    throw const ManualReviewLocalMutationException(
      'This saved Pocket plan needs a fresh server read before reapplying.',
    );
  }
  if (isMixedCurrencyPocketSnapshot(payload)) {
    // Its total can't be sent, its Pocket changes can: the review applies them
    // to this currency's own plan.
    throw ManualReviewLocalMutationException(
      pocketMonthReviewError(const PocketMonthRevisionUnavailable()),
    );
  }
  final periodMonth = DateTime(
    parsedPeriodMonth.year,
    parsedPeriodMonth.month,
    1,
  ).toIso8601String().substring(0, 10);
  try {
    final result = await savePocketMonthSnapshot(
      userId: userId,
      scope: scope,
      householdId: householdId,
      periodMonth: periodMonth,
      currency: currency,
      expectedRevision: expectedRevision,
      mutationId: '${mutation.clientMutationId}:$revision',
      snapshot: withoutUnknownPocketCategories(payload),
    );
    await reconcilePocketsMonthWriteResult(
      database: database,
      completed: mutation,
      result: result,
    );
    return result;
  } on PocketMonthWriteRejected catch (error) {
    throw NonRetryableLocalMutationException(error.toString());
  } on PocketMonthRevisionConflict catch (error) {
    throw ManualReviewLocalMutationException(pocketMonthReviewError(error));
  } on PocketMonthRevisionUnavailable catch (error) {
    throw ManualReviewLocalMutationException(pocketMonthReviewError(error));
  } on PocketMonthRevisionResponseError catch (error) {
    // The server may have applied the idempotent snapshot before returning an
    // incomplete acknowledgement. Stop automatic replay and reconcile from a
    // fresh Pocket read instead of reporting success or rolling back blindly.
    throw ManualReviewLocalMutationException(pocketMonthReviewError(error));
  }
}

/// A Pocket change goes to the database, which answers a request that carries
/// no session as it answers a stranger: permission denied, the same reply as
/// a real refusal. Without a session that reply says nothing about the
/// change, so it waits for one like every other change.
Future<T> _refusedOnlyWithSession<T>(Future<T> Function() send) async {
  try {
    return await send();
  } on NonRetryableLocalMutationException {
    if (supabase.auth.currentSession != null) rethrow;
    throw const SessionUnavailableLocalMutationException(
      'Refused without a session',
    );
  }
}

Future<void> _assignPocketCategory(Map<String, dynamic> payload) async {
  final pocketId = payload['pocketId']?.toString();
  final category = payload['category']?.toString().trim().toLowerCase();
  if (pocketId == null || pocketId.isEmpty) {
    throw ArgumentError('Missing pocketId for pocket category sync');
  }
  if (category == null || category.isEmpty) {
    throw ArgumentError('Missing category for pocket category sync');
  }
  await supabase.from('envelope_category_links').upsert({
    'envelope_id': pocketId,
    'category': category,
    'created_at': DateTime.now().toUtc().toIso8601String(),
  }, onConflict: 'envelope_id,category');
}

/// Creates a shared budget. Builds that could create one queued it; it never
/// replaces another budget of that currency and period.
Future<void> _saveSharedBudget(Map<String, dynamic> payload) async {
  final householdId = payload['householdId']?.toString();
  final name = payload['name']?.toString();
  final period = payload['period']?.toString();
  final currency = payload['currency']?.toString();
  final amountCents = (payload['amountCents'] as num?)?.toInt();
  if (householdId == null || householdId.isEmpty) {
    throw ArgumentError('Missing householdId for shared budget sync');
  }
  if (name == null || name.isEmpty) {
    throw ArgumentError('Missing name for shared budget sync');
  }
  if (period == null || period.isEmpty) {
    throw ArgumentError('Missing period for shared budget sync');
  }
  if (currency == null || currency.isEmpty) {
    throw ArgumentError('Missing currency for shared budget sync');
  }
  if (amountCents == null) {
    throw ArgumentError('Missing amountCents for shared budget sync');
  }

  final budgetType = payload['budgetType']?.toString() ?? 'household';
  final currentUserId = supabase.auth.currentUser?.id;
  final actorUserId = payload['userId']?.toString();
  if (actorUserId != null && actorUserId != currentUserId) {
    throw const DeferredLocalMutationException();
  }
  if (budgetType == 'personal' && currentUserId == null) {
    throw StateError('A signed-in user is required to sync a personal budget');
  }
  final scopeFilters = sharedBudgetIdentityFilters(
    householdId: householdId,
    budgetType: budgetType,
    userId: currentUserId,
  );
  final existingQuery = supabase.from('shared_budgets').select();
  var scopedQuery = existingQuery;
  for (final entry in scopeFilters.entries) {
    scopedQuery = scopedQuery.eq(entry.key, entry.value);
  }
  final existing = await scopedQuery
      .eq('currency', currency)
      .eq('period', period)
      .eq('is_active', true)
      .maybeSingle();

  final values = <String, dynamic>{
    'name': name,
    'amount_cents': amountCents,
    'warn_threshold': (payload['warnThreshold'] as num?)?.toDouble() ?? 0.8,
    'alert_threshold': (payload['alertThreshold'] as num?)?.toDouble() ?? 1.0,
    'count_split_portion_only': payload['countSplitPortionOnly'] == true,
  };

  if (existing != null) {
    // This very budget: an earlier attempt saved it, but its reply was lost.
    // The database rounds thresholds to two decimals.
    final isSaved = values.entries.every((entry) {
      final stored = existing[entry.key];
      final value = entry.value;
      return stored is num && value is num
          ? (stored - value).abs() < 0.006
          : stored == value;
    });
    if (isSaved) return;
    throw const NonRetryableLocalMutationException(sharedBudgetExistsCode);
  }

  try {
    await supabase.from('shared_budgets').insert({
      'household_id': householdId,
      'period': period,
      'currency': currency,
      'budget_type': budgetType,
      if (budgetType == 'personal') 'user_id': currentUserId,
      'is_active': true,
      ...values,
    });
  } on PostgrestException catch (error, stackTrace) {
    if (error.code != sharedBudgetNotPermittedCode) rethrow;
    throw NonRetryableLocalMutationException(
      sharedBudgetNotPermittedCode,
      originalError: error,
      originalStackTrace: stackTrace,
    );
  }
}
