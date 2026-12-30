import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart'
    show supabaseClientProvider;
import 'package:moneko/features/recurring/data/recurring_read_repository.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/utils/reopened_recurring_slots.dart';

final recurringReadRefreshSignalProvider = StateProvider<int>((ref) => 0);

/// Bumped when a delete of a recurring payment is queued, confirmed or
/// refused: loaded series take their excluded dates from SQLite again.
final recurringReopenedSlotsSignalProvider = StateProvider<int>((ref) => 0);

DateTime _userNow(Ref ref) => effectiveNow(
      preferredTimezone: ref.read(appPreferredTimezoneProvider),
    );

@immutable
class RecurringOccurrenceMaterializationQuery {
  const RecurringOccurrenceMaterializationQuery({
    required this.userId,
    required this.householdId,
    required this.recurringId,
    required this.scheduledOccurrenceDate,
  });

  final String userId;
  final String? householdId;
  final String recurringId;
  final DateTime scheduledOccurrenceDate;

  @override
  bool operator ==(Object other) =>
      other is RecurringOccurrenceMaterializationQuery &&
      userId == other.userId &&
      householdId == other.householdId &&
      recurringId == other.recurringId &&
      formatDateOnlyYmd(scheduledOccurrenceDate) ==
          formatDateOnlyYmd(other.scheduledOccurrenceDate);

  @override
  int get hashCode => Object.hash(
        userId,
        householdId,
        recurringId,
        formatDateOnlyYmd(scheduledOccurrenceDate),
      );
}

final recurringOccurrenceMaterializedProvider =
    FutureProvider.family<bool, RecurringOccurrenceMaterializationQuery>(
        (ref, query) async {
  ref.watch(recurringReadRefreshSignalProvider);
  final database = await ref.watch(localDatabaseProvider.future);
  final entries = await database.getTransactionsByScheduledOccurrenceRange(
    userId: query.userId,
    householdId: query.householdId,
    parentRecurringId: query.recurringId,
    startDate: query.scheduledOccurrenceDate,
    endDate: query.scheduledOccurrenceDate,
  );
  return entries.isNotEmpty;
});

enum RecurringSeriesMutationKind { upsert, remove }

@immutable
class RecurringSeriesOptimisticEntry {
  const RecurringSeriesOptimisticEntry({
    required this.mutationId,
    required this.revision,
    required this.kind,
    required this.recurringId,
    required this.sourceHouseholdId,
    required this.transaction,
    this.currentMonthConfirmedAmountDeltaCents,
    this.slotDate,
    this.committedAt,
  });

  final String mutationId;
  final int revision;
  final RecurringSeriesMutationKind kind;
  final String recurringId;
  final String? sourceHouseholdId;
  final RecurringTransaction? transaction;
  final int? currentMonthConfirmedAmountDeltaCents;

  /// The slot that was paid, edited or skipped; null for the series itself.
  final DateTime? slotDate;

  /// When the server had confirmed it.
  final DateTime? committedAt;

  bool get isCommitted => committedAt != null;

  RecurringSeriesOptimisticEntry copyWith({
    RecurringTransaction? transaction,
    int? currentMonthConfirmedAmountDeltaCents,
    DateTime? committedAt,
  }) {
    return RecurringSeriesOptimisticEntry(
      mutationId: mutationId,
      revision: revision,
      kind: kind,
      recurringId: transaction?.id ?? recurringId,
      sourceHouseholdId: sourceHouseholdId,
      transaction: transaction ?? this.transaction,
      currentMonthConfirmedAmountDeltaCents:
          currentMonthConfirmedAmountDeltaCents ??
              this.currentMonthConfirmedAmountDeltaCents,
      slotDate: slotDate,
      committedAt: committedAt ?? this.committedAt,
    );
  }
}

@immutable
class RecurringSeriesOptimisticHandle {
  const RecurringSeriesOptimisticHandle({
    required this.recurringId,
    required this.revision,
    required this.previous,
  });

  final String recurringId;
  final int revision;
  final RecurringSeriesOptimisticEntry? previous;
}

class RecurringSeriesOptimisticNotifier
    extends StateNotifier<Map<String, RecurringSeriesOptimisticEntry>> {
  RecurringSeriesOptimisticNotifier() : super(const {});

  final Map<String, int> _revisions = {};
  final Map<String, RecurringSeriesOptimisticHandle> _handlesByMutation = {};

  RecurringSeriesOptimisticHandle upsert({
    required String mutationId,
    required RecurringTransaction transaction,
    String? sourceHouseholdId,
    int? currentMonthConfirmedAmountDeltaCents,
    DateTime? slotDate,
  }) {
    return _begin(
      mutationId: mutationId,
      recurringId: transaction.id,
      kind: RecurringSeriesMutationKind.upsert,
      sourceHouseholdId: sourceHouseholdId ?? transaction.householdId,
      transaction: transaction,
      currentMonthConfirmedAmountDeltaCents:
          currentMonthConfirmedAmountDeltaCents,
      slotDate: slotDate,
    );
  }

  RecurringSeriesOptimisticHandle remove({
    required String mutationId,
    required String recurringId,
    required String? householdId,
  }) {
    return _begin(
      mutationId: mutationId,
      recurringId: recurringId,
      kind: RecurringSeriesMutationKind.remove,
      sourceHouseholdId: householdId,
      transaction: null,
    );
  }

  bool rollback(RecurringSeriesOptimisticHandle handle) {
    final current = state[handle.recurringId];
    if (current?.revision != handle.revision) return false;
    final next = Map<String, RecurringSeriesOptimisticEntry>.from(state);
    if (handle.previous == null) {
      next.remove(handle.recurringId);
    } else {
      next[handle.recurringId] = handle.previous!;
    }
    state = next;
    return true;
  }

  bool rollbackMutation(String mutationId) {
    final handle = _handlesByMutation[mutationId];
    if (handle == null) return false;
    // A later change made over this one must not bring it back when undone.
    for (final MapEntry(key: id, value: later)
        in _handlesByMutation.entries.toList()) {
      if (later.recurringId == handle.recurringId &&
          later.previous?.revision == handle.revision) {
        _handlesByMutation[id] = RecurringSeriesOptimisticHandle(
          recurringId: later.recurringId,
          revision: later.revision,
          previous: handle.previous,
        );
      }
    }
    return rollback(handle);
  }

  /// Whether [mutationId] changed a series in this session.
  bool shows(String mutationId) => _handlesByMutation.containsKey(mutationId);

  void commitMutation(String mutationId) {
    final handle = _handlesByMutation[mutationId];
    if (handle != null) commit(handle);
  }

  void commit(
    RecurringSeriesOptimisticHandle handle, {
    RecurringTransaction? canonicalTransaction,
  }) {
    final current = state[handle.recurringId];
    if (current?.revision != handle.revision) {
      if (canonicalTransaction != null) {
        rebind(handle.recurringId, canonicalTransaction.id);
      }
      return;
    }
    final next = Map<String, RecurringSeriesOptimisticEntry>.from(state);
    if (canonicalTransaction != null &&
        canonicalTransaction.id != handle.recurringId) {
      next.remove(handle.recurringId);
      final canonicalRevision = (_revisions[canonicalTransaction.id] ?? 0) + 1;
      _revisions[canonicalTransaction.id] = canonicalRevision;
      next[canonicalTransaction.id] = RecurringSeriesOptimisticEntry(
        mutationId: current!.mutationId,
        revision: canonicalRevision,
        kind: RecurringSeriesMutationKind.upsert,
        recurringId: canonicalTransaction.id,
        sourceHouseholdId: current.sourceHouseholdId,
        transaction: canonicalTransaction,
        currentMonthConfirmedAmountDeltaCents:
            current.currentMonthConfirmedAmountDeltaCents,
        slotDate: current.slotDate,
        committedAt: DateTime.now(),
      );
    } else {
      next[handle.recurringId] = current!.copyWith(
        transaction: canonicalTransaction,
        committedAt: DateTime.now(),
      );
    }
    state = next;
  }

  /// A series created offline is stored: what is shown or still pending for
  /// it moves from its local ID to [storedId].
  void rebind(String localId, String storedId) {
    RecurringSeriesOptimisticEntry? moved(
      RecurringSeriesOptimisticEntry? entry,
    ) =>
        entry == null
            ? null
            : RecurringSeriesOptimisticEntry(
                mutationId: entry.mutationId,
                revision: entry.revision,
                kind: entry.kind,
                recurringId: storedId,
                sourceHouseholdId: entry.sourceHouseholdId,
                transaction: entry.transaction?.copyWith(id: storedId),
                currentMonthConfirmedAmountDeltaCents:
                    entry.currentMonthConfirmedAmountDeltaCents,
                slotDate: entry.slotDate,
                committedAt: entry.committedAt,
              );
    final current = state[localId];
    if (current == null || localId == storedId) return;
    for (final MapEntry(key: id, value: handle)
        in _handlesByMutation.entries.toList()) {
      if (handle.recurringId != localId) continue;
      _handlesByMutation[id] = RecurringSeriesOptimisticHandle(
        recurringId: storedId,
        revision: handle.revision,
        previous: moved(handle.previous),
      );
    }
    _revisions[storedId] = _revisions[localId] ?? current.revision;
    state = {...state, storedId: moved(current)!}..remove(localId);
  }

  void reconcile(
    RecurringReadScope scope,
    List<RecurringSeriesSummary> serverItems,
  ) {
    final serverIds = serverItems.map((item) => item.transaction.id).toSet();
    final next = Map<String, RecurringSeriesOptimisticEntry>.from(state);
    var changed = false;
    for (final entry in state.values) {
      // A deleted series never comes back, but another list can still have it.
      if (entry.kind == RecurringSeriesMutationKind.remove ||
          !entry.isCommitted ||
          !_affectsScope(entry, scope)) {
        continue;
      }
      if (serverIds.contains(entry.recurringId)) {
        next.remove(entry.recurringId);
        changed = true;
      }
    }
    if (changed) state = next;
  }

  /// What [apply] adds to the month totals, by the slot it was added for.
  Map<String, int> get countedThisMonth => {
        for (final entry in state.values)
          if ((entry.slotDate, entry.currentMonthConfirmedAmountDeltaCents)
              case (final date?, final delta?))
            recurringSlotKey(entry.recurringId, date): delta,
      };

  /// Changes confirmed before [readAt] are in [base] already.
  List<RecurringSeriesSummary> apply(
    RecurringReadScope scope,
    List<RecurringSeriesSummary> base, {
    DateTime? readAt,
  }) {
    final byId = <String, RecurringSeriesSummary>{
      for (final item in base) item.transaction.id: item,
    };
    for (final entry in state.values) {
      if (!_affectsScope(entry, scope)) continue;
      if (readAt != null && entry.committedAt?.isBefore(readAt) == true) {
        continue;
      }
      final transaction = entry.transaction;
      final previous = transaction == null ? null : byId[transaction.id];
      if (entry.sourceHouseholdId == scope.householdId) {
        byId.remove(entry.recurringId);
      }
      if (entry.kind == RecurringSeriesMutationKind.upsert &&
          transaction != null &&
          transaction.householdId == scope.householdId &&
          scope.normalizedCurrencies.contains(
            transaction.currency.trim().toUpperCase(),
          )) {
        // A series edit is built without the server's history flag. History
        // is never removed by an edit, so a known one is kept: otherwise the
        // pending edit offers Delete, which the server refuses.
        final overlay =
            transaction.hasHistory == null &&
                previous?.transaction.hasHistory == true
            ? transaction.copyWith(
                hasHistory: true,
                canDelete: previous!.transaction.canDelete,
              )
            : transaction;
        byId[transaction.id] = RecurringSeriesSummary(
          transaction: overlay,
          nextOccurrenceDate: transaction.serverNextOccurrenceDate ??
              previous?.nextOccurrenceDate ??
              transaction.getNextOccurrence(DateTime.now()),
          latestActionableOccurrenceDate:
              entry.currentMonthConfirmedAmountDeltaCents == null
                  ? transaction.serverLatestActionableOccurrenceDate
                  : transaction.serverLatestActionableOccurrenceDate ??
                      previous?.latestActionableOccurrenceDate,
          actionableCount: previous?.actionableCount ?? 0,
          currentMonthConfirmedAmountDeltaCents:
              (previous?.currentMonthConfirmedAmountDeltaCents ?? 0) +
                  (entry.currentMonthConfirmedAmountDeltaCents ?? 0),
          // With the slot, its payment was dealt with.
          beforeEdit:
              entry.slotDate == null ? previous?.beforeEdit ?? previous : null,
        );
      }
    }
    return byId.values.toList(growable: false);
  }

  RecurringSeriesOptimisticHandle _begin({
    required String mutationId,
    required String recurringId,
    required RecurringSeriesMutationKind kind,
    required String? sourceHouseholdId,
    required RecurringTransaction? transaction,
    int? currentMonthConfirmedAmountDeltaCents,
    DateTime? slotDate,
  }) {
    final revision = (_revisions[recurringId] ?? 0) + 1;
    _revisions[recurringId] = revision;
    final previous = state[recurringId];
    state = {
      ...state,
      recurringId: RecurringSeriesOptimisticEntry(
        mutationId: mutationId,
        revision: revision,
        kind: kind,
        recurringId: recurringId,
        sourceHouseholdId: sourceHouseholdId,
        transaction: transaction,
        currentMonthConfirmedAmountDeltaCents:
            currentMonthConfirmedAmountDeltaCents,
        slotDate: slotDate,
      ),
    };
    final handle = RecurringSeriesOptimisticHandle(
      recurringId: recurringId,
      revision: revision,
      previous: previous,
    );
    _handlesByMutation[mutationId] = handle;
    return handle;
  }

  bool _affectsScope(
    RecurringSeriesOptimisticEntry entry,
    RecurringReadScope scope,
  ) {
    return entry.sourceHouseholdId == scope.householdId ||
        entry.transaction?.householdId == scope.householdId;
  }
}

final recurringSeriesOptimisticProvider = StateNotifierProvider<
    RecurringSeriesOptimisticNotifier,
    Map<String, RecurringSeriesOptimisticEntry>>(
  (ref) => RecurringSeriesOptimisticNotifier(),
);

@immutable
class RecurringOccurrenceOptimisticEntry {
  const RecurringOccurrenceOptimisticEntry({
    required this.mutationId,
    required this.revision,
    required this.recurringId,
    required this.scheduledOccurrenceDate,
    required this.occurrence,
    this.isCommitted = false,
  });

  final String mutationId;
  final int revision;
  final String recurringId;
  final DateTime scheduledOccurrenceDate;
  final RecurringOccurrenceSummary? occurrence;
  final bool isCommitted;

  String get key =>
      '$recurringId|${formatDateOnlyYmd(scheduledOccurrenceDate)}';

  RecurringOccurrenceOptimisticEntry copyWith({bool? isCommitted}) {
    return RecurringOccurrenceOptimisticEntry(
      mutationId: mutationId,
      revision: revision,
      recurringId: recurringId,
      scheduledOccurrenceDate: scheduledOccurrenceDate,
      occurrence: occurrence,
      isCommitted: isCommitted ?? this.isCommitted,
    );
  }
}

@immutable
class RecurringOccurrenceOptimisticHandle {
  const RecurringOccurrenceOptimisticHandle({
    required this.key,
    required this.revision,
    required this.previous,
  });

  final String key;
  final int revision;
  final RecurringOccurrenceOptimisticEntry? previous;
}

class RecurringOccurrenceOptimisticNotifier
    extends StateNotifier<Map<String, RecurringOccurrenceOptimisticEntry>> {
  RecurringOccurrenceOptimisticNotifier() : super(const {});

  final Map<String, int> _revisions = {};
  // One delete can change the slots of several payments.
  final Map<String, List<RecurringOccurrenceOptimisticHandle>>
      _handlesByMutation = {};

  RecurringOccurrenceOptimisticHandle upsert({
    required String mutationId,
    required RecurringOccurrenceSummary occurrence,
  }) {
    return _begin(
      mutationId: mutationId,
      recurringId: occurrence.recurringId,
      scheduledOccurrenceDate: occurrence.scheduledOccurrenceDate,
      occurrence: occurrence,
    );
  }

  RecurringOccurrenceOptimisticHandle remove({
    required String mutationId,
    required String recurringId,
    required DateTime scheduledOccurrenceDate,
  }) {
    return _begin(
      mutationId: mutationId,
      recurringId: recurringId,
      scheduledOccurrenceDate: scheduledOccurrenceDate,
      occurrence: null,
    );
  }

  bool rollback(RecurringOccurrenceOptimisticHandle handle) {
    final current = state[handle.key];
    if (current?.revision != handle.revision) return false;
    final next = Map<String, RecurringOccurrenceOptimisticEntry>.from(state);
    if (handle.previous == null) {
      next.remove(handle.key);
    } else {
      next[handle.key] = handle.previous!;
    }
    state = next;
    return true;
  }

  bool rollbackMutation(String mutationId) {
    var changed = false;
    for (final handle in _handlesByMutation[mutationId] ??
        const <RecurringOccurrenceOptimisticHandle>[]) {
      changed = rollback(handle) || changed;
      _replacePrevious(handle, handle.previous);
    }
    return changed;
  }

  /// A later change of the slot was made over the entry of [settled]: undoing
  /// that change must show [entry], not a value the server refused.
  void _replacePrevious(
    RecurringOccurrenceOptimisticHandle settled,
    RecurringOccurrenceOptimisticEntry? entry,
  ) {
    for (final handles in _handlesByMutation.values) {
      for (var index = 0; index < handles.length; index++) {
        final later = handles[index];
        if (later.key == settled.key &&
            later.previous?.revision == settled.revision) {
          handles[index] = RecurringOccurrenceOptimisticHandle(
            key: later.key,
            revision: later.revision,
            previous: entry,
          );
        }
      }
    }
  }

  /// Whether [mutationId] changed a slot in this session.
  bool shows(String mutationId) => _handlesByMutation.containsKey(mutationId);

  void commitMutation(String mutationId) {
    _handlesByMutation[mutationId]?.forEach(commit);
  }

  /// Drops what [mutationId] shows, where nothing newer replaced it. False
  /// when it changed no slot in this session.
  bool forgetMutation(String mutationId) {
    final handles = _handlesByMutation.remove(mutationId);
    if (handles == null) return false;
    final next = Map<String, RecurringOccurrenceOptimisticEntry>.from(state);
    for (final handle in handles) {
      if (next[handle.key]?.revision == handle.revision) {
        next.remove(handle.key);
      }
    }
    state = next;
    return true;
  }

  void commit(RecurringOccurrenceOptimisticHandle handle) {
    final current = state[handle.key];
    if (current?.revision != handle.revision) return;
    state = {
      ...state,
      handle.key: current!.copyWith(isCommitted: true),
    };
  }

  void reconcile(
    String recurringId,
    List<RecurringOccurrenceSummary> serverItems,
  ) {
    final serverByDate = <String, RecurringOccurrenceSummary>{
      for (final item in serverItems)
        formatDateOnlyYmd(item.scheduledOccurrenceDate): item,
    };
    final next = Map<String, RecurringOccurrenceOptimisticEntry>.from(state);
    var changed = false;
    for (final entry in state.values) {
      if (!entry.isCommitted || entry.recurringId != recurringId) continue;
      final server =
          serverByDate[formatDateOnlyYmd(entry.scheduledOccurrenceDate)];
      // Without its payment a slot is unpaid, or skipped when it was before.
      final isReconciled = entry.occurrence == null
          ? server == null || server.status == 'pending' || server.isSkipped
          : server?.status == entry.occurrence!.status;
      if (isReconciled) {
        next.remove(entry.key);
        changed = true;
      }
    }
    if (changed) state = next;
  }

  List<RecurringOccurrenceSummary> apply(
    String recurringId,
    List<RecurringOccurrenceSummary> base,
  ) {
    final byDate = <String, RecurringOccurrenceSummary>{
      for (final item in base)
        formatDateOnlyYmd(item.scheduledOccurrenceDate): item,
    };
    for (final entry in state.values) {
      if (entry.recurringId != recurringId) continue;
      final dateKey = formatDateOnlyYmd(entry.scheduledOccurrenceDate);
      if (entry.occurrence == null) {
        byDate.remove(dateKey);
      } else {
        byDate[dateKey] = entry.occurrence!;
      }
    }
    return byDate.values.toList(growable: false)
      ..sort((a, b) =>
          b.scheduledOccurrenceDate.compareTo(a.scheduledOccurrenceDate));
  }

  RecurringOccurrenceOptimisticHandle _begin({
    required String mutationId,
    required String recurringId,
    required DateTime scheduledOccurrenceDate,
    required RecurringOccurrenceSummary? occurrence,
  }) {
    final key = '$recurringId|${formatDateOnlyYmd(scheduledOccurrenceDate)}';
    final revision = (_revisions[key] ?? 0) + 1;
    _revisions[key] = revision;
    final previous = state[key];
    state = {
      ...state,
      key: RecurringOccurrenceOptimisticEntry(
        mutationId: mutationId,
        revision: revision,
        recurringId: recurringId,
        scheduledOccurrenceDate: scheduledOccurrenceDate,
        occurrence: occurrence,
      ),
    };
    final handle = RecurringOccurrenceOptimisticHandle(
      key: key,
      revision: revision,
      previous: previous,
    );
    (_handlesByMutation[mutationId] ??= []).add(handle);
    return handle;
  }
}

final recurringOccurrenceOptimisticProvider = StateNotifierProvider<
    RecurringOccurrenceOptimisticNotifier,
    Map<String, RecurringOccurrenceOptimisticEntry>>(
  (ref) => RecurringOccurrenceOptimisticNotifier(),
);

final recurringReadRemoteDataSourceProvider =
    Provider<RecurringReadRemoteDataSource>((ref) {
  return SupabaseRecurringReadRemoteDataSource(
    ref.watch(supabaseClientProvider),
  );
});

/// After a RECURRING_HAS_HISTORY refusal, marks the series established in the
/// cached reads so the list and sheet offer Stop instead of Delete at once.
/// Call before publishing the recurring refresh signal. A failure only defers
/// the mark to the next fetch.
Future<void> rememberRecurringSeriesHistory(
  Ref ref, {
  required String userId,
  required Set<String> recurringIds,
}) async {
  try {
    final repository = await ref.read(recurringReadRepositoryProvider.future);
    await repository.markSeriesHasHistory(
      userId: userId,
      recurringIds: recurringIds,
    );
  } catch (_) {}
}

final recurringReadRepositoryProvider =
    FutureProvider<RecurringReadRepository>((ref) async {
  return RecurringReadRepository(
    database: await ref.watch(localDatabaseProvider.future),
    remote: ref.watch(recurringReadRemoteDataSourceProvider),
  );
});

@immutable
class RecurringSeriesPageQuery {
  const RecurringSeriesPageQuery({
    required this.scope,
    this.pageSize = 50,
  }) : readsAll = false;

  /// Every series of the scope at once, on as many pages as they take.
  const RecurringSeriesPageQuery.all({required this.scope})
      : pageSize = 100,
        readsAll = true;

  final RecurringReadScope scope;
  final int pageSize;
  final bool readsAll;

  @override
  bool operator ==(Object other) =>
      other is RecurringSeriesPageQuery &&
      scope == other.scope &&
      pageSize == other.pageSize &&
      readsAll == other.readsAll;

  @override
  int get hashCode => Object.hash(scope, pageSize, readsAll);
}

@immutable
class RecurringSeriesListState {
  const RecurringSeriesListState({
    required this.items,
    required this.hasMore,
    required this.nextCursor,
    this.isRefreshing = false,
    this.isLoadingMore = false,
  });

  final List<RecurringSeriesSummary> items;
  final bool hasMore;
  final RecurringSeriesCursor? nextCursor;
  final bool isRefreshing;
  final bool isLoadingMore;

  factory RecurringSeriesListState.fromPage(RecurringSeriesPage page) {
    return RecurringSeriesListState(
      items: page.items,
      hasMore: page.hasMore,
      nextCursor: page.nextCursor,
    );
  }

  RecurringSeriesListState copyWith({
    List<RecurringSeriesSummary>? items,
    bool? hasMore,
    RecurringSeriesCursor? nextCursor,
    bool clearNextCursor = false,
    bool? isRefreshing,
    bool? isLoadingMore,
  }) {
    return RecurringSeriesListState(
      items: items ?? this.items,
      hasMore: hasMore ?? this.hasMore,
      nextCursor: clearNextCursor ? null : nextCursor ?? this.nextCursor,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
    );
  }
}

final recurringSeriesPageProvider = AsyncNotifierProvider.family<
    RecurringSeriesPageNotifier,
    RecurringSeriesListState,
    RecurringSeriesPageQuery>(RecurringSeriesPageNotifier.new);

class RecurringSeriesPageNotifier extends FamilyAsyncNotifier<
    RecurringSeriesListState, RecurringSeriesPageQuery> {
  late RecurringSeriesPageQuery _query;

  Future<RecurringReadRepository> get _repository =>
      ref.read(recurringReadRepositoryProvider.future);

  @override
  Future<RecurringSeriesListState> build(RecurringSeriesPageQuery arg) async {
    _query = arg;
    ref.watch(recurringReadRefreshSignalProvider);
    ref.watch(recurringSeriesOptimisticProvider);
    final repository = await _repository;
    final cached = await _readPages(
      (cursor) => repository.readCachedSeriesPage(
        scope: arg.scope,
        cursor: cursor,
        limit: arg.pageSize,
      ),
    );
    if (cached != null) {
      _scheduleRefresh();
      return _withOptimisticOverlay(cached, repository);
    }
    final page = await _fetchPages(repository);
    _reconcile(page);
    return _withOptimisticOverlay(page, repository);
  }

  Future<RecurringSeriesPage> _fetchPages(
    RecurringReadRepository repository,
  ) async =>
      (await _readPages(
        (cursor) => repository.fetchSeriesPage(
          scope: _query.scope,
          cursor: cursor,
          limit: _query.pageSize,
        ),
      ))!;

  /// The first page, with the others in it if the query reads them all.
  Future<RecurringSeriesPage?> _readPages(
    Future<RecurringSeriesPage?> Function(RecurringSeriesCursor? cursor) read,
  ) async {
    var pages = await read(null);
    while (_query.readsAll && pages != null && pages.nextCursor != null) {
      final next = await read(pages.nextCursor);
      if (next == null) break;
      pages = RecurringSeriesPage(
        items: {
          for (final item in [...pages.items, ...next.items])
            item.transaction.id: item,
        }.values.toList(growable: false),
        hasMore: next.hasMore,
        nextCursor: next.nextCursor,
        cachedAt: pages.cachedAt,
      );
    }
    return pages;
  }

  Future<void> refresh() async {
    final previous = state.valueOrNull;
    if (previous != null) {
      state = AsyncData(previous.copyWith(isRefreshing: true));
    }
    try {
      final page = await _fetchPages(await _repository);
      _reconcile(page);
      state = AsyncData(_withOptimisticOverlay(page, await _repository));
    } catch (error, stackTrace) {
      if (previous != null) {
        state = AsyncData(previous.copyWith(isRefreshing: false));
      } else {
        state = AsyncError(error, stackTrace);
      }
    }
  }

  Future<void> loadMore() async {
    final previous = state.valueOrNull;
    if (previous == null ||
        !previous.hasMore ||
        previous.nextCursor == null ||
        previous.isLoadingMore) {
      return;
    }
    state = AsyncData(previous.copyWith(isLoadingMore: true));
    try {
      final page = await (await _repository).fetchSeriesPage(
        scope: _query.scope,
        cursor: previous.nextCursor,
        limit: _query.pageSize,
      );
      final loaded = withReopenedSummaries(
        page.items,
        (await _repository).reopenedSlots(asOf: page.cachedAt),
        read: page.items.map((item) => item.transaction),
        userNow: () => _userNow(ref),
      );
      final byId = <String, RecurringSeriesSummary>{
        for (final item in previous.items) item.transaction.id: item,
        for (final item in loaded) item.transaction.id: item,
      };
      state = AsyncData(RecurringSeriesListState(
        items: byId.values.toList(growable: false),
        hasMore: page.hasMore,
        nextCursor: page.nextCursor,
      ));
    } catch (_) {
      state = AsyncData(previous.copyWith(isLoadingMore: false));
    }
  }

  void _scheduleRefresh() {
    unawaited(Future<void>(() async {
      await refresh();
    }));
  }

  /// A list read beside the normal one leaves the changes to that one, which
  /// can be older, and goes by the time of its own answer.
  void _reconcile(RecurringSeriesPage page) {
    if (_query.readsAll) return;
    ref
        .read(recurringSeriesOptimisticProvider.notifier)
        .reconcile(_query.scope, page.items);
  }

  RecurringSeriesListState _withOptimisticOverlay(
    RecurringSeriesPage page,
    RecurringReadRepository repository,
  ) {
    return RecurringSeriesListState(
      items: withReopenedSummaries(
        ref
            .read(recurringSeriesOptimisticProvider.notifier)
            .apply(
              _query.scope,
              page.items,
              readAt: _query.readsAll ? page.cachedAt : null,
            ),
        repository.reopenedSlots(asOf: page.cachedAt),
        read: page.items.map((item) => item.transaction),
        countedHere: ref
            .read(recurringSeriesOptimisticProvider.notifier)
            .countedThisMonth,
        userNow: () => _userNow(ref),
      ),
      hasMore: page.hasMore,
      nextCursor: page.nextCursor,
    );
  }
}

final recurringActionableBadgeProvider = AsyncNotifierProvider.family<
    RecurringActionableBadgeNotifier,
    int,
    RecurringReadScope>(RecurringActionableBadgeNotifier.new);

class RecurringActionableBadgeNotifier
    extends FamilyAsyncNotifier<int, RecurringReadScope> {
  late RecurringReadScope _scope;

  Future<RecurringReadRepository> get _repository =>
      ref.read(recurringReadRepositoryProvider.future);

  @override
  Future<int> build(RecurringReadScope arg) async {
    _scope = arg;
    ref.watch(recurringReadRefreshSignalProvider);
    ref.watch(recurringSeriesOptimisticProvider);
    final repository = await _repository;
    final cached = await repository.readCachedBadge(arg);
    if (cached != null) {
      _scheduleRefresh();
      return _withOptimisticSeries(cached, repository);
    }
    final fetched = await repository.fetchBadge(arg);
    return _withOptimisticSeries(fetched, repository);
  }

  Future<void> refresh() async {
    final previous = state.valueOrNull;
    try {
      final repository = await _repository;
      final fetched = await repository.fetchBadge(_scope);
      state = AsyncData(await _withOptimisticSeries(fetched, repository));
    } catch (error, stackTrace) {
      state = previous == null
          ? AsyncError(error, stackTrace)
          : AsyncData(previous);
    }
  }

  void _scheduleRefresh() {
    unawaited(Future<void>(() async {
      await refresh();
    }));
  }

  Future<int> _withOptimisticSeries(
    bool fallback,
    RecurringReadRepository repository,
  ) async {
    final cachedPage = await repository.readCachedSeriesPage(scope: _scope);
    if (cachedPage == null || cachedPage.hasMore) return fallback ? 1 : 0;
    final overlaid = withReopenedSummaries(
      ref
          .read(recurringSeriesOptimisticProvider.notifier)
          .apply(_scope, cachedPage.items),
      repository.reopenedSlots(asOf: cachedPage.cachedAt),
      read: cachedPage.items.map((item) => item.transaction),
      userNow: () => _userNow(ref),
    );
    var count = 0;
    for (final summary in overlaid) {
      if (!summary.hasActionableOccurrence) continue;
      count += summary.actionableCount;
    }
    return count;
  }
}

@immutable
class RecurringSeriesDetailQuery {
  const RecurringSeriesDetailQuery({
    required this.userId,
    required this.recurringId,
  });

  final String userId;
  final String recurringId;

  @override
  bool operator ==(Object other) =>
      other is RecurringSeriesDetailQuery &&
      userId == other.userId &&
      recurringId == other.recurringId;

  @override
  int get hashCode => Object.hash(userId, recurringId);
}

final recurringSeriesDetailProvider = AsyncNotifierProvider.family<
    RecurringSeriesDetailNotifier,
    RecurringTransaction,
    RecurringSeriesDetailQuery>(RecurringSeriesDetailNotifier.new);

class RecurringSeriesDetailNotifier extends FamilyAsyncNotifier<
    RecurringTransaction, RecurringSeriesDetailQuery> {
  late RecurringSeriesDetailQuery _query;

  Future<RecurringReadRepository> get _repository =>
      ref.read(recurringReadRepositoryProvider.future);

  @override
  Future<RecurringTransaction> build(RecurringSeriesDetailQuery arg) async {
    _query = arg;
    ref.watch(recurringReadRefreshSignalProvider);
    final repository = await _repository;
    final cached = await repository.readCachedSeriesDetail(
      userId: arg.userId,
      recurringId: arg.recurringId,
    );
    if (cached != null) {
      _scheduleRefresh();
      return _withReopenedSlots(cached);
    }
    return _withReopenedSlots(await repository.fetchSeriesDetail(
      userId: arg.userId,
      recurringId: arg.recurringId,
    ));
  }

  Future<RecurringTransaction> _withReopenedSlots(
    RecurringTransaction series,
  ) async {
    final repository = await _repository;
    final readAt = await repository.seriesDetailReadAt(
      userId: _query.userId,
      recurringId: _query.recurringId,
    );
    return withReopenedSummaries(
      [
        RecurringSeriesSummary(
          transaction: series,
          nextOccurrenceDate: series.serverNextOccurrenceDate,
          latestActionableOccurrenceDate:
              series.serverLatestActionableOccurrenceDate,
        ),
      ],
      repository.reopenedSlots(asOf: readAt),
      read: [series],
      userNow: () => _userNow(ref),
    ).single.transaction;
  }

  Future<void> refresh() async {
    final previous = state.valueOrNull;
    try {
      state = AsyncData(
        await _withReopenedSlots(await (await _repository).fetchSeriesDetail(
          userId: _query.userId,
          recurringId: _query.recurringId,
        )),
      );
    } catch (error, stackTrace) {
      state = previous == null
          ? AsyncError(error, stackTrace)
          : AsyncData(previous);
    }
  }

  void _scheduleRefresh() {
    unawaited(Future<void>(() async => refresh()));
  }
}

@immutable
class RecurringOccurrenceHistoryQuery {
  const RecurringOccurrenceHistoryQuery({
    required this.userId,
    required this.recurringId,
    this.pageSize = 30,
    this.beforeScheduledDate,
  });

  final String userId;
  final String recurringId;
  final int pageSize;
  final DateTime? beforeScheduledDate;

  @override
  bool operator ==(Object other) =>
      other is RecurringOccurrenceHistoryQuery &&
      userId == other.userId &&
      recurringId == other.recurringId &&
      beforeScheduledDate == other.beforeScheduledDate &&
      pageSize == other.pageSize;

  @override
  int get hashCode =>
      Object.hash(userId, recurringId, pageSize, beforeScheduledDate);
}

@immutable
class RecurringOccurrenceHistoryState {
  const RecurringOccurrenceHistoryState({
    required this.items,
    required this.hasMore,
    required this.nextCursor,
    this.isRefreshing = false,
    this.isLoadingMore = false,
  });

  final List<RecurringOccurrenceSummary> items;
  final bool hasMore;
  final DateTime? nextCursor;
  final bool isRefreshing;
  final bool isLoadingMore;

  factory RecurringOccurrenceHistoryState.fromPage(
    RecurringOccurrencePage page,
  ) {
    return RecurringOccurrenceHistoryState(
      items: page.items,
      hasMore: page.hasMore,
      nextCursor: page.nextCursor,
    );
  }

  RecurringOccurrenceHistoryState copyWith({
    List<RecurringOccurrenceSummary>? items,
    bool? hasMore,
    DateTime? nextCursor,
    bool clearNextCursor = false,
    bool? isRefreshing,
    bool? isLoadingMore,
  }) {
    return RecurringOccurrenceHistoryState(
      items: items ?? this.items,
      hasMore: hasMore ?? this.hasMore,
      nextCursor: clearNextCursor ? null : nextCursor ?? this.nextCursor,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
    );
  }
}

final recurringOccurrenceHistoryProvider = AsyncNotifierProvider.family<
    RecurringOccurrenceHistoryNotifier,
    RecurringOccurrenceHistoryState,
    RecurringOccurrenceHistoryQuery>(RecurringOccurrenceHistoryNotifier.new);

class RecurringOccurrenceHistoryNotifier extends FamilyAsyncNotifier<
    RecurringOccurrenceHistoryState, RecurringOccurrenceHistoryQuery> {
  late RecurringOccurrenceHistoryQuery _query;

  Future<RecurringReadRepository> get _repository =>
      ref.read(recurringReadRepositoryProvider.future);

  @override
  Future<RecurringOccurrenceHistoryState> build(
    RecurringOccurrenceHistoryQuery arg,
  ) async {
    _query = arg;
    ref.watch(recurringReadRefreshSignalProvider);
    ref.watch(recurringOccurrenceOptimisticProvider);
    final repository = await _repository;
    final cached = await repository.readCachedOccurrencePage(
      userId: arg.userId,
      recurringId: arg.recurringId,
      beforeScheduledDate: arg.beforeScheduledDate,
      limit: arg.pageSize,
    );
    if (cached != null) {
      _scheduleRefresh();
      return _withOptimisticOverlay(cached, repository).copyWith(
        isRefreshing: arg.beforeScheduledDate != null,
      );
    }
    final page = await repository.fetchOccurrencePage(
      userId: arg.userId,
      recurringId: arg.recurringId,
      beforeScheduledDate: arg.beforeScheduledDate,
      limit: arg.pageSize,
    );
    ref
        .read(recurringOccurrenceOptimisticProvider.notifier)
        .reconcile(arg.recurringId, page.items);
    return _withOptimisticOverlay(page, repository);
  }

  Future<void> refresh() async {
    final previous = state.valueOrNull;
    if (previous != null) {
      state = AsyncData(previous.copyWith(isRefreshing: true));
    }
    try {
      final page = await (await _repository).fetchOccurrencePage(
        userId: _query.userId,
        recurringId: _query.recurringId,
        beforeScheduledDate: _query.beforeScheduledDate,
        limit: _query.pageSize,
      );
      ref
          .read(recurringOccurrenceOptimisticProvider.notifier)
          .reconcile(_query.recurringId, page.items);
      state = AsyncData(_withOptimisticOverlay(page, await _repository));
    } catch (error, stackTrace) {
      if (previous == null) {
        state = AsyncError(error, stackTrace);
      } else if (_query.beforeScheduledDate != null) {
        state = AsyncError<RecurringOccurrenceHistoryState>(error, stackTrace)
            .copyWithPrevious(
                AsyncData(previous.copyWith(isRefreshing: false)));
      } else {
        state = AsyncData(previous.copyWith(isRefreshing: false));
      }
    }
  }

  Future<void> loadMore() async {
    final previous = state.valueOrNull;
    if (previous == null ||
        !previous.hasMore ||
        previous.nextCursor == null ||
        previous.isLoadingMore) {
      return;
    }
    state = AsyncData(previous.copyWith(isLoadingMore: true));
    try {
      final repository = await _repository;
      final page = await repository.fetchOccurrencePage(
        userId: _query.userId,
        recurringId: _query.recurringId,
        beforeScheduledDate: previous.nextCursor,
        limit: _query.pageSize,
      );
      final current = state.valueOrNull;
      // The history was read again meanwhile and goes on from its own page.
      if (current?.nextCursor != previous.nextCursor) return;
      final byId = <String, RecurringOccurrenceSummary>{
        for (final item in current!.items) item.id: item,
        for (final item in withoutDeletedPayments(
          page.items,
          repository.deletedTransactionIds,
        ))
          item.id: item,
      };
      state = AsyncData(RecurringOccurrenceHistoryState(
        items: byId.values.toList(growable: false)
          ..sort((a, b) =>
              b.scheduledOccurrenceDate.compareTo(a.scheduledOccurrenceDate)),
        hasMore: page.hasMore,
        nextCursor: page.nextCursor,
      ));
    } catch (_) {
      state = AsyncData(
          (state.valueOrNull ?? previous).copyWith(isLoadingMore: false));
    }
  }

  void _scheduleRefresh() {
    unawaited(Future<void>(() async => refresh()));
  }

  RecurringOccurrenceHistoryState _withOptimisticOverlay(
    RecurringOccurrencePage page,
    RecurringReadRepository repository,
  ) {
    return RecurringOccurrenceHistoryState(
      items: ref
          .read(recurringOccurrenceOptimisticProvider.notifier)
          .apply(
            _query.recurringId,
            withoutDeletedPayments(
              page.items,
              repository.deletedTransactionIds,
            ),
          ),
      hasMore: page.hasMore,
      nextCursor: page.nextCursor,
    );
  }
}

@immutable
class RecurringOccurrenceDetailQuery {
  const RecurringOccurrenceDetailQuery({
    required this.userId,
    required this.occurrenceId,
  });

  final String userId;
  final String occurrenceId;

  @override
  bool operator ==(Object other) =>
      other is RecurringOccurrenceDetailQuery &&
      userId == other.userId &&
      occurrenceId == other.occurrenceId;

  @override
  int get hashCode => Object.hash(userId, occurrenceId);
}

final recurringOccurrenceDetailProvider = AsyncNotifierProvider.family<
    RecurringOccurrenceDetailNotifier,
    RecurringOccurrenceDetail,
    RecurringOccurrenceDetailQuery>(RecurringOccurrenceDetailNotifier.new);

class RecurringOccurrenceDetailNotifier extends FamilyAsyncNotifier<
    RecurringOccurrenceDetail, RecurringOccurrenceDetailQuery> {
  late RecurringOccurrenceDetailQuery _query;

  Future<RecurringReadRepository> get _repository =>
      ref.read(recurringReadRepositoryProvider.future);

  @override
  Future<RecurringOccurrenceDetail> build(
    RecurringOccurrenceDetailQuery arg,
  ) async {
    _query = arg;
    ref.watch(recurringReadRefreshSignalProvider);
    final repository = await _repository;
    final cached = await repository.readCachedOccurrenceDetail(
      userId: arg.userId,
      occurrenceId: arg.occurrenceId,
    );
    if (cached != null) {
      _scheduleRefresh();
      return cached;
    }
    return repository.fetchOccurrenceDetail(
      userId: arg.userId,
      occurrenceId: arg.occurrenceId,
    );
  }

  Future<void> refresh() async {
    final previous = state.valueOrNull;
    try {
      state = AsyncData(await (await _repository).fetchOccurrenceDetail(
        userId: _query.userId,
        occurrenceId: _query.occurrenceId,
      ));
    } catch (error, stackTrace) {
      state = previous == null
          ? AsyncError(error, stackTrace)
          : AsyncData(previous);
    }
  }

  void _scheduleRefresh() {
    unawaited(Future<void>(() async => refresh()));
  }
}
