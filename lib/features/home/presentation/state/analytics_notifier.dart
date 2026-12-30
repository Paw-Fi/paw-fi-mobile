import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/core.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/preview/preview_data.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/home/presentation/models/models.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';

/// Loads the user's profile (contact and budgets) and keeps the short list of
/// Personal Space rows this device wrote that are not confirmed yet.
///
/// It does not load transactions. Screens read those from SQLite.
class AnalyticsNotifier extends StateNotifier<AnalyticsData> {
  AnalyticsNotifier(this.ref) : super(AnalyticsData());

  final Ref ref;
  final Set<String> _pendingServerExpenseIds = <String>{};
  int _optimisticRevision = 0;

  static const Duration _rpcTimeout = Duration(seconds: 15);

  /// Track current load operation to prevent race conditions
  int _loadOperationId = 0;
  String? _activeLoadUserId;

  /// When the last read the server has answered was sent.
  DateTime? readAt;

  /// Loads contact and budgets, and retires pending rows the device has
  /// confirmed since. Values already shown stay when the server is
  /// unreachable.
  ///
  /// [retryCount] is unused; it stays for subclasses that override this.
  Future<void> loadData(
    String userId, {
    int retryCount = 0,
    bool forceReload = false,
  }) async {
    final previewMode = ref.read(previewModeProvider);
    if (previewMode.isActive) {
      final mockBudgets = PreviewMockData.budgets;
      state = state.copyWith(
        contact: PreviewMockData.contact,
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
    if (state.isLoading && !forceReload && _activeLoadUserId == userId) {
      return;
    }

    // Increment operation ID to track this specific load
    final currentOperationId = ++_loadOperationId;
    _activeLoadUserId = userId;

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

      // Only the first load shows a loading state. A refresh keeps what is
      // shown, and leaves the state object alone when nothing changes.
      final firstLoad = state.hasLoadedOnce != true;
      if (firstLoad || state.error != null) {
        state = state.copyWith(isLoading: firstLoad, clearError: true);
      }

      await reconcileOptimisticTransactionsFromLocalCache(userId);
      if (!mounted || _loadOperationId != currentOperationId) return;
      await _retireSyncedPendingRows();
      if (!mounted || _loadOperationId != currentOperationId) return;

      final online = ref.read(networkReachabilityProvider).valueOrNull != false;
      final requestedAt = DateTime.now();
      final loaded = online ? await _loadProfile(userId) : null;
      if (!mounted || _loadOperationId != currentOperationId) return;
      if (loaded != null) readAt = requestedAt;

      if (state.hasLoadedOnce == true &&
          !state.isLoading &&
          state.error == null &&
          (loaded == null || _sameProfile(loaded))) {
        return;
      }
      state = state.copyWith(
        contact: loaded?.contact ?? state.contact,
        budgets: loaded?.budgets ?? state.budgets,
        allBudgets: loaded?.budgets ?? state.allBudgets,
        preferredCurrency:
            (loaded?.contact?.preferredCurrency ?? state.preferredCurrency)
                ?.toUpperCase(),
        isLoading: false,
        hasLoadedOnce: true,
        clearError: true,
      );
    } finally {
      if (_loadOperationId == currentOperationId) {
        _activeLoadUserId = null;
      }
    }
  }

  /// Refresh the profile - simply reloads it
  void refresh(String userId) {
    loadData(userId, forceReload: true);
  }

  /// The server stored a change of entries: retires the pending rows the
  /// device has confirmed since. The profile is what it was, except that a
  /// first save sets a currency where there was none.
  Future<void> reconcileEntries(String userId) async {
    if (state.contact?.preferredCurrency?.trim().isNotEmpty != true) {
      await loadData(userId, forceReload: true);
      return;
    }
    await reconcileOptimisticTransactionsFromLocalCache(userId);
    if (mounted) await _retireSyncedPendingRows();
  }

  /// Contact and budgets in one round-trip. Null when the server cannot be
  /// reached, which leaves the values already shown untouched.
  Future<({UserContact? contact, List<DailyBudgetEntry> budgets})?>
      _loadProfile(String userId) async {
    try {
      final response = await supabase.rpc('get_user_profile_snapshot_v1',
          params: {'p_user_id': userId}).timeout(_rpcTimeout);
      if (response is Map) {
        final contact = response['contact'];
        final budgets = response['budgets'];
        return (
          contact: contact is Map
              ? UserContact.fromJson(Map<String, dynamic>.from(contact))
              : null,
          budgets: [
            if (budgets is List)
              for (final budget in budgets)
                DailyBudgetEntry.fromJson(
                    Map<String, dynamic>.from(budget as Map)),
          ],
        );
      }
    } catch (_) {
      // The RPC may not be deployed yet. Read the two tables instead.
    }
    return _loadContactAndBudgets(userId);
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

  /// The same profile read straight from its tables, for when the RPC is
  /// unavailable. Null leaves the values already shown untouched.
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

  /// Drops pending rows the device now holds as synced. Every screen reads
  /// those from SQLite, and a copy kept here would go stale and hide later
  /// changes to the same row.
  Future<void> _retireSyncedPendingRows() async {
    final pending = state.pendingExpenses;
    if (pending.isEmpty) return;
    final database = await _localDatabaseOrNull();
    if (database == null || !mounted) return;
    try {
      final synced = Set<ExpenseEntry>.identity();
      for (final entry in pending) {
        final row = await database.getTransactionByIdOrClientRecordId(
          entry.id,
          syncStatus: localSyncStatusSynced,
        );
        if (row?.id == entry.id) synced.add(entry);
      }
      if (synced.isEmpty || !mounted) return;
      // Only the exact objects checked are dropped: a row that was edited or
      // replaced while SQLite was being read stays pending.
      final current = state.pendingExpenses;
      final remaining = [
        for (final entry in current)
          if (!synced.contains(entry)) entry,
      ];
      if (remaining.length == current.length) return;
      final remainingIds = {for (final entry in remaining) entry.id};
      for (final entry in synced) {
        if (!remainingIds.contains(entry.id)) {
          _pendingServerExpenseIds.remove(entry.id);
        }
      }
      _optimisticRevision++;
      state = state.copyWith(pendingExpenses: remaining);
    } catch (_) {
      // An unavailable local read must not erase pending user input.
    }
  }

  Future<MonekoDatabase?> _localDatabaseOrNull() async {
    try {
      return await ref.read(localDatabaseProvider.future);
    } catch (error) {
      return null;
    }
  }

  /// Null: none is saved.
  void updatePreferredCurrency(String? currency) {
    state = state.copyWith(
      preferredCurrency: currency?.toUpperCase(),
      clearPreferredCurrency: currency == null,
      contact: state.contact?.copyWith(
        preferredCurrency: currency?.toUpperCase(),
        clearPreferredCurrency: currency == null,
      ),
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
    state = state.copyWith(
      pendingExpenses: _prependDedupedById(
        nextEntry: entry,
        existing: state.pendingExpenses,
      ),
    );
  }

  void removeOptimisticTransactionById(String id) {
    _optimisticRevision++;
    if (id.isNotEmpty) {
      _pendingServerExpenseIds.remove(id);
    }
    state = state.copyWith(
      pendingExpenses: state.pendingExpenses.where((e) => e.id != id).toList(),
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
      pendingExpenses: _prependDedupedById(
        nextEntry: entry,
        existing: state.pendingExpenses,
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
    final aliases = state.pendingExpenses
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
        pendingExpenses: reconcile(state.pendingExpenses),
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
    state = AnalyticsData();
    _pendingServerExpenseIds.clear();
  }
}
