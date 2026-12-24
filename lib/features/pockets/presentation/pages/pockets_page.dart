import 'dart:async';
import 'dart:ui';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:moneko/shared/widgets/async_data_skeleton.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/pages/household_onboarding_page.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/pockets/data/pockets_month_request_gate.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_plan_exists_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';

import 'package:moneko/features/pockets/presentation/widgets/pockets_grid_section.dart';
import 'package:moneko/features/pockets/presentation/widgets/pockets_plan_review_banner.dart';
import 'package:moneko/features/pockets/presentation/widgets/pockets_ai_budget_intro_sheet.dart';
import 'package:moneko/features/pockets/presentation/widgets/pockets_persistent_announcement.dart';
import 'package:moneko/features/pockets/presentation/widgets/create_budget_from_template_sheet.dart';
import 'package:moneko/shared/widgets/plain_adaptive_button.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/core/utils/financial_period.dart';

import 'package:moneko/shared/widgets/status_bar_overlay_region.dart';
import 'package:moneko/shared/widgets/atmospheric_header_lines.dart';
import 'package:skeletonizer/skeletonizer.dart';

class PocketsPage extends HookConsumerWidget {
  const PocketsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;

    final isPreviewMode = ref.watch(previewModeProvider).isActive;
    final user = ref.watch(authProvider);
    final filterState = ref.watch(homeFilterProvider);
    final resolvedSelectedCurrency = ref.watch(
      selectedHomeCurrencyCodeProvider,
    );
    final selectedCurrencies = filterState.normalizedSelectedCurrencies;
    final selectedCurrenciesKey = selectedCurrencies?.join(',') ?? '';
    final financialMonthStartDay = ref.watch(financialMonthStartDayProvider);
    final householdsAsync = ref.watch(userHouseholdsProvider(user.uid));
    final selectedHouseholdState = ref.watch(selectedHouseholdProvider);
    final households = householdsAsync.valueOrNull ?? const <Household>[];
    // The resolved Home currency is authoritative for Pockets, including when
    // it was restored during app bootstrap. Existing budgets in another
    // currency must never replace the active Home selection.
    const isBootstrapCurrency = false;
    // Every month scope built below carries the recurring-inclusion flag so
    // provider-family keys match other readers (always false: only confirmed
    // recurring occurrences are spending).
    final includeUpcomingRecurring = ref.watch(
      includeUpcomingRecurringInPocketsProvider,
    );
    final recurringPreferenceReady = useState(true);
    final prefs = ref.read(sharedPreferencesProvider);

    final pocketsSwipeHintPrefKey = _pocketsMonthSwipeHintDismissedKey(
      user.uid,
    );
    final hasDismissedSwipeHintState = useState<bool>(
      prefs.getBool(pocketsSwipeHintPrefKey) ?? false,
    );

    // Track save/reset operations
    final isSavingChanges = useState(false);
    final isResettingChanges = useState(false);

    // Use householdScopeProvider to properly handle personal vs portfolio vs household.
    final householdScope = ref.watch(householdScopeProvider);

    final resolvedHouseholdId =
        householdScope.activeAccountType == ActiveWalletType.household
        ? householdScope.selectedHouseholdId
        : null;

    // Prefetch policy:
    // - Keep initial paint fast (only the settled month must render)
    // - Make 1-2 swipes feel instant by preloading a small window
    // - Avoid fetching intermediate months during large programmatic jumps
    const prefetchPastMonths = 2;
    const prefetchTowardPresentMonths = 1;

    // CRITICAL: month selection must use the user's effective timezone.
    // STRICT REQUIREMENT: do not replace this with DateTime.now(). Pocket
    // recurring projections are month-based, and the wrong timezone can shift
    // the active month and make recurring transactions appear missing.
    // Always start at the current month
    final userNow = ref.watch(pocketWallClockProvider)();
    final initialMonth = financialCycleStartForDate(
      userNow,
      startDay: financialMonthStartDay,
    );

    // Use a large initial page index to allow swiping into the past
    const initialPage = 1000;

    // The scope of the Pockets month starting at [month].
    PocketsScopeParams scopeParamsFor(DateTime month) =>
        switch (householdScope.activeAccountType) {
          ActiveWalletType.personal => PocketsScopeParams(
            scope: PocketsScopeType.personal,
            periodMonth: month,
            currency: resolvedSelectedCurrency,
            selectedCurrencies: selectedCurrencies,
            financialMonthStartDay: financialMonthStartDay,
            isBootstrapCurrency: isBootstrapCurrency,
            includeUpcomingRecurring: includeUpcomingRecurring,
          ),
          ActiveWalletType.portfolio =>
            householdScope.activeAccountHouseholdId == null
                ? PocketsScopeParams(
                    scope: PocketsScopeType.personal,
                    periodMonth: month,
                    currency: resolvedSelectedCurrency,
                    selectedCurrencies: selectedCurrencies,
                    financialMonthStartDay: financialMonthStartDay,
                    isBootstrapCurrency: isBootstrapCurrency,
                    includeUpcomingRecurring: includeUpcomingRecurring,
                  )
                : PocketsScopeParams(
                    scope: PocketsScopeType.portfolio,
                    householdId: householdScope.activeAccountHouseholdId,
                    periodMonth: month,
                    currency: resolvedSelectedCurrency,
                    selectedCurrencies: selectedCurrencies,
                    financialMonthStartDay: financialMonthStartDay,
                    isBootstrapCurrency: isBootstrapCurrency,
                    includeUpcomingRecurring: includeUpcomingRecurring,
                  ),
          ActiveWalletType.household => PocketsScopeParams(
            scope: PocketsScopeType.household,
            householdId: resolvedHouseholdId,
            periodMonth: month,
            currency: resolvedSelectedCurrency,
            selectedCurrencies: selectedCurrencies,
            financialMonthStartDay: financialMonthStartDay,
            isBootstrapCurrency: isBootstrapCurrency,
            includeUpcomingRecurring: includeUpcomingRecurring,
          ),
        };

    // The next financial period opens only when a plan is already saved for
    // it (for example planned before the cycle start day changed). Without
    // one, future periods stay closed.
    final nextPeriodPlan = ref.watch(
      pocketPlanExistsProvider(
        scopeParamsFor(
          addFinancialCycles(initialMonth, 1, startDay: financialMonthStartDay),
        ),
      ),
    );
    final hasNextPeriodPlan = nextPeriodPlan.valueOrNull?.exists ?? false;
    final lastPage = hasNextPeriodPlan ? initialPage + 1 : initialPage;

    final request = ref.watch(pocketsMonthNavigationProvider);
    final tabIndex = ref.watch(mainShellTabIndexProvider);
    final unclampedRequestedPage = request != null && request.userId == user.uid
        ? initialPage +
              (request.month.year - initialMonth.year) * 12 +
              request.month.month -
              initialMonth.month
        : initialPage;
    final requestedPage = unclampedRequestedPage.clamp(0, lastPage);
    // A request for the next period waits for the server's answer (or its
    // failure): a cached answer may be out of date, and acting on it would
    // consume the request on the wrong period.
    final isAwaitingNextPeriodPlan =
        unclampedRequestedPage > initialPage &&
        (nextPeriodPlan.isLoading ||
            (!nextPeriodPlan.hasError &&
                !(nextPeriodPlan.valueOrNull?.isSettled ?? false)));
    final requestedMonth = addFinancialCycles(
      initialMonth,
      requestedPage - initialPage,
      startDay: financialMonthStartDay,
    );
    final pageController = usePageController(initialPage: requestedPage);
    final settledPageIndexState = useState<int>(requestedPage);
    final currentPageIndexState = useState<int>(requestedPage);
    final pendingJumpTargetIndexState = useState<int?>(null);
    // The settled page when a request started waiting for the next
    // period's plan answer.
    final waitingFromPageRef = useRef<int?>(null);
    final currentMonthState = useState(requestedMonth);
    final prefetchUnlockedState = useState(false);

    // Reset to initial page when the global filter changes
    useEffect(
      () {
        if (pageController.hasClients) {
          pageController.jumpToPage(requestedPage);
        }
        settledPageIndexState.value = requestedPage;
        currentPageIndexState.value = requestedPage;
        pendingJumpTargetIndexState.value = null;
        currentMonthState.value = requestedMonth;
        prefetchUnlockedState.value = false;
        return null;
      },
      [
        initialMonth,
        resolvedSelectedCurrency,
        selectedCurrenciesKey,
        financialMonthStartDay,
        householdScope.activeAccountType,
        householdScope.activeAccountHouseholdId,
        resolvedHouseholdId,
        includeUpcomingRecurring,
      ],
    );

    // Reads of the month on screen start before neighbour prefetches, only
    // while the Pockets tab is shown.
    final isPocketsTabVisible = tabIndex == 2;
    useEffect(() {
      if (!isPocketsTabVisible) return null;
      final foreground = ref.read(pocketsForegroundMonthProvider.notifier);
      return publishPocketsForegroundMonth(
        foreground,
        currentMonthState.value,
        schedule: WidgetsBinding.instance.addPostFrameCallback,
      );
    }, [currentMonthState.value, isPocketsTabVisible]);

    // Handle navigation when the shell has already mounted the Pockets tab.
    // A request that waited for the plan answer is dropped if the user went
    // elsewhere meanwhile (another tab or another month): a late answer
    // must not move them.
    useEffect(() {
      if (request == null) {
        waitingFromPageRef.value = null;
        return null;
      }
      final waitingFromPage = waitingFromPageRef.value;
      final leftWhileWaiting = tabIndex != 2 && waitingFromPage != null;
      if (!leftWhileWaiting && tabIndex != 2) return null;
      if (!leftWhileWaiting && isAwaitingNextPeriodPlan) {
        waitingFromPageRef.value ??= settledPageIndexState.value;
        return null;
      }
      var cancelled = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (cancelled ||
            !context.mounted ||
            ref.read(pocketsMonthNavigationProvider) != request) {
          return;
        }
        if (leftWhileWaiting) {
          waitingFromPageRef.value = null;
          ref.read(pocketsMonthNavigationProvider.notifier).state = null;
          return;
        }
        if (ref.read(mainShellTabIndexProvider) != 2) return;
        waitingFromPageRef.value = null;
        final movedWhileWaiting =
            waitingFromPage != null &&
            waitingFromPage != settledPageIndexState.value;
        if (request.userId == user.uid && !movedWhileWaiting) {
          pendingJumpTargetIndexState.value = requestedPage;
          if (pageController.hasClients) {
            pageController.jumpToPage(requestedPage);
          }
          settledPageIndexState.value = requestedPage;
          currentPageIndexState.value = requestedPage;
          currentMonthState.value = requestedMonth;
          pendingJumpTargetIndexState.value = null;
        }
        ref.read(pocketsMonthNavigationProvider.notifier).state = null;
      });
      return () => cancelled = true;
    }, [request, tabIndex, user.uid, requestedMonth, isAwaitingNextPeriodPlan]);

    // Track the currently visible page during manual swipes so we can start
    // loading as the user drags. During programmatic jumps, we suppress this
    // to avoid fetching intermediate months.
    useEffect(() {
      void handlePageControllerChanged() {
        if (pendingJumpTargetIndexState.value != null) {
          return;
        }

        final raw = pageController.page;
        if (raw == null) return;

        final index = raw.round();
        if (index == currentPageIndexState.value) return;
        currentPageIndexState.value = index;
      }

      pageController.addListener(handlePageControllerChanged);
      return () => pageController.removeListener(handlePageControllerChanged);
    }, [pageController]);

    // Only update the "selected" month when scrolling settles.
    // This prevents fetching every intermediate month when jumping across
    // many pages (e.g., month picker -> animateToPage).
    useEffect(() {
      void syncSettledIndexFromController() {
        if (!pageController.hasClients) return;
        final raw = pageController.page;
        if (raw == null) return;

        final settledIndex = raw.round();
        if (settledIndex == settledPageIndexState.value) return;
        settledPageIndexState.value = settledIndex;
        currentPageIndexState.value = settledIndex;
        pendingJumpTargetIndexState.value = null;

        final offset = settledIndex - initialPage;
        currentMonthState.value = addFinancialCycles(
          initialMonth,
          offset,
          startDay: financialMonthStartDay,
        );

        if (hasDismissedSwipeHintState.value) {
          return;
        }
        if (settledIndex == initialPage) {
          return;
        }
        hasDismissedSwipeHintState.value = true;
        unawaited(prefs.setBool(pocketsSwipeHintPrefKey, true));
      }

      VoidCallback? removeListener;
      var disposed = false;

      // Attach after first layout so controller has a position.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (disposed) return;
        if (!pageController.hasClients) return;

        final notifier = pageController.position.isScrollingNotifier;

        void handleScrollingChanged() {
          // Only react when scrolling stops.
          if (!notifier.value) {
            syncSettledIndexFromController();
          }
        }

        notifier.addListener(handleScrollingChanged);
        removeListener = () => notifier.removeListener(handleScrollingChanged);

        // Initial sync.
        syncSettledIndexFromController();
      });

      return () {
        disposed = true;
        removeListener?.call();
      };
    }, [pageController, initialMonth, prefs, pocketsSwipeHintPrefKey]);

    // Prefetch a small month window (settled month + neighbors) without
    // rebuilding the UI when the background data arrives.
    useEffect(
      () {
        if (!recurringPreferenceReady.value) {
          return null;
        }

        final settledIndex = settledPageIndexState.value;
        final currentPageIndex = currentPageIndexState.value;
        final pendingJumpTargetIndex = pendingJumpTargetIndexState.value;
        final effectivePrefetchPastMonths = prefetchUnlockedState.value
            ? prefetchPastMonths
            : 0;
        final effectivePrefetchTowardPresentMonths = prefetchUnlockedState.value
            ? prefetchTowardPresentMonths
            : 0;

        Future.microtask(() {
          Iterable<int> indicesForCenter(int center) sync* {
            final startIndex = (center - effectivePrefetchPastMonths) < 0
                ? 0
                : (center - effectivePrefetchPastMonths);
            final endIndex =
                (center + effectivePrefetchTowardPresentMonths) > initialPage
                ? initialPage
                : (center + effectivePrefetchTowardPresentMonths);

            for (var index = startIndex; index <= endIndex; index++) {
              yield index;
            }
          }

          final indices = <int>{...indicesForCenter(settledIndex)};

          if (pendingJumpTargetIndex != null) {
            indices.addAll(indicesForCenter(pendingJumpTargetIndex));
          } else {
            indices.addAll(indicesForCenter(currentPageIndex));
          }

          for (final index in indices) {
            final offset = index - initialPage;
            final month = addFinancialCycles(
              initialMonth,
              offset,
              startDay: financialMonthStartDay,
            );

            final scopeParams = switch (householdScope.activeAccountType) {
              ActiveWalletType.personal => PocketsScopeParams(
                scope: PocketsScopeType.personal,
                periodMonth: month,
                currency: resolvedSelectedCurrency,
                selectedCurrencies: selectedCurrencies,
                financialMonthStartDay: financialMonthStartDay,
                isBootstrapCurrency: isBootstrapCurrency,
                includeUpcomingRecurring: includeUpcomingRecurring,
              ),
              ActiveWalletType.portfolio =>
                householdScope.activeAccountHouseholdId == null
                    ? PocketsScopeParams(
                        scope: PocketsScopeType.personal,
                        periodMonth: month,
                        currency: resolvedSelectedCurrency,
                        selectedCurrencies: selectedCurrencies,
                        financialMonthStartDay: financialMonthStartDay,
                        isBootstrapCurrency: isBootstrapCurrency,
                        includeUpcomingRecurring: includeUpcomingRecurring,
                      )
                    : PocketsScopeParams(
                        scope: PocketsScopeType.portfolio,
                        householdId: householdScope.activeAccountHouseholdId,
                        periodMonth: month,
                        currency: resolvedSelectedCurrency,
                        selectedCurrencies: selectedCurrencies,
                        financialMonthStartDay: financialMonthStartDay,
                        isBootstrapCurrency: isBootstrapCurrency,
                        includeUpcomingRecurring: includeUpcomingRecurring,
                      ),
              ActiveWalletType.household => PocketsScopeParams(
                scope: PocketsScopeType.household,
                householdId: resolvedHouseholdId,
                periodMonth: month,
                currency: resolvedSelectedCurrency,
                selectedCurrencies: selectedCurrencies,
                financialMonthStartDay: financialMonthStartDay,
                isBootstrapCurrency: isBootstrapCurrency,
                includeUpcomingRecurring: includeUpcomingRecurring,
              ),
            };

            // Create the provider and trigger its auto-load without subscribing.
            // (No rebuilds when background months complete.)
            ref.read(pocketsProvider(scopeParams));
          }
        });

        return null;
      },
      [
        settledPageIndexState.value,
        currentPageIndexState.value,
        pendingJumpTargetIndexState.value,
        recurringPreferenceReady.value,
        prefetchUnlockedState.value,
        householdScope.activeAccountType,
        householdScope.activeAccountHouseholdId,
        resolvedHouseholdId,
        resolvedSelectedCurrency,
        selectedCurrenciesKey,
        isBootstrapCurrency,
        includeUpcomingRecurring,
        initialMonth,
      ],
    );

    // Keep selectedHouseholdProvider in sync when we fall back to a household
    useEffect(
      () {
        if (householdScope.activeAccountType != ActiveWalletType.household) {
          return null;
        }
        if (resolvedHouseholdId == null) return null;

        final currentId = selectedHouseholdState.householdId;
        final currentObjId = selectedHouseholdState.household?.id;
        if (currentId == resolvedHouseholdId &&
            currentObjId == resolvedHouseholdId) {
          return null;
        }

        Future.microtask(() {
          ref
              .read(selectedHouseholdProvider.notifier)
              .selectHousehold(resolvedHouseholdId);
        });

        return null;
      },
      [
        householdScope.activeAccountType,
        resolvedHouseholdId,
        selectedHouseholdState.householdId,
        selectedHouseholdState.household?.id,
        user.uid,
      ],
    );

    if (!recurringPreferenceReady.value) {
      return const StatusBarOverlayRegion(
        child: AdaptiveScaffold(body: AsyncDataSkeleton(rowCount: 6)),
      );
    }

    if (householdScope.activeAccountType == ActiveWalletType.household) {
      if (householdsAsync.isLoading) {
        return const StatusBarOverlayRegion(
          child: AdaptiveScaffold(body: AsyncDataSkeleton(rowCount: 6)),
        );
      }

      if (householdsAsync.hasError) {
        return StatusBarOverlayRegion(
          child: AdaptiveScaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      context.l10n.errorLoadingHouseholds,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: colorScheme.destructive,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    PlainAdaptiveButton(
                      onPressed: () => ref
                          .read(userHouseholdsProvider(user.uid).notifier)
                          .load(),
                      child: Text(
                        context.l10n.tryAgain,
                        style: TextStyle(color: colorScheme.primary),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      if (households.isEmpty) {
        return const StatusBarOverlayRegion(
          child: AdaptiveScaffold(body: HouseholdOnboardingPage()),
        );
      }

      if (resolvedHouseholdId == null) {
        return StatusBarOverlayRegion(
          child: AdaptiveScaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  context.l10n.selectHouseholdToManageSharedBudgets,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: colorScheme.onSurfaceVariant,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        );
      }
    }

    // Determine parameters for the currently viewed month (for the bottom bar).
    final currentScopeParams = scopeParamsFor(currentMonthState.value);

    final currentPocketsState = ref.watch(pocketsProvider(currentScopeParams));
    final currentPocketsNotifier = ref.read(
      pocketsProvider(currentScopeParams).notifier,
    );
    final hasChanges = currentPocketsState.hasChanges;

    useEffect(
      () {
        if (!recurringPreferenceReady.value ||
            currentPocketsState.isLoading ||
            prefetchUnlockedState.value) {
          return null;
        }
        prefetchUnlockedState.value = true;

        return null;
      },
      [
        recurringPreferenceReady.value,
        currentPocketsState.isLoading,
        prefetchUnlockedState.value,
        currentScopeParams.periodMonth,
        currentScopeParams.scope,
      ],
    );

    return StatusBarOverlayRegion(
      child: AdaptiveScaffold(
        body: Stack(
          children: [
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AtmosphericHeaderBackground(),
            ),
            PageView.builder(
              controller: pageController,
              allowImplicitScrolling: true,
              // Future periods stay closed unless the next one has a plan.
              itemCount: lastPage + 1,
              onPageChanged: (index) {
                if (!hasDismissedSwipeHintState.value && index != initialPage) {
                  hasDismissedSwipeHintState.value = true;
                  unawaited(prefs.setBool(pocketsSwipeHintPrefKey, true));
                }
              },
              itemBuilder: (context, index) {
                final offset = index - initialPage;
                final month = addFinancialCycles(
                  initialMonth,
                  offset,
                  startDay: financialMonthStartDay,
                );

                final settledIndex = settledPageIndexState.value;
                final currentPageIndex = currentPageIndexState.value;
                final pendingJumpTargetIndex =
                    pendingJumpTargetIndexState.value;
                final effectivePrefetchPastMonths = prefetchUnlockedState.value
                    ? prefetchPastMonths
                    : 0;
                final effectivePrefetchTowardPresentMonths =
                    prefetchUnlockedState.value
                    ? prefetchTowardPresentMonths
                    : 0;

                bool isInWindow(int index, int centerIndex) {
                  return index >= (centerIndex - effectivePrefetchPastMonths) &&
                      index <=
                          (centerIndex + effectivePrefetchTowardPresentMonths);
                }

                final shouldBuildFullView =
                    isInWindow(index, settledIndex) ||
                    (pendingJumpTargetIndex != null
                        ? isInWindow(index, pendingJumpTargetIndex)
                        : isInWindow(index, currentPageIndex));

                final scopeParams = switch (householdScope.activeAccountType) {
                  ActiveWalletType.personal => PocketsScopeParams(
                    scope: PocketsScopeType.personal,
                    periodMonth: month,
                    currency: resolvedSelectedCurrency,
                    selectedCurrencies: selectedCurrencies,
                    financialMonthStartDay: financialMonthStartDay,
                    isBootstrapCurrency: isBootstrapCurrency,
                    includeUpcomingRecurring: includeUpcomingRecurring,
                  ),
                  ActiveWalletType.portfolio =>
                    householdScope.activeAccountHouseholdId == null
                        ? PocketsScopeParams(
                            scope: PocketsScopeType.personal,
                            periodMonth: month,
                            currency: resolvedSelectedCurrency,
                            selectedCurrencies: selectedCurrencies,
                            financialMonthStartDay: financialMonthStartDay,
                            isBootstrapCurrency: isBootstrapCurrency,
                            includeUpcomingRecurring: includeUpcomingRecurring,
                          )
                        : PocketsScopeParams(
                            scope: PocketsScopeType.portfolio,
                            householdId:
                                householdScope.activeAccountHouseholdId,
                            periodMonth: month,
                            currency: resolvedSelectedCurrency,
                            selectedCurrencies: selectedCurrencies,
                            financialMonthStartDay: financialMonthStartDay,
                            isBootstrapCurrency: isBootstrapCurrency,
                            includeUpcomingRecurring: includeUpcomingRecurring,
                          ),
                  ActiveWalletType.household => PocketsScopeParams(
                    scope: PocketsScopeType.household,
                    householdId: resolvedHouseholdId,
                    periodMonth: month,
                    currency: resolvedSelectedCurrency,
                    selectedCurrencies: selectedCurrencies,
                    financialMonthStartDay: financialMonthStartDay,
                    isBootstrapCurrency: isBootstrapCurrency,
                    includeUpcomingRecurring: includeUpcomingRecurring,
                  ),
                };

                return AnimatedSwitcher(
                  duration: const Duration(milliseconds: 400),
                  child: !shouldBuildFullView
                      ? _PocketsMonthPlaceholder(
                          key: ValueKey(
                            'month_placeholder_${month.year}_${month.month}_${scopeParams.hashCode}',
                          ),
                          colorScheme: colorScheme,
                        )
                      : _PocketsMonthView(
                          key: ValueKey(
                            'month_view_${month.year}_${month.month}_${scopeParams.hashCode}',
                          ),
                          scopeParams: scopeParams,
                          colorScheme: colorScheme,
                          isPersonalMode:
                              householdScope.activeAccountType !=
                              ActiveWalletType.household,
                          isActiveMonth: scopeParams == currentScopeParams,
                          showSwipeHint: !hasDismissedSwipeHintState.value,
                          canOpenNextPeriod: hasNextPeriodPlan,
                          onDateSelected: (date) {
                            final diffYears = date.year - initialMonth.year;
                            final diffMonths = date.month - initialMonth.month;
                            final totalMonthDiff = diffYears * 12 + diffMonths;
                            final int targetPage =
                                (initialPage + totalMonthDiff).clamp(
                                  0,
                                  lastPage,
                                );

                            // Allow prefetching the target month without triggering loads
                            // for all intermediate months during the animation.
                            pendingJumpTargetIndexState.value = targetPage;

                            pageController.animateToPage(
                              targetPage,
                              duration: const Duration(milliseconds: 300),
                              curve: Curves.easeInOut,
                            );
                          },
                        ),
                );
              },
            ),
            AnimatedPositioned(
              duration: const Duration(milliseconds: 500),
              curve: Curves.easeOutQuart,
              left: 32,
              right: 32,
              bottom: hasChanges
                  ? (PlatformInfo.isIOS26OrHigher() ? 100 : 32)
                  : -100,
              child: IgnorePointer(
                ignoring: !hasChanges,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 400),
                  opacity: hasChanges ? 1.0 : 0.0,
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(100),
                      boxShadow: [
                        BoxShadow(
                          color: colorScheme.shadow.withValues(alpha: 0.12),
                          blurRadius: 32,
                          offset: const Offset(0, 12),
                          spreadRadius: -4,
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(100),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: colorScheme.surface.withValues(alpha: 0.8),
                            borderRadius: BorderRadius.circular(100),
                            border: Border.all(
                              color: colorScheme.outline.withValues(
                                alpha: 0.08,
                              ),
                              width: 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: AdaptiveButton.child(
                                  onPressed:
                                      isResettingChanges.value ||
                                          isSavingChanges.value
                                      ? null
                                      : () async {
                                          if (isResettingChanges.value) return;
                                          isResettingChanges.value = true;
                                          try {
                                            await currentPocketsNotifier
                                                .revertChanges();
                                            if (context.mounted) {
                                              AppToast.info(
                                                context,
                                                context.l10n.budgetUpdated,
                                              );
                                            }
                                          } catch (e) {
                                            if (context.mounted) {
                                              AppToast.error(
                                                context,
                                                ErrorHandler.getUserFriendlyMessage(
                                                  e,
                                                ),
                                              );
                                            }
                                          } finally {
                                            if (context.mounted) {
                                              isResettingChanges.value = false;
                                            }
                                          }
                                        },
                                  style: AdaptiveButtonStyle.plain,
                                  child: isResettingChanges.value
                                      ? SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            valueColor: AlwaysStoppedAnimation(
                                              colorScheme.error,
                                            ),
                                          ),
                                        )
                                      : Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.refresh_rounded,
                                              size: 18,
                                              color: colorScheme.error,
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              context.l10n.reset,
                                              style: TextStyle(
                                                color: colorScheme.error,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: PrimaryAdaptiveButton(
                                  onPressed:
                                      isSavingChanges.value ||
                                          isResettingChanges.value
                                      ? null
                                      : () async {
                                          if (isSavingChanges.value) return;
                                          isSavingChanges.value = true;
                                          try {
                                            if (isPreviewMode) {
                                              if (context.mounted) {
                                                AppToast.info(
                                                  context,
                                                  context
                                                      .l10n
                                                      .previewMockUpdatesApplied,
                                                );
                                              }
                                              return;
                                            }
                                            await currentPocketsNotifier
                                                .saveChanges();
                                            if (context.mounted) {
                                              AppToast.success(
                                                context,
                                                context
                                                    .l10n
                                                    .budgetUpdatedSuccessfully,
                                              );
                                            }
                                          } catch (e) {
                                            // A rejected save is reported
                                            // app-wide; do not repeat it.
                                            if (context.mounted &&
                                                !isReportedPocketsFailure(e)) {
                                              AppToast.error(
                                                context,
                                                ErrorHandler.getUserFriendlyMessage(
                                                  e,
                                                ),
                                              );
                                            }
                                          } finally {
                                            if (context.mounted) {
                                              isSavingChanges.value = false;
                                            }
                                          }
                                        },
                                  prefixIcon: isSavingChanges.value
                                      ? SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            valueColor: AlwaysStoppedAnimation(
                                              colorScheme.primaryForeground,
                                            ),
                                          ),
                                        )
                                      : const Icon(
                                          Icons.check_rounded,
                                          size: 18,
                                        ),
                                  child: Text(context.l10n.save),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PocketsMonthView extends HookConsumerWidget {
  const _PocketsMonthView({
    super.key,
    required this.scopeParams,
    required this.colorScheme,
    required this.isPersonalMode,
    required this.isActiveMonth,
    required this.showSwipeHint,
    this.onDateSelected,
    this.canOpenNextPeriod = false,
  });

  final PocketsScopeParams scopeParams;
  final ColorScheme colorScheme;
  final bool isPersonalMode;
  final bool isActiveMonth;
  final bool showSwipeHint;
  final ValueChanged<DateTime>? onDateSelected;
  final bool canOpenNextPeriod;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pocketsState = ref.watch(pocketsProvider(scopeParams));
    final pocketsNotifier = ref.read(pocketsProvider(scopeParams).notifier);
    final currentTabIndex = ref.watch(mainShellTabIndexProvider);
    final userId = ref.watch(authProvider).uid;
    final prefs = ref.read(sharedPreferencesProvider);
    final announcementKey = 'pockets_persistent_announcement_v1:$userId';
    final announcementOpen = useState(false);
    final announcementDismissed = useState(
      prefs.getBool(announcementKey) ?? false,
    );
    final shouldShowAnnouncement =
        userId.isNotEmpty &&
        isActiveMonth &&
        currentTabIndex == 2 &&
        !pocketsState.isLoading &&
        pocketsState.error == null &&
        pocketsState.features.persistentPockets &&
        !announcementDismissed.value;

    useEffect(() {
      announcementDismissed.value = prefs.getBool(announcementKey) ?? false;
      return null;
    }, [announcementKey]);

    useEffect(() {
      if (!shouldShowAnnouncement || announcementOpen.value) return null;
      var cancelled = false;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (cancelled ||
            !context.mounted ||
            ref.read(mainShellTabIndexProvider) != 2 ||
            ref.read(authProvider).uid != userId ||
            (prefs.getBool(announcementKey) ?? false)) {
          return;
        }
        announcementOpen.value = true;
        await showDialog<void>(
          context: context,
          builder: (_) => const PocketsPersistentAnnouncement(),
        );
        await prefs.setBool(announcementKey, true);
        if (context.mounted && ref.read(authProvider).uid == userId) {
          announcementDismissed.value = true;
          announcementOpen.value = false;
        }
      });
      return () => cancelled = true;
    }, [shouldShowAnnouncement, announcementKey, userId]);

    Future<void> refresh() async {
      await pocketsNotifier.refresh();
    }

    final shouldShowEmptyMonthCta =
        !pocketsState.isLoading &&
        pocketsState.error == null &&
        pocketsState.editing.isEmpty &&
        pocketsState.totalBudget == 0;
    final previousSetup =
        pocketsState.editing.isEmpty && !pocketsState.isLoading
        ? ref.watch(latestPreviousPocketMonthProvider(scopeParams))
        : const AsyncData<DateTime?>(null);
    final showCreateFromTemplate =
        shouldShowEmptyMonthCta &&
        previousSetup.hasValue &&
        previousSetup.valueOrNull == null;

    final hasAutoOpenedAiSuggestions = useState(false);
    final shouldAutoOpenAiSuggestions =
        isActiveMonth &&
        currentTabIndex == 2 &&
        !shouldShowAnnouncement &&
        !announcementOpen.value &&
        !pocketsState.isLoading &&
        pocketsState.error == null &&
        pocketsState.editing.isEmpty &&
        previousSetup.valueOrNull != null;

    useEffect(
      () {
        if (currentTabIndex != 2) {
          hasAutoOpenedAiSuggestions.value = false;
          return null;
        }
        if (!shouldAutoOpenAiSuggestions || hasAutoOpenedAiSuggestions.value) {
          return null;
        }
        var cancelled = false;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (cancelled ||
              !context.mounted ||
              ref.read(mainShellTabIndexProvider) != 2 ||
              ref.read(pocketsProvider(scopeParams)).editing.isNotEmpty) {
            return;
          }
          hasAutoOpenedAiSuggestions.value = true;
          await PocketsAiBudgetIntroSheet.show(
            context: context,
            ref: ref,
            scopeParams: scopeParams,
            currency: scopeParams.currency?.trim().isNotEmpty == true
                ? scopeParams.currency!.trim()
                : pocketsState.currency.trim(),
          );
        });
        return () => cancelled = true;
      },
      [
        shouldAutoOpenAiSuggestions,
        currentTabIndex,
        scopeParams,
        pocketsState.currency,
      ],
    );

    return RefreshIndicator(
      onRefresh: refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: PocketsPlanReviewBanner(
              reviews: pocketsState.reviewMutations,
              prepare: pocketsNotifier.preparePocketReview,
              resolve: (review, reapply, nameAnswers) =>
                  pocketsNotifier.resolvePocketReview(
                    review,
                    reapply: reapply,
                    nameAnswers: nameAnswers,
                  ),
            ),
          ),
          SliverToBoxAdapter(
            child: AnimatedSize(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeInOut,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: showCreateFromTemplate
                    ? Padding(
                        key: ValueKey(
                          'create_template_banner_${scopeParams.periodMonth?.year}_${scopeParams.periodMonth?.month}',
                        ),
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                        child: _CreateFromTemplateBanner(
                          colorScheme: colorScheme,
                          onTap: () {
                            showModalBottomSheet(
                              context: context,
                              isScrollControlled: true,
                              useSafeArea: true,
                              isDismissible: false,
                              enableDrag: true,
                              backgroundColor: colorScheme.surface.withValues(
                                alpha: 0.0,
                              ),
                              builder: (context) =>
                                  CreateBudgetFromTemplateSheet(
                                    scopeParams: scopeParams,
                                  ),
                            );
                          },
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                children: [
                  PocketsGridSection(
                    scopeParams: scopeParams,
                    colorScheme: colorScheme,
                    isPersonalMode: isPersonalMode,
                    isActiveMonth: isActiveMonth,
                    showSwipeHint: showSwipeHint,
                    uncategorizedExpenses: pocketsState.uncategorizedExpenses,
                    onDateSelected: onDateSelected,
                    canOpenNextPeriod: canOpenNextPeriod,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PocketsMonthPlaceholder extends StatelessWidget {
  const _PocketsMonthPlaceholder({super.key, required this.colorScheme});

  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
            child: Skeletonizer(
              effect: ShimmerEffect(
                baseColor: colorScheme.skeletonBase,
                highlightColor: colorScheme.skeletonHighlight,
              ),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 16,
                      runSpacing: 8,
                      children: [
                        Bone.text(words: 2, fontSize: 13),
                        Bone.text(words: 1, fontSize: 12),
                      ],
                    ),
                    SizedBox(height: 12),
                    Bone.text(words: 1, fontSize: 40),
                    SizedBox(height: 16),
                    Bone(height: 48, width: 180),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

String _pocketsMonthSwipeHintDismissedKey(String userId) {
  return 'pockets_month_swipe_hint_dismissed:$userId';
}

class _CreateFromTemplateBanner extends StatelessWidget {
  const _CreateFromTemplateBanner({
    required this.colorScheme,
    required this.onTap,
  });

  final ColorScheme colorScheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colorScheme.cardSurface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.1)),
          boxShadow: [
            BoxShadow(
              color: colorScheme.shadow.withValues(alpha: 0.05),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          children: [
            Text(
              context.l10n.createFromTemplateDesc,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: PrimaryAdaptiveButton(
                onPressed: onTap,
                child: Text(context.l10n.createFromTemplate),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
