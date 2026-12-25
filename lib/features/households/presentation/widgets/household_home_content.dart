import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:skeletonizer/skeletonizer.dart';
import '../providers/household_providers.dart';
import '../providers/selected_household_provider.dart';
import '../pages/household_onboarding_page.dart';

import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';

import 'package:moneko/core/app/app_initialization_provider_v2.dart';
import 'package:moneko/features/home/presentation/state/dashboard_snapshot_models.dart';
import 'package:moneko/features/home/presentation/widgets/customizable_dashboard/dashboard_config.dart';
import 'package:moneko/features/home/presentation/widgets/customizable_dashboard/dashboard_widgets.dart';
import 'package:moneko/features/home/presentation/widgets/customizable_dashboard/dashboard_state.dart';
import 'package:moneko/features/home/presentation/widgets/dashboard_lazy_widgets.dart';

import 'package:moneko/core/l10n/l10n.dart';

import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/households/presentation/widgets/household_dashboard_lazy_widgets.dart';
import 'package:moneko/features/households/presentation/utils/space_failure_text.dart';

/// Household home content that handles loading, empty, and data states
/// Returns Sliver widgets for use in CustomScrollView
class HouseholdHomeContent extends ConsumerStatefulWidget {
  const HouseholdHomeContent({super.key});

  @override
  ConsumerState<HouseholdHomeContent> createState() =>
      _HouseholdHomeContentState();
}

class _HouseholdHomeContentState extends ConsumerState<HouseholdHomeContent> {
  String? _dashboardWarmupKey;

  @override
  void initState() {
    super.initState();
  }

  Future<void> _warmHouseholdDashboard({
    required String userId,
    required Household household,
    required String selectedCurrency,
    required List<String>? selectedCurrencies,
    required List<DashboardWidgetConfig> configs,
    required DateTime referenceNow,
    required int financialMonthStartDay,
    required HomePeriodDateRange selectedPeriod,
  }) async {
    if (!mounted) return;

    final visibleConfigs = configs.where((config) => config.isVisible).toList();

    final calendarQueries = <DashboardScopeQuery>{};
    var needsRecurring = false;
    var needsMembers = false;
    var needsBudgets = false;

    for (final config in visibleConfigs) {
      final range = selectedPeriod;

      switch (config.type) {
        case DashboardWidgetType.householdBudgetOverview:
          needsRecurring = true;
          needsMembers = true;
          needsBudgets = true;
          calendarQueries.add(
            DashboardScopeQuery(
              userId: userId,
              householdId: household.id,
              selectedCurrency: selectedCurrency,
              selectedCurrencies: selectedCurrencies,
              startDate: range['from'],
              endDate: range['to'],
            ),
          );
          break;
        case DashboardWidgetType.householdFairness:
          needsRecurring = true;
          needsMembers = true;
          calendarQueries.add(
            DashboardScopeQuery(
              userId: userId,
              householdId: household.id,
              selectedCurrency: selectedCurrency,
              selectedCurrencies: selectedCurrencies,
              startDate: range['from'],
              endDate: range['to'],
            ),
          );
          break;
        case DashboardWidgetType.householdSettlement:
          needsMembers = true;
          break;
        case DashboardWidgetType.householdMemberSpending:
          needsRecurring = true;
          needsMembers = true;
          calendarQueries.add(
            DashboardScopeQuery(
              userId: userId,
              householdId: household.id,
              selectedCurrency: selectedCurrency,
              selectedCurrencies: selectedCurrencies,
              startDate: range['from'],
              endDate: range['to'],
            ),
          );
          break;
        case DashboardWidgetType.householdSpendingBreakdownChart:
        case DashboardWidgetType.householdWhereTheMoneyWent:
          needsRecurring = true;
          calendarQueries.add(
            DashboardScopeQuery(
              userId: userId,
              householdId: household.id,
              selectedCurrency: selectedCurrency,
              selectedCurrencies: selectedCurrencies,
              startDate: range['from'],
              endDate: range['to'],
            ),
          );
          break;
        case DashboardWidgetType.householdFinancialCalendar:
          needsRecurring = true;
          break;
        default:
          break;
      }
    }

    final warmupTasks = <Future<void>>[];
    if (needsRecurring) {
      final recurringProvider = recurringTransactionsProvider(household.id);
      final recurringState = ref.read(recurringProvider);
      if (!recurringState.hasLoadedOnce) {
        warmupTasks.add(() async {
          try {
            await ref
                .read(recurringProvider.notifier)
                .loadRecurringTransactions(userId);
            if (!mounted) return;
          } catch (error) {}
        }());
      }
    }

    if (needsMembers) {
      ref.read(householdMembersProvider(household.id));
    }
    if (needsBudgets) {
      ref.read(householdBudgetsProvider(household.id));
    }

    for (final query in calendarQueries) {
      warmupTasks.add(() async {
        try {
          if (!mounted) return;
          await ref.read(dashboardCalendarTransactionsProvider(query).future);
          if (!mounted) return;
        } catch (error) {}
      }());
    }

    await Future.wait(warmupTasks);
  }

  String _buildDashboardWarmupKey({
    required String householdId,
    required String selectedCurrency,
    required DateTime referenceNow,
    required List<DashboardWidgetConfig> configs,
  }) {
    final visibleConfigs = configs
        .where((config) => config.isVisible)
        .map((config) => [
              config.id,
              config.type.name,
              config.dateRange.name,
              config.viewMode.name,
              config.customStartDate?.toIso8601String() ?? '',
              config.customEndDate?.toIso8601String() ?? '',
            ].join(':'))
        .toList()
      ..sort();

    final referenceDay =
        '${referenceNow.year}-${referenceNow.month}-${referenceNow.day}';
    return '$householdId|$selectedCurrency|day:$referenceDay|${visibleConfigs.join('|')}';
  }

  void _scheduleDashboardWarmup({
    required String warmupKey,
    required String userId,
    required Household household,
    required String selectedCurrency,
    required List<String>? selectedCurrencies,
    required List<DashboardWidgetConfig> configs,
    required DateTime referenceNow,
    required int financialMonthStartDay,
    required HomePeriodDateRange selectedPeriod,
  }) {
    if (_dashboardWarmupKey == warmupKey) return;

    _dashboardWarmupKey = warmupKey;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_dashboardWarmupKey != warmupKey) return;

      unawaited(_warmHouseholdDashboard(
        userId: userId,
        household: household,
        selectedCurrency: selectedCurrency,
        selectedCurrencies: selectedCurrencies,
        configs: configs,
        referenceNow: referenceNow,
        financialMonthStartDay: financialMonthStartDay,
        selectedPeriod: selectedPeriod,
      ));
    });
  }

  @override
  Widget build(BuildContext context) {
    final ref = this.ref;
    final colorScheme = Theme.of(context).colorScheme;
    final userId = ref.watch(currentUserIdProvider);
    final dashboardRefreshSignal = ref.read(dashboardRefreshSignalProvider);

    if (userId == null) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: _buildErrorState(
          colorScheme,
          context.l10n.userNotLoggedIn,
          context.l10n.pleaseSignInToAccessHouseholdFeatures,
        ),
      );
    }

    final householdsAsync = ref.watch(userHouseholdsProvider(userId));

    return householdsAsync.when(
      loading: () => SliverFillRemaining(
        hasScrollBody: false,
        child: _buildLoadingState(colorScheme),
      ),
      error: (error, stack) => SliverFillRemaining(
        hasScrollBody: false,
        child: _buildErrorState(
          colorScheme,
          context.l10n.errorLoadingHouseholds,
          spaceFailureText(
            context.l10n,
            error,
            context.l10n.errorSomethingWentWrong,
          ),
        ),
      ),
      data: (households) {
        if (households.isEmpty) {
          // Show onboarding when user has no households
          // Use SliverToBoxAdapter with LayoutBuilder to provide proper sizing
          return SliverToBoxAdapter(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SizedBox(
                  height: MediaQuery.of(context).size.height -
                      200, // Account for app bar
                  child: const HouseholdOnboardingPage(),
                );
              },
            ),
          );
        } else {
          // NOTE: Selected household is initialized by app_initialization_provider
          // Just watch the state here - no need to re-initialize
          final selectedState = ref.watch(selectedHouseholdProvider);

          // Determine which household to show
          final selectedId =
              selectedState.householdId ?? selectedState.household?.id;
          Household? household;
          if (selectedId != null && !isOptimisticHouseholdId(selectedId)) {
            for (final candidate in households) {
              if (candidate.id == selectedId) {
                household = candidate;
                break;
              }
            }
          }
          if (household == null) {
            return const SliverToBoxAdapter(child: SizedBox.shrink());
          }
          final resolvedHousehold = household;

          // Filters
          final selectedCurrencyFilter = ref.watch(
            homeFilterProvider.select((state) => state.selectedCurrency),
          );
          final selectedCurrencies = ref.watch(
            homeFilterProvider.select(
              (state) => state.normalizedSelectedCurrencies,
            ),
          );
          final initUserContact = ref.watch(
              appInitializationV2Provider.select((state) => state.data?.user));
          final rawCurrency = (selectedCurrencyFilter?.trim().isNotEmpty == true
                  ? selectedCurrencyFilter!.trim()
                  : (initUserContact?.preferredCurrency?.trim().isNotEmpty ==
                          true
                      ? initUserContact!.preferredCurrency!.trim()
                      : resolvedHousehold.currency))
              .toUpperCase();
          final selectedCurrency = rawCurrency;
          final timezoneOffsetMinutes = resolveUserTimezoneOffsetMinutes(
              ref.watch(appPreferredTimezoneProvider));
          final userNow = userNowFromOffsetMinutes(timezoneOffsetMinutes);
          final financialMonthStartDay =
              ref.watch(financialMonthStartDayProvider);
          final selectedPeriod = ref.watch(homePeriodDateRangeProvider(userId));

          // Data providers with date filtering
          // Note: Individual widgets inside DraggableDashboardList will fetch their own data
          // based on their specific date range configuration.

          final dashboardAsync =
              ref.watch(householdDashboardProvider(resolvedHousehold.id));

          return dashboardAsync.when(
            loading: () =>
                SliverToBoxAdapter(child: _buildLoadingState(colorScheme)),
            error: (e, st) => SliverToBoxAdapter(
              child: _buildErrorState(
                colorScheme,
                context.l10n.errorLoadingHouseholds,
                spaceFailureText(
                  context.l10n,
                  e,
                  context.l10n.errorSomethingWentWrong,
                ),
              ),
            ),
            data: (configs) {
              final hasVisibleBudgetOverview = configs.any(
                (config) =>
                    config.isVisible &&
                    config.type == DashboardWidgetType.householdBudgetOverview,
              );
              final warmupKey = _buildDashboardWarmupKey(
                householdId: resolvedHousehold.id,
                selectedCurrency:
                    '$selectedCurrency|${selectedCurrencies?.join(',') ?? '<none>'}|fmsd:$financialMonthStartDay|period:${selectedPeriod.start}:${selectedPeriod.end}|refresh:$dashboardRefreshSignal',
                referenceNow: userNow,
                configs: configs,
              );
              _scheduleDashboardWarmup(
                warmupKey: warmupKey,
                userId: userId,
                household: resolvedHousehold,
                selectedCurrency: selectedCurrency,
                selectedCurrencies: selectedCurrencies,
                configs: configs,
                referenceNow: userNow,
                financialMonthStartDay: financialMonthStartDay,
                selectedPeriod: selectedPeriod,
              );

              return DraggableDashboardList(
                configs: configs,
                fixedSection: const LazyDashboardBudgetCompanionCard(),
                fixedSectionAfter: DashboardWidgetType.householdSettlement,
                onReorder: (oldIndex, newIndex) {
                  ref
                      .read(householdDashboardProvider(resolvedHousehold.id)
                          .notifier)
                      .reorder(oldIndex, newIndex);
                },
                onToggleVisibility: (id) {
                  ref
                      .read(householdDashboardProvider(resolvedHousehold.id)
                          .notifier)
                      .toggleVisibility(id);
                },
                onUpdateConfig: (id, {dateRange, viewMode, start, end}) {
                  ref
                      .read(householdDashboardProvider(resolvedHousehold.id)
                          .notifier)
                      .updateConfig(id,
                          dateRange: dateRange,
                          viewMode: viewMode,
                          start: start,
                          end: end);
                },
                widgetBuilders: {
                  DashboardWidgetType.householdFinancialCalendar: (context,
                          config) =>
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: LazyHouseholdFinancialCalendarCard(
                          household: resolvedHousehold,
                          config: config,
                          selectedCurrency: selectedCurrency,
                        ),
                      ),
                  DashboardWidgetType.householdBudgetOverview: (context,
                          config) =>
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: LazyHouseholdBudgetOverviewCard(
                          household: resolvedHousehold,
                          config: config,
                          selectedCurrency: selectedCurrency,
                          referenceNow: userNow,
                        ),
                      ),
                  DashboardWidgetType.householdFairness: (context, config) =>
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: LazyHouseholdFairnessCard(
                          household: resolvedHousehold,
                          config: config,
                          selectedCurrency: selectedCurrency,
                          referenceNow: userNow,
                          includeBudgetsInSummary: hasVisibleBudgetOverview,
                        ),
                      ),
                  DashboardWidgetType.householdSettlement: (context, config) =>
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: LazyHouseholdSettlementCard(
                          household: resolvedHousehold,
                          config: config,
                          selectedCurrency: selectedCurrency,
                        ),
                      ),
                  DashboardWidgetType.householdMemberSpending: (context,
                          config) =>
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: LazyHouseholdMemberSpendingCard(
                          household: resolvedHousehold,
                          config: config,
                          selectedCurrency: selectedCurrency,
                          referenceNow: userNow,
                          includeBudgetsInSummary: hasVisibleBudgetOverview,
                        ),
                      ),
                  DashboardWidgetType.householdRecentTransactions: (context,
                          config) =>
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: LazyHouseholdRecentTransactionsCard(
                          household: resolvedHousehold,
                          selectedCurrency: selectedCurrency,
                        ),
                      ),
                  DashboardWidgetType.householdUpcomingTransactions: (context,
                          config) =>
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: LazyHouseholdUpcomingTransactionsCard(
                          household: resolvedHousehold,
                          selectedCurrency: selectedCurrency,
                        ),
                      ),
                  DashboardWidgetType.householdSpendingBreakdownChart: (context,
                          config) =>
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: LazyHouseholdSpendingBreakdownChartCard(
                          household: resolvedHousehold,
                          config: config,
                          selectedCurrency: selectedCurrency,
                          referenceNow: userNow,
                        ),
                      ),
                  DashboardWidgetType.householdWhereTheMoneyWent: (context,
                          config) =>
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: LazyHouseholdWhereTheMoneyWentCard(
                          household: resolvedHousehold,
                          config: config,
                          selectedCurrency: selectedCurrency,
                          referenceNow: userNow,
                        ),
                      ),
                },
              );
            },
          );
        }
      },
    );
  }

  /// Full-page loading state with skeleton
  Widget _buildLoadingState(ColorScheme colorScheme) {
    return Skeletonizer(
      effect: ShimmerEffect(
        baseColor: colorScheme.skeletonBase,
        highlightColor: colorScheme.skeletonHighlight,
      ),
      child: Container(
        color: colorScheme.appBackground,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            // Simulated header card
            Card(
              color: colorScheme.cardSurface,
              child: ListTile(
                leading: const CircleAvatar(),
                title: Text(context.l10n.householdNamePlaceholder),
                subtitle: const Text('Summary placeholder'),
              ),
            ),
            const SizedBox(height: 16),
            // A few card placeholders that roughly match the dashboard layout
            Card(
              color: colorScheme.cardSurface,
              child: const Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Card title placeholder'),
                    SizedBox(height: 8),
                    Text('Primary value placeholder'),
                    SizedBox(height: 4),
                    Text('Secondary text placeholder'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              color: colorScheme.cardSurface,
              child: const Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Card title placeholder'),
                    SizedBox(height: 8),
                    Text('Primary value placeholder'),
                    SizedBox(height: 4),
                    Text('Secondary text placeholder'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              color: colorScheme.cardSurface,
              child: const Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Card title placeholder'),
                    SizedBox(height: 8),
                    Text('Primary value placeholder'),
                    SizedBox(height: 4),
                    Text('Secondary text placeholder'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              color: colorScheme.cardSurface,
              child: const Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Card title placeholder'),
                    SizedBox(height: 8),
                    Text('Primary value placeholder'),
                    SizedBox(height: 4),
                    Text('Secondary text placeholder'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              color: colorScheme.cardSurface,
              child: const Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Card title placeholder'),
                    SizedBox(height: 8),
                    Text('Primary value placeholder'),
                    SizedBox(height: 4),
                    Text('Secondary text placeholder'),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Error state with retry option
  Widget _buildErrorState(
    ColorScheme colorScheme,
    String title,
    String message,
  ) {
    return Container(
      color: colorScheme.appBackground,
      padding: const EdgeInsets.all(32),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 100,
              height: 100,
              decoration: BoxDecoration(
                color: colorScheme.destructive.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.error_outline,
                size: 50,
                color: colorScheme.destructive,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              title,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: colorScheme.foreground,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              style: TextStyle(
                fontSize: 15,
                color: colorScheme.mutedForeground,
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
