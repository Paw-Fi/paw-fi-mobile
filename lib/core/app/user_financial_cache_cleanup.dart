import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/queued_request_limit.dart';
import 'package:moneko/core/sync/derived_cache_purge.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/bank_connections_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_cache_store.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/state/expense_save_providers.dart';
import 'package:moneko/features/income/presentation/providers/income_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:moneko/features/insights/presentation/state/monthly_report_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_details_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_cache_store.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_cache_store.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';

final userFinancialCacheCleanupProvider = Provider<UserFinancialCacheCleanup>(
  UserFinancialCacheCleanup.new,
);
final userFinancialCacheCleanupInProgressProvider = StateProvider<bool>(
  (ref) => false,
);

/// How long sign-out and a data reset wait for the queued change that is
/// being sent, before its request is given up and again after that.
final outboxIdleWaitLimitProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 10),
);

class UserFinancialCacheCleanup {
  UserFinancialCacheCleanup(this.ref);

  final Ref ref;

  /// [clearedSpaceIds]: the Spaces the server cleared beside Personal. Unsent
  /// changes to any other Space are kept.
  Future<void> clearForFinancialDataReset({
    required String userId,
    Set<String> clearedSpaceIds = const {},
    void Function()? guard,
  }) async {
    await _withMainShellSuspended(
      () async {
        await _purge(userId, guard: guard, clearedSpaceIds: clearedSpaceIds);
        guard?.call();
        _refreshMainShellProviders();
      },
      // App-level recovery now owns the durable fence. Never leave a different
      // session's tabs suspended if ownership changes during a guarded purge.
      releaseOnError: guard != null,
    );
  }

  Future<void> clearForLogout({
    required String userId,
    Future<void> Function()? signOut,
    bool accountDeleted = false,
  }) {
    return _withMainShellSuspended(() async {
      try {
        await _purge(userId, parkPending: !accountDeleted);
        await signOut?.call();
      } catch (_) {
        final database = ref.read(localDatabaseProvider).valueOrNull;
        if (!accountDeleted &&
            database != null &&
            ref.exists(authProvider) &&
            ref.read(authProvider).uid == userId) {
          database.restorePendingTransactionsAfterLogin(userId);
        }
        rethrow;
      }
    });
  }

  /// Drops every cache computed from transactions, keeping the local rows
  /// and the outbox. Used after the sync dropped copies held for other people.
  Future<void> clearDerivedCaches({required String userId}) async {
    if (userId.trim().isEmpty) return;
    clearDashboardSessionCache();
    clearDashboardProviderMemoryForUser(ref, userId);
    await clearPocketsCachesForUser(ref, userId: userId);
    await purgeTransactionDerivedCaches(await SharedPreferences.getInstance());
    _refreshMainShellProviders();
  }

  Future<void> _withMainShellSuspended(
    Future<void> Function() cleanup, {
    bool releaseOnError = true,
  }) async {
    final cleanupState = ref.read(
      userFinancialCacheCleanupInProgressProvider.notifier,
    );
    cleanupState.state = true;
    var succeeded = false;
    try {
      await cleanup();
      succeeded = true;
    } finally {
      if (succeeded || releaseOnError) {
        cleanupState.state = false;
      }
    }
  }

  Future<void> _purge(
    String userId, {
    void Function()? guard,
    bool parkPending = false,
    Set<String>? clearedSpaceIds,
  }) async {
    if (userId.trim().isEmpty) return;

    final dashboardBypass = ref.read(
      dashboardPersistedCacheBypassCountProvider.notifier,
    );
    final walletsBypass = ref.read(
      walletsPersistedCacheBypassCountProvider.notifier,
    );
    final walletPageBypass = ref.read(
      walletsPageStatePersistedCacheBypassProvider.notifier,
    );
    final pocketsBypass = ref.read(
      pocketsPersistedCacheBypassCountProvider.notifier,
    );
    dashboardBypass.state++;
    walletsBypass.state++;
    walletPageBypass.state++;
    pocketsBypass.state++;

    clearDashboardSessionCache();
    clearDashboardProviderMemoryForUser(ref, userId);
    clearWalletsPageStateMemoryCaches(ref);
    ref.read(walletsListSessionCacheProvider.notifier).state = const {};
    ref.read(walletsPageStateSessionCacheProvider.notifier).state = const {};
    ref.read(optimisticScopedAccountsOverridesProvider.notifier).state =
        const {};

    Object? firstError;
    StackTrace? firstStackTrace;

    Future<void> runCleanup(Future<void> Function() cleanup) async {
      guard?.call();
      try {
        await cleanup();
      } catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
    }

    try {
      await runCleanup(() => clearPocketsCachesForUser(ref, userId: userId));
      await runCleanup(() async {
        final database = await ref.read(localDatabaseProvider.future);
        await _waitForOutboxIdle(database);
        guard?.call();
        if (!parkPending) {
          await database.eraseOwnedQueuedReceipts(
            userId,
            clearedSpaceIds: clearedSpaceIds,
          );
        }
        guard?.call();
        await database.clearAllLocalData(
          parkPendingForUser: parkPending ? userId : null,
          eraseParkedForUser: parkPending ? null : userId,
          clearedSpaceIds: clearedSpaceIds,
        );
      });
      await runCleanup(
        () => clearAllDashboardPersistedCachesForUser(ref, userId: userId),
      );
      await runCleanup(() => clearAllWalletsCachesForUser(ref, userId: userId));
      ref.invalidate(analyticsProvider);
      ref.invalidate(pendingExpenseProvider);
      ref.invalidate(householdOptimisticExpensesProvider);
      ref.invalidate(householdOptimisticSplitsProvider);
      ref.invalidate(incomeSaveProvider);
    } finally {
      dashboardBypass.state = dashboardBypass.state > 0
          ? dashboardBypass.state - 1
          : 0;
      walletsBypass.state = walletsBypass.state > 0
          ? walletsBypass.state - 1
          : 0;
      walletPageBypass.state = walletPageBypass.state > 0
          ? walletPageBypass.state - 1
          : 0;
      pocketsBypass.state = pocketsBypass.state > 0
          ? pocketsBypass.state - 1
          : 0;
    }

    if (firstError != null) {
      Error.throwWithStackTrace(firstError!, firstStackTrace!);
    }
  }

  /// Waits until no queued change is being sent. On a connection that hangs
  /// its request may never be answered: after the limit it is given up as at
  /// its own time limit, so the change stays queued and is kept with the
  /// rest. Nothing is cleared under a change that is still being sent: if one
  /// still is after that, this fails and nothing was removed.
  Future<void> _waitForOutboxIdle(MonekoDatabase database) async {
    final limit = ref.read(outboxIdleWaitLimitProvider);
    try {
      await database.waitForOutboxIdle().timeout(limit);
    } on TimeoutException {
      QueuedRequestLimit.stopWaiting();
      await database.waitForOutboxIdle().timeout(limit);
    }
  }

  void _refreshMainShellProviders() {
    ref.read(transactionsFeedRefreshSignalProvider.notifier).state++;
    ref.read(dashboardRefreshSignalProvider.notifier).state++;
    ref.read(walletsRefreshSignalProvider.notifier).state++;

    ref.invalidate(analyticsProvider);
    ref.invalidate(recurringTransactionsProvider);
    ref.invalidate(recurringOccurrenceTimelineProvider);
    ref.invalidate(pocketsProvider);
    ref.invalidate(pocketDetailsProvider);
    ref.invalidate(scopedWalletsProvider);
    ref.invalidate(archivedScopedAccountsProvider);
    ref.invalidate(walletsPageStateProvider);
    ref.invalidate(walletsHistoryProvider);
    ref.invalidate(walletsMonthSnapshotProvider);
    ref.invalidate(bankConnectionsProvider);
    ref.invalidate(monthlyFinancialReportProvider);
    ref.invalidate(householdProvider);
    ref.invalidate(householdMembersProvider);
    ref.invalidate(householdBudgetsProvider);
    ref.invalidate(householdExpensesProvider);
    ref.invalidate(householdSplitsProvider);
  }
}
