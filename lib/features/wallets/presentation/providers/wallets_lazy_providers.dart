import 'dart:async';
import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/monitoring/performance_trace.dart';
import 'package:moneko/core/utils/calendar_days.dart';
import 'package:moneko/core/utils/in_flight_requests.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/financial_month_start_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart'
    show supabaseClientProvider;
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart'
    show PocketsScopeType, loadScopedRecurringTransactions;
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_list_reader.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart'
    show shortcutDestinationWalletsByHouseholdIdProvider;
import 'package:moneko/features/wallets/presentation/providers/wallets_cache_store.dart';

import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_models.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_snapshot_math.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transaction_binding.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final walletsRefreshSignalProvider = StateProvider<int>((ref) => 0);

class _WalletsPageStateCacheGeneration {
  const _WalletsPageStateCacheGeneration({
    required this.wallets,
    required this.recurringMutations,
  });

  final int wallets;
  final int recurringMutations;

  bool get isInitial => wallets == 0 && recurringMutations == 0;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is _WalletsPageStateCacheGeneration &&
            other.wallets == wallets &&
            other.recurringMutations == recurringMutations;
  }

  @override
  int get hashCode => Object.hash(wallets, recurringMutations);
}

final _walletsPageStateSessionCacheGenerationsProvider =
    StateProvider<Map<String, _WalletsPageStateCacheGeneration>>(
  (ref) => const {},
);

final _walletsPageStateBaseSessionCacheProvider =
    StateProvider<Map<String, WalletsPageState>>((ref) => const {});

void clearWalletsPageStateMemoryCaches(Ref ref) {
  ref.read(_walletsPageStateBaseSessionCacheProvider.notifier).state = const {};
  ref.read(_walletsPageStateSessionCacheGenerationsProvider.notifier).state =
      const {};
  ref.read(walletsPageStateSessionCacheProvider.notifier).state = const {};
}

_WalletsPageStateCacheGeneration _readWalletsPageStateCacheGeneration(Ref ref) {
  return _WalletsPageStateCacheGeneration(
    wallets: ref.read(walletsRefreshSignalProvider),
    recurringMutations: ref.read(walletsRecurringMutationSignalProvider),
  );
}

final walletsScopeQueryProvider = Provider<WalletsScopeQuery>((ref) {
  final auth = ref.watch(authProvider);
  final selectedCurrencyCode = ref.watch(selectedHomeCurrencyCodeProvider);
  final selectedCurrencies = ref.watch(
    homeFilterProvider.select((state) => state.normalizedSelectedCurrencies),
  );
  final preferredTimezone = ref.watch(appPreferredTimezoneProvider);
  final householdScope = ref.watch(householdScopeProvider);
  final financialMonthStartDay = ref.watch(financialMonthStartDayProvider);
  final effectiveNowForUser =
      effectiveNow(preferredTimezone: preferredTimezone);

  return WalletsScopeQuery(
    userId: auth.uid,
    householdId: _resolveWalletsScopeHouseholdId(householdScope),
    selectedCurrency: selectedCurrencyCode,
    selectedCurrencies: selectedCurrencies,
    currentMonthStart: financialCycleStartForDate(
      effectiveNowForUser,
      startDay: financialMonthStartDay,
    ),
    financialMonthStartDay: financialMonthStartDay,
  );
});

abstract class WalletsDataService {
  Future<WalletsHistorySummary> fetchHistory(WalletsScopeQuery query);
  Future<WalletsMonthSnapshot> fetchMonthSnapshot(WalletsMonthQuery query);
}

abstract class WalletsRpcRunner {
  Future<dynamic> run(
    String rpcName, {
    required Map<String, dynamic> params,
  });
}

abstract class WalletsLegacyDataLoader {
  Future<WalletsHistorySummary> fetchHistory(WalletsScopeQuery query);
  Future<WalletsMonthSnapshot> fetchMonthSnapshot(WalletsMonthQuery query);
}

class SupabaseWalletsRpcRunner implements WalletsRpcRunner {
  const SupabaseWalletsRpcRunner(this._client);

  final SupabaseClient _client;

  @override
  Future<dynamic> run(
    String rpcName, {
    required Map<String, dynamic> params,
  }) {
    return _client.rpc(rpcName, params: params);
  }
}

class LocalWalletsLegacyDataLoader implements WalletsLegacyDataLoader {
  LocalWalletsLegacyDataLoader(this.ref);

  final Ref ref;
  final _inputs = InFlightRequests<Object, _WalletRecurringAwareData>();

  // History and each month snapshot need the same wallet list and the same
  // ledger; only the date up to which the ledger counts differs. Loads that
  // overlap share one request and one read.
  final _wallets = InFlightRequests<Object, List<WalletEntity>>();
  final _ledger = InFlightRequests<Object, List<ExpenseEntry>>();

  Future<List<WalletEntity>> _sharedWallets(WalletsScopeQuery query) {
    return _wallets.run(
      (
        query.userId,
        query.householdId,
        query.selectedCurrency,
        query.normalizedSelectedCurrencies?.join(','),
        ref.read(walletAuthHeadersProvider),
        ref.read(walletsRefreshSignalProvider),
        ref.read(networkReachabilityProvider).valueOrNull,
      ),
      () => _fetchScopedWallets(ref, query),
    );
  }

  Future<List<ExpenseEntry>> _sharedLedger(WalletsScopeQuery query) {
    final database = ref.read(localDatabaseProvider).valueOrNull;
    return _ledger.run(
      (
        query.userId,
        query.householdId,
        query.selectedCurrency,
        query.normalizedSelectedCurrencies?.join(','),
        database,
        database?.transactionRevision ?? 0,
        ref.read(householdScopeProvider),
        ref.read(transactionsFeedRefreshSignalProvider),
        ref.read(transactionsFeedServiceProvider),
      ),
      () => _fetchWalletLedger(ref, query),
    );
  }

  Future<_WalletRecurringAwareData> _loadInputs(
      WalletsScopeQuery query, DateTime endInclusive) {
    final database = ref.read(localDatabaseProvider).valueOrNull;
    final identity = (
      query,
      endInclusive,
      database,
      database?.transactionRevision ?? 0,
      ref.read(walletAuthHeadersProvider),
      ref.read(householdScopeProvider),
      ref.read(walletsRefreshSignalProvider),
      ref.read(walletsRecurringMutationSignalProvider),
      ref.read(dashboardRefreshSignalProvider),
      ref.read(transactionsFeedRefreshSignalProvider),
      ref.read(networkReachabilityProvider).valueOrNull,
      ref.read(transactionsFeedServiceProvider),
      ref.read(walletsListSessionCacheProvider)
    );
    PerformanceTrace.event(
        'wallet.legacy-input-request',
        () => _walletsScopeDebugFields(query)
          ..addAll({
            'endInclusive': endInclusive,
            'revision': identity.$4,
            'walletGeneration': identity.$7,
            'recurringGeneration': identity.$8,
            'dashboardGeneration': identity.$9,
            'transactionGeneration': identity.$10,
          }));
    return _inputs.run(
        identity,
        () => PerformanceTrace.measureAsync(
            'wallet.legacy-inputs',
            () => _loadWalletRecurringAwareData(ref, query,
                endInclusive: endInclusive,
                fetchWallets: _sharedWallets,
                fetchLedger: _sharedLedger),
            identity: () => _walletsScopeDebugFields(query)
              ..addAll({
                'endInclusive': endInclusive,
                'revision': identity.$4,
                'walletGeneration': identity.$7,
                'recurringGeneration': identity.$8,
                'dashboardGeneration': identity.$9,
                'transactionGeneration': identity.$10,
              })));
  }

  @override
  Future<WalletsHistorySummary> fetchHistory(WalletsScopeQuery query) async {
    return PerformanceTrace.measureAsync(
        'wallet.history', () => _fetchHistory(query),
        identity: () => _walletsScopeDebugFields(query));
  }

  Future<WalletsHistorySummary> _fetchHistory(WalletsScopeQuery query) async {
    final now = _walletProjectionNow(ref);
    final endInclusive = DateTime(now.year, now.month, now.day);
    final rates = await PerformanceTrace.measureAsync(
        'wallet.fx-read', () => _walletCurrencyRates(ref),
        identity: () => _walletsScopeDebugFields(query));
    final recurringAwareData = await _loadInputs(query, endInclusive);
    final pendingTransactions = await _loadPendingLocalWalletTransactions(
      ref,
      query,
      endInclusive: endInclusive,
      inMemoryOptimisticTransactions: const <ExpenseEntry>[],
    );
    final pendingCreateMutationIds =
        await _loadActiveWalletTransactionCreateMutationIds(ref);
    final pendingCreates = pendingTransactions
        .where(
          (transaction) => pendingCreateMutationIds.contains(
            transaction.clientMutationId?.trim(),
          ),
        )
        .toList(growable: false);
    final availableMonths = buildWalletAvailableMonths(
      now: now,
      transactions: recurringAwareData.transactions,
      financialMonthStartDay: query.financialMonthStartDay,
    );
    // Past months come from one pass over the ledger. The current cycle keeps
    // its own snapshot: it alone uses bank-reported balances and pending rows.
    final historyMonths = availableMonths.reversed.toList(growable: false);
    DateTime endOf(DateTime monthStart) => _walletSnapshotEndExclusive(
          monthStart: monthStart,
          now: now,
          financialMonthStartDay: query.financialMonthStartDay,
        );
    final currentCycleStart = financialCycleStartForDate(
      now,
      startDay: query.financialMonthStartDay,
    );
    bool isCurrent(DateTime monthStart) =>
        normalizeWalletMonthStart(
          monthStart,
          financialMonthStartDay: query.financialMonthStartDay,
        ) ==
        currentCycleStart;
    final pastMonths = [
      for (final monthStart in historyMonths)
        if (!isCurrent(monthStart)) monthStart,
    ];
    final pastNetWorth = buildWalletNetWorthSeries(
      wallets: recurringAwareData.wallets,
      transactions: recurringAwareData.transactions,
      endsExclusive: pastMonths.map(endOf).toList(growable: false),
      targetCurrency: query.selectedCurrency,
      rates: rates,
    );
    final netWorthByMonth = <DateTime, int?>{
      for (var index = 0; index < pastMonths.length; index++)
        pastMonths[index]: pastNetWorth[index],
    };
    final netWorthSeries = historyMonths
        .where(
            (month) => isCurrent(month) || netWorthByMonth[month] != null)
        .map((monthStart) {
      final netWorthCents = netWorthByMonth[monthStart] ??
          buildWalletSnapshot(
            wallets: recurringAwareData.wallets,
            transactions: recurringAwareData.transactions,
            endExclusive: endOf(monthStart),
            targetCurrency: query.selectedCurrency,
            rates: rates,
            useAuthoritativeCurrentBalances: true,
            authoritativeBalancePendingTransactions: pendingCreates,
          ).netWorthCents;
      return WalletNetWorthPoint(
        monthStart: monthStart,
        netWorthCents: netWorthCents,
        appliedPendingTransactionKeys: {
          for (final transaction in pendingTransactions)
            if (transaction.date.isBefore(endOf(monthStart)) &&
                _walletSnapshotIncludesTransactionBalance(
                  transaction,
                  recurringAwareData.wallets,
                ))
              _walletPendingTransactionKey(transaction),
        },
      );
    }).toList(growable: false);

    return WalletsHistorySummary(
      availableMonths: availableMonths,
      netWorthSeries: netWorthSeries,
    );
  }

  @override
  Future<WalletsMonthSnapshot> fetchMonthSnapshot(
      WalletsMonthQuery query) async {
    return PerformanceTrace.measureAsync(
        'wallet.month-snapshot', () => _fetchMonthSnapshot(query),
        identity: () => _walletsMonthDebugFields(query));
  }

  Future<WalletsMonthSnapshot> _fetchMonthSnapshot(
      WalletsMonthQuery query) async {
    final now = _walletProjectionNow(ref);
    final endExclusive = _walletSnapshotEndExclusive(
      monthStart: query.monthStart,
      now: now,
      financialMonthStartDay: query.scope.financialMonthStartDay,
    );
    final rates = await PerformanceTrace.measureAsync(
        'wallet.fx-read', () => _walletCurrencyRates(ref),
        identity: () => _walletsMonthDebugFields(query));
    // Past bank balances are worked out backwards from today's.
    final today = DateTime(now.year, now.month, now.day);
    final lastDay = calendarDay(endExclusive, -1);
    final recurringAwareData = await _loadInputs(
        query.scope, lastDay.isAfter(today) ? lastDay : today);
    final pendingTransactions = await _loadPendingLocalWalletTransactions(
      ref,
      query.scope,
      endInclusive: calendarDay(endExclusive, -1),
      inMemoryOptimisticTransactions: const <ExpenseEntry>[],
    );
    final pendingCreateMutationIds =
        await _loadActiveWalletTransactionCreateMutationIds(ref);
    final pendingCreates = pendingTransactions
        .where(
          (transaction) => pendingCreateMutationIds.contains(
            transaction.clientMutationId?.trim(),
          ),
        )
        .toList(growable: false);
    final snapshot = buildWalletSnapshot(
      wallets: recurringAwareData.wallets,
      transactions: recurringAwareData.transactions,
      endExclusive: endExclusive,
      periodStart: query.monthStart,
      periodEndExclusive: endExclusive,
      targetCurrency: query.scope.selectedCurrency,
      rates: rates,
      useAuthoritativeCurrentBalances: normalizeWalletMonthStart(
            query.monthStart,
            financialMonthStartDay: query.scope.financialMonthStartDay,
          ) ==
          financialCycleStartForDate(
            now,
            startDay: query.scope.financialMonthStartDay,
          ),
      authoritativeBalancePendingTransactions: pendingCreates,
    );

    return WalletsMonthSnapshot(
      monthStart: query.monthStart,
      monthEndExclusive: endExclusive,
      incomeTotalCents: snapshot.totalIncomeCents,
      spentTotalCents: snapshot.totalSpentCents,
      netWorthCents: snapshot.netWorthCents,
      walletBalances: snapshot.walletBalances,
      walletsWithoutBalance: snapshot.walletsWithoutBalance,
      hasNetWorth: snapshot.hasNetWorth,
      appliedPendingTransactionKeys: {
        for (final transaction in pendingTransactions)
          if (transaction.date.isBefore(endExclusive))
            _walletPendingTransactionKey(transaction),
      },
    );
  }
}

class SupabaseWalletsDataService implements WalletsDataService {
  SupabaseWalletsDataService(this.ref);

  final Ref ref;

  WalletsLegacyDataLoader get _legacyLoader =>
      ref.read(walletsLegacyDataLoaderProvider);

  @override
  Future<WalletsHistorySummary> fetchHistory(WalletsScopeQuery query) async {
    return _legacyLoader.fetchHistory(query);
  }

  @override
  Future<WalletsMonthSnapshot> fetchMonthSnapshot(
      WalletsMonthQuery query) async {
    return _legacyLoader.fetchMonthSnapshot(query);
  }
}

final walletsLegacyDataLoaderProvider =
    Provider<WalletsLegacyDataLoader>((ref) {
  return LocalWalletsLegacyDataLoader(ref);
});

final walletsRpcRunnerProvider = Provider<WalletsRpcRunner>((ref) {
  return SupabaseWalletsRpcRunner(ref.watch(supabaseClientProvider));
});

final walletsDataServiceProvider = Provider<WalletsDataService>((ref) {
  return SupabaseWalletsDataService(ref);
});

final _walletsOptimisticTransactionsRevisionProvider =
    Provider.family<List<ExpenseEntry>, WalletsScopeQuery>((ref, query) {
  final householdId = query.householdId?.trim();
  return householdId == null || householdId.isEmpty
      ? ref.watch(analyticsProvider.select((data) => data.pendingExpenses))
      : ref.watch(
          householdOptimisticExpensesProvider.select(
            (state) => state[householdId] ?? const <ExpenseEntry>[],
          ),
        );
});

final _walletsTransactionCacheInvalidationProvider = Provider<void>((ref) {
  ref.watch(dashboardRefreshSignalProvider);
  ref.watch(transactionsFeedRefreshSignalProvider);
});

final walletsHistoryProvider =
    FutureProvider.family<WalletsHistorySummary, WalletsScopeQuery>(
  (ref, query) async {
    ref.watch(_walletsTransactionCacheInvalidationProvider);
    ref.watch(walletsRefreshSignalProvider);
    ref.watch(dashboardRefreshSignalProvider);
    ref.watch(transactionsFeedRefreshSignalProvider);
    final bypassPersistedCache =
        ref.watch(walletsPageStatePersistedCacheBypassProvider) > 0;
    final authHeaders = ref.watch(walletAuthHeadersProvider);
    if (query.userId.trim().isEmpty || authHeaders == null) {
      return WalletsHistorySummary(
        availableMonths: [query.currentMonthStart],
        netWorthSeries: [
          WalletNetWorthPoint(
            monthStart: query.currentMonthStart,
            netWorthCents: 0,
          ),
        ],
      );
    }

    final service = ref.watch(walletsDataServiceProvider);
    try {
      return await service.fetchHistory(query);
    } catch (_) {
      if (bypassPersistedCache) {
        rethrow;
      }
      final cached = readPersistedWalletsPageState(ref, query);
      final history = cached?.history;
      if (history != null) {
        return _overlayPendingLocalWalletHistory(ref, query, history);
      }
      rethrow;
    }
  },
);

final walletsMonthSnapshotProvider =
    FutureProvider.autoDispose.family<WalletsMonthSnapshot, WalletsMonthQuery>(
  (ref, query) async {
    ref.watch(_walletsTransactionCacheInvalidationProvider);
    ref.watch(walletsRefreshSignalProvider);
    ref.watch(dashboardRefreshSignalProvider);
    ref.watch(transactionsFeedRefreshSignalProvider);
    final bypassPersistedCache =
        ref.watch(walletsPageStatePersistedCacheBypassProvider) > 0;
    final authHeaders = ref.watch(walletAuthHeadersProvider);
    if (query.scope.userId.trim().isEmpty || authHeaders == null) {
      return WalletsMonthSnapshot(
        monthStart: query.monthStart,
        monthEndExclusive: nextFinancialCycleStart(
          query.monthStart,
          startDay: query.scope.financialMonthStartDay,
        ),
        incomeTotalCents: 0,
        spentTotalCents: 0,
        netWorthCents: 0,
        walletBalances: const <String, int>{},
      );
    }

    final service = ref.watch(walletsDataServiceProvider);
    // Report generation also uses a one-shot read with no mounted listener.
    final pendingRead = ref.keepAlive();
    try {
      return await service.fetchMonthSnapshot(query);
    } catch (_) {
      if (bypassPersistedCache) {
        rethrow;
      }
      final cached = readPersistedWalletsPageState(ref, query.scope);
      final snapshot = cached?.cachedSnapshotsByMonth[normalizeWalletMonthStart(
        query.monthStart,
        financialMonthStartDay: query.scope.financialMonthStartDay,
      )];
      if (snapshot != null) {
        return await _overlayPendingLocalWalletMonthSnapshot(
            ref, query, snapshot);
      }
      rethrow;
    } finally {
      pendingRead.close();
    }
  },
);

final walletsPageStateProvider = AsyncNotifierProvider.family<
    WalletsPageStateNotifier, WalletsPageState, WalletsScopeQuery>(
  WalletsPageStateNotifier.new,
);

typedef _WalletsDataVersion = (int walletsGeneration, int? entriesRevision);

typedef _StartedWalletMonths = ({
  _WalletsDataVersion version,
  Map<DateTime, Future<WalletsMonthSnapshot>> snapshots,
});

class WalletsPageStateNotifier
    extends FamilyAsyncNotifier<WalletsPageState, WalletsScopeQuery> {
  late WalletsScopeQuery _query;
  bool _scheduledLocalDatabaseReadyRefresh = false;
  bool _isDisposed = false;
  int _refreshes = 0;

  /// What the load that has just ended counted, until the event loop turns.
  _WalletsDataVersion? _justLoaded;

  static const _initialVisibleMonthCount = 3;
  static const _appendMonthBatchSize = 3;

  WalletsDataService get _service => ref.read(walletsDataServiceProvider);
  bool get _isOffline =>
      ref.read(networkReachabilityProvider).valueOrNull == false;

  /// Changes with every change of the wallets or of an entry on the device.
  _WalletsDataVersion get _dataVersion => (
        ref.read(walletsRefreshSignalProvider),
        ref.read(localDatabaseProvider).valueOrNull?.transactionRevision,
      );

  @override
  Future<WalletsPageState> build(WalletsScopeQuery arg) async {
    _query = arg;
    _ensureLifecycleTracking();
    ref.watch(_walletsTransactionCacheInvalidationProvider);
    _listenToLocalTransactions(arg);
    _scheduleLocalDatabaseReadyRefresh();
    final cacheGeneration = _WalletsPageStateCacheGeneration(
      wallets: ref.watch(walletsRefreshSignalProvider),
      recurringMutations: ref.watch(walletsRecurringMutationSignalProvider),
    );
    // A new bypass requests a rebuild; clearing it after a successful read
    // must leave this ref usable for persistence and month prefetching.
    ref.listen<int>(walletsPageStatePersistedCacheBypassProvider, (_, next) {
      if (next > 0) ref.invalidateSelf();
    });
    final bypassPersistedCache =
        ref.read(walletsPageStatePersistedCacheBypassProvider) > 0 ||
            !cacheGeneration.isInitial;
    final shouldScheduleBackgroundRefresh =
        ref.read(dashboardRefreshSignalProvider) == 0 &&
            ref.read(transactionsFeedRefreshSignalProvider) == 0;

    try {
      final sessionCache = ref.read(walletsPageStateSessionCacheProvider);
      final cacheKey = walletsPageStateCacheKey(_query);
      final sessionState = sessionCache[cacheKey];
      final sessionGeneration =
          ref.read(_walletsPageStateSessionCacheGenerationsProvider)[cacheKey];
      if (sessionState != null &&
          (sessionGeneration == cacheGeneration ||
              (sessionGeneration == null && cacheGeneration.isInitial))) {
        if (await _walletCacheNeedsLocalRebuild(ref, sessionState)) {
          return _loadInitialState();
        }

        final overlaidState = await _overlayPendingLocalWalletPageState(
          sessionState,
        );
        if (!_isOffline && shouldScheduleBackgroundRefresh) {
          _scheduleBackgroundRefresh();
        }
        return overlaidState;
      } else {}

      final cachedState = await _readPersistedCachedPageState(
        bypassPersistedCache: bypassPersistedCache,
      );
      if (cachedState != null) {
        if (await _walletCacheNeedsLocalRebuild(ref, cachedState)) {
          return _loadInitialState();
        }

        final overlaidState =
            await _overlayPendingLocalWalletPageState(cachedState);
        if (!_isOffline && shouldScheduleBackgroundRefresh) {
          _scheduleBackgroundRefresh();
        }
        return overlaidState;
      }

      if (_isOffline) {
        return _loadInitialState();
      }

      return _loadInitialState();
    } catch (error) {
      final cachedState = await _readPersistedCachedPageState(
        bypassPersistedCache: bypassPersistedCache,
      );
      if (cachedState != null) {
        if (await _walletCacheNeedsLocalRebuild(ref, cachedState)) {
          return _loadInitialState();
        }
        return _overlayPendingLocalWalletPageState(cachedState);
      }
      rethrow;
    }
  }

  /// [hasEntries]: the caller has just pulled the changes of the entries.
  /// Tells whether the server answered.
  Future<bool> refresh({bool hasEntries = false}) async {
    _refreshes++;
    final justLoaded = _justLoaded;
    final generation = _readWalletsPageStateCacheGeneration(ref);
    final previous = state.valueOrNull;
    final basePrevious =
        previous == null ? null : (_readSessionCachedPageState() ?? previous);
    final walletsRefreshGeneration = ref.read(walletsRefreshSignalProvider);
    final dashboardRefreshGeneration = ref.read(dashboardRefreshSignalProvider);
    final transactionsRefreshGeneration =
        ref.read(transactionsFeedRefreshSignalProvider);
    final bypassPersistedCache =
        ref.read(walletsPageStatePersistedCacheBypassProvider) > 0;
    if (_isOffline) {
      final cached = basePrevious ??
          await _readPersistedCachedPageState(
            bypassPersistedCache: bypassPersistedCache,
          );
      if (cached != null && await _walletCacheNeedsLocalRebuild(ref, cached)) {
        state = AsyncData(await _loadInitialState());
      } else if (cached != null) {
        state = AsyncData(await _overlayPendingLocalWalletPageState(
          cached,
        ));
      } else {
        state = AsyncData(await _overlayPendingLocalWalletPageState(
          _emptyPageState(),
        ));
      }
      return false;
    }

    try {
      if (!hasEntries) {
        await ref
            .read(transactionsFeedServiceProvider)
            .refreshFromRemote(_walletLedgerQuery(_query));
      }
    } catch (_) {
      // Keep the existing cached/offline-friendly refresh behavior. The
      // wallet snapshot refresh below can still resolve from local data.
    }
    // What the pull brought has the page loaded again; that is the refresh.
    // Reading `state` first starts that load, and `ref` follows it.
    if (state.isLoading &&
        _readWalletsPageStateCacheGeneration(ref) != generation) {
      await AsyncValue.guard(() => future);
      return !state.hasError;
    }
    // The shell waits for the first load and then asks for a refresh: without
    // a change since, that load is the answer.
    if (justLoaded != null && justLoaded == _dataVersion) return true;
    if (previous == null) {
      final cachedState = await _readPersistedCachedPageState(
        bypassPersistedCache: bypassPersistedCache,
      );
      if (cachedState != null) {
        if (await _walletCacheNeedsLocalRebuild(ref, cachedState)) {
          state = AsyncData(await _loadInitialState());
          return true;
        }
        state = AsyncData(
          await _overlayPendingLocalWalletPageState(cachedState),
        );
        return refresh(hasEntries: true);
      }
      state = const AsyncLoading();
      state = await AsyncValue.guard(() => build(_query));
      return !state.hasError;
    }

    final previousBase = basePrevious ?? previous;
    if (await _walletCacheNeedsLocalRebuild(ref, previousBase)) {
      state = AsyncData(await _loadInitialState());
      return true;
    }
    final optimisticPrevious = await _overlayPendingLocalWalletPageState(
      previousBase,
    );
    state = AsyncData(optimisticPrevious.copyWith(isRefreshing: true));

    try {
      final selectedMonth = normalizeWalletMonthStart(
        previousBase.selectedMonthStart,
        financialMonthStartDay: _query.financialMonthStartDay,
      );
      final results = await Future.wait<dynamic>([
        _service.fetchHistory(_query),
        _service.fetchMonthSnapshot(
          WalletsMonthQuery(scope: _query, monthStart: selectedMonth),
        ),
      ]);
      if (walletsRefreshGeneration != ref.read(walletsRefreshSignalProvider) ||
          dashboardRefreshGeneration !=
              ref.read(dashboardRefreshSignalProvider) ||
          transactionsRefreshGeneration !=
              ref.read(transactionsFeedRefreshSignalProvider)) {
        final latest = state.valueOrNull;
        if (latest != null) {
          state = AsyncData(latest.copyWith(isRefreshing: false));
        }
        return false;
      }
      final history = results[0] as WalletsHistorySummary;
      final refreshedSnapshot = results[1] as WalletsMonthSnapshot;

      final refreshedState = previousBase.copyWith(
        history: history,
        cachedSnapshotsByMonth: <DateTime, WalletsMonthSnapshot>{
          ...previousBase.cachedSnapshotsByMonth,
          selectedMonth: refreshedSnapshot,
        },
        monthErrorsByMonth: <DateTime, Object>{
          ...previousBase.monthErrorsByMonth,
        }..remove(selectedMonth),
        loadingMonths: <DateTime>{
          ...previousBase.loadingMonths,
        }..remove(selectedMonth),
        lastResolvedSelectedMonthStart: selectedMonth,
        isRefreshing: false,
      );
      final overlaidRefreshedState = await _overlayPendingLocalWalletPageState(
        refreshedState,
      );
      state = AsyncData(overlaidRefreshedState);
      _storePageState(refreshedState);

      final monthsToWarm = overlaidRefreshedState.visibleMonths
          .where((month) => month != selectedMonth)
          .toList(growable: false);
      unawaited(_prefetchMonths(monthsToWarm));
      return true;
    } catch (error) {
      state = AsyncData(optimisticPrevious.copyWith(isRefreshing: false));
      return false;
    }
  }

  Future<void> selectMonth(DateTime monthStart) async {
    final current = state.valueOrNull;
    if (current == null) {
      return;
    }

    final normalizedMonth = normalizeWalletMonthStart(
      monthStart,
      financialMonthStartDay: _query.financialMonthStartDay,
    );
    var nextVisibleMonths = current.visibleMonths;
    final shouldAppendOlderMonths = current.visibleMonths.isNotEmpty &&
        normalizedMonth == current.visibleMonths.last;
    final appendedMonths = shouldAppendOlderMonths
        ? appendOlderWalletMonthBatch(
            visibleMonths: current.visibleMonths,
            batchSize: _appendMonthBatchSize,
            financialMonthStartDay: _query.financialMonthStartDay,
          )
        : const <DateTime>[];

    if (appendedMonths.isNotEmpty) {
      nextVisibleMonths = <DateTime>[
        ...current.visibleMonths,
        ...appendedMonths
      ];
    }

    if (current.cachedSnapshotsByMonth.containsKey(normalizedMonth)) {
      state = AsyncData(current.copyWith(
        visibleMonths: nextVisibleMonths,
        selectedMonthStart: normalizedMonth,
        lastResolvedSelectedMonthStart: normalizedMonth,
        monthErrorsByMonth: <DateTime, Object>{
          ...current.monthErrorsByMonth,
        }..remove(normalizedMonth),
      ));
      _storePageState(state.valueOrNull ?? current);
      if (appendedMonths.isNotEmpty) {
        unawaited(_prefetchMonths(appendedMonths));
      }
      return;
    }

    state = AsyncData(current.copyWith(
      visibleMonths: nextVisibleMonths,
      selectedMonthStart: normalizedMonth,
      loadingMonths: <DateTime>{...current.loadingMonths, normalizedMonth},
      monthErrorsByMonth: <DateTime, Object>{
        ...current.monthErrorsByMonth,
      }..remove(normalizedMonth),
    ));
    _storePageState(state.valueOrNull ?? current);

    if (appendedMonths.isNotEmpty) {
      unawaited(_prefetchMonths(
          appendedMonths.where((month) => month != normalizedMonth)));
    }

    unawaited(_resolveSelectedMonth(normalizedMonth));
  }

  Future<WalletsPageState> _loadInitialState() async {
    final refreshGeneration = ref.read(walletsRefreshSignalProvider);
    final version = _dataVersion;
    // A page that is loaded again stays at the month it shows.
    final shown = state.valueOrNull;
    final selectedMonth = shown?.selectedMonthStart ??
        normalizeWalletMonthStart(
          _query.currentMonthStart,
          financialMonthStartDay: _query.financialMonthStartDay,
        );
    final visibleMonths = shown?.visibleMonths ??
        buildWalletMonthWindow(
          anchorMonth: _query.currentMonthStart,
          count: _initialVisibleMonthCount,
          financialMonthStartDay: _query.financialMonthStartDay,
        );
    final otherMonths = visibleMonths
        .where((month) => month != selectedMonth)
        .toList(growable: false);
    final load = Future.wait<dynamic>([
      _service.fetchHistory(_query),
      _service.fetchMonthSnapshot(
        WalletsMonthQuery(scope: _query, monthStart: selectedMonth),
      ),
    ]);
    // The months loaded in advance use what this load reads.
    final startedMonths = _isOffline ? null : _startMonths(otherMonths);
    final results = await load;
    if (refreshGeneration != ref.read(walletsRefreshSignalProvider)) {
      return state.valueOrNull ??
          WalletsPageState(
            history: const WalletsHistorySummary(
              availableMonths: <DateTime>[],
              netWorthSeries: <WalletNetWorthPoint>[],
            ),
            visibleMonths: visibleMonths,
            selectedMonthStart: selectedMonth,
            cachedSnapshotsByMonth: const <DateTime, WalletsMonthSnapshot>{},
            loadingMonths: const <DateTime>{},
            monthErrorsByMonth: const <DateTime, Object>{},
            lastResolvedSelectedMonthStart: selectedMonth,
            financialMonthStartDay: _query.financialMonthStartDay,
          );
    }
    final history = results[0] as WalletsHistorySummary;
    final selectedSnapshot = results[1] as WalletsMonthSnapshot;

    final initialState = WalletsPageState(
      history: history,
      visibleMonths: visibleMonths,
      selectedMonthStart: selectedMonth,
      cachedSnapshotsByMonth: <DateTime, WalletsMonthSnapshot>{
        selectedMonth: selectedSnapshot,
      },
      loadingMonths: const <DateTime>{},
      monthErrorsByMonth: const <DateTime, Object>{},
      lastResolvedSelectedMonthStart: selectedMonth,
      financialMonthStartDay: _query.financialMonthStartDay,
    );
    final overlaidInitialState = await _overlayPendingLocalWalletPageState(
      initialState,
    );
    _storePageState(initialState);

    _justLoaded = version;
    Future<void>(() async {
      _justLoaded = null;
      try {
        await _prefetchMonths(otherMonths, started: startedMonths);
      } catch (_) {}
    });
    return overlaidInitialState;
  }

  /// Snapshots of [months] that share one read of the wallets and entries.
  _StartedWalletMonths _startMonths(Iterable<DateTime> months) => (
        version: _dataVersion,
        snapshots: {
          for (final month in months)
            month: _service.fetchMonthSnapshot(
              WalletsMonthQuery(scope: _query, monthStart: month),
            )..ignore(),
        },
      );

  Future<void> _prefetchMonths(
    Iterable<DateTime> months, {
    _StartedWalletMonths? started,
  }) async {
    if (_isDisposed || _isOffline) return;
    final monthsList = months
        .map(
          (month) => normalizeWalletMonthStart(
            month,
            financialMonthStartDay: _query.financialMonthStartDay,
          ),
        )
        .toList(growable: false);
    final loaded = state.valueOrNull;
    if (loaded == null) return;
    final together = started != null && started.version == _dataVersion
        ? started
        : _startMonths(monthsList.where((month) =>
            !loaded.cachedSnapshotsByMonth.containsKey(month) &&
            !loaded.loadingMonths.contains(month)));

    for (final month in monthsList) {
      final current = state.valueOrNull;
      if (current == null) {
        return;
      }
      final normalizedMonth = normalizeWalletMonthStart(
        month,
        financialMonthStartDay: _query.financialMonthStartDay,
      );
      if (current.cachedSnapshotsByMonth.containsKey(normalizedMonth) ||
          current.loadingMonths.contains(normalizedMonth)) {
        continue;
      }

      state = AsyncData(current.copyWith(
        loadingMonths: <DateTime>{...current.loadingMonths, normalizedMonth},
      ));

      try {
        final snapshot = await _fetchMonth(normalizedMonth, started: together);
        if (snapshot == null) return;
        final latest = state.valueOrNull;
        if (latest == null) {
          return;
        }
        final nextState = latest.copyWith(
          cachedSnapshotsByMonth: <DateTime, WalletsMonthSnapshot>{
            ...latest.cachedSnapshotsByMonth,
            normalizedMonth: snapshot,
          },
          loadingMonths: <DateTime>{...latest.loadingMonths}
            ..remove(normalizedMonth),
          monthErrorsByMonth: <DateTime, Object>{
            ...latest.monthErrorsByMonth,
          }..remove(normalizedMonth),
        );
        state = AsyncData(nextState);
        final baseState = _readSessionCachedPageState();
        _storePageState(
          baseState == null
              ? nextState
              : baseState.copyWith(
                  cachedSnapshotsByMonth: <DateTime, WalletsMonthSnapshot>{
                    ...baseState.cachedSnapshotsByMonth,
                    normalizedMonth: snapshot,
                  },
                  loadingMonths: <DateTime>{...baseState.loadingMonths}
                    ..remove(normalizedMonth),
                  monthErrorsByMonth: <DateTime, Object>{
                    ...baseState.monthErrorsByMonth,
                  }..remove(normalizedMonth),
                ),
        );
      } catch (error) {
        final latest = state.valueOrNull;
        if (latest == null) {
          return;
        }
        state = AsyncData(latest.copyWith(
          loadingMonths: <DateTime>{...latest.loadingMonths}
            ..remove(normalizedMonth),
          monthErrorsByMonth: <DateTime, Object>{
            ...latest.monthErrorsByMonth,
            normalizedMonth: error,
          },
        ));
      }
    }
  }

  /// The month as it stands now: one that something changed while it was on
  /// its way is counted anew. Null when the page is gone or loaded again,
  /// which brings the month as well.
  Future<WalletsMonthSnapshot?> _fetchMonth(
    DateTime month, {
    _StartedWalletMonths? started,
  }) async {
    final generation = _readWalletsPageStateCacheGeneration(ref);
    while (true) {
      final version = _dataVersion;
      final onItsWay =
          started?.version == version ? started!.snapshots[month] : null;
      final snapshot = await (onItsWay ??
          _service.fetchMonthSnapshot(
            WalletsMonthQuery(scope: _query, monthStart: month),
          ));
      // Reading `state` first takes in a change, and `ref` follows it.
      if (!state.hasValue || _isDisposed) return null;
      if (generation != _readWalletsPageStateCacheGeneration(ref)) {
        _clearLoadingMonth(month);
        return null;
      }
      if (version == _dataVersion) return snapshot;
    }
  }

  Future<void> _resolveSelectedMonth(DateTime monthStart) async {
    if (_isDisposed) {
      return;
    }
    if (_isOffline) {
      _clearLoadingMonth(monthStart);
      return;
    }

    try {
      final snapshot = await _fetchMonth(monthStart);
      if (snapshot == null) return;
      final current = state.valueOrNull;
      if (current == null) {
        return;
      }
      final nextState = current.copyWith(
        cachedSnapshotsByMonth: <DateTime, WalletsMonthSnapshot>{
          ...current.cachedSnapshotsByMonth,
          monthStart: snapshot,
        },
        loadingMonths: <DateTime>{...current.loadingMonths}..remove(monthStart),
        monthErrorsByMonth: <DateTime, Object>{
          ...current.monthErrorsByMonth,
        }..remove(monthStart),
        lastResolvedSelectedMonthStart: monthStart,
      );
      state = AsyncData(nextState);
      final baseState = _readSessionCachedPageState();
      _storePageState(
        baseState == null
            ? nextState
            : baseState.copyWith(
                cachedSnapshotsByMonth: <DateTime, WalletsMonthSnapshot>{
                  ...baseState.cachedSnapshotsByMonth,
                  monthStart: snapshot,
                },
                loadingMonths: <DateTime>{...baseState.loadingMonths}
                  ..remove(monthStart),
                monthErrorsByMonth: <DateTime, Object>{
                  ...baseState.monthErrorsByMonth,
                }..remove(monthStart),
                lastResolvedSelectedMonthStart: monthStart,
              ),
      );
    } catch (error) {
      final current = state.valueOrNull;
      if (current == null) {
        return;
      }
      state = AsyncData(current.copyWith(
        loadingMonths: <DateTime>{...current.loadingMonths}..remove(monthStart),
        monthErrorsByMonth: <DateTime, Object>{
          ...current.monthErrorsByMonth,
          monthStart: error,
        },
      ));
    }
  }

  Future<WalletsPageState?> _readPersistedCachedPageState({
    bool bypassPersistedCache = false,
  }) async {
    if (bypassPersistedCache) {
      return null;
    }
    return await readLocalWalletsPageState(ref, _query) ??
        readPersistedWalletsPageState(ref, _query);
  }

  WalletsPageState? _readSessionCachedPageState() {
    final cacheKey = walletsPageStateCacheKey(_query);
    return ref.read(_walletsPageStateBaseSessionCacheProvider)[cacheKey] ??
        ref.read(walletsPageStateSessionCacheProvider)[cacheKey];
  }

  void _listenToLocalTransactions(WalletsScopeQuery arg) {
    var disposed = false;
    var overlayRevision = 0;
    ref.onDispose(() => disposed = true);
    void applyLocalOverlay() {
      final revision = ++overlayRevision;
      final expectedCacheKey = walletsPageStateCacheKey(arg);
      final expectedGeneration = _readWalletsPageStateCacheGeneration(ref);
      final baseState = _readSessionCachedPageState() ?? state.valueOrNull;
      if (baseState == null) return;

      unawaited(() async {
        try {
          if (disposed) return;
          final overlaidState =
              await _walletCacheNeedsLocalRebuild(ref, baseState)
                  ? await _loadInitialState()
                  : await _overlayPendingLocalWalletPageState(
                      baseState,
                      inMemoryOptimisticTransactions: const <ExpenseEntry>[],
                    );
          if (disposed ||
              revision != overlayRevision ||
              walletsPageStateCacheKey(_query) != expectedCacheKey) {
            return;
          }
          if (_readWalletsPageStateCacheGeneration(ref) != expectedGeneration) {
            return;
          }
          final currentState = state.valueOrNull;
          if (currentState != null) {
            state = AsyncData(
              overlaidState.copyWith(isRefreshing: currentState.isRefreshing),
            );
            _storePageState(overlaidState);
          }
        } catch (_) {
          // Provider disposal can happen while the local overlay reads async
          // dependencies; the next rebuild/refresh will recompute the overlay.
        }
      }());
    }

    ref.listen<List<ExpenseEntry>>(
      _walletsOptimisticTransactionsRevisionProvider(arg),
      (_, __) => applyLocalOverlay(),
    );
    // Transfers are committed to SQLite without an analytics overlay. Observe
    // that durable write while keeping the cached snapshots visible.
    ref.listen<AsyncValue<int>>(
      localTransactionRevisionProvider,
      (_, next) {
        if (next.hasValue) applyLocalOverlay();
      },
    );
  }

  void _storePageState(WalletsPageState pageState) {
    final cacheKey = walletsPageStateCacheKey(_query);
    ref.read(walletsPageStateSessionCacheProvider.notifier).state = {
      ...ref.read(walletsPageStateSessionCacheProvider),
      cacheKey: pageState,
    };
    ref.read(_walletsPageStateBaseSessionCacheProvider.notifier).state = {
      ...ref.read(_walletsPageStateBaseSessionCacheProvider),
      cacheKey: pageState,
    };
    ref.read(_walletsPageStateSessionCacheGenerationsProvider.notifier).state =
        {
      ...ref.read(_walletsPageStateSessionCacheGenerationsProvider),
      cacheKey: _readWalletsPageStateCacheGeneration(ref),
    };
    ref.read(walletsPageStatePersistedCacheBypassProvider.notifier).state = 0;
    unawaited(persistWalletsPageState(ref, _query, pageState));
  }

  void _scheduleBackgroundRefresh() {
    if (_isOffline) return;
    final refreshes = _refreshes;
    Future<void>(() async {
      try {
        // Whoever opened the page may have asked for a refresh itself.
        if (_isDisposed || refreshes != _refreshes) return;
        await refresh();
      } catch (_) {}
    });
  }

  void _scheduleLocalDatabaseReadyRefresh() {
    if (_scheduledLocalDatabaseReadyRefresh ||
        ref.read(localDatabaseProvider).hasValue) {
      return;
    }

    _scheduledLocalDatabaseReadyRefresh = true;
    var disposed = false;
    ref.onDispose(() => disposed = true);
    unawaited(
      ref.read(localDatabaseProvider.future).then(
        (_) {
          if (disposed) return;
          Future<void>(() {
            if (!disposed) {
              ref.invalidateSelf();
            }
          });
        },
        onError: (_) {},
      ),
    );
  }

  void _ensureLifecycleTracking() {
    // Runs for every rebuild too, so each build starts over.
    _isDisposed = false;
    ref.onDispose(() => _isDisposed = true);
  }

  WalletsPageState _emptyPageState() {
    final selectedMonth = normalizeWalletMonthStart(
      _query.currentMonthStart,
      financialMonthStartDay: _query.financialMonthStartDay,
    );
    return WalletsPageState(
      history: const WalletsHistorySummary(
        availableMonths: <DateTime>[],
        netWorthSeries: <WalletNetWorthPoint>[],
      ),
      visibleMonths: buildWalletMonthWindow(
        anchorMonth: _query.currentMonthStart,
        count: _initialVisibleMonthCount,
        financialMonthStartDay: _query.financialMonthStartDay,
      ),
      selectedMonthStart: selectedMonth,
      cachedSnapshotsByMonth: const <DateTime, WalletsMonthSnapshot>{},
      loadingMonths: const <DateTime>{},
      monthErrorsByMonth: const <DateTime, Object>{},
      lastResolvedSelectedMonthStart: selectedMonth,
      financialMonthStartDay: _query.financialMonthStartDay,
    );
  }

  void _clearLoadingMonth(DateTime monthStart) {
    if (_isDisposed) return;
    final current = state.valueOrNull;
    if (current == null) {
      return;
    }
    final normalizedMonth = normalizeWalletMonthStart(
      monthStart,
      financialMonthStartDay: _query.financialMonthStartDay,
    );
    if (!current.loadingMonths.contains(normalizedMonth)) {
      return;
    }
    state = AsyncData(current.copyWith(
      loadingMonths: <DateTime>{...current.loadingMonths}
        ..remove(normalizedMonth),
    ));
  }

  Future<WalletsPageState> _overlayPendingLocalWalletPageState(
    WalletsPageState cachedState, {
    List<ExpenseEntry>? inMemoryOptimisticTransactions,
    bool includeDatabasePending = true,
  }) async {
    final history = await _overlayPendingLocalWalletHistory(
      ref,
      _query,
      cachedState.history,
      inMemoryOptimisticTransactions: inMemoryOptimisticTransactions,
      includeDatabasePending: includeDatabasePending,
    );
    final snapshots = <DateTime, WalletsMonthSnapshot>{};
    for (final entry in cachedState.cachedSnapshotsByMonth.entries) {
      snapshots[entry.key] = await _overlayPendingLocalWalletMonthSnapshot(
        ref,
        WalletsMonthQuery(scope: _query, monthStart: entry.key),
        entry.value,
        inMemoryOptimisticTransactions: inMemoryOptimisticTransactions,
        includeDatabasePending: includeDatabasePending,
      );
    }
    return cachedState.copyWith(
      history: history,
      cachedSnapshotsByMonth: snapshots,
      isRefreshing: false,
    );
  }
}

class _WalletRecurringAwareData {
  const _WalletRecurringAwareData({
    required this.wallets,
    required this.transactions,
  });

  final List<WalletEntity> wallets;
  final List<ExpenseEntry> transactions;
}

DateTime _walletProjectionNow(Ref ref) {
  final preferredTimezone = ref.read(appPreferredTimezoneProvider);
  final now = effectiveNow(preferredTimezone: preferredTimezone);
  return DateTime(now.year, now.month, now.day);
}

Future<CurrencyRateTable> _walletCurrencyRates(Ref ref) async {
  try {
    return await ref.read(currencyRateTableProvider.future);
  } catch (_) {
    return const CurrencyRateTable(
      baseCurrency: 'USD',
      rates: CurrencyRates.rates,
      isStale: true,
    );
  }
}

int _convertWalletAmountCents({
  required int amountCents,
  required String? fromCurrency,
  required String targetCurrency,
  required CurrencyRateTable rates,
}) {
  final normalizedFrom = fromCurrency?.trim().toUpperCase();
  final normalizedTarget = targetCurrency.trim().toUpperCase();
  if (normalizedFrom == null ||
      normalizedFrom.isEmpty ||
      normalizedTarget.isEmpty) {
    return amountCents;
  }
  final sign = amountCents < 0 ? -1 : 1;
  final converted = rates.convert(
    amountCents.abs() / 100.0,
    normalizedFrom,
    normalizedTarget,
  );
  return (converted * 100).round() * sign;
}

DateTime _walletSnapshotEndExclusive({
  required DateTime monthStart,
  required DateTime now,
  required int financialMonthStartDay,
}) {
  final normalizedMonthStart = normalizeWalletMonthStart(
    monthStart,
    financialMonthStartDay: financialMonthStartDay,
  );
  final currentMonthStart = financialCycleStartForDate(
    now,
    startDay: financialMonthStartDay,
  );
  if (normalizedMonthStart == currentMonthStart) {
    return DateTime(now.year, now.month, now.day + 1);
  }
  return nextFinancialCycleStart(
    normalizedMonthStart,
    startDay: financialMonthStartDay,
  );
}

Future<_WalletRecurringAwareData> _loadWalletRecurringAwareData(
  Ref ref,
  WalletsScopeQuery query, {
  required DateTime endInclusive,
  required Future<List<WalletEntity>> Function(WalletsScopeQuery) fetchWallets,
  required Future<List<ExpenseEntry>> Function(WalletsScopeQuery) fetchLedger,
}) async {
  // The wallet list and the ledger do not depend on each other.
  final walletsFuture = fetchWallets(query);
  final ledgerFuture = fetchLedger(query);
  final wallets = await walletsFuture;
  final actualTransactions = _walletTransactionsThrough(
    await ledgerFuture,
    endInclusive,
  );

  final isOffline = ref.read(networkReachabilityProvider).valueOrNull == false;
  // A verified copy knows of every posted row which occurrence it paid.
  if (wallets.isNotEmpty &&
      !isOffline &&
      ref
          .read(transactionsFeedServiceProvider)
          .needsReconciliation(_walletLedgerQuery(query))) {
    unawaited(
      _storeOccurrenceIdentities(
        ref,
        query,
        actualTransactions: actualTransactions,
        endInclusive: endInclusive,
      ).then<void>((_) {}, onError: (Object _) {}),
    );
  }

  return _WalletRecurringAwareData(
    wallets: wallets,
    // Wallet balances, net worth, and period totals use only materialized
    // transactions. Upcoming projections have their own read path.
    transactions: actualTransactions,
  );
}

/// Reads the occurrence ledger for what that stores on the device: which
/// occurrence a posted row paid. No balance waits for it.
Future<void> _storeOccurrenceIdentities(
  Ref ref,
  WalletsScopeQuery query, {
  required List<ExpenseEntry> actualTransactions,
  required DateTime endInclusive,
}) async {
  final recurringTransactions = await _fetchScopedRecurringTransactions(
    ref,
    query,
  );

  final projectionRangeStart = _resolveWalletProjectionRangeStart(
    actualTransactions: actualTransactions,
    recurringTransactions: recurringTransactions,
    fallbackMonthStart: financialCycleStartForDate(
      endInclusive,
      startDay: query.financialMonthStartDay,
    ),
    financialMonthStartDay: query.financialMonthStartDay,
  );
  await loadRecurringOccurrenceProjectionResolution(
    query: RecurringOccurrenceProjectionResolutionQuery(
      userId: query.userId,
      householdId: query.householdId,
      startDate: projectionRangeStart,
      endDate: endInclusive,
    ),
    recurringTransactions: recurringTransactions,
    loadOccurrences: (occurrenceQuery) => ref.read(
      recurringOccurrenceTimelineProvider(occurrenceQuery).future,
    ),
  );
}

Future<List<WalletEntity>> _fetchScopedWallets(
    Ref ref, WalletsScopeQuery query) async {
  final householdId = query.householdId;
  final authHeaders = ref.read(walletAuthHeadersProvider);
  final isOffline = ref.read(networkReachabilityProvider).valueOrNull == false;
  if (authHeaders == null || isOffline) {
    final userId = query.userId;
    if (userId.isEmpty) {
      return const <WalletEntity>[];
    }

    final cacheKey = walletsListCacheKey(
      userId: userId,
      householdId: householdId,
      selectedCurrency: query.selectedCurrency,
      selectedCurrencies: query.normalizedSelectedCurrencies,
      currentMonthStart: query.currentMonthStart,
    );
    final cachedWallets = ref.read(walletsListSessionCacheProvider)[cacheKey] ??
        readPersistedWalletsList(
          ref,
          userId: userId,
          householdId: householdId,
          selectedCurrency: query.selectedCurrency,
          selectedCurrencies: query.normalizedSelectedCurrencies,
          currentMonthStart: query.currentMonthStart,
        ) ??
        const <WalletEntity>[];
    return _filterWalletsForSelectedCurrencies(
      cachedWallets,
      query.normalizedSelectedCurrencies,
    );
  }

  // Every list of these wallets shows what the page counts.
  final list = shortcutDestinationWalletsByHouseholdIdProvider(householdId);
  // Unheard, it would not answer once the session is renewed meanwhile.
  final subscription = ref.listen(list, (_, _) {});
  try {
    final wallets = await ref.refresh(list.future);
    if (ref.read(authProvider).uid != query.userId) {
      throw const AuthException('Another account is signed in');
    }
    return walletsInCurrencies(
      wallets,
      selectedCurrency: query.selectedCurrency,
      selectedCurrencies: query.normalizedSelectedCurrencies,
    );
  } finally {
    subscription.close();
  }
}

List<WalletEntity> _filterWalletsForSelectedCurrencies(
  List<WalletEntity> wallets,
  List<String>? selectedCurrencies,
) {
  if (selectedCurrencies == null || selectedCurrencies.isEmpty) {
    return wallets
        .where((wallet) => !wallet.isArchived)
        .toList(growable: false);
  }
  return wallets
      .where(
        (wallet) =>
            !wallet.isArchived &&
            selectedCurrencies.contains(
              wallet.currency.trim().toUpperCase(),
            ),
      )
      .toList(growable: false);
}

List<WalletEntity> _cachedScopedWalletsForConversion(
  Ref ref,
  WalletsScopeQuery query,
) {
  final cacheKey = walletsListCacheKey(
    userId: query.userId,
    householdId: query.householdId,
    selectedCurrency: query.selectedCurrency,
    selectedCurrencies: query.normalizedSelectedCurrencies,
    currentMonthStart: query.currentMonthStart,
  );
  final cachedWallets = ref.read(walletsListSessionCacheProvider)[cacheKey] ??
      readPersistedWalletsList(
        ref,
        userId: query.userId,
        householdId: query.householdId,
        selectedCurrency: query.selectedCurrency,
        selectedCurrencies: query.normalizedSelectedCurrencies,
        currentMonthStart: query.currentMonthStart,
      ) ??
      const <WalletEntity>[];
  return _filterWalletsForSelectedCurrencies(
    cachedWallets,
    query.normalizedSelectedCurrencies,
  );
}

/// Rows of [ledger] dated on or before [endInclusive].
List<ExpenseEntry> _walletTransactionsThrough(
  List<ExpenseEntry> ledger,
  DateTime endInclusive,
) {
  final end = DateTime(endInclusive.year, endInclusive.month, endInclusive.day);
  return ledger
      .where((entry) => !DateTime(
            entry.date.year,
            entry.date.month,
            entry.date.day,
          ).isAfter(end))
      .toList(growable: false);
}

/// Every posted transaction of the scope, whatever its date.
///
/// The read has no end date on purpose. A dated read is a different cache
/// entry for every day and every past month, and each new entry used to be
/// downloaded in full; one undated read is reused for all of them.
Future<List<ExpenseEntry>> _fetchWalletLedger(
  Ref ref,
  WalletsScopeQuery query,
) async {
  final service = ref.read(transactionsFeedServiceProvider);
  final scope = ref.read(householdScopeProvider);
  final transactions = await service.fetchLedger(_walletLedgerQuery(query));

  final filtered = PerformanceTrace.measureSync(
      'wallet.actual-filter',
      () => filterWalletTransactions(
            allExpenses: transactions,
            scope: scope,
            selectedCurrency: query.selectedCurrency,
            selectedCurrencies: query.normalizedSelectedCurrencies,
          ),
      identity: () =>
          _walletsScopeDebugFields(query)..['rows'] = transactions.length);

  return filtered;
}

TransactionsFeedQuery _walletLedgerQuery(WalletsScopeQuery query) {
  return TransactionsFeedQuery(
    userId: query.userId,
    householdId: query.householdId,
    selectedCurrency: query.selectedCurrency,
    selectedCurrencies: query.normalizedSelectedCurrencies,
    selectedCategory: null,
    selectedAccountId: null,
    selectedCategories: null,
    selectedType: 'all',
    searchQuery: '',
    startDate: null,
    endDate: null,
    pageSize: 500,
  );
}

Future<List<RecurringTransaction>> _fetchScopedRecurringTransactions(
  Ref ref,
  WalletsScopeQuery query,
) {
  final householdScope = ref.read(householdScopeProvider);
  final scope = switch (householdScope.activeAccountType) {
    ActiveWalletType.personal => PocketsScopeType.personal,
    ActiveWalletType.portfolio => PocketsScopeType.portfolio,
    ActiveWalletType.household => PocketsScopeType.household,
  };

  return loadScopedRecurringTransactions(
    userId: query.userId,
    scope: scope,
    householdId: query.householdId,
    localDatabase: ref.read(localDatabaseProvider).valueOrNull,
  ).then((transactions) {
    return transactions;
  });
}

Future<List<ExpenseEntry>> _loadPendingLocalWalletTransactions(
  Ref ref,
  WalletsScopeQuery query, {
  DateTime? startDate,
  required DateTime endInclusive,
  List<ExpenseEntry>? inMemoryOptimisticTransactions,
  bool includeDatabasePending = true,
}) async {
  if (query.userId.trim().isEmpty) {
    return const <ExpenseEntry>[];
  }

  // SQLite/outbox ownership is the accounting authority. The provider listener
  // only triggers this read after producers complete their durable local write.
  final List<ExpenseEntry> inMemoryOptimistic =
      inMemoryOptimisticTransactions ?? const <ExpenseEntry>[];

  if (!includeDatabasePending) return inMemoryOptimistic;

  try {
    final database = ref.read(localDatabaseProvider).valueOrNull;
    if (database == null) {
      return inMemoryOptimistic;
    }
    final transactions = await PerformanceTrace.measureAsync(
        'wallet.pending-read',
        () => database.getTransactionsFeedItems(
              LocalTransactionsFeedQuery(
                userId: query.userId,
                householdId: query.householdId,
                currency: query.selectedCurrency,
                currencies: query.normalizedSelectedCurrencies,
                category: null,
                accountId: null,
                categories: null,
                type: 'all',
                searchQuery: '',
                startDate: startDate,
                endDate: endInclusive,
                pageSize: 500,
              ),
              syncStatus: localSyncStatusLocal,
            ),
        identity: () => _walletsScopeDebugFields(query)
          ..addAll({
            'startDate': startDate,
            'endInclusive': endInclusive,
            'revision': database.transactionRevision,
          }));
    final scope = ref.read(householdScopeProvider);
    final filtered = filterWalletTransactions(
      allExpenses: transactions,
      scope: scope,
      selectedCurrency: query.selectedCurrency,
      selectedCurrencies: query.normalizedSelectedCurrencies,
    );
    return _mergeWalletLocalOverlayTransactions(
      inMemoryOptimistic,
      filtered,
    );
  } catch (_) {
    return inMemoryOptimistic;
  }
}

Future<Set<String>> _loadActiveWalletTransactionCreateMutationIds(
  Ref ref,
) async {
  try {
    final database = ref.read(localDatabaseProvider).valueOrNull;
    if (database == null) return const <String>{};
    return database.getActiveTransactionCreateMutationIds();
  } catch (_) {
    return const <String>{};
  }
}

List<ExpenseEntry> _mergeWalletLocalOverlayTransactions(
  Iterable<ExpenseEntry> first,
  Iterable<ExpenseEntry> second,
) {
  final byId = <String, ExpenseEntry>{};
  for (final transaction in first) {
    if (transaction.id.trim().isEmpty) continue;
    byId[transaction.id] = transaction;
  }
  for (final transaction in second) {
    if (transaction.id.trim().isEmpty) continue;
    byId[transaction.id] = transaction;
  }
  return byId.values.toList(growable: false);
}

class _WalletPendingMutationEffect {
  const _WalletPendingMutationEffect({
    required this.key,
    required this.original,
    required this.current,
    required this.isCreate,
    this.includedPredecessors = const {},
  });

  final String key;
  final ExpenseEntry? original;
  final ExpenseEntry? current;
  final bool isCreate;
  final Map<String, ExpenseEntry> includedPredecessors;
}

class _WalletSnapshotContribution {
  const _WalletSnapshotContribution({
    this.incomeCents = 0,
    this.spentCents = 0,
    this.walletBalanceDeltas = const <String, int>{},
  });

  final int incomeCents;
  final int spentCents;

  /// In each wallet's own currency.
  final Map<String, int> walletBalanceDeltas;
}

Future<List<_WalletPendingMutationEffect>> _loadWalletPendingMutationEffects(
  Ref ref,
  WalletsScopeQuery query, {
  required List<ExpenseEntry> currentTransactions,
}) async {
  try {
    final database = ref.read(localDatabaseProvider).valueOrNull;
    if (database == null) return const <_WalletPendingMutationEffect>[];
    final mutations = await database.getOutboxMutations();
    final activeMutations = mutations.where(
      (mutation) =>
          (mutation.entityType == 'transaction' ||
              mutation.entityType == 'wallet') &&
          const {
            localMutationStatusQueued,
            localMutationStatusSyncing,
            localMutationStatusFailed,
          }.contains(mutation.status),
    );
    final currentByMutation = <String, List<ExpenseEntry>>{};
    for (final transaction in currentTransactions) {
      final mutationId = transaction.clientMutationId?.trim();
      if (mutationId == null || mutationId.isEmpty) continue;
      currentByMutation.putIfAbsent(mutationId, () => []).add(transaction);
    }
    final scope = ref.read(householdScopeProvider);
    bool isInQuery(ExpenseEntry entry) => filterWalletTransactions(
          allExpenses: [entry],
          scope: scope,
          selectedCurrency: query.selectedCurrency,
          selectedCurrencies: query.normalizedSelectedCurrencies,
        ).isNotEmpty;
    String? functionNameOf(LocalMutationOutboxData mutation) {
      final payload = jsonDecode(mutation.payloadJson);
      return payload is Map ? payload['functionName']?.toString() : null;
    }

    // Transfer rows a queued create still owns are not on the server: an edit
    // or delete of them changes the local projection only, never a stored row.
    final pendingTransferCreates = {
      for (final mutation in activeMutations)
        if (mutation.entityType == 'wallet' &&
            functionNameOf(mutation) == 'create-wallet-transfer')
          mutation.entityId: mutation.clientMutationId,
    };
    bool isUnconfirmedTransferRow(ExpenseEntry entry) =>
        pendingTransferCreates.containsValue(entry.clientMutationId) ||
        entry.id.contains('optimistic-transfer-');
    // A row without its owner names the queued create of its transfer.
    ExpenseEntry withCreateOwner(ExpenseEntry entry) {
      if (entry.clientMutationId?.trim().isNotEmpty == true) return entry;
      final transferId = entry.transferFeeTransferId ??
          (entry.id.startsWith('transfer:') ? entry.id.split(':')[1] : null);
      final owner = pendingTransferCreates[transferId];
      return owner == null ? entry : entry.copyWith(clientMutationId: owner);
    }

    // One transaction may have several queued edits. Its first original is
    // the state in the cached snapshot; only the latest owner supplies the
    // current row (or an explicit delete). A superseded edit has no owned row.
    final effectsById = <String, _WalletPendingMutationEffect>{};
    for (final mutation in activeMutations) {
      final payload = jsonDecode(mutation.payloadJson);
      final payloadMap = payload is Map
          ? Map<String, dynamic>.from(payload)
          : const <String, dynamic>{};
      final isTransferCreate = mutation.entityType == 'wallet' &&
          payloadMap['functionName'] == 'create-wallet-transfer';
      final isTransferDelete = mutation.entityType == 'wallet' &&
          payloadMap['functionName'] == 'delete-wallet-transfer';
      final isTransferChange = isTransferDelete ||
          mutation.entityType == 'wallet' &&
              payloadMap['functionName'] == 'update-wallet-transfer';
      if (mutation.entityType == 'wallet' &&
          !isTransferCreate &&
          !isTransferChange) {
        continue;
      }
      final originals = <String, ExpenseEntry>{};
      // A transfer edit or delete of rows whose create is still queued.
      final unconfirmed = <String, ExpenseEntry>{};
      final originalEntry = payloadMap['originalEntry'];
      if (originalEntry is Map) {
        final parsed = ExpenseEntry.fromJson(
          Map<String, dynamic>.from(originalEntry),
        );
        originals[parsed.id] = parsed;
      }
      final originalEntries = payloadMap['originalEntries'];
      if (originalEntries is List) {
        for (final value in originalEntries.whereType<Map>()) {
          final parsed = ExpenseEntry.fromJson(
            Map<String, dynamic>.from(value),
          );
          if (isTransferChange && isUnconfirmedTransferRow(parsed)) {
            unconfirmed[parsed.id] = withCreateOwner(parsed);
          } else {
            originals[parsed.id] = parsed;
          }
        }
      }
      final currents = currentByMutation[mutation.clientMutationId] ??
          const <ExpenseEntry>[];
      final currentById = <String, ExpenseEntry>{
        for (final current in currents) current.id: current,
      };
      final isCreate = isTransferCreate ||
          mutation.operation == 'create' ||
          mutation.operation ==
              localRecurringOccurrenceConfirmationMutationOperation;
      final isDelete = isTransferDelete ||
          mutation.operation == 'delete_transaction' ||
          mutation.operation == 'delete_recurring_template' ||
          mutation.operation == 'unconfirm_recurring_occurrence';
      final affectedIds = <String>{
        ...originals.keys,
        ...unconfirmed.keys,
        ...currentById.keys,
      };
      for (final id in affectedIds) {
        final earlier = effectsById[id];
        final original = earlier == null ? originals[id] : earlier.original;
        final current = isDelete ? null : currentById[id];
        final keyEntry =
            current ?? originals[id] ?? unconfirmed[id] ?? earlier?.current;
        if (keyEntry == null) continue;
        final ownedEntry = keyEntry.copyWith(
          clientMutationId: mutation.clientMutationId,
        );
        effectsById[id] = _WalletPendingMutationEffect(
          key: _walletPendingTransactionKey(ownedEntry),
          original: original,
          current: current,
          isCreate: earlier?.isCreate ?? (isCreate || unconfirmed[id] != null),
          includedPredecessors: {
            ...?earlier?.includedPredecessors,
            if (earlier != null && originals[id] != null)
              _walletPendingTransactionKey(originals[id]!.copyWith(
                clientMutationId: earlier.key.split('|')[1],
              )): originals[id]!,
            // A snapshot that already shows the queued create (or an earlier
            // queued edit) of this row takes it back out first.
            if (unconfirmed[id] != null)
              _walletPendingTransactionKey(unconfirmed[id]!): unconfirmed[id]!,
          },
        );
      }
    }
    return [
      for (final effect in effectsById.values)
        if (effect.original != null && isInQuery(effect.original!) ||
            effect.current != null && isInQuery(effect.current!) ||
            effect.includedPredecessors.values.any(isInQuery))
          _WalletPendingMutationEffect(
            key: effect.key,
            original: effect.original != null && isInQuery(effect.original!)
                ? effect.original
                : null,
            current: effect.current != null && isInQuery(effect.current!)
                ? effect.current
                : null,
            isCreate: effect.isCreate,
            includedPredecessors: {
              for (final entry in effect.includedPredecessors.entries)
                if (isInQuery(entry.value)) entry.key: entry.value,
            },
          ),
    ];
  } catch (_) {
    return const <_WalletPendingMutationEffect>[];
  }
}

ExpenseEntry? _walletEffectBaseline(
  _WalletPendingMutationEffect effect,
  Set<String> appliedKeys,
) {
  for (final predecessor
      in effect.includedPredecessors.entries.toList().reversed) {
    if (_walletAppliedKeysContainEffect(appliedKeys, predecessor.key)) {
      return predecessor.value;
    }
  }
  return effect.original;
}

Future<bool> _walletCacheNeedsLocalRebuild(
  Ref ref,
  WalletsPageState state,
) async {
  final appliedKeys = <String>{
    for (final point in state.history.netWorthSeries)
      ...point.appliedPendingTransactionKeys,
    for (final snapshot in state.cachedSnapshotsByMonth.values)
      ...snapshot.appliedPendingTransactionKeys,
  };
  if (appliedKeys.isEmpty) return false;
  try {
    final database = ref.read(localDatabaseProvider).valueOrNull;
    if (database == null) return false;
    final cancelledMutationIds = (await database.getOutboxMutations())
        .where(
          (mutation) =>
              mutation.status == localMutationStatusCancelled &&
              (mutation.entityType == 'transaction' ||
                  mutation.entityType == 'wallet'),
        )
        .map((mutation) => mutation.clientMutationId)
        .toSet();
    return appliedKeys.any((key) {
      final parts = key.split('|');
      return parts.length > 1 && cancelledMutationIds.contains(parts[1]);
    });
  } catch (_) {
    return false;
  }
}

Future<WalletsHistorySummary> _overlayPendingLocalWalletHistory(
  Ref ref,
  WalletsScopeQuery query,
  WalletsHistorySummary history, {
  List<ExpenseEntry>? inMemoryOptimisticTransactions,
  bool includeDatabasePending = true,
}) async {
  final now = _walletProjectionNow(ref);
  final pendingTransactions = await _loadPendingLocalWalletTransactions(
    ref,
    query,
    endInclusive: now,
    inMemoryOptimisticTransactions: inMemoryOptimisticTransactions,
    includeDatabasePending: includeDatabasePending,
  );
  final mutationEffects = await _loadWalletPendingMutationEffects(
    ref,
    query,
    currentTransactions: pendingTransactions,
  );
  // Delete effects can exist without a current pending row. Inspect the
  // outbox first, but do not block a complete cached history on unused FX.
  final hasUnappliedEffects = history.netWorthSeries.any(
    (point) => mutationEffects.any(
      (effect) => !_walletAppliedKeysContainEffect(
        point.appliedPendingTransactionKeys,
        effect.key,
      ),
    ),
  );
  if (!hasUnappliedEffects) return history;

  final rates = await _walletCurrencyRates(ref);
  final wallets = _cachedScopedWalletsForConversion(ref, query);
  final walletsById = <String, WalletEntity>{
    for (final wallet in wallets) wallet.id: wallet,
  };

  return WalletsHistorySummary(
    availableMonths: history.availableMonths,
    netWorthSeries: history.netWorthSeries.map((point) {
      final endExclusive = _walletSnapshotEndExclusive(
        monthStart: point.monthStart,
        now: now,
        financialMonthStartDay: query.financialMonthStartDay,
      );
      final unappliedEffects = mutationEffects.where(
        (effect) => !_walletAppliedKeysContainEffect(
          point.appliedPendingTransactionKeys,
          effect.key,
        ),
      );
      // The bank's own past does not change with what is waiting to be sent.
      final isPast = !endExclusive.isAfter(now);
      final localDeltaCents = unappliedEffects.fold<int>(0, (sum, effect) {
        final baseline = _walletEffectBaseline(
          effect,
          point.appliedPendingTransactionKeys,
        );
        final currentDelta = effect.current == null ||
                !effect.current!.date.isBefore(endExclusive)
            ? 0
            : _walletTransactionNetDeltaCents(
                effect.current!,
                isPast: isPast,
                wallets: wallets,
                walletsById: walletsById,
                targetCurrency: query.selectedCurrency,
                rates: rates,
              );
        final originalDelta =
            baseline == null || !baseline.date.isBefore(endExclusive)
                ? 0
                : _walletTransactionNetDeltaCents(
                    baseline,
                    isPast: isPast,
                    wallets: wallets,
                    walletsById: walletsById,
                    targetCurrency: query.selectedCurrency,
                    rates: rates,
                  );
        return sum + currentDelta - originalDelta;
      });
      return WalletNetWorthPoint(
        monthStart: point.monthStart,
        netWorthCents: point.netWorthCents + localDeltaCents,
        appliedPendingTransactionKeys: {
          ...point.appliedPendingTransactionKeys,
          for (final effect in unappliedEffects) effect.key,
        },
      );
    }).toList(growable: false),
  );
}

Future<WalletsMonthSnapshot> _overlayPendingLocalWalletMonthSnapshot(
  Ref ref,
  WalletsMonthQuery query,
  WalletsMonthSnapshot snapshot, {
  List<ExpenseEntry>? inMemoryOptimisticTransactions,
  bool includeDatabasePending = true,
}) async {
  final loadedPendingTransactions = await _loadPendingLocalWalletTransactions(
    ref,
    query.scope,
    endInclusive: calendarDay(snapshot.monthEndExclusive, -1),
    inMemoryOptimisticTransactions: inMemoryOptimisticTransactions,
    includeDatabasePending: includeDatabasePending,
  );
  final mutationEffects = await _loadWalletPendingMutationEffects(
    ref,
    query.scope,
    currentTransactions: loadedPendingTransactions,
  );
  final pendingEffects = mutationEffects
      .where(
        (effect) => !_walletAppliedKeysContainEffect(
          snapshot.appliedPendingTransactionKeys,
          effect.key,
        ),
      )
      .toList(growable: false);
  if (pendingEffects.isEmpty) {
    return snapshot;
  }

  var incomeTotalCents = snapshot.incomeTotalCents;
  var spentTotalCents = snapshot.spentTotalCents;
  var netWorthCents = snapshot.netWorthCents;
  final walletBalances = <String, int>{...snapshot.walletBalances};
  final rates = await _walletCurrencyRates(ref);
  final wallets = _cachedScopedWalletsForConversion(ref, query.scope);
  final walletsById = <String, WalletEntity>{
    for (final wallet in wallets) wallet.id: wallet,
  };
  final periodStart = snapshot.monthStart;
  final periodEndExclusive = snapshot.monthEndExclusive;
  final now = _walletProjectionNow(ref);
  final isCurrentCycle = normalizeWalletMonthStart(
        snapshot.monthStart,
        financialMonthStartDay: query.scope.financialMonthStartDay,
      ) ==
      financialCycleStartForDate(
        now,
        startDay: query.scope.financialMonthStartDay,
      );

  for (final effect in pendingEffects) {
    final baseline = _walletEffectBaseline(
      effect,
      snapshot.appliedPendingTransactionKeys,
    );
    final currentContribution = _walletSnapshotContributionForEntry(
      effect.current,
      isCreate: effect.isCreate,
      isCurrentCycle: isCurrentCycle,
      periodStart: periodStart,
      periodEndExclusive: periodEndExclusive,
      walletBalances: walletBalances,
      wallets: wallets,
      walletsById: walletsById,
      targetCurrency: query.scope.selectedCurrency,
      rates: rates,
    );
    final originalContribution = _walletSnapshotContributionForEntry(
      baseline,
      isCreate: effect.isCreate && baseline != effect.original,
      isCurrentCycle: isCurrentCycle,
      periodStart: periodStart,
      periodEndExclusive: periodEndExclusive,
      walletBalances: walletBalances,
      wallets: wallets,
      walletsById: walletsById,
      targetCurrency: query.scope.selectedCurrency,
      rates: rates,
    );
    incomeTotalCents +=
        currentContribution.incomeCents - originalContribution.incomeCents;
    spentTotalCents +=
        currentContribution.spentCents - originalContribution.spentCents;
    for (final walletId in <String>{
      ...currentContribution.walletBalanceDeltas.keys,
      ...originalContribution.walletBalanceDeltas.keys,
    }) {
      final wallet = walletsById[walletId];
      final previousCents = walletBalances[walletId] ?? 0;
      final nextCents = previousCents +
          (currentContribution.walletBalanceDeltas[walletId] ?? 0) -
          (originalContribution.walletBalanceDeltas[walletId] ?? 0);
      walletBalances[walletId] = nextCents;
      if (wallet == null || wallet.excludeFromAnalytics) continue;
      int converted(int cents) => _convertWalletAmountCents(
            amountCents: cents,
            fromCurrency: wallet.currency,
            targetCurrency: query.scope.selectedCurrency,
            rates: rates,
          );
      netWorthCents += converted(nextCents) - converted(previousCents);
    }
  }

  return WalletsMonthSnapshot(
    monthStart: snapshot.monthStart,
    monthEndExclusive: snapshot.monthEndExclusive,
    incomeTotalCents: incomeTotalCents,
    spentTotalCents: spentTotalCents,
    netWorthCents: netWorthCents,
    walletBalances: walletBalances,
    walletsWithoutBalance: snapshot.walletsWithoutBalance,
    hasNetWorth: snapshot.hasNetWorth,
    appliedPendingTransactionKeys: {
      ...snapshot.appliedPendingTransactionKeys,
      for (final effect in pendingEffects) effect.key,
    },
  );
}

String _walletPendingTransactionKey(ExpenseEntry transaction) =>
    '${transaction.id}|${transaction.clientMutationId ?? ''}|'
    '${transaction.date.toIso8601String().substring(0, 10)}|'
    '${transaction.amountCents}|${transaction.type ?? 'expense'}|'
    '${transaction.currency ?? ''}|${transaction.walletId ?? ''}|'
    '${transaction.category ?? ''}';

bool _walletAppliedKeysContainEffect(Set<String> appliedKeys, String key) {
  if (appliedKeys.contains(key)) return true;
  final parts = key.split('|');
  if (parts.length < 2) return false;
  if (appliedKeys.contains('${parts[0]}|${parts[1]}')) return true;
  // A queued transfer edit whose create synced meanwhile: its rows moved from
  // the optimistic transfer ids to the stored ones with the same owner and
  // values. The effect applied under the optimistic id is this one.
  if (parts[1].isEmpty || parts[0].contains('optimistic-transfer-')) {
    return false;
  }
  final ownerAndValues = parts.sublist(1).join('|');
  return appliedKeys.any((applied) {
    final separator = applied.indexOf('|');
    return separator > 0 &&
        applied.substring(0, separator).contains('optimistic-transfer-') &&
        applied.substring(separator + 1) == ownerAndValues;
  });
}

_WalletSnapshotContribution _walletSnapshotContributionForEntry(
  ExpenseEntry? transaction, {
  required bool isCreate,
  required bool isCurrentCycle,
  required DateTime periodStart,
  required DateTime periodEndExclusive,
  required Map<String, int> walletBalances,
  required List<WalletEntity> wallets,
  required Map<String, WalletEntity> walletsById,
  required String targetCurrency,
  required CurrencyRateTable rates,
}) {
  if (transaction == null ||
      !transaction.analyticsIsFinal ||
      !transaction.date.isBefore(periodEndExclusive)) {
    return const _WalletSnapshotContribution();
  }
  final walletId = _resolvePendingWalletBalanceId(transaction, walletBalances);
  // A row without a wallet, or with one not listed here (archived), changes
  // no balance but still counts in the month's income and spending, as in
  // [buildWalletSnapshot] and on the server.
  final wallet = walletsById[transaction.walletId?.trim()];
  int amountCentsIn(String currency) => _convertWalletAmountCents(
        amountCents: transaction.amountCents.abs(),
        fromCurrency: _walletTransactionSourceCurrency(
          transaction,
          wallets: wallets,
          walletsById: walletsById,
        ),
        targetCurrency: currency,
        rates: rates,
      );
  final amountCents = amountCentsIn(targetCurrency);
  final isIncome = (transaction.type ?? 'expense').toLowerCase() == 'income';
  // The bank's own past does not change with what is waiting to be sent.
  final canAdjustBalance = walletId != null &&
      wallet != null &&
      (!wallet.hasProviderBalance || (isCurrentCycle && isCreate));
  final isExcludedFromAnalytics = wallet?.excludeFromAnalytics ?? false;
  var incomeCents = 0;
  var spentCents = 0;
  final isInPeriod = !transaction.date.isBefore(periodStart) &&
      transaction.date.isBefore(periodEndExclusive);
  if (!isExcludedFromAnalytics && isInPeriod) {
    if (transaction.countsTowardIncome) {
      incomeCents = amountCents;
    } else if (transaction.effectiveSpendingMultiplier != 0) {
      spentCents = amountCents * transaction.effectiveSpendingMultiplier;
    }
  }
  return _WalletSnapshotContribution(
    incomeCents: incomeCents,
    spentCents: spentCents,
    walletBalanceDeltas: canAdjustBalance
        ? <String, int>{
            walletId: (isIncome ? 1 : -1) * amountCentsIn(wallet.currency),
          }
        : const <String, int>{},
  );
}

bool _walletSnapshotIncludesTransactionBalance(
  ExpenseEntry transaction,
  List<WalletEntity> wallets,
) {
  final walletId = resolveTransactionWalletId(
    transaction: transaction,
    wallets: wallets,
  );
  return walletId != null && wallets.any((wallet) => wallet.id == walletId);
}

int _walletTransactionNetDeltaCents(
  ExpenseEntry transaction, {
  required bool isPast,
  required List<WalletEntity> wallets,
  required Map<String, WalletEntity> walletsById,
  required String targetCurrency,
  required CurrencyRateTable rates,
}) {
  final walletId = resolveTransactionWalletId(
    transaction: transaction,
    wallets: wallets,
  );
  if (walletId == null || !walletsById.containsKey(walletId)) {
    return 0;
  }
  if (walletsById[walletId]?.excludeFromAnalytics ?? false) {
    return 0;
  }
  if (isPast && walletsById[walletId]!.hasProviderBalance) {
    return 0;
  }
  final amountCents = _convertWalletAmountCents(
    amountCents: transaction.amountCents.abs(),
    fromCurrency: _walletTransactionSourceCurrency(
      transaction,
      wallets: wallets,
      walletsById: walletsById,
    ),
    targetCurrency: targetCurrency,
    rates: rates,
  );
  final isIncome = (transaction.type ?? 'expense').toLowerCase() == 'income';
  return isIncome ? amountCents : -amountCents;
}

String? _walletTransactionSourceCurrency(
  ExpenseEntry transaction, {
  required List<WalletEntity> wallets,
  required Map<String, WalletEntity> walletsById,
}) {
  final transactionCurrency = transaction.currency?.trim().toUpperCase();
  if (transactionCurrency != null && transactionCurrency.isNotEmpty) {
    return transactionCurrency;
  }
  final walletId = resolveTransactionWalletId(
    transaction: transaction,
    wallets: wallets,
  );
  return walletId == null ? null : walletsById[walletId]?.currency;
}

String? _resolvePendingWalletBalanceId(
  ExpenseEntry transaction,
  Map<String, int> walletBalances,
) {
  final accountId = transaction.walletId?.trim();
  if (accountId != null &&
      accountId.isNotEmpty &&
      walletBalances.containsKey(accountId)) {
    return accountId;
  }
  return null;
}

Map<String, Object?> _walletsScopeDebugFields(WalletsScopeQuery query) {
  return {
    'user': query.userId,
    'household': query.householdId ?? '<none>',
    'currency': query.selectedCurrency,
    'month': query.currentMonthStart,
  };
}

Map<String, Object?> _walletsMonthDebugFields(WalletsMonthQuery query) {
  return {
    ..._walletsScopeDebugFields(query.scope),
    'targetMonth': query.monthStart,
  };
}

String? _resolveWalletsScopeHouseholdId(HouseholdScope scope) {
  switch (scope.activeAccountType) {
    case ActiveWalletType.personal:
      return null;
    case ActiveWalletType.portfolio:
      return scope.activeAccountHouseholdId;
    case ActiveWalletType.household:
      return scope.selectedHouseholdId;
  }
}

DateTime _resolveWalletProjectionRangeStart({
  required List<ExpenseEntry> actualTransactions,
  required List<RecurringTransaction> recurringTransactions,
  required DateTime fallbackMonthStart,
  required int financialMonthStartDay,
}) {
  var earliest = financialCycleStartForDate(
    fallbackMonthStart,
    startDay: financialMonthStartDay,
  );

  for (final transaction in actualTransactions) {
    final cycleStart = financialCycleStartForDate(
      transaction.date,
      startDay: financialMonthStartDay,
    );
    if (cycleStart.isBefore(earliest)) {
      earliest = cycleStart;
    }
  }

  for (final recurring in recurringTransactions) {
    final anchor = recurring.recurrenceRule?.anchorDate ?? recurring.date;
    final cycleStart = financialCycleStartForDate(
      anchor,
      startDay: financialMonthStartDay,
    );
    if (cycleStart.isBefore(earliest)) {
      earliest = cycleStart;
    }
  }

  return earliest;
}
