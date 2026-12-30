import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/core.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/models/transaction_update_projection.dart';
import 'package:moneko/features/home/presentation/state/ai_quick_log.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_user_context_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/entry_refresh.dart';
import 'package:moneko/features/home/presentation/state/transaction_edit_state.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/utils/transaction_edit_intent.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/cached_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:moneko/features/households/presentation/utils/household_member_permissions.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_payment_deletion.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final RegExp _serverExpenseIdPattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

const Duration _transactionWriteRequestTimeout = Duration(seconds: 30);
const Duration _localCommitReconciliationTimeout = Duration(seconds: 5);

enum TransactionEditResult { queued, saved, failed }

/// Manages transaction editing with optimistic UI updates and automatic rollback on error
class TransactionEditNotifier extends StateNotifier<TransactionEditState> {
  final Ref ref;

  TransactionEditNotifier(this.ref) : super(const TransactionEditState());

  String _normalizeCategoryValue(dynamic value) {
    return value?.toString().trim().toLowerCase() ?? '';
  }

  /// True when an entry is another member's Space expense the user may not
  /// manage (only its creator, the Space owner or an admin may). Nothing is
  /// changed locally; an unknown role is left to the server.
  bool _refusesSpaceManagement(Iterable<ExpenseEntry> entries) {
    final userId = ref.read(authProvider).uid;
    for (final entry in entries) {
      final householdId = entry.householdId?.trim();
      if (householdId == null ||
          householdId.isEmpty ||
          entry.userId == null ||
          entry.userId == userId) {
        continue;
      }
      final allowed = canManageSpaceTransaction(
        currentUserId: userId,
        transactionUserId: entry.userId,
        householdId: householdId,
        members: ref.read(householdMembersProvider(householdId)).valueOrNull,
      );
      if (allowed == false) return true;
    }
    return false;
  }

  String get _spaceRoleRequiredMessage =>
      ErrorHandler.transactionWriteRefusalMessage(spaceRoleRequiredCode)!;

  /// Update an expense field with optimistic UI update
  /// Distinguishes durable local acceptance from a confirmed server save.
  Future<TransactionEditResult> updateExpense(
    String expenseId,
    Map<String, dynamic> updates, {
    Map<String, dynamic>? extraBody,
    ExpenseEntry? originalExpense,
    String? optimisticMerchantDomain,
  }) async {
    if (originalExpense != null && _refusesSpaceManagement([originalExpense])) {
      state = state.copyWith(
        isLoading: false,
        error: _spaceRoleRequiredMessage,
      );
      return TransactionEditResult.failed;
    }
    // Nothing to change: update-expense refuses an empty edit, so saving
    // it is a success without a request.
    if (isNoOpTransactionEdit(updates: updates, extraBody: extraBody)) {
      return TransactionEditResult.saved;
    }
    state = state.copyWith(
      isLoading: true,
      editingExpenseId: expenseId,
      clearError: true,
    );

    final mutationMetadata = buildTransactionMutationMetadataForRecord(
      clientRecordId: expenseId,
      operation: 'update_transaction',
    );
    final user = ref.read(authProvider);
    ExpenseEntry? optimisticExpense;
    ExpenseEntry? originalForRollback;
    ExpenseEntry? pendingOriginalExpense;
    MonekoDatabase? localDatabase;
    ExpenseEntry? durableOriginalExpense;
    var wroteLocalUpdate = false;
    var backendCommitted = false;

    try {
      try {
        final database = await ref.read(localDatabaseProvider.future);
        localDatabase = database;
        durableOriginalExpense = await database
            .getTransactionByIdOrClientRecordId(expenseId);
      } catch (error) {
        localDatabase = null;
      }
      final effectiveExpenseId = durableOriginalExpense?.id ?? expenseId;
      // ═══════════════════════════════════════════════════════════════
      // STEP 1: Try optimistic UI update (if the expense is known locally)
      // ═══════════════════════════════════════════════════════════════
      // Optimistic updates make the UI feel instant by updating immediately
      // before waiting for the backend. The row comes from SQLite (read
      // above). The analytics pending list is the fallback for a personal
      // row this device has not stored yet.
      //
      // The optimistic update is optional: it is skipped if the row is not
      // found anywhere.
      // ═══════════════════════════════════════════════════════════════
      final pendingExpenses = ref.read(analyticsProvider).pendingExpenses;

      final originalExpenseIndex = pendingExpenses.indexWhere(
        (e) => e.id == expenseId || e.id == effectiveExpenseId,
      );
      pendingOriginalExpense = originalExpenseIndex == -1
          ? null
          : pendingExpenses[originalExpenseIndex];
      final cachedOriginalExpense = pendingOriginalExpense ?? originalExpense;

      // If expense found in local cache, apply optimistic update
      final providerOriginalExpense =
          cachedOriginalExpense ?? durableOriginalExpense;
      if (providerOriginalExpense != null) {
        // 2. Create optimistic update (what the UI will show immediately)
        final storageOriginal =
            durableOriginalExpense ?? providerOriginalExpense;
        optimisticExpense = applyTransactionUpdate(
          storageOriginal,
          updates,
          optimisticMerchantDomain: optimisticMerchantDomain,
        );
        originalForRollback = storageOriginal;

        // 3. Update UI immediately (optimistic)
        state = state.copyWith(optimisticUpdate: optimisticExpense);
        ref
            .read(transactionsFeedEditedEntryProvider.notifier)
            .state = TransactionsFeedEditedEntry(
          entry: optimisticExpense,
          replacingIds: {
            expenseId,
            providerOriginalExpense.id,
            optimisticExpense.id,
          },
        );
        _applyOptimisticUpdateToProvider(
          optimisticExpense,
          originalExpense: providerOriginalExpense,
        );
        if (localDatabase != null) {
          await localDatabase.writeOptimisticTransactionUpdate(
            originalEntry: storageOriginal,
            updatedEntry: optimisticExpense,
            displayedEntry: originalExpense,
            clientMutationId: mutationMetadata.clientMutationId,
            payload: {
              ...mutationMetadata.toRequestJson(),
              'userId': user.uid,
              'expenseId': effectiveExpenseId,
              'updates': updates,
              if (optimisticMerchantDomain != null)
                'optimisticMerchantDomain': optimisticMerchantDomain,
              if (extraBody != null && extraBody.isNotEmpty)
                'extraBody': extraBody,
            },
          );
          wroteLocalUpdate = true;
        } else {
          localDatabase = await _writeOptimisticUpdateToLocalStore(
            originalEntry: storageOriginal,
            updatedEntry: optimisticExpense,
            displayedEntry: originalExpense,
            mutationMetadata: mutationMetadata,
            payload: {
              ...mutationMetadata.toRequestJson(),
              'userId': user.uid,
              'expenseId': effectiveExpenseId,
              'updates': updates,
              if (optimisticMerchantDomain != null)
                'optimisticMerchantDomain': optimisticMerchantDomain,
              if (extraBody != null && extraBody.isNotEmpty)
                'extraBody': extraBody,
            },
          );
          wroteLocalUpdate = localDatabase != null;
        }
        if (localDatabase != null) _announceUnsentChange();
      }

      if (wroteLocalUpdate && localDatabase != null) {
        unawaited(
          drainMobileOutbox(ref).catchError((Object error) {
            return 0;
          }),
        );
        state = state.copyWith(
          isLoading: false,
          clearOptimisticUpdate: true,
          clearError: true,
        );
        return TransactionEditResult.queued;
      }

      // ═══════════════════════════════════════════════════════════════
      // STEP 2: Call backend API (works for ALL expense types)
      // ═══════════════════════════════════════════════════════════════
      // The backend update works for both personal and household expenses.
      // We continue regardless of whether optimistic update was applied.
      // ═══════════════════════════════════════════════════════════════
      final supabaseClient = ref.read(transactionEditSupabaseClientProvider);

      final requestBody = <String, dynamic>{
        ...mutationMetadata.toRequestJson(),
        'userId': user.uid,
        'expenseId': expenseId,
        'updates': updates,
        // Used by the edge function to validate calendar dates against the
        // caller's local "today" instead of server UTC.
        'clientTimezoneOffsetMinutes': DateTime.now().timeZoneOffset.inMinutes,
      };

      if (extraBody != null && extraBody.isNotEmpty) {
        requestBody.addAll(extraBody);
      }

      final response = await supabaseClient.functions
          .invoke('update-expense', body: requestBody)
          .timeout(_transactionWriteRequestTimeout);

      // Check response
      if (response.data == null) {
        throw Exception('No response from server');
      }

      final responseData = _responseMap(response.data);
      if (responseData == null) {
        throw Exception('Invalid response from server');
      }

      if (responseData['success'] != true) {
        final errorMessage =
            responseData['error'] as String? ?? 'Update failed';
        final errorCode = responseData['code'] as String? ?? 'UNKNOWN_ERROR';
        throw Exception('$errorCode: $errorMessage');
      }
      backendCommitted = true;

      if (updates.containsKey('category')) {
        final requestedCategory = _normalizeCategoryValue(updates['category']);
        final responseCategory = _normalizeCategoryValue(
          (responseData['data'] as Map<String, dynamic>?)?['category'],
        );

        if (requestedCategory.isNotEmpty &&
            responseCategory != requestedCategory) {
          try {
            await supabaseClient.functions
                .invoke(
                  'update-expense',
                  body: {
                    'userId': user.uid,
                    'expenseId': expenseId,
                    'updates': {
                      'category': requestedCategory,
                      if (updates.containsKey('category_icon_key'))
                        'category_icon_key': updates['category_icon_key'],
                    },
                    if (extraBody?['confirmCategoryPreference'] == true)
                      'confirmCategoryPreference': true,
                    'clientTimezoneOffsetMinutes':
                        DateTime.now().timeZoneOffset.inMinutes,
                  },
                )
                .timeout(_transactionWriteRequestTimeout);
          } catch (retryError) {}
        }
      }

      final responseExpense = _expenseFromResponseData(
        responseData['data'],
        fallback: optimisticExpense,
      );
      final responsePreservingUpdates = <String, dynamic>{
        if (updates.containsKey('merchant')) 'merchant': updates['merchant'],
        if (updates.containsKey('raw_text')) 'raw_text': updates['raw_text'],
        if (updates.containsKey('receipt_image_url'))
          'receipt_image_url': updates['receipt_image_url'],
      };
      final confirmedExpense = responseExpense == null
          ? optimisticExpense
          : responsePreservingUpdates.isEmpty
          ? responseExpense
          : applyTransactionUpdate(responseExpense, responsePreservingUpdates);
      final affectedHouseholdIds = <String>{
        if (originalExpense?.householdId?.trim().isNotEmpty == true)
          originalExpense!.householdId!.trim(),
        if (originalForRollback?.householdId?.trim().isNotEmpty == true)
          originalForRollback!.householdId!.trim(),
        if (optimisticExpense?.householdId?.trim().isNotEmpty == true)
          optimisticExpense!.householdId!.trim(),
        if (confirmedExpense?.householdId?.trim().isNotEmpty == true)
          confirmedExpense!.householdId!.trim(),
      };

      // The backend response is authoritative. Apply it before doing any broad
      // refresh so a slow analytics reload cannot keep the save dialog open or
      // temporarily replace the edited row with stale data.
      final mutationStillOwnsEntry =
          localDatabase == null ||
          await localDatabase.transactionMutationStillOwnsEntry(
            entryId: expenseId,
            clientMutationId: mutationMetadata.clientMutationId,
          );
      if (confirmedExpense != null && mutationStillOwnsEntry) {
        final rollbackSource =
            originalForRollback ?? originalExpense ?? confirmedExpense;
        ref.read(transactionsFeedEditedEntryProvider.notifier).state =
            TransactionsFeedEditedEntry(entry: confirmedExpense);
        _applyOptimisticUpdateToProvider(
          confirmedExpense,
          originalExpense: rollbackSource,
        );
      }

      // Reconcile the durable outbox promptly, but never leave the user behind
      // a blocking dialog indefinitely if device storage is unhealthy. The
      // mutation is idempotent and remains safely retryable if reconciliation
      // cannot finish within this small bound.
      if (localDatabase != null) {
        try {
          final reconciliation = confirmedExpense != null
              ? localDatabase.markOptimisticTransactionUpdateSynced(
                  entry: confirmedExpense,
                  clientMutationId: mutationMetadata.clientMutationId,
                )
              : localDatabase.markMutationSynced(
                  mutationMetadata.clientMutationId,
                );
          await reconciliation.timeout(_localCommitReconciliationTimeout);
        } catch (error) {}
      }

      // Notify derived local-first consumers immediately. The edited-entry
      // overlay already refreshes the transaction feed; the dashboard signal
      // propagates the same committed row to pockets and summary surfaces.
      ref.read(dashboardRefreshSignalProvider.notifier).state += 1;

      state = state.copyWith(
        isLoading: false,
        clearOptimisticUpdate: true,
        clearError: true,
      );

      // A single-row edit must not wait for the profile reload or household
      // cache maintenance. The confirmed row above is already visible and
      // durable; broad reconciliation is best-effort background maintenance.
      unawaited(
        _refreshAfterCommittedUpdate(
          userId: user.uid,
          affectedHouseholdIds: affectedHouseholdIds,
        ),
      );

      return TransactionEditResult.saved;
    } catch (e) {
      // 6. Error: Rollback optimistic update
      if (backendCommitted) {
        try {
          if (optimisticExpense != null) {
            ref.read(transactionsFeedEditedEntryProvider.notifier).state =
                TransactionsFeedEditedEntry(entry: optimisticExpense);
          }
          ref.read(walletActionsProvider).refreshAccountData();
        } catch (refreshError) {}
        state = state.copyWith(
          isLoading: false,
          clearOptimisticUpdate: true,
          clearError: true,
        );
        return TransactionEditResult.saved;
      }

      if (wroteLocalUpdate && _shouldKeepQueuedLocalMutation(e)) {
        ref.read(walletActionsProvider).refreshAccountData();
        state = state.copyWith(
          isLoading: false,
          clearOptimisticUpdate: true,
          clearError: true,
        );
        return TransactionEditResult.queued;
      }

      try {
        if (localDatabase != null && originalForRollback != null) {
          await localDatabase.rollbackOptimisticTransactionUpdate(
            originalEntry: originalForRollback,
            clientMutationId: mutationMetadata.clientMutationId,
            error: e,
          );
          ref.read(transactionsFeedEditedEntryProvider.notifier).state =
              TransactionsFeedEditedEntry(entry: originalForRollback);
        }

        final originalHouseholdId = (originalForRollback ?? originalExpense)
            ?.householdId
            ?.trim();
        if (originalHouseholdId != null && originalHouseholdId.isNotEmpty) {
          ref
              .read(householdOptimisticExpensesProvider.notifier)
              .removeExpense(originalHouseholdId, expenseId);
        }

        final shownExpense = ref
            .read(analyticsProvider)
            .pendingExpenses
            .where((exp) => exp.id == expenseId)
            .firstOrNull;

        if (shownExpense != null) {
          // Put the pending list back as it was before this edit: the row
          // it held, or no row. A newer edit of the same row has replaced
          // ours there and is left alone.
          if (identical(shownExpense, optimisticExpense)) {
            _putPendingRow({shownExpense.id}, pendingOriginalExpense);
          }
          final user = ref.read(authProvider);
          await ref.read(analyticsProvider.notifier).loadData(user.uid);
          ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
        }
      } catch (rollbackError) {}

      try {
        final rollbackEntry = originalForRollback ?? originalExpense;
        if (rollbackEntry != null) {
          ref.read(transactionsFeedEditedEntryProvider.notifier).state =
              TransactionsFeedEditedEntry(entry: rollbackEntry);
          await _refreshAfterLocalTransactionMutation(user.uid);
        }
      } catch (refreshError) {}

      state = state.copyWith(
        isLoading: false,
        error: _formatErrorMessage(e),
        clearOptimisticUpdate: true,
      );

      return TransactionEditResult.failed;
    }
  }

  Future<bool> deleteExpensesOptimistically(List<ExpenseEntry> expenses) async {
    final shown = expenses
        .where((entry) => entry.id.trim().isNotEmpty)
        .toList(growable: false);
    final targets = await _underStoredIds(shown);
    if (targets.isEmpty) return false;
    if (_refusesSpaceManagement(targets)) {
      state = state.copyWith(error: _spaceRoleRequiredMessage);
      return false;
    }
    // What was shown under a local ID that is now stored leaves with it.
    _removeLocalOptimisticTransactionsFromProviders(
      shown.where((entry) => !targets.contains(entry)).toList(growable: false),
    );

    final user = ref.read(authProvider);
    final serverTargets = targets
        .where((entry) => _isServerBackedExpenseId(entry.id))
        .toList(growable: false);
    final localTargets = targets
        .where((entry) => !_isServerBackedExpenseId(entry.id))
        .toList(growable: false);

    if (localTargets.isNotEmpty) {
      final cancelledLocalCreates = await _cancelQueuedLocalCreateTransactions(
        localTargets,
      );
      if (!cancelledLocalCreates) {
        final mutationMetadata = buildTransactionMutationMetadataForRecord(
          clientRecordId: localTargets.map((entry) => entry.id).join('_'),
          operation: 'delete_transaction',
        );
        final recurringPayments = await RecurringPaymentDeletion.of(
          ref,
          localTargets,
          userId: user.uid,
        );
        final database = await _writeOptimisticDeleteToLocalStore(
          entries: localTargets,
          mutationMetadata: mutationMetadata,
          payload: {
            ...mutationMetadata.toRequestJson(),
            'userId': user.uid,
            'expenseIds': localTargets.map((entry) => entry.id).join(','),
            ...recurringPayments.payloadFields,
          },
        );
        if (database == null) {
          state = state.copyWith(
            error: 'Unable to delete the pending transaction locally.',
          );
          return false;
        }
        recurringPayments.show(ref, mutationMetadata.clientMutationId);
      }

      _removeLocalOptimisticTransactionsFromProviders(localTargets);
      await _refreshAfterLocalTransactionMutation(user.uid);
      state = state.copyWith(clearError: true);

      if (serverTargets.isEmpty) {
        return true;
      }
    }

    final ids = serverTargets.map((entry) => entry.id).toList(growable: false);
    final mutationMetadata = buildTransactionMutationMetadataForRecord(
      clientRecordId: ids.join('_'),
      operation: 'delete_transaction',
    );
    final recurringPayments = await RecurringPaymentDeletion.of(
      ref,
      serverTargets,
      userId: user.uid,
    );
    MonekoDatabase? localDatabase;
    var backendCommitted = false;
    var removedPendingExpenses = const <ExpenseEntry>[];

    try {
      removedPendingExpenses = _applyOptimisticDeleteToProviders(serverTargets);
      localDatabase = await _writeOptimisticDeleteToLocalStore(
        entries: serverTargets,
        mutationMetadata: mutationMetadata,
        payload: {
          ...mutationMetadata.toRequestJson(),
          'userId': user.uid,
          'expenseIds': ids.join(','),
          ...recurringPayments.payloadFields,
        },
      );
      if (localDatabase != null) {
        recurringPayments.show(ref, mutationMetadata.clientMutationId);
        _announceUnsentChange();
      } else {
        await _refreshAfterLocalTransactionMutation(user.uid);
      }
      if (localDatabase != null &&
          await localDatabase.deleteWaitsForFutureAmountEdit(
            mutationMetadata.clientMutationId,
          )) {
        // Queued behind an edit that also changes future amounts.
        unawaited(drainMobileOutbox(ref));
        state = state.copyWith(clearError: true);
        return true;
      }

      final response = await ref
          .read(transactionEditSupabaseClientProvider)
          .functions
          .invoke(
            'delete-expense',
            body: {
              ...mutationMetadata.toRequestJson(),
              'userId': user.uid,
              'expenseIds': ids.join(','),
            },
          )
          .timeout(_transactionWriteRequestTimeout);

      final payload = _responseMap(response.data);
      if (payload == null || payload['success'] != true) {
        final message = (payload?['error'] as String?) ?? 'Delete failed';
        final failedCount = payload?['failedCount'] as int?;
        if (failedCount != null && failedCount > 0) {
          throw Exception(message);
        }
        throw Exception(message);
      }
      backendCommitted = true;
      final affectedHouseholdIds = serverTargets
          .map((entry) => entry.householdId?.trim())
          .whereType<String>()
          .where((householdId) => householdId.isNotEmpty)
          .toSet();
      await Future.wait(
        affectedHouseholdIds.map((householdId) async {
          try {
            await clearHouseholdTransactionPersistentCacheForHousehold(
              householdId,
            );
          } catch (error) {}
        }),
      );

      if (localDatabase != null) {
        final droppedEdits = await localDatabase
            .markOptimisticTransactionDeleteSynced(
              clientMutationId: mutationMetadata.clientMutationId,
            );
        RecurringPaymentDeletion.confirmed(
          ref,
          mutationMetadata.clientMutationId,
          droppedEdits: droppedEdits,
        );
        // Changes of the slot queued since waited for this delete.
        if (!recurringPayments.isEmpty) unawaited(drainMobileOutbox(ref));
      }

      await _refreshAfterTransactionMutation(
        user.uid,
        isRecurring:
            !recurringPayments.isEmpty || concernsRecurring(serverTargets),
      );
      _clearOptimisticDeletedIds(serverTargets);
      state = state.copyWith(clearError: true);
      return true;
    } catch (e) {
      if (backendCommitted) {
        // The remote delete is authoritative at this point. Leaving the
        // in-memory tombstone behind would make settlement preflight treat a
        // completed delete as permanently pending for this process lifetime.
        _clearOptimisticDeletedIds(serverTargets);
        try {
          await _refreshAfterLocalTransactionMutation(user.uid);
        } catch (refreshError) {}
        state = state.copyWith(clearError: true);
        return true;
      }

      if (localDatabase != null && _shouldKeepQueuedLocalMutation(e)) {
        await _refreshAfterLocalTransactionMutation(user.uid);
        state = state.copyWith(clearError: true);
        return true;
      }

      if (localDatabase != null) {
        await localDatabase.rollbackOptimisticTransactionDelete(
          entries: serverTargets,
          clientMutationId: mutationMetadata.clientMutationId,
          error: e,
        );
        RecurringPaymentDeletion.refused(
          ref,
          mutationMetadata.clientMutationId,
        );
        // The restored copy is checked against the server, as for a refused
        // queued delete: a row it no longer has ("not found") must not come
        // back until a restart, and a row changed elsewhere shows its values.
        await reconcileRefusedTransactionEdits(
          ref,
          localDatabase,
          ownerId: user.uid,
          ids: ids,
        );
      }

      // Only rows the check kept come back, with their current values; a row
      // the server no longer has must not return through an in-memory overlay.
      var restoredTargets = serverTargets;
      var restoredPending = removedPendingExpenses;
      if (localDatabase != null) {
        final kept = <ExpenseEntry>[];
        for (final entry in serverTargets) {
          final row = await localDatabase.getTransactionByIdOrClientRecordId(
            entry.id,
          );
          if (row != null) kept.add(row);
        }
        final keptIds = {for (final entry in kept) entry.id};
        final dropped = serverTargets
            .where((entry) => !keptIds.contains(entry.id))
            .toList(growable: false);
        restoredTargets = kept;
        restoredPending = removedPendingExpenses
            .where((entry) => keptIds.contains(entry.id))
            .toList(growable: false);
        for (final householdId in _entriesByHousehold(dropped).keys) {
          try {
            await clearHouseholdTransactionPersistentCacheForHousehold(
              householdId,
            );
          } catch (error) {}
        }
        _clearOptimisticDeletedIds(dropped);
      }

      _rollbackOptimisticDeleteToProviders(
        restoredTargets,
        removedPendingExpenses: restoredPending,
      );
      await _refreshAfterLocalTransactionMutation(user.uid);
      state = state.copyWith(
        error: ErrorHandler.getUserFriendlyMessage(
          e,
          context: BackendErrorContext.deleteExpense,
        ),
      );
      return false;
    }
  }

  bool _isServerBackedExpenseId(String id) {
    return _serverExpenseIdPattern.hasMatch(id.trim());
  }

  /// A screen opened before an entry's save was stored still names it by the
  /// ID this device gave it. Once the save is stored, the stored entry is the
  /// one to delete, like any stored entry.
  Future<List<ExpenseEntry>> _underStoredIds(List<ExpenseEntry> entries) async {
    if (entries.every((entry) => _isServerBackedExpenseId(entry.id))) {
      return entries;
    }
    final byId = <String, ExpenseEntry>{};
    try {
      final database = await ref.read(localDatabaseProvider.future);
      for (final entry in entries) {
        final stored = _isServerBackedExpenseId(entry.id)
            ? null
            : await database.getTransactionByIdOrClientRecordId(entry.id);
        final target = stored != null && _isServerBackedExpenseId(stored.id)
            ? stored
            : entry;
        byId[target.id] = target;
      }
    } catch (error) {
      return entries;
    }
    return byId.values.toList(growable: false);
  }

  Future<bool> _cancelQueuedLocalCreateTransactions(
    List<ExpenseEntry> entries,
  ) async {
    try {
      final database = await ref.read(localDatabaseProvider.future);
      final cancelled = await database.cancelQueuedOptimisticTransactions(
        transactionIds: entries.map((entry) => entry.id),
        error: 'Deleted before sync completed',
      );
      // The queue deletes what the server may have stored of them.
      if (cancelled) unawaited(drainMobileOutbox(ref).catchError((_) => 0));
      return cancelled;
    } catch (error) {
      return false;
    }
  }

  Future<MonekoDatabase?> _writeOptimisticUpdateToLocalStore({
    required ExpenseEntry originalEntry,
    required ExpenseEntry updatedEntry,
    required TransactionMutationMetadata mutationMetadata,
    required Map<String, dynamic> payload,
    ExpenseEntry? displayedEntry,
  }) async {
    try {
      final database = await ref.read(localDatabaseProvider.future);
      await database.writeOptimisticTransactionUpdate(
        originalEntry: originalEntry,
        updatedEntry: updatedEntry,
        displayedEntry: displayedEntry,
        clientMutationId: mutationMetadata.clientMutationId,
        payload: payload,
      );
      return database;
    } catch (error) {
      return null;
    }
  }

  Future<MonekoDatabase?> _writeOptimisticDeleteToLocalStore({
    required List<ExpenseEntry> entries,
    required TransactionMutationMetadata mutationMetadata,
    required Map<String, dynamic> payload,
  }) async {
    try {
      final database = await ref.read(localDatabaseProvider.future);
      await database.writeOptimisticTransactionDelete(
        entries: entries,
        clientMutationId: mutationMetadata.clientMutationId,
        payload: payload,
        actingUserId: ref.read(authProvider).uid,
      );
      return database;
    } catch (error) {
      return null;
    }
  }

  ExpenseEntry? _expenseFromResponseData(
    Object? data, {
    required ExpenseEntry? fallback,
  }) {
    ExpenseEntry fallbackWith(Map<String, dynamic> updates) {
      return fallback == null
          ? ExpenseEntry.fromJson(updates)
          : applyTransactionUpdate(fallback, updates);
    }

    if (data is Map<String, dynamic>) {
      if (!data.containsKey('id') || data['id'] == null) {
        return fallbackWith(data);
      }
      return ExpenseEntry.fromJson(data);
    }
    if (data is Map) {
      final updates = Map<String, dynamic>.from(data);
      if (!updates.containsKey('id') || updates['id'] == null) {
        return fallbackWith(updates);
      }
      return ExpenseEntry.fromJson(updates);
    }
    return fallback;
  }

  Map<String, dynamic>? _responseMap(Object? data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    return null;
  }

  Future<void> _refreshAfterCommittedUpdate({
    required String userId,
    required Set<String> affectedHouseholdIds,
  }) async {
    try {
      // `confirmedExpense` has already replaced the optimistic local row. Do
      // not clear household SQLite snapshots or independently invalidate the
      // expense and split providers here: their remote reads are not atomic,
      // and doing so publishes a temporary payer-full view after every edit.
      ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
      ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
      ref
              .read(dashboardCurrencySummariesRefreshSignalProvider.notifier)
              .state +=
          1;

      // Household rows are never in the personal pending list. Reload it
      // for a personal edit only; household reconciliation is performed by
      // the normal outbox/resume delta sync.
      if (affectedHouseholdIds.isEmpty) {
        await ref.read(analyticsProvider.notifier).loadData(userId);
      }
    } catch (error) {
      // The backend commit and confirmed local row remain authoritative. A
      // later app/tab refresh will retry reconciliation naturally.
    }
  }

  Future<void> _refreshAfterTransactionMutation(
    String userId, {
    required bool isRecurring,
  }) async {
    await ref.read(analyticsProvider.notifier).reconcileEntries(userId);

    ref.invalidate(householdExpensesProvider);
    ref.invalidate(householdSplitsProvider);
    ref.invalidate(cachedHouseholdExpensesProvider);
    ref.invalidate(cachedHouseholdSplitsProvider);
    ref.invalidate(householdSettlementPaymentsProvider);
    ref.invalidate(householdPairwiseSettlementBalancesV2Provider);
    ref.invalidate(householdSettlementBreakdownV2Provider);
    ref.read(cacheInvalidatorProvider).invalidateAll();

    ref.read(dashboardCurrencySummariesRefreshSignalProvider.notifier).state +=
        1;
    ref.read(walletActionsProvider).refreshBalances();
    if (isRecurring) {
      ref.invalidate(recurringTransactionsProvider);
      ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
      ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
    } else {
      announceSavedEverydayEntries(ref.read);
    }
  }

  /// The change is stored here and waits to be sent.
  void _announceUnsentChange() {
    announceUnsentEntries(ref.read);
    ref.read(dashboardCurrencySummariesRefreshSignalProvider.notifier).state +=
        1;
  }

  Future<void> _refreshAfterLocalTransactionMutation(String userId) async {
    ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
    ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
    ref.read(dashboardCurrencySummariesRefreshSignalProvider.notifier).state +=
        1;
  }

  /// Shows [entries] on every screen as this device has stored them; the change
  /// waits to be sent. A copy kept from an earlier edit would hide that.
  void showStored(List<ExpenseEntry> entries) {
    _removeLocalOptimisticTransactionsFromProviders(entries);
    _announceUnsentChange();
  }

  /// Returns the pending personal rows it removed, so a rollback can put
  /// back exactly those.
  List<ExpenseEntry> _applyOptimisticDeleteToProviders(
    List<ExpenseEntry> entries,
  ) {
    final ids = entries.map((entry) => entry.id).toSet();
    final removedPendingExpenses = ref
        .read(analyticsProvider)
        .pendingExpenses
        .where((entry) => ids.contains(entry.id))
        .toList(growable: false);
    // Written even when nothing was pending: pockets and wallets watch this
    // list as their signal that a personal row changed.
    _putPendingRow(ids, null);

    final byHousehold = _entriesByHousehold(entries);
    final deletedNotifier = ref.read(
      householdOptimisticDeletedExpenseIdsProvider.notifier,
    );
    for (final entry in byHousehold.entries) {
      deletedNotifier.markDeleted(
        entry.key,
        entry.value.map((expense) => expense.id),
      );
    }
    return removedPendingExpenses;
  }

  void _removeLocalOptimisticTransactionsFromProviders(
    List<ExpenseEntry> entries,
  ) {
    for (final entry in entries) {
      final householdId = entry.householdId?.trim();
      if (householdId != null && householdId.isNotEmpty) {
        ref
            .read(householdOptimisticExpensesProvider.notifier)
            .removeExpense(householdId, entry.id);
      } else {
        ref
            .read(analyticsProvider.notifier)
            .removeOptimisticTransactionById(entry.id);
      }
    }
  }

  void _rollbackOptimisticDeleteToProviders(
    List<ExpenseEntry> entries, {
    required List<ExpenseEntry> removedPendingExpenses,
  }) {
    for (final entry in entries) {
      final householdId = entry.householdId?.trim();
      if (householdId != null && householdId.isNotEmpty) {
        ref
            .read(householdOptimisticExpensesProvider.notifier)
            .replaceExpense(householdId, entry.id, entry);
      }
    }
    // A personal row that was only in SQLite is restored there by the
    // caller. Only rows that were pending go back into the pending list.
    for (final entry in removedPendingExpenses) {
      ref.read(analyticsProvider.notifier).addOptimisticTransaction(entry);
    }

    _clearOptimisticDeletedIds(entries);
  }

  void _clearOptimisticDeletedIds(List<ExpenseEntry> entries) {
    final byHousehold = _entriesByHousehold(entries);
    final deletedNotifier = ref.read(
      householdOptimisticDeletedExpenseIdsProvider.notifier,
    );
    for (final entry in byHousehold.entries) {
      deletedNotifier.restore(
        entry.key,
        entry.value.map((expense) => expense.id),
      );
    }
  }

  Map<String, List<ExpenseEntry>> _entriesByHousehold(
    List<ExpenseEntry> entries,
  ) {
    final grouped = <String, List<ExpenseEntry>>{};
    for (final entry in entries) {
      final householdId = entry.householdId?.trim();
      if (householdId == null || householdId.isEmpty) continue;
      grouped.putIfAbsent(householdId, () => <ExpenseEntry>[]).add(entry);
    }
    return grouped;
  }

  Future<bool> updateExpensesBatch({
    required List<ExpenseEntry> entries,
    required Map<String, dynamic> updates,
    required String? householdId,
    required List<String>? currencies,
    required Map<String, String> descriptorsById,
    String? optimisticMerchantDomain,
  }) async {
    if (entries.isEmpty) return true;
    if (_refusesSpaceManagement(entries)) {
      state = state.copyWith(error: _spaceRoleRequiredMessage);
      return false;
    }
    final mutationMetadata = buildTransactionMutationMetadataForRecord(
      clientRecordId: 'merchant-batch-${DateTime.now().microsecondsSinceEpoch}',
      operation: 'batch_update_transaction',
    );
    final updatedEntries = entries
        .map(
          (entry) => applyTransactionUpdate(
            entry,
            updates,
            optimisticMerchantDomain: optimisticMerchantDomain,
          ),
        )
        .toList(growable: false);
    try {
      final database = await ref.read(localDatabaseProvider.future);
      await database.writeOptimisticTransactionBatchUpdate(
        originalEntries: entries,
        updatedEntries: updatedEntries,
        clientMutationId: mutationMetadata.clientMutationId,
        payload: {
          ...mutationMetadata.toRequestJson(),
          'userId': ref.read(authProvider).uid,
          'transactionIds': entries.map((entry) => entry.id).toList(),
          'householdId': householdId,
          'currencies': currencies,
          'updates': updates,
          'descriptorsById': descriptorsById,
        },
      );
      for (var index = 0; index < entries.length; index += 1) {
        _applyOptimisticUpdateToProvider(
          updatedEntries[index],
          originalExpense: entries[index],
        );
      }
      _announceUnsentChange();
      unawaited(drainMobileOutbox(ref));
      return true;
    } catch (error) {
      state = state.copyWith(error: error.toString());
      return false;
    }
  }

  /// Apply optimistic update to the analytics provider state
  void _applyOptimisticUpdateToProvider(
    ExpenseEntry updatedExpense, {
    required ExpenseEntry originalExpense,
  }) {
    final originalHouseholdId = originalExpense.householdId?.trim();
    final updatedHouseholdId = updatedExpense.householdId?.trim();

    if (originalHouseholdId != null && originalHouseholdId.isNotEmpty) {
      final householdNotifier = ref.read(
        householdOptimisticExpensesProvider.notifier,
      );
      if (updatedHouseholdId != null &&
          updatedHouseholdId.isNotEmpty &&
          updatedHouseholdId != originalHouseholdId) {
        householdNotifier.removeExpense(
          originalHouseholdId,
          originalExpense.id,
        );
        householdNotifier.replaceExpense(
          updatedHouseholdId,
          originalExpense.id,
          updatedExpense,
        );
      } else if (updatedHouseholdId == null || updatedHouseholdId.isEmpty) {
        householdNotifier.removeExpense(
          originalHouseholdId,
          originalExpense.id,
        );
      } else {
        householdNotifier.replaceExpense(
          originalHouseholdId,
          originalExpense.id,
          updatedExpense,
        );
      }
    } else if (updatedHouseholdId != null && updatedHouseholdId.isNotEmpty) {
      ref
          .read(householdOptimisticExpensesProvider.notifier)
          .replaceExpense(
            updatedHouseholdId,
            updatedExpense.id,
            updatedExpense,
          );
    }

    final updatedIsPersonal =
        updatedHouseholdId == null || updatedHouseholdId.isEmpty;
    _putPendingRow({
      updatedExpense.id,
      originalExpense.id,
    }, updatedIsPersonal ? updatedExpense : null);
  }

  /// Puts [row] in the analytics pending list in place of the rows with
  /// [ids], or at the end when none is there. A null [row] only removes
  /// them. Touches that one row, never the transaction history.
  void _putPendingRow(Set<String> ids, ExpenseEntry? row) {
    final analytics = ref.read(analyticsProvider);
    final pendingExpenses = <ExpenseEntry>[];
    var placed = row == null;
    for (final entry in analytics.pendingExpenses) {
      if (!ids.contains(entry.id)) {
        pendingExpenses.add(entry);
      } else if (!placed) {
        pendingExpenses.add(row!);
        placed = true;
      }
    }
    if (!placed) pendingExpenses.add(row!);

    ref.read(analyticsProvider.notifier).state = analytics.copyWith(
      pendingExpenses: pendingExpenses,
    );
  }

  /// Extract a concise backend error message.
  ///
  /// If this came from a Supabase `FunctionException`, we try to read
  /// `details['error']` so the UI shows only the backend `error` field
  /// (e.g. "Cannot change splits after any lines have been settled").
  /// Otherwise, we fall back to the full exception string.
  String _formatErrorMessage(Object error) {
    return ErrorHandler.getUserFriendlyMessage(
      error,
      context: BackendErrorContext.updateExpense,
    );
  }

  /// Clear any error state
  void clearError() {
    state = state.copyWith(clearError: true);
  }
}

bool _shouldKeepQueuedLocalMutation(Object error) {
  return ErrorHandler.isRetryable(error);
}

final transactionEditSupabaseClientProvider = Provider<SupabaseClient>((ref) {
  return supabase;
});

/// Provider for transaction editing state
final transactionEditProvider =
    StateNotifierProvider<TransactionEditNotifier, TransactionEditState>(
      (ref) => TransactionEditNotifier(ref),
    );
