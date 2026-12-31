import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/dashboard_snapshot_models.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';
import 'package:moneko/features/home/presentation/utils/converted_transaction_summary.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/entities/household_summary.dart';
import 'package:moneko/features/households/domain/entities/shared_budget.dart';
import 'package:moneko/features/households/domain/utils/settlement_net_calculator.dart';
import 'package:moneko/features/households/presentation/providers/cached_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';

// ============================================================================
// SETTLEMENT OVERVIEW (combined splits + payments for settlement UI)
// ============================================================================

class SettlementOverviewData {
  final List<ExpenseSplitGroup> splits;
  final List<SettlementPaymentRecord> payments;

  const SettlementOverviewData({
    required this.splits,
    required this.payments,
  });
}

class _SettlementOverviewRefreshSnapshot {
  const _SettlementOverviewRefreshSnapshot({
    required this.splits,
    required this.payments,
    required this.durablePendingPayments,
  });

  final List<ExpenseSplitGroup> splits;
  final List<SettlementPaymentRecord> payments;
  final List<SettlementPaymentRecord> durablePendingPayments;
}

class _SettlementOverviewRefreshCache {
  final _entries = <String, _SettlementOverviewRefreshSnapshot>{};

  _SettlementOverviewRefreshSnapshot? operator [](String key) => _entries[key];

  void put(String key, _SettlementOverviewRefreshSnapshot snapshot) {
    _entries[key] = snapshot;
  }
}

final _settlementOverviewRefreshCacheProvider =
    Provider<_SettlementOverviewRefreshCache>(
  (ref) => _SettlementOverviewRefreshCache(),
);

/// Combined local projection of cached splits and settlement payments.
///
/// Not used for displayed settlement amounts: the Home settlement card and
/// the settle-up sheet both read [householdPairwiseSettlementBalancesV2Provider]
/// so they can never disagree. This projection is derived from the persisted
/// split cache, which may lag the server after an expense mutation.
///
/// - Loading: when either input is loading with no cached value.
/// - Error: when either input errors with no cached value.
/// - Data: when both have usable values.
final settlementOverviewProvider =
    Provider.autoDispose.family<AsyncValue<SettlementOverviewData>, String>(
  (ref, householdId) {
    final currentUserId = ref.watch(authProvider).uid;
    final refreshCache = ref.read(_settlementOverviewRefreshCacheProvider);
    final cacheKey = '$currentUserId|$householdId';
    final retained = refreshCache[cacheKey];
    final splitsAsync = ref.watch(
      cachedHouseholdSplitsProvider(
        HouseholdSplitsParams(householdId: householdId),
      ),
    );
    final paymentsAsync = ref.watch(
      householdSettlementPaymentsProvider(householdId),
    );

    final splits = splitsAsync.valueOrNull ?? retained?.splits;
    final payments = paymentsAsync.valueOrNull ?? retained?.payments;
    final optimisticSplits = ref.watch(
      householdOptimisticSplitsProvider.select(
        (state) => state[householdId] ?? const <ExpenseSplitGroup>[],
      ),
    );
    final optimisticPayments = ref.watch(
      optimisticSettlementPaymentsProvider.select(
        (state) => state[householdId] ?? const <SettlementPaymentRecord>[],
      ),
    );
    final durablePendingPaymentsAsync = ref.watch(
      pendingHouseholdSettlementPaymentsProvider(householdId),
    );
    final durablePendingPayments = durablePendingPaymentsAsync.valueOrNull ??
        retained?.durablePendingPayments;

    // If either has errored and has no usable cached value, propagate error.
    if (splits == null && splitsAsync.hasError) {
      return AsyncValue.error(
        splitsAsync.error!,
        splitsAsync.stackTrace ?? StackTrace.current,
      );
    }
    if (payments == null && paymentsAsync.hasError) {
      return AsyncValue.error(
        paymentsAsync.error!,
        paymentsAsync.stackTrace ?? StackTrace.current,
      );
    }
    if (durablePendingPayments == null &&
        durablePendingPaymentsAsync.hasError) {
      return AsyncValue.error(
        durablePendingPaymentsAsync.error!,
        durablePendingPaymentsAsync.stackTrace ?? StackTrace.current,
      );
    }

    // If either is still loading with no cached value, show loading.
    if (splits == null || payments == null || durablePendingPayments == null) {
      return const AsyncValue.loading();
    }

    if (splitsAsync.valueOrNull != null &&
        paymentsAsync.valueOrNull != null &&
        durablePendingPaymentsAsync.valueOrNull != null) {
      refreshCache.put(
        cacheKey,
        _SettlementOverviewRefreshSnapshot(
          splits: splitsAsync.valueOrNull!,
          payments: paymentsAsync.valueOrNull!,
          durablePendingPayments: durablePendingPaymentsAsync.valueOrNull!,
        ),
      );
    }

    return AsyncValue.data(SettlementOverviewData(
      splits: mergeHouseholdSplits(splits, optimisticSplits),
      // The session overlay gives an immediate result after enqueue. As soon as
      // SQLite is available, its durable overlay replaces it to avoid double
      // counting the same mutation and to survive an app restart.
      payments: mergeSettlementPayments(
        confirmed: payments,
        pending: [...durablePendingPayments, ...optimisticPayments],
      ),
    ));
  },
);

final _databaseUuidPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// The complete local-first input set shared by household aggregate cards.
///
/// Cards must consume this projection instead of independently turning an
/// unresolved provider into an empty list. During refresh, the retained
/// projection is merged with the current optimistic overlays so a new or
/// edited transaction is visible immediately without a false zero/fallback.
class HouseholdDashboardProjection {
  const HouseholdDashboardProjection({
    required this.actualExpenses,
    required this.expensesWithRecurring,
    required this.splits,
    required this.recurringTransactions,
    this.hasDeferredSplitReferences = false,
  });

  final List<ExpenseEntry> actualExpenses;
  final List<ExpenseEntry> expensesWithRecurring;
  final List<ExpenseSplitGroup> splits;
  final List<RecurringTransaction> recurringTransactions;
  final bool hasDeferredSplitReferences;
}

class _HouseholdDashboardProjectionRefreshCache {
  final _entries = <DashboardScopeQuery, HouseholdDashboardProjection>{};

  HouseholdDashboardProjection? operator [](DashboardScopeQuery query) =>
      _entries[query];

  void put(
    DashboardScopeQuery query,
    HouseholdDashboardProjection projection,
  ) {
    _entries[query] = projection;
  }
}

final _householdDashboardProjectionRefreshCacheProvider =
    Provider<_HouseholdDashboardProjectionRefreshCache>(
  (ref) => _HouseholdDashboardProjectionRefreshCache(),
);

List<ExpenseEntry> mergeHouseholdDashboardExpenses({
  required List<ExpenseEntry> base,
  required List<ExpenseEntry> localOverlay,
  required DashboardScopeQuery query,
  required List<ExpenseEntry> optimisticExpenses,
  required Set<String> deletedIds,
  int? limit,
}) {
  final merged = mergeHouseholdExpenses(
    mergeDashboardTransactionsWithLocalOverlay(
      base: base,
      localOverlay: localOverlay,
      query: query,
    ),
    optimisticExpenses,
    deletedIds: deletedIds,
  );
  if (limit == null || limit < 0 || merged.length <= limit) return merged;
  return merged.take(limit).toList(growable: false);
}

Set<String> householdDashboardReferencedSplitGroupIds({
  required Iterable<ExpenseEntry> actualExpenses,
  required Iterable<RecurringTransaction> recurringTransactions,
}) =>
    {
      ...actualExpenses
          .map((entry) => entry.splitGroupId?.trim())
          .whereType<String>()
          .where(_databaseUuidPattern.hasMatch),
      ...recurringTransactions
          .map((transaction) => transaction.splitGroupId?.trim())
          .whereType<String>()
          .where(_databaseUuidPattern.hasMatch),
    };

/// Shared stale-while-revalidate source for household aggregate cards.
///
/// It is intentionally scoped by [DashboardScopeQuery], which includes user,
/// household, currencies, and date range. The refresh cache is in-memory only;
/// dashboard SQLite snapshots remain the restart source of truth.
final householdDashboardProjectionProvider = Provider.autoDispose
    .family<AsyncValue<HouseholdDashboardProjection>, DashboardScopeQuery>(
  (ref, query) {
    final householdId = query.householdId?.trim();
    if (query.userId.isEmpty || householdId == null || householdId.isEmpty) {
      return const AsyncValue.data(
        HouseholdDashboardProjection(
          actualExpenses: <ExpenseEntry>[],
          expensesWithRecurring: <ExpenseEntry>[],
          splits: <ExpenseSplitGroup>[],
          recurringTransactions: <RecurringTransaction>[],
        ),
      );
    }

    final refreshCache = ref.read(
      _householdDashboardProjectionRefreshCacheProvider,
    );
    final retained = refreshCache[query];
    final transactionsAsync = ref.watch(
      dashboardCalendarTransactionsProvider(query),
    );
    final localOverlay = ref.watch(
      dashboardLocalOverlayTransactionsProvider(query),
    );
    final optimisticExpenses = ref.watch(
      householdOptimisticExpensesProvider.select(
        (state) => state[householdId] ?? const <ExpenseEntry>[],
      ),
    );
    final deletedIds = ref.watch(
      householdOptimisticDeletedExpenseIdsProvider.select(
        (state) => state[householdId] ?? const <String>{},
      ),
    );
    final splitsAsync = ref.watch(householdDashboardSplitsProvider(query));
    final optimisticSplits = ref.watch(
      householdOptimisticSplitsProvider.select(
        (state) => state[householdId] ?? const <ExpenseSplitGroup>[],
      ),
    );
    final recurringState = ref.watch(
      recurringTransactionsProvider(householdId),
    );
    final occurrenceResolution =
        query.startDate == null || query.endDate == null
            ? const RecurringOccurrenceProjectionResolution()
            : ref.watch(recurringOccurrenceProjectionResolutionProvider(
                RecurringOccurrenceProjectionResolutionQuery(
                  userId: query.userId,
                  householdId: householdId,
                  startDate: query.startDate!,
                  endDate: query.endDate!,
                ),
              ));
    if (!recurringState.hasLoadedOnce) {
      final recurringNotifier = ref.read(
        recurringTransactionsProvider(householdId).notifier,
      );
      Future.microtask(() {
        recurringNotifier.loadRecurringTransactions(query.userId);
      });
    }

    final dependencyState = householdDashboardDependencyState(
      <AsyncValue<Object?>>[
        transactionsAsync,
        splitsAsync,
        recurringState.data,
      ],
    );

    List<ExpenseEntry> resolveExpenses(List<ExpenseEntry> base) =>
        mergeHouseholdDashboardExpenses(
          base: base,
          localOverlay: localOverlay,
          query: query,
          optimisticExpenses: optimisticExpenses,
          deletedIds: deletedIds,
        );

    HouseholdDashboardProjection buildProjection({
      required List<ExpenseEntry> baseExpenses,
      required List<ExpenseSplitGroup> baseSplits,
      required List<RecurringTransaction> recurringTransactions,
      HouseholdDashboardProjection? retainedProjection,
    }) {
      final splitAwareSnapshot = stabilizeHouseholdExpenseSplitSnapshot(
        expenses: resolveExpenses(baseExpenses),
        // Do not pre-deduplicate these candidates by expense id. During
        // reconciliation a provisional and canonical group can coexist; the
        // transaction's splitGroupId selects the one that belongs to it.
        splitCandidates: [...optimisticSplits, ...baseSplits],
        retained: retainedProjection == null
            ? null
            : HouseholdSplitAwareExpenseSnapshot(
                expenses: retainedProjection.actualExpenses,
                splits: retainedProjection.splits,
                hasDeferredSplitReferences:
                    retainedProjection.hasDeferredSplitReferences,
              ),
      );
      final actualExpenses = splitAwareSnapshot.expenses;
      final expensesWithRecurring =
          query.startDate == null || query.endDate == null
              ? actualExpenses
              : mergeActualExpensesWithProjectedRecurring(
                  actualExpenses: actualExpenses,
                  recurringTransactions: const [],
                  rangeStart: query.startDate!,
                  rangeEnd: query.endDate!,
                  confirmedOccurrenceSuppressionEntries:
                      occurrenceResolution.suppressionEntries,
                  selectedCurrency: query.selectedCurrency ?? 'USD',
                  selectedCurrencies: query.normalizedCurrencies,
                  includeFutureOccurrences: true,
                );
      return HouseholdDashboardProjection(
        actualExpenses: actualExpenses,
        expensesWithRecurring: expensesWithRecurring,
        splits: splitAwareSnapshot.splits,
        recurringTransactions: recurringTransactions,
        hasDeferredSplitReferences:
            splitAwareSnapshot.hasDeferredSplitReferences,
      );
    }

    final baseExpenses = transactionsAsync.valueOrNull;
    final baseSplits = splitsAsync.valueOrNull;
    final recurringTransactions = recurringState.data.valueOrNull;
    if (baseExpenses != null &&
        baseSplits != null &&
        recurringTransactions != null) {
      final projection = buildProjection(
        baseExpenses: baseExpenses,
        baseSplits: baseSplits,
        recurringTransactions: recurringTransactions,
      );
      if (!projection.hasDeferredSplitReferences) {
        refreshCache.put(query, projection);
      }
      return AsyncValue.data(projection);
    }

    if (retained != null) {
      final projection = buildProjection(
        baseExpenses: baseExpenses ?? retained.actualExpenses,
        baseSplits: baseSplits ?? retained.splits,
        recurringTransactions:
            recurringTransactions ?? retained.recurringTransactions,
        retainedProjection: retained,
      );
      return AsyncValue.data(projection);
    }

    if (dependencyState.hasError) {
      return AsyncValue.error(
        dependencyState.error!,
        dependencyState.stackTrace ?? StackTrace.current,
      );
    }
    return const AsyncValue.loading();
  },
);

class _HouseholdDerivedSummaryCacheKey {
  const _HouseholdDerivedSummaryCacheKey({
    required this.userId,
    required this.params,
    required this.includeBudgets,
    required this.countedUntil,
  });

  final String userId;
  final HouseholdSummaryParams params;
  final bool includeBudgets;
  final DateTime countedUntil;

  @override
  bool operator ==(Object other) =>
      other is _HouseholdDerivedSummaryCacheKey &&
      userId == other.userId &&
      params == other.params &&
      includeBudgets == other.includeBudgets &&
      countedUntil == other.countedUntil;

  @override
  int get hashCode =>
      Object.hash(userId, params, includeBudgets, countedUntil);
}

/// Keeps the last complete, scope-specific derived summary visible while one
/// of its local-first inputs refreshes. This cache is intentionally in-memory:
/// persisted transaction/member/budget caches remain the restart source of
/// truth, while this only prevents an in-session refresh from blanking cards.
class _HouseholdDerivedSummaryRefreshCache {
  final _entries = <_HouseholdDerivedSummaryCacheKey, HouseholdSummary>{};

  HouseholdSummary? operator [](_HouseholdDerivedSummaryCacheKey key) =>
      _entries[key];

  void put(_HouseholdDerivedSummaryCacheKey key, HouseholdSummary summary) {
    _entries[key] = summary;
  }
}

final _householdDerivedSummaryRefreshCacheProvider =
    Provider<_HouseholdDerivedSummaryRefreshCache>(
  (ref) => _HouseholdDerivedSummaryRefreshCache(),
);

/// A refresh must not replace a complete household card with a loading state.
/// Without a retained value, callers should use the normal initial-loading or
/// error state.
AsyncValue<HouseholdSummary?>? retainHouseholdSummaryDuringRefresh({
  required AsyncValue<bool> dependencyState,
  required HouseholdSummary? retainedSummary,
}) {
  if (retainedSummary == null) return null;
  if (dependencyState.hasError || !dependencyState.hasValue) {
    return AsyncValue<HouseholdSummary?>.data(retainedSummary);
  }
  return null;
}

final householdDashboardSplitsProvider = Provider.autoDispose
    .family<AsyncValue<List<ExpenseSplitGroup>>, DashboardScopeQuery>(
  (ref, query) {
    final householdId = query.householdId?.trim();
    if (query.userId.isEmpty || householdId == null || householdId.isEmpty) {
      return const AsyncValue.data(<ExpenseSplitGroup>[]);
    }

    final transactionsAsync =
        ref.watch(dashboardCalendarTransactionsProvider(query));
    final baseTransactions = transactionsAsync.valueOrNull;
    if (baseTransactions == null) {
      if (transactionsAsync.hasError) {
        return AsyncValue.error(
          transactionsAsync.error!,
          transactionsAsync.stackTrace ?? StackTrace.current,
        );
      }
      return const AsyncValue.loading();
    }

    final localOverlay = ref.watch(
      dashboardLocalOverlayTransactionsProvider(query),
    );
    final optimisticExpenses = ref.watch(
      householdOptimisticExpensesProvider.select(
        (state) => state[householdId] ?? const <ExpenseEntry>[],
      ),
    );
    final deletedIds = ref.watch(
      householdOptimisticDeletedExpenseIdsProvider.select(
        (state) => state[householdId] ?? const <String>{},
      ),
    );
    final mergedExpenses = mergeHouseholdDashboardExpenses(
      base: baseTransactions,
      localOverlay: localOverlay,
      query: query,
      optimisticExpenses: optimisticExpenses,
      deletedIds: deletedIds,
    );
    // A projected recurring occurrence inherits its template's split-group ID.
    // That group is not referenced by a materialized transaction until the
    // occurrence is confirmed, so include it explicitly. Otherwise household
    // cards see the projection without its member allocations and attribute the
    // whole amount to the series creator.
    final recurringState =
        ref.watch(recurringTransactionsProvider(householdId));
    final referencedIds = householdDashboardReferencedSplitGroupIds(
      actualExpenses: mergedExpenses,
      recurringTransactions:
          recurringState.data.valueOrNull ?? const <RecurringTransaction>[],
    );
    final legacyOptimisticSplitExpenseIds = mergedExpenses
        .where(
          (entry) =>
              entry.splitGroupId?.trim().startsWith('optimistic_split_') ==
              true,
        )
        .map((entry) => entry.id)
        .toSet();
    if (referencedIds.isEmpty && legacyOptimisticSplitExpenseIds.isEmpty) {
      return const AsyncValue.data(<ExpenseSplitGroup>[]);
    }

    final legacySplitsAsync = legacyOptimisticSplitExpenseIds.isEmpty
        ? null
        : ref.watch(
            cachedHouseholdSplitsProvider(
              HouseholdSplitsParams(householdId: householdId),
            ),
          );
    final legacySplits = legacySplitsAsync?.valueOrNull;
    if (legacySplitsAsync != null && legacySplits == null) {
      if (legacySplitsAsync.hasError) {
        return AsyncValue.error(
          legacySplitsAsync.error!,
          legacySplitsAsync.stackTrace ?? StackTrace.current,
        );
      }
      return const AsyncValue.loading();
    }

    final legacyGroups = legacySplits
            ?.where(
              (group) =>
                  legacyOptimisticSplitExpenseIds.contains(group.expenseId),
            )
            .toList(growable: false) ??
        const <ExpenseSplitGroup>[];
    if (referencedIds.isEmpty) {
      return AsyncValue.data(legacyGroups);
    }

    final serverSplitsAsync = ref.watch(
      householdHomeSplitGroupsProvider(
        HouseholdHomeSplitGroupsParams(
          userId: query.userId,
          householdId: householdId,
          splitGroupIds: referencedIds,
        ),
      ),
    );
    final serverSplits = serverSplitsAsync.valueOrNull;
    if (serverSplits == null) {
      if (serverSplitsAsync.hasError) {
        return AsyncValue.error(
          serverSplitsAsync.error!,
          serverSplitsAsync.stackTrace ?? StackTrace.current,
        );
      }
      return const AsyncValue.loading();
    }

    final groupsById = <String, ExpenseSplitGroup>{
      for (final group in serverSplits) group.id: group,
      for (final group in legacyGroups) group.id: group,
    };
    return AsyncValue.data(groupsById.values.toList(growable: false));
  },
);

AsyncValue<bool> householdDashboardDependencyState(
  Iterable<AsyncValue<Object?>> dependencies,
) {
  for (final dependency in dependencies) {
    if (dependency.valueOrNull == null && dependency.hasError) {
      return AsyncValue.error(
        dependency.error!,
        dependency.stackTrace ?? StackTrace.current,
      );
    }
  }

  for (final dependency in dependencies) {
    if (dependency.valueOrNull == null) {
      return const AsyncValue.loading();
    }
  }

  return const AsyncValue.data(true);
}

final householdDerivedSummaryProvider = Provider.autoDispose
    .family<AsyncValue<HouseholdSummary?>, HouseholdSummaryParams>(
  (ref, params) => _buildHouseholdDerivedSummary(
    ref,
    params,
    includeBudgets: true,
  ),
);

final householdDerivedSummaryWithoutBudgetsProvider = Provider.autoDispose
    .family<AsyncValue<HouseholdSummary?>, HouseholdSummaryParams>(
  (ref, params) => _buildHouseholdDerivedSummary(
    ref,
    params,
    includeBudgets: false,
  ),
);

AsyncValue<HouseholdSummary?> _buildHouseholdDerivedSummary(
  Ref ref,
  HouseholdSummaryParams params, {
  required bool includeBudgets,
}) {
  final currentUserId = ref.watch(currentUserIdProvider);
  if (currentUserId == null || currentUserId.isEmpty) {
    return const AsyncValue.data(null);
  }
  final rangeStart = _normalizeDate(DateTime.parse(params.startDate));
  final rangeEnd = _normalizeDate(DateTime.parse(params.endDate));
  final today = ref.watch(homeTodayProvider);
  final countedUntil = homeEndUntilToday(rangeEnd, today);
  final summaryCacheKey = _HouseholdDerivedSummaryCacheKey(
    userId: currentUserId,
    params: params,
    includeBudgets: includeBudgets,
    countedUntil: countedUntil,
  );
  final summaryRefreshCache = ref.read(
    _householdDerivedSummaryRefreshCacheProvider,
  );
  final retainedSummary = summaryRefreshCache[summaryCacheKey];
  final selectedCurrencies = ref.watch(
    homeFilterProvider.select((state) => state.normalizedSelectedCurrencies),
  );
  AsyncValue<HouseholdDashboardProjection> watchProjectionFrom(
    DateTime start,
  ) =>
      ref.watch(
        householdDashboardProjectionProvider(
          DashboardScopeQuery(
            userId: currentUserId,
            householdId: params.householdId,
            selectedCurrency: params.currency,
            selectedCurrencies: selectedCurrencies,
            startDate: start,
            endDate: rangeEnd,
          ),
        ),
      );
  final projectionAsync = watchProjectionFrom(rangeStart);
  final membersAsync = ref.watch(householdMembersProvider(params.householdId));
  final budgetsAsync = includeBudgets
      ? ref.watch(householdBudgetsProvider(params.householdId))
      : const AsyncValue<List<SharedBudget>>.data(<SharedBudget>[]);
  final budgetStarts = {
    for (final budget in budgetsAsync.valueOrNull ?? const <SharedBudget>[])
      if (_isBudgetShown(
        budget,
        userId: currentUserId,
        currency: params.currency.toUpperCase(),
      ))
        budget: _budgetPeriodStart(
          budget.period,
          countedUntil,
          financialMonthStartDay:
              ref.watch(homePeriodFinancialMonthStartDayProvider),
        ),
  };
  // Home's own days hold every later start.
  final earlierProjections = {
    for (final start in budgetStarts.values.toSet())
      if (start.isBefore(rangeStart)) start: watchProjectionFrom(start),
  };

  final dependencyState = householdDashboardDependencyState(
    <AsyncValue<Object?>>[
      projectionAsync,
      membersAsync,
      budgetsAsync,
      ...earlierProjections.values,
    ],
  );
  if (dependencyState.hasError) {
    final retained = retainHouseholdSummaryDuringRefresh(
      dependencyState: dependencyState,
      retainedSummary: retainedSummary,
    );
    if (retained != null) return retained;
    return AsyncValue.error(
      dependencyState.error!,
      dependencyState.stackTrace ?? StackTrace.current,
    );
  }
  if (!dependencyState.hasValue) {
    final retained = retainHouseholdSummaryDuringRefresh(
      dependencyState: dependencyState,
      retainedSummary: retainedSummary,
    );
    if (retained != null) return retained;
    return const AsyncValue.loading();
  }

  final members = membersAsync.valueOrNull!;
  final shouldConvertCurrencies =
      selectedCurrencies != null && selectedCurrencies.length > 1;
  final rates = ref.watch(currencyRateTableProvider).valueOrNull ??
      const CurrencyRateTable(
        baseCurrency: 'USD',
        rates: CurrencyRates.rates,
        isStale: true,
      );
  _CountedEntries countedEntries(HouseholdDashboardProjection projection) {
    // Only Home's cards read this summary, and they stop at today.
    final expenses = homeEntriesUntilToday(
      projection.expensesWithRecurring,
      today,
    );
    return shouldConvertCurrencies
        ? (
            expenses: convertTransactionsToCurrency(
              expenses,
              targetCurrency: params.currency,
              rates: rates,
            ),
            splits: _convertSplitGroupsToCurrency(
              projection.splits,
              targetCurrency: params.currency,
              rates: rates,
            ),
          )
        : (expenses: expenses, splits: projection.splits);
  }

  final counted = countedEntries(projectionAsync.valueOrNull!);
  final earlierCounted = {
    for (final MapEntry(:key, :value) in earlierProjections.entries)
      key: countedEntries(value.valueOrNull!),
  };

  final summary = _buildHouseholdSummary(
    params: params,
    expenses: counted.expenses,
    splits: counted.splits,
    members: members,
    budgets: _buildBudgetStatuses({
      for (final MapEntry(key: budget, value: start) in budgetStarts.entries)
        budget: _calculateBudgetSpent(
          budget: budget,
          entries: earlierCounted[start] ?? counted,
          rangeStart: start,
          rangeEnd: countedUntil,
        ),
    }),
  );

  summaryRefreshCache.put(summaryCacheKey, summary);

  return AsyncValue.data(summary);
}

List<ExpenseSplitGroup> _convertSplitGroupsToCurrency(
  List<ExpenseSplitGroup> groups, {
  required String targetCurrency,
  required CurrencyRateTable rates,
}) {
  final normalizedTarget = targetCurrency.trim().toUpperCase();
  return groups.map((group) {
    final sourceCurrency = group.currency.trim().toUpperCase().isEmpty
        ? normalizedTarget
        : group.currency.trim().toUpperCase();
    return ExpenseSplitGroup(
      id: group.id,
      householdId: group.householdId,
      expenseId: group.expenseId,
      payerUserId: group.payerUserId,
      splitType: group.splitType,
      currency: normalizedTarget,
      totalAmountCents: convertAmountCentsToCurrency(
        group.totalAmountCents,
        fromCurrency: sourceCurrency,
        targetCurrency: normalizedTarget,
        rates: rates,
      ),
      description: group.description,
      createdAt: group.createdAt,
      updatedAt: group.updatedAt,
      payerEmail: group.payerEmail,
      isRecurringTemplate: group.isRecurringTemplate,
      expenseDeleted: group.expenseDeleted,
      isIncome: group.isIncome,
      splitLines: group.splitLines?.map((line) {
        final amountCents = line.amountCents;
        return ExpenseSplitLine(
          id: line.id,
          splitGroupId: line.splitGroupId,
          userId: line.userId,
          amountCents: amountCents == null
              ? null
              : convertAmountCentsToCurrency(
                  amountCents,
                  fromCurrency: sourceCurrency,
                  targetCurrency: normalizedTarget,
                  rates: rates,
                ),
          percentage: line.percentage,
          shares: line.shares,
          isSettled: line.isSettled,
          settledAt: line.settledAt,
          createdAt: line.createdAt,
          updatedAt: line.updatedAt,
          userEmail: line.userEmail,
          userName: line.userName,
          settledByUserId: line.settledByUserId,
        );
      }).toList(growable: false),
    );
  }).toList(growable: false);
}

HouseholdSummary _buildHouseholdSummary({
  required HouseholdSummaryParams params,
  required List<ExpenseEntry> expenses,
  required List<ExpenseSplitGroup> splits,
  required List<HouseholdMember> members,
  required List<BudgetStatus> budgets,
}) {
  final currency = params.currency.toUpperCase();
  final rangeStart = _normalizeDate(DateTime.parse(params.startDate));
  final rangeEnd = _normalizeDate(DateTime.parse(params.endDate));

  final splitById = {
    for (final g in splits) g.id: g,
  };

  final contributionByUser = <String, _MemberContributionBuilder>{};

  int totalExpenseCents = 0;
  int transactionCount = 0;

  for (final e in expenses) {
    if (!_expenseMatchesCurrency(e, currency)) continue;
    if (!_expenseInRange(e, rangeStart, rangeEnd)) continue;

    transactionCount += 1;

    if (e.countsTowardIncome) continue;
    if (e.effectiveSpendingMultiplier == 0) continue;
    final amount = e.amountCents.abs() * e.effectiveSpendingMultiplier;

    totalExpenseCents += amount;

    final groupId = e.splitGroupId;
    final group = groupId != null ? splitById[groupId] : null;

    if (group == null ||
        group.splitLines == null ||
        group.splitLines!.isEmpty) {
      final owner = e.userId;
      if (owner != null && owner.isNotEmpty) {
        _addContribution(contributionByUser, owner, amount);
      }
      continue;
    }

    for (final line in group.splitLines!) {
      final lineAmount = (line.amountCents ?? 0).abs();
      if (lineAmount <= 0) continue;

      _addContribution(
        contributionByUser,
        line.userId,
        // A refund takes its parts off again, as it does from the total.
        lineAmount * e.effectiveSpendingMultiplier,
      );
    }
  }

  final memberContributions = _buildMemberContributions(
    members: members,
    contributionByUser: contributionByUser,
  );

  final totals = Totals(
    totalExpensesCents: totalExpenseCents,
    transactionCount: transactionCount,
  );

  return HouseholdSummary(
    currency: currency,
    totals: totals,
    memberContributions: memberContributions,
    budgets: budgets,
  );
}

DateTime _normalizeDate(DateTime date) {
  return DateTime(date.year, date.month, date.day);
}

bool _expenseMatchesCurrency(ExpenseEntry expense, String currency) {
  final code = (expense.currency ?? '').trim().toUpperCase();
  return code.isEmpty || code == currency;
}

bool _expenseInRange(ExpenseEntry expense, DateTime start, DateTime end) {
  final d = _normalizeDate(expense.date);
  return !d.isBefore(start) && !d.isAfter(end);
}

void _addContribution(
  Map<String, _MemberContributionBuilder> target,
  String userId,
  int amountCents,
) {
  final builder = target.putIfAbsent(
    userId,
    () => _MemberContributionBuilder(userId: userId),
  );
  builder.totalSpentCents += amountCents;
  builder.transactionCount += 1;
}

List<MemberContribution> _buildMemberContributions({
  required List<HouseholdMember> members,
  required Map<String, _MemberContributionBuilder> contributionByUser,
}) {
  final contributions = <MemberContribution>[];

  if (members.isNotEmpty) {
    for (final member in members) {
      final builder = contributionByUser[member.userId];
      contributions.add(
        MemberContribution(
          userId: member.userId,
          totalSpentCents: builder?.totalSpentCents ?? 0,
          transactionCount: builder?.transactionCount ?? 0,
          userEmail: member.userEmail,
          userName: member.userName,
        ),
      );
    }
    return contributions;
  }

  for (final entry in contributionByUser.values) {
    contributions.add(
      MemberContribution(
        userId: entry.userId,
        totalSpentCents: entry.totalSpentCents,
        transactionCount: entry.transactionCount,
      ),
    );
  }

  return contributions;
}

typedef _CountedEntries = ({
  List<ExpenseEntry> expenses,
  List<ExpenseSplitGroup> splits,
});

/// A personal budget is only its owner's: a copy another account left on this
/// device is not shown.
bool _isBudgetShown(
  SharedBudget budget, {
  required String userId,
  required String currency,
}) =>
    budget.isActive &&
    budget.currency.toUpperCase() == currency &&
    (budget.budgetType != BudgetType.personal || budget.userId == userId);

/// The first day of the budget period that [day] is in. As on Desktop, weeks
/// start on Monday and months on the financial start day.
DateTime _budgetPeriodStart(
  BudgetPeriod period,
  DateTime day, {
  required int financialMonthStartDay,
}) =>
    switch (period) {
      BudgetPeriod.daily => _normalizeDate(day),
      BudgetPeriod.weekly =>
        DateTime(day.year, day.month, day.day - day.weekday + 1),
      BudgetPeriod.monthly =>
        financialCycleStartForDate(day, startDay: financialMonthStartDay),
      BudgetPeriod.yearly => DateTime(day.year),
    };

/// One status per type, name and period, from each budget's spent amount: a
/// member's own budget never adds to the shared one of the same name.
List<BudgetStatus> _buildBudgetStatuses(Map<SharedBudget, int> spentCents) {
  final statuses = <(BudgetType, String, BudgetPeriod), BudgetStatus>{};
  for (final MapEntry(key: budget, value: spent) in spentCents.entries) {
    final key = (budget.budgetType, budget.name, budget.period);
    final amountCents = (statuses[key]?.amountCents ?? 0) + budget.amountCents;
    final totalSpentCents = (statuses[key]?.spentCents ?? 0) + spent;
    statuses[key] = BudgetStatus(
      name: budget.name,
      period: budget.period,
      amountCents: amountCents,
      spentCents: totalSpentCents,
      remainingCents: amountCents - totalSpentCents,
      isOverBudget: totalSpentCents > amountCents,
    );
  }
  return statuses.values.toList();
}

int _calculateBudgetSpent({
  required SharedBudget budget,
  required _CountedEntries entries,
  required DateTime rangeStart,
  required DateTime rangeEnd,
}) {
  final splitById = {for (final group in entries.splits) group.id: group};
  int spentCents = 0;
  final isPersonal = budget.budgetType == BudgetType.personal;
  final budgetUserId = budget.userId;

  for (final e in entries.expenses) {
    if (!_expenseMatchesCurrency(e, budget.currency.toUpperCase())) continue;
    if (!_expenseInRange(e, rangeStart, rangeEnd)) continue;

    if (e.effectiveSpendingMultiplier == 0) continue;

    final amount = e.amountCents.abs() * e.effectiveSpendingMultiplier;
    if (!isPersonal) {
      spentCents += amount;
      continue;
    }

    if (budgetUserId == null || budgetUserId.isEmpty) continue;

    final groupId = e.splitGroupId;
    final group = groupId != null ? splitById[groupId] : null;
    if (group != null && group.splitLines != null) {
      ExpenseSplitLine? line;
      for (final candidate in group.splitLines!) {
        if (candidate.userId == budgetUserId) {
          line = candidate;
          break;
        }
      }
      if (line != null && (line.amountCents ?? 0) > 0) {
        if (budget.countSplitPortionOnly) {
          spentCents +=
              (line.amountCents ?? 0).abs() * e.effectiveSpendingMultiplier;
          continue;
        }
        if (e.userId == budgetUserId) {
          spentCents += amount;
          continue;
        }
      }
    }

    if (e.userId == budgetUserId) {
      spentCents += amount;
    }
  }

  return spentCents;
}

class _MemberContributionBuilder {
  final String userId;
  int totalSpentCents;
  int transactionCount;

  _MemberContributionBuilder({
    required this.userId,
  })  : totalSpentCents = 0,
        transactionCount = 0;
}
