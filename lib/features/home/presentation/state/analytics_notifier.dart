import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/core.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/preview/preview_data.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/home/presentation/models/models.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';

/// Analytics data provider with robust error handling and retry logic.
///
/// Uses a server-side RPC function for optimal performance (single round-trip),
/// with fallback to client-side batched queries if RPC is unavailable.
class AnalyticsNotifier extends StateNotifier<AnalyticsData> {
  AnalyticsNotifier(this.ref) : super(AnalyticsData());

  final Ref ref;
  final Set<String> _pendingServerExpenseIds = <String>{};
  int _optimisticRevision = 0;

  static const int _maxRetries = 3;
  static const Duration _baseRetryDelay = Duration(seconds: 2);
  // RPC timeout - should complete quickly with small dataset
  static const Duration _rpcTimeout = Duration(seconds: 15);
  // Fallback batched query timeouts (only used if RPC fails)
  static const Duration _primaryQueryTimeout = Duration(seconds: 10);
  static const Duration _fallbackQueryTimeout = Duration(seconds: 15);
  static const Duration _warmupTimeout = Duration(seconds: 10);
  // Overall timeout for entire fallback process
  static const Duration _fallbackProcessTimeout = Duration(seconds: 20);
  static const int _primaryExpenseBatchSize = 1000;
  static const int _fallbackExpenseBatchSize = 400;
  static const int _maxExpenseBatches = 30;
  static const Duration _batchYieldDelay = Duration(milliseconds: 20);

  /// Track if connection has been warmed up this session (only for fallback)
  bool _connectionWarmedUp = false;

  /// Track current load operation to prevent race conditions
  int _loadOperationId = 0;
  String? _activeLoadUserId;

  /// Set while the transaction list mirrors the device's verified copy of the
  /// Personal Space: whose copy, and how far its changes have been applied.
  String? _localMirrorUserId;
  int? _localMirrorSequence;

  static const int _localMirrorPageSize = 500;

  /// Load all analytics data for a user.
  /// Always fetches ALL transactions (no date filtering) - local filtering is done in UI.
  ///
  /// Uses RPC function for optimal performance (single round-trip), with automatic
  /// fallback to batched queries if RPC is unavailable.
  Future<void> loadData(
    String userId, {
    int retryCount = 0,
    bool forceReload = false,
  }) async {
    final previewMode = ref.read(previewModeProvider);
    if (previewMode.isActive) {
      final mockExpenses = PreviewMockData.expenses;
      final mockBudgets = PreviewMockData.budgets;
      state = state.copyWith(
        contact: PreviewMockData.contact,
        expenses: mockExpenses,
        allExpenses: mockExpenses,
        budgets: mockBudgets,
        allBudgets: mockBudgets,
        preferredCurrency:
            PreviewMockData.contact.preferredCurrency?.toUpperCase(),
        isLoading: false,
        hasLoadedOnce: true,
        clearError: true,
      );
      return;
    }

    // Prevent concurrent cold-start loads for the same user.
    // Retrying within the same logical load still flows through this method,
    // but external callers should not supersede an in-flight request.
    if (state.isLoading &&
        retryCount == 0 &&
        !forceReload &&
        _activeLoadUserId == userId) {
      return;
    }

    // Increment operation ID to track this specific load
    final currentOperationId = ++_loadOperationId;
    _activeLoadUserId = userId;

    // A verified local copy of the Personal Space holds everything the server
    // would return. Read it instead of downloading the whole history again.
    if (await _loadFromVerifiedLocalCopy(userId, currentOperationId)) {
      return;
    }
    if (_loadOperationId != currentOperationId) {
      return;
    }
    _localMirrorUserId = null;
    _localMirrorSequence = null;

    final hydratedFromLocal = await hydrateFromLocalCache(userId);
    if (_loadOperationId != currentOperationId) {
      return;
    }

    final hasVisibleData = hydratedFromLocal ||
        state.expenses.isNotEmpty ||
        state.allExpenses.isNotEmpty;
    state = state.copyWith(isLoading: !hasVisibleData, clearError: true);

    try {
      if (userId.isEmpty) {
        state = state.copyWith(
          error: 'Please log in to view analytics',
          isLoading: false,
          hasLoadedOnce:
              true, // Mark as loaded so other providers don't wait forever
        );

        return;
      }

      if (ref.read(networkReachabilityProvider).valueOrNull == false) {
        state = state.copyWith(
          isLoading: false,
          hasLoadedOnce: true,
          clearError: true,
        );
        return;
      }

      // Try RPC first (faster, more reliable, single round-trip)
      bool rpcSucceeded = false;
      UserContact? fetchedContact;
      List<ExpenseEntry> allExpenses = [];
      List<ExpenseEntry> rpcExpenses = [];
      List<DailyBudgetEntry> allBudgets = [];

      try {
        final rpcResponse = await supabase.rpc('get_user_analytics_v2',
            params: {'p_user_id': userId}).timeout(_rpcTimeout);

        if (rpcResponse != null) {
          final data = rpcResponse as Map<String, dynamic>;

          // Parse contact
          final contactData = data['contact'] as Map<String, dynamic>?;
          if (contactData != null) {
            fetchedContact = UserContact.fromJson(contactData);
          }

          // Parse expenses
          final expensesData = data['expenses'] as List<dynamic>?;
          if (expensesData != null) {
            rpcExpenses = expensesData
                .map((e) => ExpenseEntry.fromJson(e as Map<String, dynamic>))
                .toList();
          }

          // Parse budgets
          final budgetsData = data['budgets'] as List<dynamic>?;
          if (budgetsData != null) {
            allBudgets = budgetsData
                .map(
                    (b) => DailyBudgetEntry.fromJson(b as Map<String, dynamic>))
                .toList();
          }

          rpcSucceeded = true;
        }
      } catch (rpcError) {
        // RPC might not be deployed yet - fall back to batched queries
      }

      // Use RPC data directly when available — eliminates redundant DB round-trip
      if (rpcSucceeded) {
        allExpenses = rpcExpenses;
      } else {
        // RPC failed — try direct DB fetch before falling back to batched queries
        try {
          final dbExpenses = await _loadExpensesFromDb(
            userId: userId,
            currentOperationId: currentOperationId,
          );
          allExpenses = dbExpenses;
        } catch (e) {}
      }

      // Fallback to batched queries if RPC failed
      if (!rpcSucceeded && allExpenses.isEmpty) {
        try {
          final fallbackResult =
              await _loadDataWithBatchedQueries(userId, currentOperationId)
                  .timeout(_fallbackProcessTimeout);

          if (fallbackResult == null) {
            if (_loadOperationId == currentOperationId) {
              state = state.copyWith(
                error: 'Failed to load analytics data',
                isLoading: false,
                hasLoadedOnce: true,
              );
            }
            return;
          }

          fetchedContact = fallbackResult.contact;
          if (allExpenses.isEmpty) {
            allExpenses = fallbackResult.expenses;
          }
          allBudgets = fallbackResult.budgets;
        } on TimeoutException {
          // Continue with empty data rather than hanging forever
          fetchedContact = null;
          allExpenses = [];
          allBudgets = [];
        } catch (e) {
          fetchedContact = null;
          allExpenses = [];
          allBudgets = [];
        }
      }

      // Check if this operation is still current
      if (_loadOperationId != currentOperationId) {
        return;
      }

      // Store ALL data in both allExpenses/allBudgets AND expenses/budgets
      // Filtering will be done locally in the home page
      await _cacheServerExpenses(allExpenses);
      allExpenses = await overlayQueuedLocalChanges(allExpenses, userId);
      await reconcileOptimisticTransactionsFromLocalCache(userId);
      if (!mounted || _loadOperationId != currentOperationId) return;
      final currentState = state;
      final mergedExpenses = _mergeWithLocalExpenses(
        serverExpenses: allExpenses,
        current: currentState,
      );
      final resolvedContact = fetchedContact ?? currentState.contact;
      final resolvedPreferredCurrency =
          (fetchedContact?.preferredCurrency ?? currentState.preferredCurrency)
              ?.toUpperCase();
      state = state.copyWith(
        contact: resolvedContact,
        expenses: mergedExpenses,
        allExpenses: mergedExpenses,
        budgets: allBudgets,
        allBudgets: allBudgets,
        preferredCurrency: resolvedPreferredCurrency,
        isLoading: false,
        hasLoadedOnce: true,
      );
    } catch (e) {
      // Check if this operation is still current
      if (_loadOperationId != currentOperationId) {
        return;
      }

      // If we haven't exhausted retries, try again with exponential backoff
      if (retryCount < _maxRetries) {
        final backoffDelay = _baseRetryDelay * (1 << retryCount);

        await Future.delayed(backoffDelay);
        if (_loadOperationId != currentOperationId) {
          return;
        }
        return loadData(userId, retryCount: retryCount + 1);
      }

      // All retries exhausted - set error state
      state = state.copyWith(
        error: 'Failed to load data: $e',
        isLoading: false,
        hasLoadedOnce: true,
      );
    } finally {
      if (_loadOperationId == currentOperationId) {
        _activeLoadUserId = null;
      }
    }
  }

  /// Fallback method using batched queries (used when RPC is unavailable)
  Future<_BatchedQueryResult?> _loadDataWithBatchedQueries(
    String userId,
    int currentOperationId,
  ) async {
    // Fetch contacts with timeout

    final contactsResponse = await supabase
        .from('user_contacts')
        .select(
            'id,user_id,phone_e164,verified,preferred_currency,preferred_timezone,financial_month_start_day,created_at,updated_at')
        .eq('user_id', userId)
        .order('updated_at', ascending: false)
        .order('created_at', ascending: false)
        .timeout(const Duration(seconds: 5));

    final contactsList =
        (contactsResponse as List).cast<Map<String, dynamic>>();
    final contactResponse = contactsList.isNotEmpty ? contactsList.first : null;

    // If there is no user_contacts row yet (typical for app-only users
    // who never used WhatsApp), we still want to proceed and load
    // expenses via user_id only. In that case, contact stays null but
    // expenses/budgets can still be populated.
    final fetchedContact =
        contactResponse != null ? UserContact.fromJson(contactResponse) : null;

    // Warm up connection if needed
    if (!_connectionWarmedUp) {
      await _warmupConnection(userId);
    }

    // Build contact IDs list (may be empty when user has no contact row)
    final contactIds = contactsList
        .map((c) => c['id'] as String?)
        .where((id) => id != null && id.isNotEmpty)
        .cast<String>()
        .toList();

    // Fetch expenses
    List<ExpenseEntry> allExpenses = [];
    try {
      final rawExpenses = await _fetchExpensesInBatches(
        userId: userId,
        contactIds: contactIds,
        applyPersonalFiltersInQuery: false,
        batchSize: _primaryExpenseBatchSize,
        perBatchTimeout: _primaryQueryTimeout,
      );
      allExpenses = rawExpenses.map(ExpenseEntry.fromJson).toList();
    } catch (primaryError) {
      try {
        final fallbackRaw = await _fetchExpensesInBatches(
          userId: userId,
          contactIds: contactIds,
          applyPersonalFiltersInQuery: false,
          batchSize: _fallbackExpenseBatchSize,
          perBatchTimeout: _fallbackQueryTimeout,
        );
        allExpenses = fallbackRaw.map(ExpenseEntry.fromJson).toList();
      } catch (fallbackError) {
        allExpenses = [];
      }
    }

    // Fetch budgets with timeout

    List<DailyBudgetEntry> allBudgets = [];
    try {
      // If we have no contact IDs and no fetchedContact, we cannot
      // associate budgets with this user yet, so skip the query and
      // leave budgets empty.
      if (contactIds.isEmpty && fetchedContact == null) {
        allBudgets = [];
      } else {
        dynamic budgetsResponse;
        if (contactIds.length <= 1) {
          final contactId =
              contactIds.isNotEmpty ? contactIds.first : fetchedContact!.id;
          budgetsResponse = await supabase
              .from('daily_budgets')
              .select('id,contact_id,date,amount_cents,currency')
              .eq('contact_id', contactId)
              .limit(5000)
              .order('date', ascending: true)
              .timeout(const Duration(seconds: 5));
        } else {
          budgetsResponse = await supabase
              .from('daily_budgets')
              .select('id,contact_id,date,amount_cents,currency')
              .inFilter('contact_id', contactIds)
              .limit(5000)
              .order('date', ascending: true)
              .timeout(const Duration(seconds: 5));
        }
        allBudgets = (budgetsResponse as List)
            .map((b) => DailyBudgetEntry.fromJson(b as Map<String, dynamic>))
            .toList();
      }
    } catch (budgetError) {
      allBudgets = [];
    }

    // Check if operation is still current
    if (_loadOperationId != currentOperationId) {
      return null;
    }

    return _BatchedQueryResult(
      contact: fetchedContact,
      expenses: allExpenses,
      budgets: allBudgets,
    );
  }

  /// Refresh analytics data - simply reloads all data
  void refresh(String userId) {
    loadData(userId, forceReload: true);
  }

  /// Serves the transaction list from the device when its copy of the
  /// Personal Space is verified. Returns false when it is not, so the caller
  /// loads from the server as before.
  ///
  /// The first load reads the Space in pages, letting frames render between
  /// them. Later loads apply only the rows that changed since.
  Future<bool> _loadFromVerifiedLocalCopy(
    String userId,
    int currentOperationId,
  ) async {
    if (userId.trim().isEmpty) return false;
    final database = await _localDatabaseOrNull();
    if (database == null ||
        !database.isSyncScopeComplete(userId: userId, householdId: null)) {
      return false;
    }
    if (_loadOperationId != currentOperationId) return true;

    var handled = true;
    try {
      final alreadyMirrored =
          _localMirrorUserId == userId && _localMirrorSequence != null;
      if (!alreadyMirrored) {
        // Show the newest rows at once; the rest follows below.
        if (state.allExpenses.isEmpty) {
          await hydrateFromLocalCache(userId);
          if (_loadOperationId != currentOperationId) return true;
        }
        state = state.copyWith(
          isLoading: state.allExpenses.isEmpty,
          clearError: true,
        );
      }

      final online = ref.read(networkReachabilityProvider).valueOrNull != false;
      final profile = online ? _loadContactAndBudgets(userId) : null;

      final changedIds = alreadyMirrored
          ? database.transactionIdsChangedSince(_localMirrorSequence!)
          : null;
      List<ExpenseEntry> expenses;
      final int sequence;
      if (changedIds == null) {
        database.startTransactionChangeLog();
        sequence = database.transactionChangeSequence;
        expenses = await _readPersonalTransactions(
          database,
          userId,
          isCurrent: () => _loadOperationId == currentOperationId,
        );
      } else {
        sequence = database.transactionChangeSequence;
        expenses = changedIds.isEmpty
            ? state.allExpenses
            : await _applyLocalChanges(database, userId, changedIds);
      }
      if (!mounted || _loadOperationId != currentOperationId) return true;

      final loaded = await profile;
      if (!mounted || _loadOperationId != currentOperationId) return true;

      final unchanged = identical(expenses, state.allExpenses);
      _localMirrorUserId = userId;
      _localMirrorSequence = sequence;
      // Nothing new on the device or the profile: leave the state object as
      // it is, so nothing that watches it rebuilds.
      if (unchanged &&
          state.hasLoadedOnce == true &&
          !state.isLoading &&
          state.error == null &&
          (loaded == null || _sameProfile(loaded))) {
        return true;
      }
      final merged = unchanged
          ? expenses
          : _mergeWithLocalExpenses(serverExpenses: expenses, current: state);
      state = state.copyWith(
        contact: loaded?.contact ?? state.contact,
        expenses: merged,
        allExpenses: merged,
        budgets: loaded?.budgets ?? state.budgets,
        allBudgets: loaded?.budgets ?? state.allBudgets,
        preferredCurrency:
            (loaded?.contact?.preferredCurrency ?? state.preferredCurrency)
                ?.toUpperCase(),
        isLoading: false,
        hasLoadedOnce: true,
        clearError: true,
      );
      await reconcileOptimisticTransactionsFromLocalCache(userId);
      return true;
    } catch (_) {
      // Any local failure falls back to the server load.
      handled = false;
      return false;
    } finally {
      if (handled && _loadOperationId == currentOperationId) {
        _activeLoadUserId = null;
      }
    }
  }

  bool _sameProfile(
    ({UserContact? contact, List<DailyBudgetEntry> budgets}) loaded,
  ) {
    final contact = loaded.contact;
    final shown = state.contact;
    if (contact != null &&
        (shown == null ||
            shown.id != contact.id ||
            shown.verified != contact.verified ||
            shown.phoneE164 != contact.phoneE164 ||
            shown.preferredCurrency != contact.preferredCurrency ||
            shown.preferredTimezone != contact.preferredTimezone ||
            shown.financialMonthStartDay != contact.financialMonthStartDay)) {
      return false;
    }
    final budgets = loaded.budgets;
    final shownBudgets = state.allBudgets;
    if (budgets.length != shownBudgets.length) return false;
    for (var index = 0; index < budgets.length; index++) {
      final a = budgets[index];
      final b = shownBudgets[index];
      if (a.id != b.id ||
          a.amountCents != b.amountCents ||
          a.currency != b.currency ||
          a.date != b.date) {
        return false;
      }
    }
    return true;
  }

  /// What the server returns as a user's analytics transactions: Personal
  /// Space rows that are posted, not part of a split and not a transfer.
  static bool _isAnalyticsTransaction(ExpenseEntry entry) =>
      !entry.id.startsWith('transfer:') &&
      entry.splitGroupId?.trim().isNotEmpty != true;

  Future<List<ExpenseEntry>> _readPersonalTransactions(
    MonekoDatabase database,
    String userId, {
    required bool Function() isCurrent,
  }) async {
    final query = LocalTransactionsFeedQuery(
      userId: userId,
      householdId: null,
      pageSize: _localMirrorPageSize,
    );
    final items = <ExpenseEntry>[];
    LocalTransactionFeedCursor? cursor;
    while (isCurrent()) {
      final page = await database.getTransactionsFeedPage(
        query.copyWith(cursor: cursor),
      );
      items.addAll(page.items.where(_isAnalyticsTransaction));
      if (!page.hasMore || page.items.isEmpty) break;
      cursor = page.nextCursor;
      // SQLite reads run on this isolate. Give the frame a turn per page.
      await Future<void>.delayed(Duration.zero);
    }
    return items;
  }

  /// The current list with [changedIds] replaced by what the device now
  /// holds for them: a row that is gone or no longer qualifies is removed.
  Future<List<ExpenseEntry>> _applyLocalChanges(
    MonekoDatabase database,
    String userId,
    List<String> changedIds,
  ) async {
    final changed = changedIds.toSet();
    final current = await database.getTransactionsFeedItemsByIds(
      LocalTransactionsFeedQuery(userId: userId, householdId: null),
      changedIds,
    );
    return [
      for (final entry in state.allExpenses)
        if (!changed.contains(entry.id)) entry,
      ...current.where(_isAnalyticsTransaction),
    ];
  }

  /// The profile half of the analytics read, for when transactions come from
  /// the device. Null leaves the values already shown untouched.
  Future<({UserContact? contact, List<DailyBudgetEntry> budgets})?>
      _loadContactAndBudgets(String userId) async {
    try {
      final contacts = ((await supabase
              .from('user_contacts')
              .select(
                  'id,user_id,phone_e164,verified,preferred_currency,preferred_timezone,financial_month_start_day,created_at,updated_at')
              .eq('user_id', userId)
              .order('updated_at', ascending: false)
              .order('created_at', ascending: false)
              .timeout(const Duration(seconds: 5))) as List)
          .cast<Map<String, dynamic>>();
      final contactIds = [
        for (final contact in contacts)
          if ((contact['id'] as String?)?.isNotEmpty == true)
            contact['id'] as String,
      ];
      final budgets = contactIds.isEmpty
          ? const <DailyBudgetEntry>[]
          : ((await supabase
                  .from('daily_budgets')
                  .select('id,contact_id,date,amount_cents,currency')
                  .inFilter('contact_id', contactIds)
                  .order('date', ascending: true)
                  .limit(10000)
                  .timeout(const Duration(seconds: 5))) as List)
              .map((row) =>
                  DailyBudgetEntry.fromJson(row as Map<String, dynamic>))
              .toList();
      return (
        contact:
            contacts.isEmpty ? null : UserContact.fromJson(contacts.first),
        budgets: budgets,
      );
    } catch (_) {
      return null;
    }
  }

  Future<bool> hydrateFromLocalCache(
    String userId, {
    String? householdId,
  }) async {
    if (userId.trim().isEmpty) return false;

    final database = await _localDatabaseOrNull();
    if (database == null) return false;

    try {
      await reconcileOptimisticTransactionsFromLocalCache(userId);
      if (!mounted) return false;
      final localExpenses = await database.getRecentTransactions(
        userId: userId,
        householdId: householdId,
        limit: 5000,
      );
      if (localExpenses.isEmpty) return false;

      final mergedExpenses = _mergeWithLocalExpenses(
        serverExpenses: localExpenses,
        current: state,
      );
      state = state.copyWith(
        expenses: mergedExpenses,
        allExpenses: mergedExpenses,
        isLoading: false,
        hasLoadedOnce: true,
        clearError: true,
      );
      return true;
    } catch (error) {
      return false;
    }
  }

  Future<void> _cacheServerExpenses(List<ExpenseEntry> expenses) async {
    if (expenses.isEmpty) return;

    final cacheable = expenses
        .where((entry) => entry.userId?.trim().isNotEmpty == true)
        .toList(growable: false);
    if (cacheable.isEmpty) return;

    final database = await _localDatabaseOrNull();
    if (database == null) return;

    try {
      await database.upsertTransactions(
        cacheable,
        syncStatus: localSyncStatusSynced,
      );
    } catch (error) {}
  }

  /// A server read cannot see this device's queued edits and deletes. Keep the
  /// local version until the outbox confirms or rejects it, as the
  /// transaction feed does.
  @visibleForTesting
  Future<List<ExpenseEntry>> overlayQueuedLocalChanges(
    List<ExpenseEntry> serverExpenses,
    String userId,
  ) async {
    if (serverExpenses.isEmpty) return serverExpenses;
    final database = await _localDatabaseOrNull();
    if (database == null) return serverExpenses;
    try {
      final deletedIds = await database.getActiveTransactionTombstoneIds(
        userId: userId,
        includeAllHouseholds: true,
      );
      final localEdits = <String, ExpenseEntry>{};
      for (final mutation in await database.getActiveManualTransactionMutations(
        userId,
      )) {
        if (mutation.operation == 'create') continue;
        for (final id in MonekoDatabase.transactionMutationTargetIds(
          mutation,
        )) {
          final row = await database.getTransactionByIdOrClientRecordId(id);
          if (row != null) localEdits[row.id] = row;
        }
      }
      if (deletedIds.isEmpty && localEdits.isEmpty) return serverExpenses;
      return [
        for (final entry in serverExpenses)
          if (!deletedIds.contains(entry.id)) localEdits[entry.id] ?? entry,
      ];
    } catch (_) {
      // An unavailable local read keeps the server snapshot.
      return serverExpenses;
    }
  }

  Future<MonekoDatabase?> _localDatabaseOrNull() async {
    try {
      return await ref.read(localDatabaseProvider.future);
    } catch (error) {
      return null;
    }
  }

  void updatePreferredCurrency(String currency) {
    state = state.copyWith(
      preferredCurrency: currency.toUpperCase(),
      contact:
          state.contact?.copyWith(preferredCurrency: currency.toUpperCase()),
    );
  }

  void updatePreferredTimezone(String? timezone) {
    final contact = state.contact;
    if (contact == null) return;

    state = state.copyWith(
      contact: contact.copyWith(preferredTimezone: timezone),
    );
  }

  void updateFinancialMonthStartDay(int day) {
    final contact = state.contact;
    if (contact == null) return;

    state = state.copyWith(
      contact: contact.copyWith(financialMonthStartDay: day),
    );
  }

  void addOptimisticTransaction(ExpenseEntry entry) {
    _optimisticRevision++;
    final updatedExpenses = _prependDedupedById(
      nextEntry: entry,
      existing: state.expenses,
    );
    final updatedAllExpenses = _prependDedupedById(
      nextEntry: entry,
      existing: state.allExpenses,
    );

    state = state.copyWith(
      expenses: updatedExpenses,
      allExpenses: updatedAllExpenses,
    );
  }

  void removeOptimisticTransactionById(String id) {
    _optimisticRevision++;
    if (id.isNotEmpty) {
      _pendingServerExpenseIds.remove(id);
    }
    state = state.copyWith(
      expenses: state.expenses.where((e) => e.id != id).toList(),
      allExpenses: state.allExpenses.where((e) => e.id != id).toList(),
    );
  }

  void replaceOptimisticTransaction(String optimisticId, ExpenseEntry entry) {
    _optimisticRevision++;
    if (entry.id.isNotEmpty) {
      _pendingServerExpenseIds.add(entry.id);
    }

    if (optimisticId.isNotEmpty) {
      _pendingServerExpenseIds.remove(optimisticId);
    }

    state = state.copyWith(
      expenses: _prependDedupedById(
        nextEntry: entry,
        existing: state.expenses,
        dropId: optimisticId,
      ),
      allExpenses: _prependDedupedById(
        nextEntry: entry,
        existing: state.allExpenses,
        dropId: optimisticId,
      ),
    );
  }

  /// Retire legacy in-memory create aliases only after durable reconciliation.
  /// A missing receipt can be a new input whose SQLite write has not committed.
  Future<void> reconcileOptimisticTransactionsFromLocalCache(
      String userId) async {
    if (_activeLoadUserId != null && _activeLoadUserId != userId) return;
    final revision = _optimisticRevision;
    final aliases = state.allExpenses
        .where((entry) =>
            (entry.id.startsWith('optimistic_') ||
                _pendingServerExpenseIds.contains(entry.id)) &&
            (entry.userId == null || entry.userId == userId) &&
            entry.householdId?.trim().isNotEmpty != true)
        .toList(growable: false);
    if (aliases.isEmpty || userId.isEmpty) return;
    final database = await _localDatabaseOrNull();
    if (database == null || !mounted || revision != _optimisticRevision) return;
    try {
      final localRevision = database.transactionRevision;
      final rows = await database.getTransactionsFeedItems(
        LocalTransactionsFeedQuery(
            userId: userId, householdId: null, pageSize: 500),
      );
      final receipts = {
        for (final mutation in await database.getOutboxMutations())
          if (mutation.entityType == 'transaction' &&
              mutation.operation == 'create')
            mutation.entityId: mutation,
      };
      if (!mounted ||
          revision != _optimisticRevision ||
          (_activeLoadUserId != null && _activeLoadUserId != userId) ||
          localRevision != database.transactionRevision) {
        return;
      }
      final byAlias = <String, ExpenseEntry>{};
      for (final row in rows) {
        byAlias[row.id] = row;
        final recordId = row.clientRecordId;
        if (recordId != null && recordId.isNotEmpty) byAlias[recordId] = row;
        final key = row.idempotencyKey;
        if (key != null && key.startsWith('mobile:optimistic_')) {
          byAlias[key.substring('mobile:'.length)] = row;
        }
      }
      final replacements = <String, ExpenseEntry?>{};
      for (final alias in aliases) {
        final row = byAlias[alias.id];
        final key = alias.idempotencyKey;
        final originalId = alias.clientRecordId ??
            (key?.startsWith('mobile:optimistic_') == true
                ? key!.substring('mobile:'.length)
                : alias.id);
        final receipt = receipts[originalId];
        if (row != null) {
          replacements[alias.id] = row;
        } else if (receipt?.status == localMutationStatusSynced ||
            receipt?.status == localMutationStatusCancelled) {
          replacements[alias.id] = null;
        }
      }
      if (replacements.isEmpty) return;
      for (final entry in replacements.entries) {
        if (entry.value == null) _pendingServerExpenseIds.remove(entry.key);
      }
      final canonicalRows = {
        for (final row in replacements.values)
          if (row != null) row.id: row,
      };
      List<ExpenseEntry> reconcile(List<ExpenseEntry> entries) {
        final seen = <String>{};
        return [
          for (final entry in entries)
            if ((replacements.containsKey(entry.id)
                    ? replacements[entry.id]
                    : entry)
                case final ExpenseEntry resolved)
              if (seen.add(resolved.id)) canonicalRows[resolved.id] ?? resolved,
        ];
      }

      _optimisticRevision++;
      state = state.copyWith(
        expenses: reconcile(state.expenses),
        allExpenses: reconcile(state.allExpenses),
      );
    } catch (_) {
      // An unavailable local read must not erase pending user input.
    }
  }

  List<ExpenseEntry> _prependDedupedById({
    required ExpenseEntry nextEntry,
    required List<ExpenseEntry> existing,
    String? dropId,
  }) {
    final merged = <ExpenseEntry>[];
    final seen = <String>{};

    void addIfUnique(ExpenseEntry candidate) {
      if (candidate.id.isEmpty) return;
      if (seen.add(candidate.id)) {
        merged.add(candidate);
      }
    }

    addIfUnique(nextEntry);

    for (final item in existing) {
      if (dropId != null && dropId.isNotEmpty && item.id == dropId) {
        continue;
      }
      addIfUnique(item);
    }

    return merged;
  }

  List<ExpenseEntry> _mergeWithLocalExpenses({
    required List<ExpenseEntry> serverExpenses,
    required AnalyticsData current,
  }) {
    final merged = <ExpenseEntry>[];
    final seen = <String>{};

    void addIfNew(ExpenseEntry entry) {
      if (entry.id.isEmpty) return;
      if (seen.add(entry.id)) merged.add(entry);
    }

    for (final entry in serverExpenses) {
      addIfNew(entry);
    }

    final localKeep = current.allExpenses.where((entry) {
      final id = entry.id;
      if (id.isEmpty) return false;
      if (id.startsWith('optimistic_')) return true;
      return _pendingServerExpenseIds.contains(id);
    });

    for (final entry in localKeep) {
      addIfNew(entry);
    }

    for (final entry in serverExpenses) {
      _pendingServerExpenseIds.remove(entry.id);
    }

    merged.sort((a, b) {
      final byDate = b.date.compareTo(a.date);
      if (byDate != 0) return byDate;
      return b.createdAt.compareTo(a.createdAt);
    });

    return merged;
  }

  // Removed setDateRangeFilter - filtering is now done locally in home page
  // This keeps the provider data unfiltered for insights page

  void setBudgetAmount(double amount) {
    final newAmountCents = (amount * 100).round();
    if (newAmountCents <= 0) {
      return;
    }

    final currentBudgets = state.budgets;

    if (currentBudgets.isEmpty) {
      final contactId = state.contact?.id;
      if (contactId == null || contactId.isEmpty) {
        return;
      }

      final newEntry = DailyBudgetEntry(
        id: 'local-budget-${DateTime.now().millisecondsSinceEpoch}',
        contactId: contactId,
        date: DateTime.now(),
        amountCents: newAmountCents,
        currency: state.contact?.preferredCurrency,
      );

      state = state.copyWith(budgets: [newEntry]);
      return;
    }

    final totalCurrentCents =
        currentBudgets.fold<int>(0, (sum, budget) => sum + budget.amountCents);

    List<DailyBudgetEntry> updatedBudgets;
    if (totalCurrentCents <= 0) {
      final perEntryCents = (newAmountCents / currentBudgets.length).round();
      updatedBudgets = currentBudgets
          .map((budget) => budget.copyWith(amountCents: perEntryCents))
          .toList();
    } else {
      final ratio = newAmountCents / totalCurrentCents;
      updatedBudgets = currentBudgets
          .map((budget) => budget.copyWith(
              amountCents: (budget.amountCents * ratio).round()))
          .toList();

      final diff = newAmountCents -
          updatedBudgets.fold<int>(
              0, (sum, budget) => sum + budget.amountCents);

      if (diff != 0 && updatedBudgets.isNotEmpty) {
        final lastBudget = updatedBudgets.last;
        updatedBudgets[updatedBudgets.length - 1] =
            lastBudget.copyWith(amountCents: lastBudget.amountCents + diff);
      }
    }

    state = state.copyWith(budgets: updatedBudgets);
  }

  /// Set budget amount for a specific currency
  void setBudgetAmountForCurrency(String currencyCode, double amount) {
    final code = currencyCode.toUpperCase();
    final newAmountCents = (amount * 100).round();
    if (newAmountCents <= 0) {
      return;
    }

    final currentBudgets = state.budgets;
    final currentBudgetsForCurrency = currentBudgets
        .where((b) => (b.currency ?? '').toUpperCase() == code)
        .toList();

    if (currentBudgetsForCurrency.isEmpty) {
      final contactId = state.contact?.id;
      if (contactId == null || contactId.isEmpty) {
        return;
      }

      final newEntry = DailyBudgetEntry(
        id: 'local-budget-${DateTime.now().millisecondsSinceEpoch}',
        contactId: contactId,
        date: DateTime.now(),
        amountCents: newAmountCents,
        currency: code,
      );

      state = state.copyWith(budgets: [...currentBudgets, newEntry]);
      return;
    }

    final totalCurrentCents = currentBudgetsForCurrency.fold<int>(
        0, (sum, budget) => sum + budget.amountCents);
    List<DailyBudgetEntry> updatedBudgets = List.of(currentBudgets);

    if (totalCurrentCents <= 0) {
      final perEntryCents =
          (newAmountCents / currentBudgetsForCurrency.length).round();
      updatedBudgets = updatedBudgets.map((budget) {
        if ((budget.currency ?? '').toUpperCase() == code) {
          return budget.copyWith(amountCents: perEntryCents);
        }
        return budget;
      }).toList();
    } else {
      final ratio = newAmountCents / totalCurrentCents;
      updatedBudgets = updatedBudgets.map((budget) {
        if ((budget.currency ?? '').toUpperCase() == code) {
          return budget.copyWith(
              amountCents: (budget.amountCents * ratio).round());
        }
        return budget;
      }).toList();

      final diff = newAmountCents -
          updatedBudgets
              .where((b) => (b.currency ?? '').toUpperCase() == code)
              .fold<int>(0, (sum, budget) => sum + budget.amountCents);

      if (diff != 0) {
        for (int i = updatedBudgets.length - 1; i >= 0; i--) {
          final b = updatedBudgets[i];
          if ((b.currency ?? '').toUpperCase() == code) {
            updatedBudgets[i] = b.copyWith(amountCents: b.amountCents + diff);
            break;
          }
        }
      }
    }

    state = state.copyWith(budgets: updatedBudgets);
  }

  /// Clear all user data (on logout)
  void clear() {
    _localMirrorUserId = null;
    _localMirrorSequence = null;
    state = AnalyticsData();
    _pendingServerExpenseIds.clear();
    _connectionWarmedUp = false; // Reset warmup flag on logout
  }

  /// Warm up the Supabase connection before making expensive queries.
  /// This helps avoid cold-start timeouts by establishing the connection pool.
  ///
  /// IMPORTANT: We warm up BOTH user_contacts AND expenses tables because
  /// each table may use different connection paths. The main expense query
  /// was timing out on cold start because only user_contacts was warmed up.
  Future<void> _warmupConnection(String userId) async {
    try {
      // Warmup both tables in parallel - this establishes connection paths
      // for both tables and primes the query planner
      await Future.wait([
        // Warmup 1: user_contacts table
        supabase
            .from('user_contacts')
            .select('id')
            .eq('user_id', userId)
            .limit(1)
            .timeout(_warmupTimeout),
        // Warmup 2: expenses table - critical for the main batch query
        // This primes the connection path that was causing cold-start timeouts
        supabase
            .from('expenses')
            .select('id')
            .eq('user_id', userId)
            .isFilter('deleted_at', null)
            .limit(1)
            .timeout(_warmupTimeout),
      ]);

      // Small delay to let connection pool fully stabilize
      // This helps prevent race conditions on the first real query
      await Future.delayed(const Duration(milliseconds: 50));

      _connectionWarmedUp = true;
    } catch (e) {
      // If warmup fails, we'll still try the main query
      // The increased timeouts should handle it

      _connectionWarmedUp =
          true; // Mark as attempted to avoid repeated warmup failures
    }
  }

  Future<List<Map<String, dynamic>>> _fetchExpensesInBatches({
    required String userId,
    required List<String> contactIds,
    required bool applyPersonalFiltersInQuery,
    required int batchSize,
    required Duration perBatchTimeout,
  }) async {
    final results = <Map<String, dynamic>>[];
    int offset = 0;
    int batchNumber = 0;

    while (true) {
      if (batchNumber >= _maxExpenseBatches) {
        break;
      }

      final batch = await _fetchExpenseBatch(
        userId: userId,
        contactIds: contactIds,
        applyPersonalFiltersInQuery: applyPersonalFiltersInQuery,
        from: offset,
        to: offset + batchSize - 1,
        timeout: perBatchTimeout,
      );

      results.addAll(batch);
      batchNumber += 1;

      if (batch.length < batchSize) {
        break; // Finished fetching all pages
      }

      offset += batchSize;
      // Give the event loop a moment to breathe before the next network call
      await Future.delayed(_batchYieldDelay);
    }

    return results;
  }

  Future<List<Map<String, dynamic>>> _fetchExpenseBatch({
    required String userId,
    required List<String> contactIds,
    required bool applyPersonalFiltersInQuery,
    required int from,
    required int to,
    required Duration timeout,
  }) async {
    var query = supabase.from('expenses').select(
        'id,contact_id,user_id,date,amount_cents,currency,category,category_icon_key,created_at,raw_text,merchant,merchant_id,merchant_structured_name,merchants(domain, logo_identifier),breakdown,receipt_image_url,household_id,split_group_id,parent_recurring_id,scheduled_occurrence_date,recurring_confirmed_at,recurring_confirmation_source,account_id,type,is_recurring');

    if (contactIds.isNotEmpty) {
      final orFilter =
          'contact_id.in.(${contactIds.join(',')}),user_id.eq.$userId';
      query = query.or(orFilter);
    } else {
      query = query.eq('user_id', userId);
    }

    final response = await query
        .isFilter('deleted_at', null)
        // Match get_user_analytics_v2: a recurring row is a template, not a
        // posted transaction for analytics or aggregate fallback data.
        .eq('is_recurring', false)
        .order('date', ascending: false)
        .range(from, to)
        .timeout(timeout);
    final results = (response as List).cast<Map<String, dynamic>>();

    return results;
  }

  Future<List<ExpenseEntry>> _loadExpensesFromDb({
    required String userId,
    required int currentOperationId,
  }) async {
    final contactsResponse = await supabase
        .from('user_contacts')
        .select('id,user_id')
        .eq('user_id', userId)
        .order('updated_at', ascending: false)
        .order('created_at', ascending: false)
        .timeout(const Duration(seconds: 5));

    if (_loadOperationId != currentOperationId) {
      throw Exception('Operation superseded');
    }

    final contactsList =
        (contactsResponse as List).cast<Map<String, dynamic>>();
    final contactIds = contactsList
        .map((c) => c['id'] as String?)
        .where((id) => id != null && id.isNotEmpty)
        .cast<String>()
        .toList();

    final rawExpenses = await _fetchExpensesInBatches(
      userId: userId,
      contactIds: contactIds,
      applyPersonalFiltersInQuery: false,
      batchSize: _primaryExpenseBatchSize,
      perBatchTimeout: _primaryQueryTimeout,
    );

    if (_loadOperationId != currentOperationId) {
      throw Exception('Operation superseded');
    }

    return rawExpenses.map(ExpenseEntry.fromJson).toList();
  }
}

/// Internal result type for batched query fallback
class _BatchedQueryResult {
  final UserContact? contact;
  final List<ExpenseEntry> expenses;
  final List<DailyBudgetEntry> budgets;

  _BatchedQueryResult({
    required this.contact,
    required this.expenses,
    required this.budgets,
  });
}
