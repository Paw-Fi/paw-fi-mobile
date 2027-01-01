import 'dart:async';

import 'package:flutter/material.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/sync/server_changes_provider.dart';
import 'package:moneko/shared/widgets/async_data_skeleton.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/widgets/widgets.dart';

import 'package:moneko/features/home/presentation/state/state.dart';

import 'package:moneko/features/households/presentation/widgets/household_home_content.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/cached_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/home/presentation/models/user_contact.dart';

import 'package:moneko/features/home/presentation/state/home_page_command_provider.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/features/home/presentation/pages/thai_language_prompt_logic.dart';
import 'package:moneko/core/app/locale_provider.dart';
import 'package:moneko/core/app/app_initialization_provider_v2.dart';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:moneko/core/services/preferred_language_sync_service.dart';
import 'package:moneko/shared/widgets/spotlight/spotlight_controller.dart';
import 'package:moneko/features/home/presentation/state/home_spotlight_providers.dart';
import 'package:moneko/features/home/presentation/widgets/customizable_dashboard/dashboard_config.dart';
import 'package:moneko/features/home/presentation/widgets/customizable_dashboard/dashboard_state.dart';
import 'package:moneko/features/home/presentation/widgets/customizable_dashboard/dashboard_widgets.dart';
import 'package:moneko/features/home/presentation/widgets/connect_social_banner.dart';
import 'package:moneko/features/home/presentation/widgets/home_period_strip_sliver.dart';
import 'package:moneko/features/home/presentation/widgets/next_action_card.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/dashboard_snapshot_models.dart';
import 'package:moneko/features/home/presentation/state/entry_refresh.dart';
import 'package:moneko/features/home/presentation/widgets/dashboard_lazy_widgets.dart';
import 'package:moneko/features/pockets/data/pockets_month_request_gate.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/year_review/year_review_card.dart';
import 'package:go_router/go_router.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/preview/preview_data.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';

import 'package:moneko/shared/widgets/status_bar_overlay_region.dart';

// ============================================================================
// HOME PAGE
// ============================================================================

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  bool _hasCompletedThaiLanguagePromptCheck = false;
  bool _isCheckingThaiLanguagePrompt = false;

  late final SpotlightTourController _fabTourController;
  late final ProviderSubscription<HomePageCommand?>
      _homePageCommandSubscription;

  static const double _dashboardScrollCacheExtent = 900;

  @override
  void initState() {
    super.initState();

    _fabTourController = ref.read(homeSpotlightControllerProvider);

    // Initialize filters on first mount
    // NOTE: Analytics data is loaded by app_initialization_provider - no need to trigger here
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final isPreview = ref.read(previewModeProvider).isActive;
      if (isPreview) {
        final preferredCurrency =
            PreviewMockData.contact.preferredCurrency?.toUpperCase();
        if (preferredCurrency != null && preferredCurrency.isNotEmpty) {
          ref
              .read(homeFilterProvider.notifier)
              .bootstrapSelectedCurrency(preferredCurrency);
        }
      }
      // Initialize date range filter from local storage
    });

    _homePageCommandSubscription = ref.listenManual<HomePageCommand?>(
      homePageCommandProvider,
      (previous, next) {
        if (next == null) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (!identical(ref.read(homePageCommandProvider), next)) return;
          ref.read(homePageCommandProvider.notifier).state = null;
          unawaited(_handleHomePageCommand(next));
        });
      },
      fireImmediately: true,
    );
  }

  void _scheduleThaiLanguagePromptCheck(UserContact? contact) {
    if (_hasCompletedThaiLanguagePromptCheck || _isCheckingThaiLanguagePrompt) {
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _hasCompletedThaiLanguagePromptCheck ||
          _isCheckingThaiLanguagePrompt) {
        return;
      }

      unawaited(_maybeShowThaiLanguagePrompt(contact));
    });
  }

  Future<void> _maybeShowThaiLanguagePrompt(UserContact? contact) async {
    if (_hasCompletedThaiLanguagePromptCheck || _isCheckingThaiLanguagePrompt) {
      return;
    }

    if (ref.read(previewModeProvider).isActive) {
      _hasCompletedThaiLanguagePromptCheck = true;
      return;
    }

    _isCheckingThaiLanguagePrompt = true;

    try {
      final currentLocale = Localizations.localeOf(context);
      final route = ModalRoute.of(context);
      final authUserId = ref.read(authProvider).uid;
      final promptScopeId = authUserId.isNotEmpty
          ? authUserId
          : (contact?.userId?.trim().isNotEmpty == true
              ? contact!.userId!.trim()
              : contact?.id ?? 'anonymous');
      final prefs = ref.read(sharedPreferencesProvider);
      final checkedPrefsKey =
          thaiLanguagePromptCheckedPrefsKeyForUser(promptScopeId);
      final decision = evaluateThaiLanguagePrompt(
        hasChecked: prefs.getBool(checkedPrefsKey) ?? false,
        contact: contact,
        currentLocale: currentLocale,
      );

      switch (decision.action) {
        case ThaiLanguagePromptAction.waitForContact:
          return;
        case ThaiLanguagePromptAction.skipForNow:
          _hasCompletedThaiLanguagePromptCheck = true;
          return;
        case ThaiLanguagePromptAction.markCheckedAndSkip:
          await prefs.setBool(checkedPrefsKey, true);
          _hasCompletedThaiLanguagePromptCheck = true;
          return;
        case ThaiLanguagePromptAction.showPrompt:
          break;
      }

      if (!mounted || route == null || !route.isCurrent) {
        return;
      }

      final result = await MonekoAlertDialog.show(
        context: context,
        title: 'สวัสดี!',
        description:
            'ตอนนี้ Moneko รองรับภาษาไทยแล้วนะ อยากเปลี่ยนแอปเป็นภาษาไทยเลยไหม',
        confirmLabel: 'เปลี่ยนเป็นภาษาไทย',
        cancelLabel: 'ไว้ก่อน',
      );

      await prefs.setBool(checkedPrefsKey, true);
      _hasCompletedThaiLanguagePromptCheck = true;

      if (result?.confirmed != true || !mounted) {
        return;
      }

      const thaiLocale = Locale('th');
      await ref.read(localeProvider.notifier).setLocale(thaiLocale);

      final userId = ref.read(authProvider).uid;
      if (userId.isEmpty) {
        return;
      }

      await ref.read(preferredLanguageSyncServiceProvider).syncForUserSafely(
            userId: userId,
            locale: normalizeAppLocale(thaiLocale),
            force: true,
          );
    } finally {
      _isCheckingThaiLanguagePrompt = false;
    }
  }

  @override
  void dispose() {
    _homePageCommandSubscription.close();
    super.dispose();
  }

  Future<void> _handleHomePageCommand(HomePageCommand command) async {
    if (!mounted) return;
    switch (command.type) {
      case HomePageCommandType.showLogExpenseDrawer:
      case HomePageCommandType.showAiTextInputDrawer:
        await handleAiFreeFormText(context, ref);
        return;
      case HomePageCommandType.captureAiReceipt:
        await handleAiCameraCapture(context, ref);
        return;
    }
  }

  Future<void> _startFabTourIfNeeded() async {
    if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
    final user = ref.read(authProvider);
    if (user.isEmpty) return;

    final router = GoRouter.maybeOf(context);
    final location = router?.routeInformationProvider.value.uri.path;
    if (location != '/dashboard') return;

    await _fabTourController.start(context);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final initUserContact = ref
        .watch(appInitializationV2Provider.select((state) => state.data?.user));
    final selectedCurrencyRaw = ref.watch(
      homeFilterProvider.select((state) => state.selectedCurrency),
    );
    final authenticatedUserId =
        ref.watch(authProvider.select((user) => user.uid));
    final previewMode = ref.watch(previewModeProvider);
    final userId = previewMode.isActive
        ? PreviewMockData.contact.userId ?? 'preview-user'
        : authenticatedUserId;
    final previewAnalyticsState = ref.watch(
      analyticsProvider.select(
        (state) => (
          hasPreviewProfile: state.contact?.id == PreviewMockData.contact.id,
          isLoading: state.isLoading,
        ),
      ),
    );
    final householdsAsync = ref.watch(userHouseholdsProvider(userId));
    final householdScope = ref.watch(householdScopeProvider);

    // Global currency remains shared; date ranges move to per-card filters
    final selectedCurrency = selectedCurrencyRaw?.toUpperCase();
    final shouldShowFab = _shouldShowFAB(householdScope, householdsAsync);

    _scheduleThaiLanguagePromptCheck(initUserContact);

    if (previewMode.isActive &&
        !previewAnalyticsState.hasPreviewProfile &&
        !previewAnalyticsState.isLoading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final previewUserId = PreviewMockData.contact.userId ?? 'preview-user';
        ref.read(analyticsProvider.notifier).loadData(previewUserId);
      });
    }

    if (shouldShowFab && userId.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _startFabTourIfNeeded();
      });
    }

    final scrollViewKey =
        'home_page_${householdScope.activeAccountType.name}_${householdScope.activeAccountHouseholdId ?? 'personal'}';

    final scrollView = CustomScrollView(
      key: PageStorageKey<String>(scrollViewKey),
      physics: const AlwaysScrollableScrollPhysics(),
      cacheExtent: _dashboardScrollCacheExtent,
      slivers: [
        const HomePeriodStripSliver(),
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(top: 8),
            child: LazyDashboardBudgetHeader(),
          ),
        ),
        if (householdScope.isHouseholdView) ...[
          const SliverToBoxAdapter(child: YearReviewCard()),
          const SliverToBoxAdapter(child: HomeNextActionCard(isSpace: true)),
          const SliverPadding(
            padding: EdgeInsets.only(top: 20),
            sliver: HouseholdHomeContent(),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: PlatformInfo.isIOS26OrHigher() ? 120 : 24,
            ),
          ),
        ] else ...[
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: 20, bottom: 16),
              child: LazyDashboardBudgetCompanionCard(),
            ),
          ),
          const SliverToBoxAdapter(child: YearReviewCard()),
          // Personal mode - show customizable dashboard
          const SliverToBoxAdapter(
            child: HomeNextActionCard(fallback: ConnectSocialBanner()),
          ),
          Consumer(
            builder: (context, ref, _) {
              final dashboardContact = ref.watch(
                dashboardUserContactProvider.select(
                  (state) => state.valueOrNull,
                ),
              );
              final timezoneOffsetMinutes = resolveUserTimezoneOffsetMinutes(
                ref.watch(appPreferredTimezoneProvider),
              );
              final userNow = userNowFromOffsetMinutes(timezoneOffsetMinutes);
              final dashboardAsync =
                  ref.watch(personalDashboardProvider(userId));

              return dashboardAsync.when(
                loading: () => const SliverToBoxAdapter(
                  child: SizedBox(
                    height: 200,
                    child: AsyncDataSkeleton(
                      rowCount: 2,
                      shrinkWrap: true,
                    ),
                  ),
                ),
                error: (e, st) => SliverToBoxAdapter(
                    child: Text('${context.l10n.errorLoadingDashboard}: $e')),
                data: (configs) {
                  return DraggableDashboardList(
                    configs: configs,
                    onReorder: (oldIndex, newIndex) {
                      ref
                          .read(personalDashboardProvider(userId).notifier)
                          .reorder(oldIndex, newIndex);
                    },
                    onToggleVisibility: (id) {
                      ref
                          .read(personalDashboardProvider(userId).notifier)
                          .toggleVisibility(id);
                    },
                    onUpdateConfig: (id, {dateRange, viewMode, start, end}) {
                      ref
                          .read(personalDashboardProvider(userId).notifier)
                          .updateConfig(id,
                              dateRange: dateRange,
                              viewMode: viewMode,
                              start: start,
                              end: end);
                    },
                    widgetBuilders: {
                      DashboardWidgetType.financialCalendar: (context,
                              config) =>
                          Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 16.0),
                            child: LazyDashboardFinancialCalendarCard(
                              config: config,
                              colorScheme: colorScheme,
                              fallbackCurrency: selectedCurrency ??
                                  dashboardContact?.preferredCurrency ??
                                  'USD',
                            ),
                          ),
                      DashboardWidgetType.recentTransactions: (context,
                              config) =>
                          Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 16.0),
                            child: LazyDashboardRecentTransactionsCard(
                              colorScheme: colorScheme,
                              contact: dashboardContact,
                            ),
                          ),
                      DashboardWidgetType.upcomingTransactions:
                          (context, config) => const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 16.0),
                                child: LazyDashboardUpcomingTransactionsCard(),
                              ),
                      DashboardWidgetType.spendingBreakdownChart: (context,
                              config) =>
                          Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 16.0),
                            child: LazyDashboardSpendingBreakdownCard(
                              config: config,
                              colorScheme: colorScheme,
                              userNow: userNow,
                            ),
                          ),
                      DashboardWidgetType.whereTheMoneyWent: (context,
                              config) =>
                          Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 16.0),
                            child: LazyDashboardWhereTheMoneyWentCard(
                              config: config,
                              colorScheme: colorScheme,
                            ),
                          ),
                    },
                  );
                },
              );
            },
          ),
          // Edit Button
          SliverToBoxAdapter(
            child: SizedBox(
              height: PlatformInfo.isIOS26OrHigher() ? 120 : 24,
            ),
          ),
        ], // end of else block for Personal mode
      ],
    );

    return StatusBarOverlayRegion(
        child: AdaptiveScaffold(
      body: Stack(
        children: [
          RefreshIndicator(
            edgeOffset: HomePeriodStripSliver.height,
            onRefresh: () async {
              final user = ref.read(authProvider);
              if (user.uid.isEmpty) return;
              ref.invalidate(userProfileProvider(user.uid));
              // An explicit pull re-reads Pocket months that are backing off
              // after a failed read.
              ref.read(pocketsMonthRequestGateProvider).resetBackoff();
              final spaceId = householdScope.activeAccountHouseholdId;
              final changes = ref.read(serverChangesProvider);
              final pulls = changes.completedPulls;
              final totals = serverTotalsStep(ref.read);
              bool isActive() =>
                  context.mounted && ref.read(authProvider).uid == user.uid;

              Future<void> refreshSpace(String householdId) async {
                ref
                    .read(cacheInvalidatorProvider)
                    .invalidateHouseholdData(householdId);
                await Future.wait([
                  ref
                      .read(householdMembersProvider(householdId).notifier)
                      .load(),
                  ref
                      .read(householdBudgetsProvider(householdId).notifier)
                      .load(),
                ]);
                if (!isActive()) return;
                ref.invalidate(householdHomeSplitGroupsProvider);
              }

              Future<void> refreshEntries() async {
                final filterState = ref.read(homeFilterProvider);
                final selectedCurrency =
                    filterState.selectedCurrency?.trim().toUpperCase();
                final refreshQuery = dashboardTransactionsQuery(
                  DashboardScopeQuery(
                    userId: user.uid,
                    householdId: spaceId,
                    selectedCurrency:
                        selectedCurrency == null || selectedCurrency.isEmpty
                            ? null
                            : selectedCurrency,
                    selectedCurrencies:
                        filterState.normalizedSelectedCurrencies,
                    startDate: null,
                    endDate: null,
                  ),
                  pageSize: 120,
                );
                try {
                  await ref
                      .read(transactionsFeedServiceProvider)
                      .refreshFromRemote(refreshQuery);
                } catch (error) {
                  // Retain cached Home data when the remote refresh is unavailable.
                }
                if (!isActive()) return;
                await ref
                    .read(analyticsProvider.notifier)
                    .reconcileOptimisticTransactionsFromLocalCache(user.uid);
              }

              await Future.wait([
                if (householdScope.isHouseholdView &&
                    spaceId != null &&
                    spaceId.isNotEmpty)
                  refreshSpace(spaceId),
                refreshEntries(),
                ref
                    .read(recurringTransactionsProvider(spaceId).notifier)
                    .refresh(user.uid),
              ]);
              if (!isActive()) return;

              if (changes.completedPulls == pulls) {
                // Offline, or a copy that was not compared with the server
                // yet: whoever shows entries looks for itself. Both signals
                // rise together, so everyone sees one change.
                ref
                    .read(transactionsFeedRefreshSignalProvider.notifier)
                    .state += 1;
                ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
              } else if (serverTotalsStep(ref.read) == totals) {
                // Nothing new came, so nobody was told. What the server
                // calculates is asked for all the same.
                announceReceivedEntries(ref.read);
              }
            },
            child: HomePeriodStripScrollObserver(child: scrollView),
          ),
        ],
      ),
    ));
  }

  /// Determine if FAB should be shown
  /// Hide FAB when in household mode with no households (showing onboarding)
  bool _shouldShowFAB(
    HouseholdScope scope,
    AsyncValue<List<Household>> householdsAsync,
  ) {
    // Always show FAB in personal mode (includes portfolios).
    if (scope.isPersonalView) {
      return true;
    }

    // In household mode, hide FAB if households are empty (showing onboarding).
    return householdsAsync.maybeWhen(
      data: (households) => households.isNotEmpty,
      orElse: () => true, // Show FAB during loading or error states
    );
  }

  // Global date helpers have been removed; per-card filters now own all
  // date-range logic, and analytics loads all-time data.
}
