import 'dart:async';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/monitoring/performance_trace.dart';
import 'package:moneko/core/analytics/use_foreground_app_activity.dart';
import 'package:moneko/core/sync/foreground_reconciler.dart';
import 'package:moneko/core/sync/ios_wallet_capture_sync_provider.dart';
import 'package:moneko/core/sync/android_notification_capture_sync_provider.dart';
import 'package:moneko/core/subscription/plan_access.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/core/app/user_financial_cache_cleanup.dart';

import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/home/presentation/state/category_preferences_provider.dart';
import 'package:moneko/features/home/presentation/pages/home_page.dart';
import 'package:moneko/features/insights/presentation/pages/browse_page.dart';
import 'package:moneko/features/recurring/pages/recurring_transactions_page.dart';
import 'package:moneko/features/pockets/presentation/pages/pockets_page.dart';
import 'package:moneko/features/home/presentation/widgets/connect_social_banner.dart'
    show walletCaptureEnabledProvider;
import 'package:moneko/features/home/presentation/widgets/home_header_sliver.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/providers/expense_activity_haptics_provider.dart';
import 'package:moneko/features/home/presentation/state/home_spotlight_providers.dart';
import 'package:moneko/features/recurring/presentation/widgets/add_recurring_sheet.dart';
import 'package:moneko/features/recurring/domain/recurring_classification.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/shared/widgets/spotlight/spotlight_target.dart';
import 'package:moneko/shared/widgets/spotlight/spotlight_step.dart';
import 'package:moneko/shared/widgets/spotlight/spotlight_tour_gate.dart';
import 'package:moneko/features/home/presentation/state/widget_launch_provider.dart';
import 'package:moneko/features/home/presentation/services/widget_sync_manager.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/cached_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/home_page_command_provider.dart';

import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/dashboard_snapshot_models.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/core/services/widget_service.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/navigation/navigation_ready_provider.dart';
import 'package:moneko/core/navigation/pending_space_link.dart';
import 'package:moneko/core/navigation/pending_year_review.dart';
import 'package:moneko/core/navigation/route_aware_native_tab_bar.dart';
import 'package:moneko/core/navigation/shell_questions.dart';
import 'package:moneko/core/notifications/notification_dispatcher.dart';
import 'package:moneko/core/sync/server_changes_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/wallets/presentation/pages/wallets_page.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_auth_headers_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_cache_store.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_lazy_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/subscription/presentation/providers/iap_controller_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_management_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_products_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/core/navigation/widgets/trial_reminder_banner.dart';

import 'package:moneko/shared/widgets/status_bar_overlay_region.dart';
import 'package:moneko/shared/widgets/reconcile_progress_bar.dart';
import 'package:moneko/shared/widgets/trial_welcome_dialog.dart';
import 'package:moneko/features/onboarding/data/onboarding_heard_about.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';
import 'package:moneko/features/profile/presentation/providers/avatar_urls_provider.dart';
import 'package:moneko/features/profile/presentation/widgets/username_prompt_dialog.dart';
import 'package:moneko/features/year_review/year_review_status.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';
import 'package:moneko/shared/widgets/notification_dot_indicator.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';

const Duration _foregroundDeferredResyncDelay = Duration(seconds: 2);
const Duration _foregroundDeferredResyncSpacing = Duration(milliseconds: 300);

final _mobileSyncReconcilerProvider = Provider<ForegroundReconciler<Object>>(
  (ref) => ForegroundReconciler<Object>(),
);

final _foregroundReconcilerProvider = Provider<ForegroundReconciler<Object>>(
  (ref) => ForegroundReconciler<Object>(),
);

/// One round of the shell: what it asks the server for at the start and when
/// the app comes back.
class _MainShellAsyncGuard {
  _MainShellAsyncGuard({this.isReturn = false});

  /// The app came back from the background.
  final bool isReturn;

  /// Answers asked for since then know everything this device has sent.
  DateTime sentAt = DateTime.now();
  bool hasSent = false;

  /// The delta of this round has arrived.
  bool hasEntries = false;

  bool _isActive = true;

  bool get isActive => _isActive;

  void cancel() {
    _isActive = false;
  }
}

class _MainShellLifecycleObserver extends WidgetsBindingObserver {
  _MainShellLifecycleObserver({required this.onResume});

  final VoidCallback onResume;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      onResume();
    }
  }
}

void _silentResyncMainShellData(
  WidgetRef ref,
  String userId,
  int currentIndex,
  _MainShellAsyncGuard guard, {
  String reason = 'startup',
}) {
  if (!guard.isActive) return;
  if (userId.isEmpty || ref.read(previewModeProvider).isActive) return;
  if (ref.read(networkReachabilityProvider).valueOrNull == false) return;

  final questions = ref.read(shellQuestionsProvider);
  // Only a return can do with earlier answers. The start, another account, a
  // saved capture and a connection that is back ask for everything.
  if (!guard.isReturn) questions.forget();
  questions.startRound();
  unawaited(
    PerformanceTrace.withReason(
      reason,
      () => _syncThenRefreshMainShellData(ref, userId, currentIndex, guard),
    ),
  );
}

/// Asks unless the shell knows the answer, see [ShellQuestions]. What is shown
/// is asked for on every return.
Future<void> _askOnce(
  WidgetRef ref,
  Object question,
  Future<bool> Function() ask, {
  bool isShown = false,
}) => ref
    .read(shellQuestionsProvider)
    .askOnce(
      question,
      changes: _shellChanges(ref),
      isShown: isShown,
      ask: () async {
        try {
          return await ask();
        } catch (_) {
          return false;
        }
      },
    );

/// Rises with every change of an entry, a wallet or a recurring payment, made
/// here or brought by the delta.
Object _shellChanges(WidgetRef ref) => (
  ref.read(transactionsFeedRefreshSignalProvider),
  ref.read(dashboardRefreshSignalProvider),
  ref.read(walletsRefreshSignalProvider),
  ref.read(walletsRecurringMutationSignalProvider),
  ref.read(recurringReadRefreshSignalProvider),
);

/// Behind the first screen: what Settings and the pages that sell Plus show.
/// The purchase controller takes what Apple finished while the app was closed,
/// and has to know the products for that.
Future<void> _prepareMembership(
  WidgetRef ref,
  _MainShellAsyncGuard guard,
) async {
  await Future<void>.delayed(_foregroundDeferredResyncDelay);
  if (!guard.isActive) return;
  ref.read(subscriptionManagementProvider);
  try {
    await ref.read(subscriptionProductsProvider.future);
  } catch (_) {}
  if (guard.isActive) ref.read(iapControllerProvider);
}

Future<void> _syncThenRefreshMainShellData(
  WidgetRef ref,
  String userId,
  int currentIndex,
  _MainShellAsyncGuard guard,
) async {
  if (!guard.isActive) return;
  if (ref.read(networkReachabilityProvider).valueOrNull == false) return;
  final database = ref.read(localDatabaseProvider).valueOrNull;
  final filter = ref.read(homeFilterProvider);
  final scope = ref.read(householdScopeProvider);
  final walletQuery = ref.read(walletsScopeQueryProvider);
  final identity = (
    userId,
    currentIndex,
    filter,
    scope,
    walletQuery,
    database,
    database?.transactionRevision ?? 0,
    ref.read(walletAuthHeadersProvider),
    ref.read(transactionsFeedRefreshSignalProvider),
    ref.read(dashboardRefreshSignalProvider),
    ref.read(walletsRefreshSignalProvider),
    ref.read(walletsRecurringMutationSignalProvider),
    ref.read(iosWalletCaptureSyncRevisionProvider),
    ref.read(androidNotificationCaptureSyncRevisionProvider),
    // A round never joins one from before the app went away.
    guard,
  );
  Map<String, Object?> traceIdentity() => {
    'user': userId,
    'household': scope.activeAccountHouseholdId,
    'currencies': filter.normalizedSelectedCurrencies,
    'displayCurrency': filter.selectedCurrency,
    'tab': currentIndex,
    'cycle': walletQuery.currentMonthStart,
    'financialMonthStartDay': walletQuery.financialMonthStartDay,
    'revision': identity.$7,
    'transactionGeneration': identity.$9,
    'dashboardGeneration': identity.$10,
    'walletGeneration': identity.$11,
    'recurringGeneration': identity.$12,
  };
  PerformanceTrace.event('shell.request', traceIdentity);
  await ref
      .read(_foregroundReconcilerProvider)
      .run(
        identity: identity,
        isActive: () => guard.isActive,
        phases: [
          // Settlements are not part of the delta. When the app opens, the
          // balances on Home have not been asked for yet.
          () => Future.wait([
            PerformanceTrace.measureAsync(
              'shell.settlement',
              () => _refreshActiveHouseholdSettlementData(ref, guard),
              identity: traceIdentity,
            ),
            PerformanceTrace.measureAsync(
              'shell.sync',
              () => _syncMobileTransactions(ref, userId, guard),
              identity: traceIdentity,
            ),
          ]),
          // They count what this device has just sent.
          () async {
            if (guard.hasSent) {
              await _refreshActiveHouseholdSettlementData(ref, guard);
            }
          },
          // Exchange rates and the visible tab do not depend on each other.
          () => Future.wait([
            PerformanceTrace.measureAsync(
              'shell.fx',
              () => _syncCurrencyRates(ref, guard),
              identity: traceIdentity,
            ),
            PerformanceTrace.measureAsync(
              'shell.active-tab',
              () =>
                  _refreshActiveMainShellTab(ref, userId, currentIndex, guard),
              identity: traceIdentity,
            ),
          ]),
          () => PerformanceTrace.measureAsync(
            'shell.deferred-tabs',
            () =>
                _refreshDeferredMainShellData(ref, userId, currentIndex, guard),
            identity: traceIdentity,
          ),
        ],
      );
}

Future<void> _refreshActiveHouseholdSettlementData(
  WidgetRef ref,
  _MainShellAsyncGuard guard,
) async {
  final householdId = _activeMainShellHouseholdId(ref);
  if (householdId == null || householdId.isEmpty) return;

  try {
    await clearHouseholdSettlementPaymentsPersistentCache(householdId);
  } catch (_) {}
  if (!guard.isActive) return;

  ref.invalidate(householdSettlementPaymentsProvider(householdId));
  ref.invalidate(householdPairwiseSettlementBalancesV2Provider);
  ref.invalidate(householdSettlementBreakdownV2Provider);
}

String? _activeMainShellHouseholdId(WidgetRef ref) {
  final scope = ref.read(householdScopeProvider);
  return switch (scope.activeAccountType) {
    ActiveWalletType.personal => null,
    ActiveWalletType.portfolio => scope.activeAccountHouseholdId,
    ActiveWalletType.household => scope.selectedHouseholdId,
  };
}

Future<void> _refreshActiveMainShellTab(
  WidgetRef ref,
  String userId,
  int currentIndex,
  _MainShellAsyncGuard guard,
) async {
  if (!guard.isActive) return;
  if (ref.read(networkReachabilityProvider).valueOrNull == false) return;
  try {
    switch (currentIndex) {
      case 0:
        await _refreshActiveTransactionsWindow(ref, userId, guard);
        if (!guard.isActive) return;
        final scope = ref.read(householdScopeProvider);
        if (scope.isHouseholdView) {
          final householdId = _activeMainShellHouseholdId(ref);
          if (householdId != null && householdId.isNotEmpty) {
            ref
                .read(cacheInvalidatorProvider)
                .invalidateHouseholdData(householdId);
          }
        } else {
          unawaited(_refreshProfile(ref, userId));
        }
        return;
      case 1:
        if (!guard.isActive) return;
        await _refreshRecurring(ref, userId, guard, isShown: true);
        return;
      case 2:
        ref.read(pocketsRefreshSignalProvider.notifier).state++;
        return;
      case 3:
        await _refreshWalletsMainShellData(ref, guard, isShown: true);
        return;
      case 4:
        await _refreshActiveTransactionsWindow(ref, userId, guard);
        if (!guard.isActive) return;
        unawaited(_refreshProfile(ref, userId));
        return;
    }
  } catch (_) {}
}

Future<void> _refreshProfile(WidgetRef ref, String userId) =>
    _askOnce(ref, ('profile', userId), () async {
      final profile = ref.read(analyticsProvider.notifier);
      final readAt = profile.readAt;
      await profile.loadData(userId, forceReload: true);
      return profile.readAt != readAt;
    });

Future<void> _refreshRecurring(
  WidgetRef ref,
  String userId,
  _MainShellAsyncGuard guard, {
  bool isShown = false,
}) {
  final householdId = _activeMainShellHouseholdId(ref);
  return _askOnce(ref, ('recurring', userId, householdId), () async {
    final recurring = ref.read(
      recurringTransactionsProvider(householdId).notifier,
    );
    final readAt = recurring.readAt;
    // When the app opens, Home has just read them itself.
    if (!guard.isReturn && readAt?.isBefore(guard.sentAt) == false) return true;
    await recurring.refresh(userId);
    return recurring.readAt != readAt;
  }, isShown: isShown);
}

Future<void> _refreshActiveTransactionsWindow(
  WidgetRef ref,
  String userId,
  _MainShellAsyncGuard guard,
) async {
  if (!guard.isActive) return;
  if (userId.isEmpty || ref.read(previewModeProvider).isActive) return;

  final householdId = _activeMainShellHouseholdId(ref);
  // A verified Space is kept current by the delta, which already announced
  // anything it changed. There is nothing left to ask the server here.
  if (ref
          .read(localDatabaseProvider)
          .valueOrNull
          ?.isSyncScopeComplete(userId: userId, householdId: householdId) ==
      true) {
    return;
  }

  final filterState = ref.read(homeFilterProvider);
  final selectedCurrency = filterState.selectedCurrency?.trim().toUpperCase();
  final query = dashboardTransactionsQuery(
    DashboardScopeQuery(
      userId: userId,
      householdId: householdId,
      selectedCurrency: selectedCurrency == null || selectedCurrency.isEmpty
          ? null
          : selectedCurrency,
      selectedCurrencies: filterState.normalizedSelectedCurrencies,
      startDate: null,
      endDate: null,
    ),
    pageSize: 120,
  );

  await ref.read(transactionsFeedServiceProvider).refreshFromRemote(query);
  if (!guard.isActive) return;
  ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
}

Future<void> _refreshDeferredMainShellData(
  WidgetRef ref,
  String userId,
  int currentIndex,
  _MainShellAsyncGuard guard,
) async {
  try {
    await Future<void>.delayed(_foregroundDeferredResyncDelay);
    if (!guard.isActive) return;
    if (userId.isEmpty || ref.read(previewModeProvider).isActive) return;
    if (ref.read(networkReachabilityProvider).valueOrNull == false) return;

    ref.invalidate(userHouseholdsProvider(userId));
    ref.invalidate(householdProvider);
    ref.invalidate(householdInvitesProvider);

    if (currentIndex != 1) {
      await Future<void>.delayed(_foregroundDeferredResyncSpacing);
      if (!guard.isActive) return;
      await _refreshRecurring(ref, userId, guard);
    }

    if (currentIndex != 3) {
      await Future<void>.delayed(_foregroundDeferredResyncSpacing);
      if (!guard.isActive) return;
      await _refreshWalletsMainShellData(ref, guard);
    }

    if (currentIndex != 0 && currentIndex != 4) {
      await Future<void>.delayed(_foregroundDeferredResyncSpacing);
      if (!guard.isActive) return;
      await _refreshProfile(ref, userId);
    }
  } catch (_) {}
}

@visibleForTesting
Future<void> pullMobileDeltaForTesting(WidgetRef ref, String userId) =>
    _pullMobileDelta(ref, userId, _MainShellAsyncGuard());

Future<void> _pullMobileDelta(
  WidgetRef ref,
  String userId,
  _MainShellAsyncGuard guard,
) async {
  try {
    if (!guard.isActive) return;
    final result = await ref.read(serverChangesProvider).pull();
    if (guard.isActive) guard.hasEntries = result.finished;
  } catch (_) {}
}

/// Categories, names and pictures: asked for next to the delta, and nobody
/// waits for them.
Future<void> _refreshCategoriesAndPeople(
  WidgetRef ref,
  String userId,
  _MainShellAsyncGuard guard,
) async {
  if (!guard.isActive) return;
  final householdId = ref.read(currentCategorySpaceProvider);
  await Future.wait([
    _askOnce(ref, ('category remaps', userId), () async {
      await syncUserCategoryRemapsFromSupabase(ref, userId: userId);
      return true;
    }),
    // Reconciles the current Space's learned preferences. Queued edits survive.
    _askOnce(ref, ('category preferences', userId, householdId), () async {
      final database = await ref.read(localDatabaseProvider.future);
      if (!guard.isActive) return false;
      await syncCategoryPreferencesFromServer(
        client: ref.read(supabaseClientProvider),
        database: database,
        userId: userId,
        householdId: householdId,
      );
      if (guard.isActive) {
        ref.read(categoryLearningRefreshSignalProvider.notifier).state++;
      }
      return true;
    }),
    // At the start whoever shows people asks for them.
    _askOnce(ref, ('people', userId), () async {
      if (guard.isReturn) ref.read(avatarUrlsProvider.notifier).askAgain();
      return true;
    }),
  ]);
}

Future<void> _syncMobileTransactions(
  WidgetRef ref,
  String userId,
  _MainShellAsyncGuard guard,
) async {
  if (!guard.isActive) return;
  if (userId.isEmpty) return;
  if (ref.read(networkReachabilityProvider).valueOrNull == false) return;

  final database = ref.read(localDatabaseProvider).valueOrNull;
  await ref
      .read(_mobileSyncReconcilerProvider)
      .run(
        // Preserve per-user outbox/delta sequencing. A newer revision queues a
        // distinct reconciliation instead of joining or racing the old one.
        serializationKey: userId,
        identity: (
          userId,
          database,
          database?.transactionRevision ?? 0,
          ref.read(walletAuthHeadersProvider),
          ref.read(transactionsFeedRefreshSignalProvider),
          ref.read(iosWalletCaptureSyncRevisionProvider),
          ref.read(androidNotificationCaptureSyncRevisionProvider),
          guard,
        ),
        isActive: () => guard.isActive,
        phases: [
          // Recover durable Flutter writes without waiting for native capture.
          () => _drainMobileOutbox(ref, guard),
          () async {
            try {
              if (!guard.isActive) return;
              await ref.read(iosWalletCaptureSyncProvider)(userId);
              if (!guard.isActive) return;
              // Android AI work can outlast a delta request. Start recovery now;
              // its completion revision schedules another pull when it saves.
              // Keep unrelated outbox/delta reconciliation responsive meanwhile.
              unawaited(
                ref
                    .read(androidNotificationCaptureSyncProvider)(userId)
                    .catchError((Object _) {}),
              );
            } catch (_) {
              // Native queues retain retryable captures; still pull already saved rows.
            }
          },
          // Category reads and the delta touch different local tables. The
          // delta still starts only after the outbox has drained.
          () async {
            final changes = _shellChanges(ref);
            unawaited(_refreshCategoriesAndPeople(ref, userId, guard));
            await _pullMobileDelta(ref, userId, guard);
            if (!guard.isActive) return;
            if (!guard.hasEntries) ref.read(shellQuestionsProvider).forget();
            // With news the earlier answers no longer count either.
            if (_shellChanges(ref) != changes) {
              unawaited(_refreshCategoriesAndPeople(ref, userId, guard));
            }
          },
        ],
      );
}

Future<void> _drainMobileOutbox(
  WidgetRef ref,
  _MainShellAsyncGuard guard,
) async {
  try {
    if (!guard.isActive) return;
    final sent = await ref.read(mobileOutboxDrainerProvider).drain();
    if (sent == 0 || !guard.isActive) return;
    guard
      ..sentAt = DateTime.now()
      ..hasSent = true;
    ref.read(shellQuestionsProvider).forget();
  } catch (_) {}
}

Future<void> _syncCurrencyRates(
  WidgetRef ref,
  _MainShellAsyncGuard guard,
) async {
  try {
    if (!guard.isActive) return;
    final repository = await ref.read(currencyRateRepositoryProvider.future);
    if (!guard.isActive) return;
    // The repository refreshes rates once its local copy is two hours old.
    final shown = ref.read(currencyRateTableProvider).valueOrNull;
    final rates = await repository.getRates();
    if (!guard.isActive) return;
    if (shown == null ||
        shown.fetchedAt != rates.fetchedAt ||
        shown.isStale != rates.isStale ||
        shown.source != rates.source) {
      ref.invalidate(currencyRateTableProvider);
    }
  } catch (_) {}
}

Future<void> _refreshWalletsMainShellData(
  WidgetRef ref,
  _MainShellAsyncGuard guard, {
  bool isShown = false,
}) async {
  if (!guard.isActive) return;
  if (ref.read(networkReachabilityProvider).valueOrNull == false) return;
  final query = ref.read(walletsScopeQueryProvider);
  await _askOnce(ref, ('wallets', query), () async {
    await ref.read(walletsPageStateProvider(query).future);
    return guard.isActive &&
        await ref
            .read(walletsPageStateProvider(query).notifier)
            .refresh(hasEntries: guard.hasEntries);
  }, isShown: isShown);
}

/// Main navigation shell with bottom navigation bar
class MainShell extends HookConsumerWidget {
  const MainShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentIndex = ref.watch(mainShellTabIndexProvider);
    final visitedTabs = useState<Set<int>>(<int>{currentIndex});
    final colorScheme = Theme.of(context).colorScheme;
    final appBrightness = Theme.of(context).brightness;
    final useNativeIosTabBar = PlatformInfo.isIOS26OrHigher();
    final previewState = ref.watch(previewModeProvider);
    final hasNetworkAccess =
        ref.watch(networkReachabilityProvider).valueOrNull ?? true;
    final auth = ref.watch(authProvider);
    ref.watch(iosWalletCaptureSyncProvider);
    ref.watch(androidNotificationCaptureSyncProvider);
    final androidCaptureSyncRevision = ref.watch(
      androidNotificationCaptureSyncRevisionProvider,
    );
    final iosCaptureSyncRevision = ref.watch(
      iosWalletCaptureSyncRevisionProvider,
    );
    final isUserDataCleanupInProgress = ref.watch(
      userFinancialCacheCleanupInProgressProvider,
    );
    final walletAuthHeaders = previewState.isActive
        ? null
        : ref.watch(walletAuthHeadersProvider);
    final walletScopeHouseholdId = previewState.isActive
        ? null
        : ref.watch(walletScopeHouseholdIdProvider);
    final isAppLockPromptActive = ref.watch(
      appLockControllerProvider.select((state) => state.shouldBlockApp),
    );
    useForegroundAppActivity(
      !previewState.isActive &&
              auth.uid.isNotEmpty &&
              hasNetworkAccess &&
              !isUserDataCleanupInProgress &&
              !isAppLockPromptActive
          ? auth.uid
          : null,
    );
    final pendingAiInputs = previewState.isActive || auth.uid.isEmpty
        ? null
        : ref.watch(pendingAiInputsProvider(auth.uid)).valueOrNull;
    if (!previewState.isActive && auth.uid.isNotEmpty) {
      ref.watch(expenseActivityHapticsProvider(auth.uid));
    }
    final aiResumeSignal = ref.watch(aiInputResumeSignalProvider);
    final aiOpenRequest = ref.watch(aiInputOpenRequestProvider);
    final hasOfflineAiWork =
        pendingAiInputs?.any((capture) => capture.canResumeOffline) == true;
    // A fresh session or connectivity recovery makes retained submissions eligible again.
    useEffect(() {
      if (!previewState.isActive && auth.uid.isNotEmpty && hasNetworkAccess) {
        ref.read(aiInputResumeControllerProvider).wake();
      }
      return null;
    }, [auth.uid, previewState.isActive, hasNetworkAccess]);
    useEffect(
      () {
        if (previewState.isActive ||
            auth.uid.isEmpty ||
            (!hasNetworkAccess && aiOpenRequest == null && !hasOfflineAiWork) ||
            isUserDataCleanupInProgress ||
            isAppLockPromptActive ||
            pendingAiInputs?.isNotEmpty != true) {
          return null;
        }
        var active = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!active || !context.mounted) return;
          unawaited(
            resumePendingAiInputs(
              context,
              ref,
              backgroundOnly: true,
            ).catchError((Object error) {
              if (context.mounted) {
                AppToast.error(
                  context,
                  ErrorHandler.getUserFriendlyMessage(
                    error,
                    context: BackendErrorContext.analyzeExpense,
                  ),
                );
              }
            }),
          );
        });
        return () {
          active = false;
        };
      },
      [
        auth.uid,
        previewState.isActive,
        hasNetworkAccess,
        isUserDataCleanupInProgress,
        isAppLockPromptActive,
        pendingAiInputs,
        aiResumeSignal,
        aiOpenRequest,
      ],
    );
    final subscriptionAsync = ref.watch(subscriptionNotifierProvider);
    final subscription = subscriptionAsync.valueOrNull;
    final isSubscriptionResolved = subscriptionAsync.hasValue;
    final canUseMultiCurrency = hasPremiumFeatureAccess(subscription);
    final homeFilterState = ref.watch(homeFilterProvider);
    final homeFilterNotifier = ref.watch(homeFilterProvider.notifier);
    final selectedCurrencies = homeFilterState.normalizedSelectedCurrencies;
    final selectedCurrency = homeFilterState.selectedCurrency;
    final recurringScope = ref.watch(householdScopeProvider);
    final recurringHouseholdId = switch (recurringScope.activeAccountType) {
      ActiveWalletType.personal => null,
      ActiveWalletType.portfolio => recurringScope.activeAccountHouseholdId,
      ActiveWalletType.household => recurringScope.selectedHouseholdId,
    };
    final recurringCurrencies = selectedCurrencies?.isNotEmpty == true
        ? selectedCurrencies!
        : <String>[selectedCurrency?.toUpperCase() ?? 'USD'];
    final recurringReadScope = RecurringReadScope(
      userId: auth.uid,
      householdId: recurringHouseholdId,
      currencies: recurringCurrencies,
    );
    final recurringBadge = previewState.isActive || auth.uid.isEmpty
        ? const AsyncValue<int>.data(0)
        : ref.watch(recurringActionableBadgeProvider(recurringReadScope));
    final unconfirmedRecurringCount = recurringBadge.valueOrNull ?? 0;
    final hasUnconfirmedRecurringOccurrences = unconfirmedRecurringCount > 0;
    final isRecurringBadgeLoading =
        recurringBadge.isLoading && !recurringBadge.hasValue;
    listenForAppMutationErrors(context, ref);
    final warmedWalletsKeyRef = useRef<String?>(null);
    final round = useRef<_MainShellAsyncGuard?>(null);
    final showNoNetworkBanner = !hasNetworkAccess;

    final isSyncing = useState(false);
    final syncKey = useState(UniqueKey());

    useEffect(
      () {
        var active = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!active || !context.mounted || !homeFilterNotifier.mounted) {
            return;
          }
          homeFilterNotifier.restrictToPrimaryCurrency(
            !previewState.isActive &&
                isSubscriptionResolved &&
                !canUseMultiCurrency,
          );
        });
        return () => active = false;
      },
      [
        homeFilterNotifier,
        auth.uid,
        previewState.isActive,
        isSubscriptionResolved,
        canUseMultiCurrency,
      ],
    );

    useEffect(() {
      if (visitedTabs.value.contains(currentIndex)) {
        return null;
      }

      visitedTabs.value = <int>{...visitedTabs.value, currentIndex};
      return null;
    }, [currentIndex]);

    useEffect(() => () => round.value?.cancel(), const []);
    useEffect(
      () {
        // Not in the clean-up: that runs only after the next round has begun.
        round.value?.cancel();
        if (previewState.isActive ||
            auth.uid.isEmpty ||
            isUserDataCleanupInProgress) {
          return null;
        }
        if (!hasNetworkAccess) {
          return null;
        }

        final guard = _MainShellAsyncGuard();
        unawaited(_prepareMembership(ref, guard));
        _silentResyncMainShellData(
          ref,
          auth.uid,
          ref.read(mainShellTabIndexProvider),
          round.value = _MainShellAsyncGuard(),
        );
        return guard.cancel;
      },
      [
        previewState.isActive,
        auth.uid,
        hasNetworkAccess,
        isUserDataCleanupInProgress,
        iosCaptureSyncRevision,
        androidCaptureSyncRevision,
      ],
    );

    useEffect(
      () {
        if (previewState.isActive ||
            auth.uid.isEmpty ||
            isUserDataCleanupInProgress ||
            walletAuthHeaders == null ||
            walletScopeHouseholdId == null &&
                ref.read(walletScopeHouseholdIdProvider) != null) {
          return null;
        }

        final warmKey = [
          auth.uid,
          walletScopeHouseholdId ?? '<none>',
        ].join('|');
        if (warmedWalletsKeyRef.value == warmKey) {
          return null;
        }

        final sessionWallets =
            ref.read(walletsListSessionCacheProvider)[walletsListCacheKey(
              userId: auth.uid,
              householdId: walletScopeHouseholdId,
            )];
        final persistedWalletsRaw = ref
            .read(sharedPreferencesProvider)
            .getString(
              walletsListCacheKey(
                userId: auth.uid,
                householdId: walletScopeHouseholdId,
              ),
            );
        if (sessionWallets != null || persistedWalletsRaw != null) {
          warmedWalletsKeyRef.value = warmKey;
          return null;
        }

        warmedWalletsKeyRef.value = warmKey;
        var isActive = true;
        final timer = Timer(const Duration(milliseconds: 800), () async {
          if (!isActive) return;
          try {
            await ref.read(scopedWalletsProvider.future);
          } catch (_) {}
        });
        return () {
          isActive = false;
          timer.cancel();
        };
      },
      [
        previewState.isActive,
        auth.uid,
        isUserDataCleanupInProgress,
        walletAuthHeaders != null,
        walletScopeHouseholdId,
      ],
    );

    useEffect(() {
      final guard = _MainShellAsyncGuard();
      final observer = _MainShellLifecycleObserver(
        onResume: () {
          if (!guard.isActive) return;
          ref.invalidate(networkReachabilityProvider);
          ref.read(aiInputResumeControllerProvider).wake();
          ref.read(aiInputResumeSignalProvider.notifier).state += 1;

          final userId = ref.read(authProvider).uid;
          if (userId.isEmpty || ref.read(previewModeProvider).isActive) {
            return;
          }
          if (ref.read(userFinancialCacheCleanupInProgressProvider)) return;
          if (ref.read(networkReachabilityProvider).valueOrNull == false) {
            return;
          }

          unawaited(ref.read(deviceRegistrationServiceProvider).initialize());
          unawaited(
            ref.read(yearReviewStatusProvider.notifier).refreshAfterPause(),
          );

          isSyncing.value = true;
          syncKey.value = UniqueKey();

          final running = round.value;
          if (running != null &&
              running.isActive &&
              ref.read(shellQuestionsProvider).hasJustStarted) {
            return;
          }
          running?.cancel();
          final resumed = round.value = _MainShellAsyncGuard(isReturn: true);
          unawaited(
            Future<void>.microtask(
              () => _silentResyncMainShellData(
                ref,
                userId,
                ref.read(mainShellTabIndexProvider),
                resumed,
                reason: 'foreground-resume',
              ),
            ),
          );
        },
      );
      WidgetsBinding.instance.addObserver(observer);
      return () {
        guard.cancel();
        WidgetsBinding.instance.removeObserver(observer);
      };
    }, [isUserDataCleanupInProgress]);

    Future<void> clearPreviewDataCaches() async {
      // Always reset shell navigation first.
      ref.read(mainShellTabIndexProvider.notifier).state = 0;

      // Reset launch intent state.
      ref.read(widgetLaunchProvider.notifier).state = const WidgetLaunchEvent();

      // Reset view/scope state.
      ref.read(viewModeProvider.notifier).setPersonalMode();
      await ref.read(selectedHouseholdProvider.notifier).clearSelection();

      // Invalidate providers that can surface preview mock data so the app
      // reloads clean state after exiting preview.
      ref.invalidate(selectedHouseholdProvider);
      ref.invalidate(selectedHouseholdIdProvider);
      ref.invalidate(selectedHouseholdObjectProvider);
      ref.invalidate(userHouseholdsProvider);
      ref.invalidate(householdProvider);
      ref.invalidate(householdMembersProvider);
      ref.invalidate(householdBudgetsProvider);
      ref.invalidate(householdInvitesProvider);
      ref.invalidate(householdExpensesProvider);
      ref.invalidate(householdSplitsProvider);
      ref.invalidate(homeFilterProvider);
      ref.invalidate(analyticsProvider);
      ref.invalidate(recurringTransactionsProvider);
      ref.invalidate(pocketsProvider);
      ref.invalidate(scopedWalletsProvider);
    }

    Future<String?> exitPreviewMode({
      required bool restorePreauthOnExit,
    }) async {
      final prefs = ref.read(sharedPreferencesProvider);
      final exitRoute = prefs.getString(kPreviewExitRouteKey);
      final returnToPreauth =
          prefs.getBool(kPreviewReturnToPreauthKey) ?? false;
      await prefs.setBool(kPreviewModeActiveKey, false);
      await prefs.setBool(kPreviewReturnToPreauthKey, false);
      await prefs.remove(kPreviewExitRouteKey);
      ref.read(previewModeProvider.notifier).disable();
      await clearPreviewDataCaches();
      if (exitRoute != null && exitRoute.isNotEmpty) {
        return exitRoute;
      }
      if (restorePreauthOnExit && returnToPreauth) {
        return '/onboarding?stage=save_budget';
      }
      return null;
    }

    // A link to a Space or to the Year in Review opens real data, so it ends
    // the demo. The router then decides where the link continues.
    final hasWaitingSpaceLink = ref.watch(
      pendingSpaceLinkProvider.select((link) => link != null),
    );
    final hasWaitingLink =
        ref.watch(pendingYearReviewProvider.select((link) => link != null)) ||
        hasWaitingSpaceLink;
    useEffect(() {
      if (!previewState.isActive || !hasWaitingLink) return null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(() async {
          if (!context.mounted) return;
          await exitPreviewMode(restorePreauthOnExit: false);
          if (context.mounted) context.go('/splash');
        }());
      });
      return null;
    }, [previewState.isActive, hasWaitingLink]);

    // It waits here for the sign-in, the setup and the app lock.
    usePendingYearReview(
      ref,
      canOpen:
          !previewState.isActive &&
          auth.uid.isNotEmpty &&
          !isAppLockPromptActive,
    );

    // An invitation that arrived behind the app lock shows once it opens.
    useEffect(() {
      if (isAppLockPromptActive) return null;
      unawaited(
        ref.read(notificationDispatcherProvider).replayPendingIntents(),
      );
      return null;
    }, [isAppLockPromptActive]);

    // Pending intents & listeners
    useEffect(() {
      var disposed = false;
      final navigationReadyController = ref.read(
        navigationReadyProvider.notifier,
      );
      final dispatcher = ref.read(notificationDispatcherProvider);
      final widgetLaunchNotifier = ref.read(widgetLaunchProvider.notifier);
      final tabController = ref.read(mainShellTabIndexProvider.notifier);

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!disposed) {
          navigationReadyController.state = true;
        }
      });

      unawaited(() async {
        // Refreshes the registration of users who already chose. It never asks:
        // the permission request belongs where the user turns reminders on.
        try {
          await ref.read(deviceRegistrationServiceProvider).initialize();
        } catch (_) {}
        // ignore: discarded_futures
        dispatcher.replayPendingIntents();
      }());

      final ProviderSubscription<AppUser> authSubscription = ref
          .listenManual<AppUser>(authProvider, (previous, next) {
            if (next.uid.isNotEmpty) {
              // ignore: discarded_futures
              dispatcher.replayPendingIntents();
            }
          });

      final ProviderSubscription<WidgetLaunchEvent>
      widgetLaunchSubscription = ref.listenManual<WidgetLaunchEvent>(
        widgetLaunchProvider,
        (previous, next) {
          if (next == previous) return;
          // A cold widget launch may have arrived before MainShell mounted.
          // Consume it after the first frame, when the router can show a modal.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (disposed || !context.mounted) return;
            if (ref.read(widgetLaunchProvider) != next) return;

            if (next.type == WidgetLaunchActionType.textInput ||
                next.type == WidgetLaunchActionType.cameraInput) {
              if (ref.read(mainShellTabIndexProvider) != 0) {
                tabController.state = 0;
              }
              final command = homePageCommandFromWidgetLaunch(next);
              if (command != null) {
                ref
                    .read(homePageCommandProvider.notifier)
                    .state = HomePageCommand(
                  command.type,
                  requestId: DateTime.now().microsecondsSinceEpoch,
                );
              }
              widgetLaunchNotifier.state = const WidgetLaunchEvent();
            } else if (next.type == WidgetLaunchActionType.openPockets) {
              if (ref.read(mainShellTabIndexProvider) != 2) {
                tabController.state = 2;
              }
              widgetLaunchNotifier.state = const WidgetLaunchEvent();
            } else if (next.type == WidgetLaunchActionType.configure) {
              final widgetIdStr = next.params?['widgetId'];
              if (widgetIdStr != null) {
                final widgetId = int.tryParse(widgetIdStr);
                if (widgetId != null && context.mounted) {
                  _showWidgetConfigurationDialog(context, ref, widgetId);
                }
              }
              widgetLaunchNotifier.state = const WidgetLaunchEvent();
            }
          });
        },
        fireImmediately: true,
      );

      return () {
        disposed = true;
        authSubscription.close();
        widgetLaunchSubscription.close();
        Future<void>.microtask(() {
          try {
            navigationReadyController.state = false;
          } catch (_) {}
        });
      };
    }, const []);

    // The account whose opening pop-ups are done. Spotlight tours wait for it.
    final openingPopupsDoneFor = useState<String?>(null);
    useEffect(() {
      if (previewState.isActive || auth.uid.isEmpty) return null;

      final prefs = ref.read(sharedPreferencesProvider);
      final key = trialWelcomePendingKey(auth.uid);

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          unawaited(
            sendHeardAbout(ProviderScope.containerOf(context, listen: false)),
          );
        }
        unawaited(() async {
          if (!context.mounted) return;
          try {
            final pending = prefs.getBool(key) ?? false;
            if (pending) {
              unawaited(prefs.remove(key));
              await TrialWelcomeDialog.show(context);
            }
            if (!context.mounted) return;
            await maybePromptForUsername(
              context: context,
              ref: ref,
              userId: auth.uid,
            );
            // Notifications were read by AI before Moneko asked.
            if (context.mounted &&
                await ref.read(walletCaptureEnabledProvider.future) &&
                context.mounted) {
              await askAboutAiProcessing(context, ref);
            }
          } finally {
            if (context.mounted && ref.read(authProvider).uid == auth.uid) {
              openingPopupsDoneFor.value = auth.uid;
            }
          }
        }());
      });

      return null;
    }, [previewState.isActive, auth.uid]);

    final pageBuilders = [
      () => const HomePage(),
      () => const RecurringTransactionsPage(),
      () => const PocketsPage(),
      () => const AccountsPage(),
      () => const BrowsePage(),
    ];

    final pages = List<Widget>.generate(pageBuilders.length, (index) {
      final shouldBuildPage =
          !isUserDataCleanupInProgress &&
          (index == currentIndex || visitedTabs.value.contains(index));
      if (!shouldBuildPage) {
        return const SizedBox.shrink();
      }

      return RepaintBoundary(
        key: ValueKey('main_shell_page_$index'),
        child: pageBuilders[index](),
      );
    }, growable: false);

    final viewMode = ref.watch(viewModeProvider);
    final householdsAsync = ref.watch(userHouseholdsProvider(auth.uid));
    final showAiFab = shouldShowHomeFab(viewMode, householdsAsync);
    final fabTourController = ref.read(homeSpotlightControllerProvider);

    return StatusBarOverlayRegion(
      child: Stack(
        children: [
          AdaptiveScaffold(
            body: SafeArea(
              bottom: false,
              child: Material(
                color: colorScheme.appBackground,
                child: Stack(
                  children: [
                    Column(
                      children: [
                        if (previewState.isActive)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                            child: _PreviewModeBanner(
                              currentIndex: currentIndex,
                              onRegisterTap: () {
                                unawaited(() async {
                                  await exitPreviewMode(
                                    restorePreauthOnExit: false,
                                  );
                                  if (context.mounted) {
                                    context.go('/register');
                                  }
                                }());
                              },
                              onExitTap: () {
                                unawaited(() async {
                                  final returnRoute = await exitPreviewMode(
                                    restorePreauthOnExit: true,
                                  );
                                  if (context.mounted) {
                                    context.go(returnRoute ?? '/paywall');
                                  }
                                }());
                              },
                            ),
                          ),
                        _AnimatedTopBannerSlot(
                          visible:
                              !previewState.isActive && showNoNetworkBanner,
                          child: const Padding(
                            padding: EdgeInsets.fromLTRB(16, 16, 16, 12),
                            child: _SubscriptionVerificationBanner(),
                          ),
                        ),
                        const TrialReminderBannerGate(),
                        const ExpiredSubscriptionBannerGate(),
                        if (!isAppLockPromptActive) const HomeHeaderSliver(),
                        Expanded(
                          child: Stack(
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 0.0),
                                child: IndexedStack(
                                  index: currentIndex,
                                  children: pages,
                                ),
                              ),
                              const WidgetSyncManager(),
                              SpotlightTourGate(
                                isReady:
                                    previewState.isActive ||
                                    openingPopupsDoneFor.value == auth.uid,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (isSyncing.value)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: ReconcileProgressBar(
                          key: syncKey.value,
                          onComplete: () {
                            isSyncing.value = false;
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
            bottomNavigationBar: useNativeIosTabBar
                ? null
                : AdaptiveBottomNavigationBar(
                    useNativeBottomBar: false,
                    items: [
                      AdaptiveNavigationDestination(
                        icon: const _MainShellNavigationIcon('home'),
                        label: context.l10n.home,
                      ),
                      AdaptiveNavigationDestination(
                        icon: const _MainShellNavigationIcon('recurring'),
                        label: context.l10n.recurring,
                        badgeCount: hasUnconfirmedRecurringOccurrences
                            ? unconfirmedRecurringCount
                            : null,
                      ),
                      AdaptiveNavigationDestination(
                        icon: const _MainShellNavigationIcon('budget'),
                        label: context.l10n.budget,
                      ),
                      AdaptiveNavigationDestination(
                        icon: const _MainShellNavigationIcon('wallet'),
                        label: context.l10n.wallet,
                      ),
                      AdaptiveNavigationDestination(
                        icon: const _MainShellNavigationIcon('browse'),
                        label: context.l10n.browse,
                      ),
                    ],
                    cupertinoTabBar: CupertinoTabBar(
                      currentIndex: currentIndex,
                      onTap: (index) {
                        if (index == currentIndex) return;
                        ref.read(mainShellTabIndexProvider.notifier).state =
                            index;
                      },
                      items: [
                        BottomNavigationBarItem(
                          icon: const _MainShellNavigationIcon('home'),
                          label: context.l10n.home,
                        ),
                        BottomNavigationBarItem(
                          icon: NotificationDotIndicator(
                            isVisible: hasUnconfirmedRecurringOccurrences,
                            isLoading: isRecurringBadgeLoading,
                            right: -10,
                            child: const _MainShellNavigationIcon('recurring'),
                          ),
                          label: context.l10n.recurring,
                        ),
                        BottomNavigationBarItem(
                          icon: const _MainShellNavigationIcon('budget'),
                          label: context.l10n.budget,
                        ),
                        BottomNavigationBarItem(
                          icon: const _MainShellNavigationIcon('wallet'),
                          label: context.l10n.wallet,
                        ),
                        BottomNavigationBarItem(
                          icon: const _MainShellNavigationIcon('browse'),
                          label: context.l10n.browse,
                        ),
                      ],
                    ),
                    bottomNavigationBar: MonekoTextScale(
                      mode: MonekoTextScaling.compact,
                      child: NavigationBar(
                        selectedIndex: currentIndex,
                        onDestinationSelected: (index) {
                          if (index == currentIndex) return;
                          ref.read(mainShellTabIndexProvider.notifier).state =
                              index;
                        },
                        destinations: [
                          NavigationDestination(
                            icon: const _MainShellNavigationIcon('home'),
                            label: context.l10n.home,
                          ),
                          NavigationDestination(
                            icon: NotificationDotIndicator(
                              right: -10,
                              isVisible: hasUnconfirmedRecurringOccurrences,
                              isLoading: isRecurringBadgeLoading,
                              child: const _MainShellNavigationIcon(
                                'recurring',
                              ),
                            ),
                            label: context.l10n.recurring,
                          ),
                          NavigationDestination(
                            icon: const _MainShellNavigationIcon('budget'),
                            label: context.l10n.budget,
                          ),
                          NavigationDestination(
                            icon: const _MainShellNavigationIcon('wallet'),
                            label: context.l10n.wallet,
                          ),
                          NavigationDestination(
                            icon: const _MainShellNavigationIcon('browse'),
                            label: context.l10n.browse,
                          ),
                        ],
                      ),
                    ),
                    selectedIndex: currentIndex,
                    onTap: (index) {
                      if (index == currentIndex) return;
                      ref.read(mainShellTabIndexProvider.notifier).state =
                          index;
                    },
                  ),
          ),
          if (useNativeIosTabBar)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              // Keep the platform view's state, but remove its native layer
              // from painting and hit testing while a modal covers this route.
              // IOS26NativeTabBar.hidden only hides its UIKit content; its
              // Flutter platform-view layer can still cover a bottom sheet.
              child: RouteAwareNativeTabBar(
                builder: (isTopRoute) => MonekoTextScale(
                  mode: MonekoTextScaling.compact,
                  child: MediaQuery(
                    // IOS26NativeTabBar otherwise reads the device brightness
                    // instead of the app-selected ThemeMode.
                    data: MediaQuery.of(
                      context,
                    ).copyWith(platformBrightness: appBrightness),
                    child: IOS26NativeTabBar(
                      // Keep the platform-view identity stable. Recreating this
                      // native view during rebuilds can trigger a duplicate-view
                      // platform exception on iOS.
                      key: const ValueKey('ios26-native-tab-bar'),
                      // Named SVG image sets compiled by Xcode for UIKit.
                      destinations: [
                        AdaptiveNavigationDestination(
                          icon: 'MonekoTabHome',
                          label: context.l10n.home,
                        ),
                        AdaptiveNavigationDestination(
                          icon: 'MonekoTabRecurring',
                          label: context.l10n.recurring,
                          badgeCount: hasUnconfirmedRecurringOccurrences
                              ? unconfirmedRecurringCount
                              : null,
                        ),
                        AdaptiveNavigationDestination(
                          icon: 'MonekoTabBudget',
                          label: context.l10n.budget,
                        ),
                        AdaptiveNavigationDestination(
                          icon: 'MonekoTabWallet',
                          label: context.l10n.wallet,
                        ),
                        AdaptiveNavigationDestination(
                          icon: 'MonekoTabBrowse',
                          label: context.l10n.browse,
                        ),
                      ],
                      selectedIndex: currentIndex,
                      onTap: (index) {
                        if (index == currentIndex) return;
                        ref.read(mainShellTabIndexProvider.notifier).state =
                            index;
                      },
                      minimizeBehavior: TabBarMinimizeBehavior.never,
                      // Keep the UiKitView mounted. Toggling showNativeView would
                      // dispose and recreate the same native view during route or
                      // modal transitions, which can trigger recreating_view.
                      showNativeView: true,
                      hidden: !isTopRoute,
                    ),
                  ),
                ),
              ),
            ),
          if (showAiFab && currentIndex != 4)
            Positioned(
              bottom:
                  MediaQuery.of(context).padding.bottom +
                  kBottomNavigationBarHeight +
                  35,
              right: 16,
              child: currentIndex == 0
                  ? SpotlightTarget(
                      controller: fabTourController,
                      id: 'home_unified_fab',
                      title: context.l10n.homeFabTourTitle,
                      description: context.l10n.homeFabTourDescription,
                      placement: SpotlightPlacement.top,
                      padding: 6,
                      borderRadius: 34,
                      child: const Padding(
                        padding: EdgeInsets.all(0),
                        child: HomeAiExpandableFab(),
                      ),
                    )
                  : currentIndex == 1
                  ? _RecurringFab(colorScheme: colorScheme)
                  : HomeAiExpandableFab(key: ValueKey(currentIndex)),
            ),
        ],
      ),
    );
  }

  Future<void> _showWidgetConfigurationDialog(
    BuildContext context,
    WidgetRef ref,
    int widgetId,
  ) async {
    final user = ref.read(authProvider);
    final households = ref.read(userHouseholdsProvider(user.uid)).valueOrNull;
    final currencyCode = ref.read(selectedHomeCurrencyCodeProvider);
    final selectedScopeNotifier = ValueNotifier<String>('personal');

    final result = await MonekoAlertDialog.show(
      context: context,
      title: context.l10n.configureWidgetTitle,
      confirmLabel: context.l10n.save,
      cancelLabel: context.l10n.cancel,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder<String>(
            valueListenable: selectedScopeNotifier,
            builder: (context, value, child) => DropdownButtonFormField<String>(
              initialValue: value,
              decoration: InputDecoration(labelText: context.l10n.space),
              items: [
                DropdownMenuItem(
                  value: 'personal',
                  child: Text(context.l10n.personalScope),
                ),
                ...?households?.map(
                  (h) => DropdownMenuItem(value: h.id, child: Text(h.name)),
                ),
              ],
              onChanged: (value) {
                if (value != null) selectedScopeNotifier.value = value;
              },
            ),
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '${context.l10n.currencyLabel}: $currencyCode',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );

    if (result?.confirmed == true) {
      try {
        await WidgetService().saveWidgetConfiguration(
          widgetId: widgetId,
          scopeId: selectedScopeNotifier.value,
          currency: currencyCode,
        );
      } catch (error, stackTrace) {
        if (context.mounted) {
          AppToast.error(
            context,
            ErrorHandler.getUserFriendlyMessage(error),
            originalError: error,
            stackTrace: stackTrace,
            diagnostics: const {
              'feature': 'widget',
              'operation': 'save_configuration',
            },
          );
        }
      }
    }

    selectedScopeNotifier.dispose();
  }
}

class _AnimatedTopBannerSlot extends StatelessWidget {
  const _AnimatedTopBannerSlot({required this.visible, required this.child});

  static const _duration = Duration(milliseconds: 240);
  static const _reverseDuration = Duration(milliseconds: 180);

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: _duration,
      reverseDuration: _reverseDuration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) {
        final offset = Tween<Offset>(
          begin: const Offset(0, -0.08),
          end: Offset.zero,
        ).animate(animation);

        return ClipRect(
          child: SizeTransition(
            sizeFactor: animation,
            axisAlignment: -1,
            child: FadeTransition(
              opacity: animation,
              child: SlideTransition(position: offset, child: child),
            ),
          ),
        );
      },
      child: visible
          ? KeyedSubtree(
              key: const ValueKey('subscription_verification_banner'),
              child: child,
            )
          : const SizedBox.shrink(
              key: ValueKey('subscription_verification_banner_hidden'),
            ),
    );
  }
}

class _SubscriptionVerificationBanner extends StatelessWidget {
  const _SubscriptionVerificationBanner();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isLargeText = MonekoTextScale.isAtLeast(context, 1.5);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colorScheme.warningSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colorScheme.warningBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.wifi_off_rounded, color: colorScheme.warning, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              context.l10n.offlineGraceAccess,
              style: TextStyle(
                color: colorScheme.foreground,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1.25,
              ),
              maxLines: isLargeText ? null : 2,
              overflow: isLargeText
                  ? TextOverflow.visible
                  : TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewModeBanner extends StatefulWidget {
  const _PreviewModeBanner({
    required this.onRegisterTap,
    required this.onExitTap,
    required this.currentIndex,
  });

  final VoidCallback onRegisterTap;
  final VoidCallback onExitTap;
  final int currentIndex;

  @override
  State<_PreviewModeBanner> createState() => _PreviewModeBannerState();
}

class _PreviewModeBannerState extends State<_PreviewModeBanner> {
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant _PreviewModeBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex && _expanded) {
      setState(() {
        _expanded = false;
      });
    }
  }

  void _toggle() {
    setState(() {
      _expanded = !_expanded;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isLargeText = MonekoTextScale.isAtLeast(context, 1.5);
    final title = Text(
      context.l10n.previewModeTitle,
      style: TextStyle(
        color: colorScheme.warning,
        fontSize: 16,
        fontWeight: FontWeight.w600,
      ),
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: colorScheme.warningSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colorScheme.warningBorder),
      ),
      child: _expanded
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: title),
                                IconButton(
                                  tooltip: _expanded
                                      ? MaterialLocalizations.of(
                                          context,
                                        ).expandedIconTapHint
                                      : MaterialLocalizations.of(
                                          context,
                                        ).collapsedIconTapHint,
                                  icon: Icon(
                                    _expanded
                                        ? Icons.expand_less
                                        : Icons.expand_more,
                                    color: colorScheme.warning,
                                  ),
                                  onPressed: _toggle,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(),
                                ),
                              ],
                            ),
                            Text(
                              context.l10n.previewModeDescription,
                              style: TextStyle(
                                color: colorScheme.foreground,
                                height: 1.35,
                              ),
                            ),
                            const SizedBox(height: 8),
                            FilledButton.tonal(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 36),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                foregroundColor: colorScheme.onPrimary,
                                backgroundColor: colorScheme.warning,
                              ),
                              onPressed: widget.onExitTap,
                              child: Text(context.l10n.exitTour),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            )
          : Row(
              children: [
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    context.l10n.previewModeCollapsed,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: colorScheme.foreground,
                    ),
                    maxLines: isLargeText ? 3 : 1,
                    overflow: isLargeText
                        ? TextOverflow.visible
                        : TextOverflow.ellipsis,
                  ),
                ),
                GestureDetector(
                  onTap: widget.onExitTap,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.warning,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      context.l10n.exit,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onPrimary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: MaterialLocalizations.of(
                    context,
                  ).collapsedIconTapHint,
                  icon: Icon(
                    Icons.expand_more,
                    color: colorScheme.warning,
                    size: 20,
                  ),
                  onPressed: _toggle,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
            ),
    );
  }
}

class _RecurringFab extends ConsumerWidget {
  const _RecurringFab({required this.colorScheme});

  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedTab = ref.watch(selectedRecurringTabProvider);
    final classification =
        RecurringClassification.values[selectedTab.clamp(
          0,
          RecurringClassification.values.length - 1,
        )];

    return AdaptiveFloatingActionButton(
      onPressed: () => showAddRecurringSheet(
        context,
        type: classification.defaultKind.sheetType,
      ),
      backgroundColor: colorScheme.primary,
      foregroundColor: colorScheme.primaryForeground,
      child: const Icon(Icons.add),
    );
  }
}

class _MainShellNavigationIcon extends StatelessWidget {
  const _MainShellNavigationIcon(this.name);

  final String name;

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final size = (iconTheme.size ?? 24) * (28 / 24);
    return SvgPicture.asset(
      'lib/assets/images/navigation/$name.svg',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(
        iconTheme.color ?? Theme.of(context).colorScheme.onSurface,
        BlendMode.srcIn,
      ),
      excludeFromSemantics: true,
    );
  }
}
