import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/home/presentation/state/budget_companion_provider.dart';
import 'package:moneko/features/home/presentation/utils/budget_companion_style.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/core/preview/preview_data.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart'
    show supabaseClientProvider;
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/shared/widgets/date_period_selector.dart';

final homePeriodVisiblePeriodsProvider = StateProvider<List<DateTime>>(
  (ref) => const [],
);

class HomePeriodSelector extends ConsumerStatefulWidget {
  const HomePeriodSelector({super.key, required this.isActive});

  final bool isActive;

  @override
  ConsumerState<HomePeriodSelector> createState() => _HomePeriodSelectorState();
}

class _HomePeriodSelectorState extends ConsumerState<HomePeriodSelector> {
  int _ringAnimationRevision = 0;

  @override
  void didUpdateWidget(covariant HomePeriodSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) {
      _ringAnimationRevision++;
    }
  }

  @override
  Widget build(BuildContext context) {
    final authenticatedUserId = ref.watch(
      authProvider.select((user) => user.uid),
    );
    final previewMode = ref.watch(previewModeProvider);
    final userId = previewMode.isActive
        ? PreviewMockData.contact.userId ?? 'preview-user'
        : authenticatedUserId;
    if (userId.isEmpty) return const SizedBox.shrink();
    final state = ref.watch(homePeriodSelectionProvider(userId));
    final now = ref.watch(homePeriodNowProvider);
    final financialStartDay = ref.watch(
      homePeriodFinancialMonthStartDayProvider,
    );
    final accountCreatedAt = previewMode.isActive
        ? null
        : DateTime.tryParse(
            ref.read(supabaseClientProvider).auth.currentUser?.createdAt ?? '',
          )?.toLocal();
    final previewCurrentCycle = financialCycleStartForDate(
      now,
      startDay: financialStartDay,
    );
    final previewFirstCycle = addFinancialCycles(
      previewCurrentCycle,
      -5,
      startDay: financialStartDay,
    );
    final previewFutureCycle = addFinancialCycles(
      previewCurrentCycle,
      1,
      startDay: financialStartDay,
    );
    final visiblePeriods = ref.watch(homePeriodVisiblePeriodsProvider);
    final transactionRefresh = ref.watch(transactionsFeedRefreshSignalProvider);
    final dashboardRefresh = ref.watch(dashboardRefreshSignalProvider);
    final periodsToLoad = visiblePeriods.isEmpty
        ? homePeriodItems(
            mode: state.mode,
            selectedDate: now,
            now: now,
            financialMonthStartDay: financialStartDay,
          )
        : visiblePeriods;
    final statusByPeriod = <DateTime, DatePeriodRingStatus>{};
    final unknownStatus = homeBudgetRingUnknownStatus(
      Theme.of(context).colorScheme,
    );

    if (state.mode == HomePeriodMode.monthly) {
      for (final period in periodsToLoad) {
        if (!isHomePeriodSelectable(
          period,
          mode: HomePeriodMode.monthly,
          now: now,
          financialMonthStartDay: financialStartDay,
        )) {
          continue;
        }
        statusByPeriod[period] = watchHomePeriodRingStatus(
          ref,
          Theme.of(context).colorScheme,
          period,
        );
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
      child: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 240),
        child: DatePeriodSelector(
          key: ValueKey(state.mode),
          mode: state.mode,
          selectedDate: state.selectedDate,
          now: now,
          financialMonthStartDay: financialStartDay,
          statusForPeriod: state.mode == HomePeriodMode.monthly
              ? (period) => statusByPeriod[period] ?? unknownStatus
              : null,
          minimumAvailableDate: previewMode.isActive
              ? previewFirstCycle
              : accountCreatedAt,
          // Use financial-cycle boundaries rather than calendar-day offsets.
          // Otherwise, a future cycle beginning after today's day-of-month is
          // incorrectly marked unavailable for users with custom cycle starts.
          maximumAvailableDate: previewMode.isActive
              ? financialCycleForMonth(
                  previewFutureCycle,
                  startDay: financialStartDay,
                ).end
              : null,
          // Recreate the ring animation when a local transaction mutation changes
          // a visible pocket's spending total, even while Overview remains active.
          ringAnimationRevision: Object.hash(
            _ringAnimationRevision,
            transactionRefresh,
            dashboardRefresh,
          ),
          onVisiblePeriodsChanged: (periods) {
            ref.read(homePeriodVisiblePeriodsProvider.notifier).state = periods;
          },
          onDateSelected: (date) {
            HapticFeedback.selectionClick();
            ref.read(homePeriodSelectionProvider(userId).notifier).select(date);
          },
        ),
      ),
    );
  }
}

/// Budget ring of the monthly [period], read from what the month's Pockets
/// show. Rebuilds the watching widget when that changes.
DatePeriodRingStatus watchHomePeriodRingStatus(
  WidgetRef ref,
  ColorScheme colors,
  DateTime period,
) {
  final financialStartDay = ref.watch(homePeriodFinancialMonthStartDayProvider);
  if (ref.watch(previewModeProvider).isActive) {
    return homeBudgetRingStatus(
      colors,
      PreviewMockData.dashboardBudgetProgressForPeriod(
        period,
        currentPeriod: financialCycleStartForDate(
          ref.watch(homePeriodNowProvider),
          startDay: financialStartDay,
        ),
      ),
    );
  }
  final scope = ref.watch(householdScopeProvider);
  final scopeType = switch (scope.activeAccountType) {
    ActiveWalletType.personal => PocketsScopeType.personal,
    ActiveWalletType.portfolio => PocketsScopeType.portfolio,
    ActiveWalletType.household => PocketsScopeType.household,
  };
  final pockets = ref.watch(
    pocketsProvider(
      buildHomePeriodPocketsScopeParams(
        scopeType: scopeType,
        householdId: scopeType == PocketsScopeType.personal
            ? null
            : scope.activeAccountHouseholdId,
        period: period,
        currency: ref.watch(selectedHomeCurrencyCodeProvider),
        selectedCurrencies: ref
            .watch(homeFilterProvider)
            .normalizedSelectedCurrencies,
        financialMonthStartDay: financialStartDay,
        includeUpcomingRecurring: ref.watch(
          includeUpcomingRecurringInPocketsProvider,
        ),
        // The resolved Home currency remains authoritative after hydration. Pocket
        // ring preloads must not fall back to a different historical currency.
        isBootstrapCurrency: false,
      ),
    ),
  );
  final query = ref.watch(budgetCompanionRequestProvider)?.query;
  final cycle = financialCycleForMonth(period, startDay: financialStartDay);
  return homeBudgetRingStatusForPockets(
    colors,
    pockets,
    spentUntilToday: query == null
        ? const AsyncData(null)
        : ref.watch(
            homeSpentUntilTodayProvider(
              query.copyWith(startDate: cycle.start, endDate: cycle.end),
            ),
          ),
  );
}

DatePeriodRingStatus homeBudgetRingStatus(ColorScheme colors, double value) {
  final progress = value.clamp(0.0, 1.0);
  final reaction = budgetCompanionReactionForProgress(value);
  return DatePeriodRingStatus(
    progress: progress,
    color: reaction.accent(colors),
    textColor: reaction.foreground(colors),
    percentage: (progress * 100).round(),
  );
}

/// Ring of one month. A month without a trustworthy read (loading or failed)
/// is unknown, never 0 %; a month read before keeps its ratio while it
/// refreshes. The running month shows the header's spending, up to today.
DatePeriodRingStatus homeBudgetRingStatusForPockets(
  ColorScheme colors,
  PocketsState pockets, {
  AsyncValue<double?> spentUntilToday = const AsyncData(null),
}) {
  if (!pockets.hasDisplayData ||
      (spentUntilToday.isLoading && !spentUntilToday.hasValue)) {
    return homeBudgetRingUnknownStatus(colors);
  }
  final spent = spentUntilToday.valueOrNull ?? pockets.totalSpent;
  final ratio = pockets.totalBudget <= 0 ? 0.0 : spent / pockets.totalBudget;
  return homeBudgetRingStatus(colors, ratio);
}

/// A month whose budget progress is not known: a neutral empty ring without a
/// percentage, in the same space as a known ring.
DatePeriodRingStatus homeBudgetRingUnknownStatus(ColorScheme colors) {
  return DatePeriodRingStatus(
    progress: 0,
    color: colors.outline.withValues(alpha: 0.48),
    isUnknown: true,
  );
}

PocketsScopeParams buildHomePeriodPocketsScopeParams({
  required PocketsScopeType scopeType,
  required String? householdId,
  required DateTime period,
  required String? currency,
  required List<String>? selectedCurrencies,
  required int financialMonthStartDay,
  required bool includeUpcomingRecurring,
  required bool isBootstrapCurrency,
}) {
  return PocketsScopeParams(
    scope: scopeType,
    householdId: householdId,
    periodMonth: period,
    currency: currency,
    selectedCurrencies: selectedCurrencies,
    financialMonthStartDay: financialMonthStartDay,
    isBootstrapCurrency: isBootstrapCurrency,
    includeUpcomingRecurring: includeUpcomingRecurring,
  );
}
