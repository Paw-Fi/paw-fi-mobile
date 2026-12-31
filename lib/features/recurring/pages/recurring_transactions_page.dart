import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moneko/features/recurring/presentation/widgets/confirm_recurring_occurrence_sheet.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/core.dart';
import 'package:moneko/core/theme/widget_text_styles.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_page_command_provider.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_suggestions_provider.dart';
import 'package:moneko/features/recurring/presentation/widgets/recurring_series_group_sliver.dart';
import 'package:moneko/features/recurring/presentation/widgets/recurring_monthly_breakdown_sheet.dart';
import 'package:moneko/features/recurring/presentation/widgets/recurring_suggestion_cards.dart';
import 'package:moneko/features/recurring/presentation/widgets/recurring_transaction_card.dart';
import 'package:moneko/features/recurring/presentation/widgets/add_recurring_sheet.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/domain/models/recurring_suggestion.dart';
import 'package:moneko/features/recurring/domain/recurring_classification.dart';
import 'package:moneko/features/recurring/domain/recurring_month_summary.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/home/presentation/widgets/multi_currency_total_breakdown_sheet.dart';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';
import 'package:moneko/shared/widgets/moneko_pill_tabs.dart';
import 'package:moneko/shared/widgets/spotlight/spotlight_controller.dart';
import 'package:moneko/shared/widgets/spotlight/spotlight_step.dart';
import 'package:moneko/shared/widgets/blocking_processing_dialog.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/features/recurring/presentation/recurring_space_l10n.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/preview/preview_data.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/number_format_utils.dart';

import 'package:moneko/shared/widgets/status_bar_overlay_region.dart';
import 'package:moneko/shared/widgets/atmospheric_header_lines.dart';
import 'package:moneko/shared/widgets/async_data_skeleton.dart';

/// Recurring page with one tab per [RecurringClassification]: all items,
/// bills and subscriptions, income, and reminders.
class RecurringTransactionsPage extends ConsumerStatefulWidget {
  const RecurringTransactionsPage({super.key});

  @override
  ConsumerState<RecurringTransactionsPage> createState() =>
      _RecurringTransactionsPageState();
}

class _RecurringTransactionsPageState
    extends ConsumerState<RecurringTransactionsPage> {
  final GlobalKey _recurringTabBarSpotlightKey = GlobalKey();
  late final PageController _pageController;
  late SpotlightTourController _recurringTourController;
  Locale? _recurringTourLocale;
  bool _didInitRecurringTour = false;

  /// The page cursor already loaded for a view with no loaded items, so a
  /// failed request is not retried on every rebuild.
  Object? _autoLoadedCursor;

  /// Force refresh (used by pull-to-refresh)
  Future<void> _refresh(RecurringSeriesPageQuery query) async {
    unawaited(
      ref
          .read(recurringSuggestionsProvider(_suggestionScope(query)).notifier)
          .refresh(),
    );
    final pushQuery = _pushQuery(
      ref.read(recurringPushVisitProvider),
      query.scope,
    );
    await Future.wait([
      ref.read(recurringSeriesPageProvider(query).notifier).refresh(),
      if (pushQuery != null)
        ref.read(recurringSeriesPageProvider(pushQuery).notifier).refresh(),
    ]);
  }

  RecurringSuggestionScope _suggestionScope(RecurringSeriesPageQuery query) =>
      (userId: query.scope.userId, householdId: query.scope.householdId);

  /// Every series in the currencies of the push that opened this list, or null
  /// when none did.
  RecurringSeriesPageQuery? _pushQuery(
    RecurringPushVisit? visit,
    RecurringReadScope scope,
  ) => visit == null || visit.householdId != scope.householdId
      ? null
      : RecurringSeriesPageQuery.all(
          scope: RecurringReadScope(
            userId: scope.userId,
            householdId: scope.householdId,
            currencies: visit.currencies,
          ),
        );

  void _selectRecurringTab(int index) {
    if (index == ref.read(selectedRecurringTabProvider)) return;
    ref.read(selectedRecurringTabProvider.notifier).state = index;
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeInOut,
    );
  }

  @override
  void initState() {
    super.initState();
    _pageController = PageController(
      initialPage: ref.read(selectedRecurringTabProvider),
    );
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final locale = Localizations.localeOf(context);
    if (_didInitRecurringTour && _recurringTourLocale == locale) return;

    _recurringTourController = SpotlightTourController(
      tourId: 'recurring_transactions_v1',
      steps: [
        SpotlightStep(
          id: 'recurring_tab_bar',
          targetKey: _recurringTabBarSpotlightKey,
          title: context.l10n.recurringTourTabsTitle,
          description: context.l10n.recurringTourTabsDescriptionClassified,
          placement: SpotlightPlacement.bottom,
          padding: 6,
          borderRadius: 24,
        ),
      ],
    );
    _recurringTourLocale = locale;
    _didInitRecurringTour = true;
  }

  Future<void> _startRecurringTourIfNeeded(int currentTabIndex) async {
    if (!_didInitRecurringTour || currentTabIndex != 1) return;
    if (supabase.auth.currentUser == null) return;

    await _recurringTourController.start(context);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final user = supabase.auth.currentUser;
    final currentTabIndex = ref.watch(mainShellTabIndexProvider);
    final selectedRecurringTab = ref.watch(selectedRecurringTabProvider);
    final preview = ref.watch(previewModeProvider);
    final rateTable =
        ref.watch(currencyRateTableProvider).valueOrNull ??
        const CurrencyRateTable(
          baseCurrency: 'USD',
          rates: CurrencyRates.rates,
        );

    // Use householdScopeProvider to properly handle portfolio households
    // Portfolio households (is_portfolio=true) are treated as personal, not household
    final householdScope = ref.watch(householdScopeProvider);
    final String? householdId = switch (householdScope.activeAccountType) {
      ActiveWalletType.personal => null,
      ActiveWalletType.portfolio => householdScope.activeAccountHouseholdId,
      ActiveWalletType.household => householdScope.selectedHouseholdId,
    };

    final command = ref.watch(recurringPageCommandProvider);
    if (command != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || ref.read(recurringPageCommandProvider) != command) {
          return;
        }
        _handleRecurringCommand(command);
      });
    }

    final filterState = ref.watch(homeFilterProvider);
    final selectedCurrency = filterState.selectedCurrency?.toUpperCase();
    final selectedCurrencies = filterState.normalizedSelectedCurrencies;
    final preferredTimezone = ref.watch(appPreferredTimezoneProvider);
    final userNow = effectiveNow(preferredTimezone: preferredTimezone);
    final effectiveCurrencies = selectedCurrencies?.isNotEmpty == true
        ? selectedCurrencies!
        : <String>[selectedCurrency ?? 'USD'];
    final readScope = RecurringReadScope(
      userId: user?.id ?? PreviewMockData.contact.userId ?? 'preview-user',
      householdId: householdId,
      currencies: effectiveCurrencies,
    );
    final seriesQuery = RecurringSeriesPageQuery(scope: readScope);
    final AsyncValue<RecurringSeriesListState> listState = preview.isActive
        ? AsyncData(
            RecurringSeriesListState(
              items: PreviewMockData.recurringTransactions
                  .map(
                    (transaction) => RecurringSeriesSummary(
                      transaction: transaction,
                      nextOccurrenceDate: transaction.getNextOccurrence(
                        userNow,
                      ),
                      latestActionableOccurrenceDate: null,
                    ),
                  )
                  .toList(growable: false),
              hasMore: false,
              nextCursor: null,
            ),
          )
        : user == null
        ? const AsyncLoading()
        : ref.watch(recurringSeriesPageProvider(seriesQuery));
    final pushQuery = _pushQuery(
      ref.watch(recurringPushVisitProvider),
      readScope,
    );
    final pushState = pushQuery == null || preview.isActive || user == null
        ? null
        : ref.watch(recurringSeriesPageProvider(pushQuery));
    final isPushUnread = pushState != null && !pushState.hasValue;
    final isListEmpty = listState.valueOrNull?.items.isEmpty;
    // An empty list is not empty before the payments of the push are known.
    final recurringState = isPushUnread && isListEmpty == true
        ? pushState
        : listState;
    final lacksPushPayments =
        isPushUnread && pushState.hasError && isListEmpty == false;
    final isRefreshing =
        recurringState.valueOrNull?.isRefreshing == true ||
        pushState?.isLoading == true ||
        pushState?.valueOrNull?.isRefreshing == true;
    final listedIds = {
      for (final item in listState.valueOrNull?.items ?? const [])
        item.transaction.id,
    };
    final unlisted = <RecurringSeriesSummary>[
      for (final item in pushState?.valueOrNull?.items ?? const [])
        if (!listedIds.contains(item.transaction.id)) item,
    ];
    final due = {
      for (final item in _grouped([
        for (final item in unlisted) item.beforeEdit ?? item,
      ], userNow).needsAttention)
        item.transaction.id,
    };
    final pushPayments = [
      for (final item in unlisted)
        if (due.contains(item.transaction.id)) item,
    ];
    if (!preview.isActive && user != null) {
      // Read together with the series, not after them.
      ref.listen(
        recurringSuggestionsProvider(_suggestionScope(seriesQuery)),
        (_, _) {},
      );
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _startRecurringTourIfNeeded(currentTabIndex);
    });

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
            Column(
              children: [
                Padding(
                  key: _recurringTabBarSpotlightKey,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  // Scrolls edge to edge so a tab that does not fit stays
                  // partly visible as a hint.
                  child: MonekoPillTabs(
                    labels: [
                      for (final classification
                          in RecurringClassification.values)
                        _classificationLabel(classification),
                    ],
                    selectedIndex: selectedRecurringTab,
                    onSelected: _selectRecurringTab,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    semanticLabel: context.l10n.recurringItemType,
                  ),
                ),
                AsyncRefreshStrip(isRefreshing: isRefreshing),
                AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeInOut,
                  child: lacksPushPayments
                      ? _buildIncompleteHint(colorScheme, pushQuery!)
                      : const SizedBox(width: double.infinity),
                ),
                Expanded(
                  child: PageView(
                    controller: _pageController,
                    onPageChanged: (index) {
                      ref.read(selectedRecurringTabProvider.notifier).state =
                          index;
                    },
                    children: [
                      for (final classification
                          in RecurringClassification.values)
                        _buildRecurringTabView(
                          colorScheme: colorScheme,
                          slivers: _buildClassificationSlivers(
                            classification,
                            recurringState,
                            pushPayments,
                            colorScheme,
                            selectedCurrency,
                            selectedCurrencies,
                            householdId,
                            seriesQuery,
                            userNow,
                            rateTable,
                          ),
                          seriesQuery: seriesQuery,
                          isLoading:
                              recurringState.isLoading ||
                              _waitsForNextPage(
                                classification,
                                recurringState.valueOrNull,
                                pushPayments,
                                selectedCurrency,
                                selectedCurrencies,
                              ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleRecurringCommand(RecurringPageCommand command) async {
    final recurringId = command.recurringId;
    if (recurringId == null) {
      // A guest in the preview has these lists too.
      ref.read(recurringPageCommandProvider.notifier).state = null;
      _selectRecurringTab(command.classification.index);
      return;
    }
    final user = supabase.auth.currentUser;
    if (user == null) {
      return;
    }

    ref.read(recurringPageCommandProvider.notifier).state = null;
    final occurrenceDate = command.scheduledOccurrenceDate;
    if (occurrenceDate != null) {
      unawaited(
        showConfirmRecurringOccurrenceSheetById(
          context: context,
          userId: user.id,
          recurringId: recurringId,
          scheduledOccurrenceDate: occurrenceDate,
        ),
      );
    } else {
      unawaited(
        showLazyRecurringSheetById(
          context,
          userId: user.id,
          recurringId: recurringId,
          recurringType: command.recurringType,
        ),
      );
    }
  }

  Widget _buildRecurringTabView({
    required ColorScheme colorScheme,
    required List<Widget> slivers,
    required RecurringSeriesPageQuery seriesQuery,
    required bool isLoading,
  }) {
    return RefreshIndicator(
      onRefresh: () => _refresh(seriesQuery),
      child: Skeletonizer(
        enabled: isLoading,
        effect: ShimmerEffect(
          baseColor: colorScheme.skeletonBase,
          highlightColor: colorScheme.skeletonHighlight,
        ),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: slivers,
        ),
      ),
    );
  }

  String _classificationLabel(RecurringClassification classification) {
    final l10n = context.l10n;
    return switch (classification) {
      RecurringClassification.all => l10n.all,
      RecurringClassification.bills => l10n.recurringBillsAndSubscriptions,
      RecurringClassification.income => l10n.income,
      RecurringClassification.reminders => l10n.recurringReminders,
    };
  }

  List<RecurringSeriesSummary> _classified(
    RecurringClassification classification,
    List<RecurringSeriesSummary> items,
    String? selectedCurrency,
    List<String>? selectedCurrencies,
  ) {
    final currencySet =
        _normalizedCurrencySet(selectedCurrencies) ??
        _normalizedCurrencySet(
          selectedCurrency == null ? null : <String>[selectedCurrency],
        );
    return items
        .where(
          (item) =>
              classification.includes(item.transaction) &&
              (currencySet == null ||
                  currencySet.contains(
                    item.transaction.currency.toUpperCase(),
                  )),
        )
        .toList(growable: false);
  }

  /// Pages mix every kind, so a view with nothing loaded keeps loading while
  /// more pages exist, until its request for the current page has failed.
  bool _waitsForNextPage(
    RecurringClassification classification,
    RecurringSeriesListState? state,
    List<RecurringSeriesSummary> pushPayments,
    String? selectedCurrency,
    List<String>? selectedCurrencies,
  ) =>
      state != null &&
      state.hasMore &&
      (state.isLoadingMore ||
          !identical(_autoLoadedCursor, state.nextCursor)) &&
      _classified(
        classification,
        state.items,
        selectedCurrency,
        selectedCurrencies,
      ).isEmpty &&
      _classified(classification, pushPayments, null, null).isEmpty;

  /// [pushPayments]: what a push asks to confirm and the selected currencies or
  /// the loaded pages leave out.
  List<Widget> _buildClassificationSlivers(
    RecurringClassification classification,
    AsyncValue<RecurringSeriesListState> recurringState,
    List<RecurringSeriesSummary> pushPayments,
    ColorScheme colorScheme,
    String? selectedCurrency,
    List<String>? selectedCurrencies,
    String? householdId,
    RecurringSeriesPageQuery seriesQuery,
    DateTime userNow,
    CurrencyRateTable rateTable,
  ) {
    List<Widget> loadingSlivers() {
      final currency = selectedCurrency ?? 'USD';
      final fakeTransactions = [
        if (classification != RecurringClassification.income)
          ..._buildFakeRecurringTransactions(
            isIncome: false,
            currency: currency,
            now: userNow,
          ),
        if (classification == RecurringClassification.income ||
            classification == RecurringClassification.all)
          ..._buildFakeRecurringTransactions(
            isIncome: true,
            currency: currency,
            now: userNow,
          ),
      ];

      return _buildTabSlivers(
        summaries: fakeTransactions
            .map(
              (transaction) => RecurringSeriesSummary(
                transaction: transaction,
                nextOccurrenceDate: transaction.getNextOccurrence(userNow),
                latestActionableOccurrenceDate: null,
              ),
            )
            .toList(growable: false),
        pushPayments: const [],
        colorScheme: colorScheme,
        classification: classification,
        householdId: householdId,
        isLoading: true,
        baseCurrency: currency,
        rateTable: rateTable,
        userNow: userNow,
        seriesQuery: seriesQuery,
      );
    }

    return recurringState.when(
      data: (state) {
        final filtered = _classified(
          classification,
          state.items,
          selectedCurrency,
          selectedCurrencies,
        );
        final fromPush = _classified(classification, pushPayments, null, null);
        if (filtered.isEmpty && fromPush.isEmpty && state.hasMore) {
          final cursor = state.nextCursor;
          if (!state.isLoadingMore && !identical(_autoLoadedCursor, cursor)) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || identical(_autoLoadedCursor, cursor)) return;
              _autoLoadedCursor = cursor;
              unawaited(
                ref
                    .read(recurringSeriesPageProvider(seriesQuery).notifier)
                    .loadMore(),
              );
            });
          }
          if (_waitsForNextPage(
            classification,
            state,
            pushPayments,
            selectedCurrency,
            selectedCurrencies,
          )) {
            return loadingSlivers();
          }
          return [_buildErrorSliver(context.l10n.tryAgainLater, seriesQuery)];
        }

        return _buildTabSlivers(
          summaries: filtered,
          pushPayments: fromPush,
          colorScheme: colorScheme,
          classification: classification,
          householdId: householdId,
          isLoading: false,
          baseCurrency: selectedCurrency ?? 'USD',
          rateTable: rateTable,
          userNow: userNow,
          seriesQuery: seriesQuery,
        );
      },
      loading: loadingSlivers,
      error: (error, _) => [_buildErrorSliver(error.toString(), seriesQuery)],
    );
  }

  GroupedRecurringTransactions _grouped(
    List<RecurringSeriesSummary> summaries,
    DateTime userNow,
  ) {
    final userId = ref.watch(authProvider.select((user) => user.uid));
    return GroupedRecurringTransactions.fromList(
      summaries,
      userNow,
      // Paid on this device: counts before the server has answered.
      isPaidHere: (summary) =>
          ref
              .watch(
                recurringOccurrenceMaterializedProvider(
                  RecurringOccurrenceMaterializationQuery(
                    userId: userId,
                    householdId: summary.transaction.householdId,
                    recurringId: summary.transaction.id,
                    scheduledOccurrenceDate:
                        summary.latestActionableOccurrenceDate!,
                  ),
                ),
              )
              .valueOrNull ==
          true,
    );
  }

  List<Widget> _buildTabSlivers({
    required List<RecurringSeriesSummary> summaries,
    required List<RecurringSeriesSummary> pushPayments,
    required ColorScheme colorScheme,
    required RecurringClassification classification,
    required String? householdId,
    required bool isLoading,
    required String baseCurrency,
    required CurrencyRateTable rateTable,
    required DateTime userNow,
    required RecurringSeriesPageQuery seriesQuery,
  }) {
    Widget buildSuggestions({double topMargin = 0}) => SliverToBoxAdapter(
      // The group above it comes and goes.
      key: const ValueKey('recurring-suggestions'),
      child: ref.read(previewModeProvider).isActive
          ? null
          : RecurringSuggestionCards(
              scope: _suggestionScope(seriesQuery),
              classification: classification,
              currencies: seriesQuery.scope.normalizedCurrencies,
              topMargin: topMargin,
            ),
    );

    if (!isLoading && summaries.isEmpty && pushPayments.isEmpty) {
      return [
        buildSuggestions(),
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: EmptyRecurringState(
                classification: classification,
                onAddPressed: () => _showAddSheet(classification.defaultKind),
              ),
            ),
          ),
        ),
      ];
    }

    final hasMultipleSelectedCurrencies =
        (ref.read(homeFilterProvider).normalizedSelectedCurrencies?.length ??
            0) >
        1;
    _MonthlyFigure monthlyFigure(RecurringClassification financial) {
      final items = summaries
          .where(
            (summary) =>
                summary.transaction.isActive &&
                financial.includes(summary.transaction),
          )
          .toList(growable: false);
      final isIncome = financial == RecurringClassification.income;
      return _MonthlyFigure(
        label: isIncome
            ? context.l10n.monthlyIncome
            : context.l10n.monthlyCommitment,
        activeLabel: isIncome
            ? context.l10n.activeIncomeSourceCount(items.length)
            : context.l10n.activeBillCount(items.length),
        total: _calculateTotalMonthlyCommitted(items, baseCurrency, rateTable),
        currencyTotals: isLoading
            ? []
            : _calculateMonthlyCommittedByCurrency(items),
        items: isLoading ? [] : items,
      );
    }

    final activeReminderCount = summaries
        .where(
          (summary) =>
              RecurringClassification.reminders.includes(summary.transaction) &&
              summary.transaction.isActive,
        )
        .length;

    // Build summary card
    final summaryCardSliver = SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: switch (classification) {
          RecurringClassification.all => _buildOverviewCard(
            colorScheme: colorScheme,
            currencyCode: baseCurrency,
            bills: monthlyFigure(RecurringClassification.bills),
            income: monthlyFigure(RecurringClassification.income),
            activeReminderCount: activeReminderCount,
            rateTable: rateTable,
            showCurrencyBreakdown: hasMultipleSelectedCurrencies,
          ),
          RecurringClassification.reminders => _buildReminderSummaryCard(
            colorScheme: colorScheme,
            activeCount: activeReminderCount,
            dueThisMonth: countRemindersDueThisMonth(summaries, userNow),
          ),
          _ => _buildSummaryCard(
            colorScheme: colorScheme,
            currencyCode: baseCurrency,
            figure: monthlyFigure(classification),
            rateTable: rateTable,
            showCurrencyBreakdown: hasMultipleSelectedCurrencies,
          ),
        },
      ),
    );

    if (isLoading) {
      // While loading, build fake transactions in a simple list without grouping headers
      return [
        summaryCardSliver,
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          sliver: RecurringSeriesGroupSliver(
            summaries: summaries,
            showCurrencyFlag: hasMultipleSelectedCurrencies,
          ),
        ),
      ];
    }

    final groups = _grouped([...summaries, ...pushPayments], userNow);

    final slivers = <Widget>[summaryCardSliver];

    Widget buildSectionHeader(String title, int count) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
        child: Row(
          children: [
            Text(
              title.toUpperCase(),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: colorScheme.mutedForeground,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
              decoration: BoxDecoration(
                color: colorScheme.muted.withValues(alpha: 0.8),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                count.toString(),
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.mutedForeground,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Helper to add a group section
    void addGroupSection({
      required String title,
      required List<RecurringSeriesSummary> groupTransactions,
    }) {
      if (groupTransactions.isEmpty) return;
      slivers.add(
        SliverToBoxAdapter(
          child: buildSectionHeader(title, groupTransactions.length),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: RecurringSeriesGroupSliver(
            summaries: groupTransactions,
            showCurrencyFlag:
                hasMultipleSelectedCurrencies || pushPayments.isNotEmpty,
            onTransactionTap: _showTransactionDetails,
            onTransactionDelete: (transaction) =>
                _deleteTransaction(transaction, householdId),
          ),
        ),
      );
    }

    addGroupSection(
      title: context.l10n.needsAttention,
      groupTransactions: groups.needsAttention,
    );

    // What is late comes before what could be set up.
    slivers.add(
      buildSuggestions(topMargin: groups.needsAttention.isEmpty ? 0 : 16),
    );

    addGroupSection(
      title: context.l10n.dueIn7Days,
      groupTransactions: groups.dueIn7Days,
    );

    addGroupSection(
      title: context.l10n.dueThisMonth,
      groupTransactions: groups.dueThisMonth,
    );

    addGroupSection(
      title: context.l10n.dueLater,
      groupTransactions: groups.dueLater,
    );

    final pagination = ref.watch(recurringSeriesPageProvider(seriesQuery));
    final paginationState = pagination.valueOrNull;
    if (paginationState?.hasMore == true) {
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Skeletonizer(
              enabled: paginationState?.isLoadingMore == true,
              effect: ShimmerEffect(
                baseColor: colorScheme.skeletonBase,
                highlightColor: colorScheme.skeletonHighlight,
              ),
              child: OutlinedButton(
                onPressed: paginationState?.isLoadingMore == true
                    ? null
                    : () => ref
                          .read(
                            recurringSeriesPageProvider(seriesQuery).notifier,
                          )
                          .loadMore(),
                child: Text(context.l10n.moreOptions),
              ),
            ),
          ),
        ),
      );
    }

    // Bottom spacing
    slivers.add(
      SliverToBoxAdapter(
        child: SizedBox(height: PlatformInfo.isIOS26OrHigher() ? 120 : 40),
      ),
    );

    return slivers;
  }

  String? _monthlyBreakdownTooltip(
    _MonthlyFigure figure,
    bool showCurrencyBreakdown,
  ) {
    if (figure.hasNonMonthlySchedule) {
      return context.l10n.recurringMonthlyBreakdownTooltip;
    }
    return showCurrencyBreakdown && figure.currencyTotals.isNotEmpty
        ? context.l10n.displayCurrencyTooltip
        : null;
  }

  void _openMonthlyBreakdown(
    _MonthlyFigure figure,
    String currencyCode,
    CurrencyRateTable rateTable,
    bool showCurrencyBreakdown,
  ) {
    void showCurrencyDetails(BuildContext sheetContext) {
      showMultiCurrencyTotalBreakdownSheet(
        context: sheetContext,
        colorScheme: Theme.of(sheetContext).colorScheme,
        currencyTypeTotals: figure.currencyTotals,
        rates: rateTable,
        targetCurrency: currencyCode,
        totalSpent: figure.total,
        title: figure.label,
        allowSingleCurrency: true,
      );
    }

    if (figure.hasNonMonthlySchedule) {
      unawaited(HapticFeedback.selectionClick());
      showRecurringMonthlyBreakdownSheet(
        context: context,
        title: figure.label,
        currencyCode: currencyCode,
        items: figure.items,
        rateTable: rateTable,
        onShowCurrencyDetails:
            showCurrencyBreakdown && figure.currencyTotals.isNotEmpty
            ? showCurrencyDetails
            : null,
      );
      return;
    }
    showCurrencyDetails(context);
  }

  Widget _buildSummaryCard({
    required ColorScheme colorScheme,
    required String currencyCode,
    required _MonthlyFigure figure,
    required CurrencyRateTable rateTable,
    required bool showCurrencyBreakdown,
  }) {
    final total = figure.total;
    final symbol = resolveCurrencySymbol(currencyCode);
    final normalized = double.parse(formatAmount(total));
    final localizedTotal = formatLocalizedNumber(context, normalized);
    final label = figure.label;
    final subtext = figure.activeLabel;
    final tooltip = _monthlyBreakdownTooltip(figure, showCurrencyBreakdown);

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: colorScheme.mutedForeground,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    textBaseline: TextBaseline.alphabetic,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    children: [
                      Text(
                        '$symbol$localizedTotal',
                        maxLines: 1,
                        softWrap: false,
                        style: WidgetTextStyles.roundedNumber(
                          Theme.of(context),
                          baseStyle: TextStyle(
                            fontSize: 40,
                            fontWeight: FontWeight.w800,
                            color: colorScheme.foreground,
                            letterSpacing: -1.2,
                            height: 1.05,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        currencyCode,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: colorScheme.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (tooltip != null)
                Tooltip(
                  message: tooltip,
                  child: Semantics(
                    button: true,
                    label: tooltip,
                    child: AdaptiveButton.child(
                      onPressed: () => _openMonthlyBreakdown(
                        figure,
                        currencyCode,
                        rateTable,
                        showCurrencyBreakdown,
                      ),
                      useNative: false,
                      style: AdaptiveButtonStyle.plain,
                      borderRadius: BorderRadius.circular(100),
                      minSize: const Size(48, 48),
                      padding: EdgeInsets.zero,
                      child: Transform.translate(
                        offset: const Offset(0, 6),
                        child: Icon(
                          Icons.info_outline_rounded,
                          size: 18,
                          color: colorScheme.mutedForeground,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            subtext,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: colorScheme.mutedForeground,
            ),
          ),
        ],
      ),
    );
  }

  /// One compact card for the All tab: monthly bills and income side by side,
  /// with the active reminder count underneath.
  Widget _buildOverviewCard({
    required ColorScheme colorScheme,
    required String currencyCode,
    required _MonthlyFigure bills,
    required _MonthlyFigure income,
    required int activeReminderCount,
    required CurrencyRateTable rateTable,
    required bool showCurrencyBreakdown,
  }) {
    final symbol = resolveCurrencySymbol(currencyCode);
    final dividerColor = colorScheme.border.withValues(alpha: 0.5);
    final mutedStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: colorScheme.mutedForeground,
    );

    Widget figureColumn(_MonthlyFigure figure) {
      final localizedTotal = formatLocalizedNumber(
        context,
        double.parse(formatAmount(figure.total)),
      );
      final tooltip = _monthlyBreakdownTooltip(figure, showCurrencyBreakdown);
      final column = Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Flexible(child: Text(figure.label, style: mutedStyle)),
                if (tooltip != null) ...[
                  const SizedBox(width: 4),
                  Icon(
                    Icons.info_outline_rounded,
                    size: 14,
                    color: colorScheme.mutedForeground,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                '$symbol$localizedTotal',
                maxLines: 1,
                softWrap: false,
                style: WidgetTextStyles.roundedNumber(
                  Theme.of(context),
                  baseStyle: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: colorScheme.foreground,
                    letterSpacing: -0.8,
                    height: 1.05,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(figure.activeLabel, style: mutedStyle),
          ],
        ),
      );
      if (tooltip == null) return column;
      return Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _openMonthlyBreakdown(
              figure,
              currencyCode,
              rateTable,
              showCurrencyBreakdown,
            ),
            child: column,
          ),
        ),
      );
    }

    // The reminder row's 44pt tap target takes the usual bottom spacing.
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              // Large text or a narrow screen stacks the two figures.
              if (MonekoTextScale.isAtLeast(context, 1.5) ||
                  constraints.maxWidth < 300) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    figureColumn(bills),
                    const SizedBox(height: 12),
                    figureColumn(income),
                  ],
                );
              }
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: figureColumn(bills)),
                    VerticalDivider(
                      width: 24,
                      thickness: 1,
                      color: dividerColor,
                    ),
                    Expanded(child: figureColumn(income)),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 14),
          Divider(height: 1, thickness: 1, color: dividerColor),
          // Opens the Reminders tab.
          Semantics(
            button: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () =>
                  _selectRecurringTab(RecurringClassification.reminders.index),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  children: [
                    Icon(
                      Icons.notifications_outlined,
                      size: 16,
                      color: colorScheme.mutedForeground,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        context.l10n.activeReminderCount(activeReminderCount),
                        style: mutedStyle,
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: colorScheme.mutedForeground,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Reminders carry no money, so their card counts them instead.
  Widget _buildReminderSummaryCard({
    required ColorScheme colorScheme,
    required int activeCount,
    required int dueThisMonth,
  }) {
    final mutedColor = colorScheme.mutedForeground;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.recurringActiveReminders,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: mutedColor,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '$activeCount',
            style: WidgetTextStyles.roundedNumber(
              Theme.of(context),
              baseStyle: TextStyle(
                fontSize: 40,
                fontWeight: FontWeight.w800,
                color: colorScheme.foreground,
                letterSpacing: -1.2,
                height: 1.05,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.recurringRemindersDueThisMonth(dueThisMonth),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: mutedColor,
            ),
          ),
        ],
      ),
    );
  }

  /// Above a list without the payments of the push that opened it.
  Widget _buildIncompleteHint(
    ColorScheme colorScheme,
    RecurringSeriesPageQuery pushQuery,
  ) => Container(
    width: double.infinity,
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 8, 4),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          context.l10n.errorLoadingData,
          style: TextStyle(color: colorScheme.error, fontSize: 13),
        ),
        TextButton(
          onPressed: () =>
              ref.invalidate(recurringSeriesPageProvider(pushQuery)),
          child: Text(context.l10n.retry),
        ),
      ],
    ),
  );

  Widget _buildErrorSliver(String error, RecurringSeriesPageQuery seriesQuery) {
    final colorScheme = Theme.of(context).colorScheme;

    return SliverFillRemaining(
      hasScrollBody: false,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: colorScheme.error.withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: colorScheme.error.withValues(alpha: 0.12),
                    width: 2,
                  ),
                ),
                child: Icon(
                  Icons.error_outline_rounded,
                  size: 40,
                  color: colorScheme.error,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                context.l10n.errorLoadingData,
                style: TextStyle(
                  color: colorScheme.foreground,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                error,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colorScheme.mutedForeground,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 24),
              AdaptiveButton(
                onPressed: () => _refresh(seriesQuery),
                label: context.l10n.retry,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Set<String>? _normalizedCurrencySet(Iterable<String>? currencies) {
    final normalized = currencies
        ?.map((currency) => currency.trim().toUpperCase())
        .where((currency) => currency.isNotEmpty)
        .toSet();
    if (normalized == null || normalized.isEmpty) return null;
    return normalized;
  }

  List<RecurringTransaction> _buildFakeRecurringTransactions({
    required bool isIncome,
    required String currency,
    required DateTime now,
  }) {
    return [
      RecurringTransaction(
        id: isIncome ? 'fake-income-1' : 'fake-expense-1',
        date: now,
        category: isIncome ? 'Salary' : 'Rent',
        description: isIncome ? 'Monthly salary' : 'Monthly rent',
        source: isIncome ? 'Company' : null,
        amount: isIncome ? 2500 : 1200,
        currency: currency,
        ownerType: 'me',
        privacyScope: 'full',
        householdId: null,
        payerUserId: null,
        recurrenceRule: null,
        type: isIncome ? 'income' : 'expense',
        attachments: const [],
        createdAt: now,
        updatedAt: null,
      ),
      RecurringTransaction(
        id: isIncome ? 'fake-income-2' : 'fake-expense-2',
        date: now,
        category: isIncome ? 'Bonus' : 'Utilities',
        description: isIncome ? 'Bonus' : 'Utilities',
        source: isIncome ? 'Company' : null,
        amount: isIncome ? 400 : 150,
        currency: currency,
        ownerType: 'me',
        privacyScope: 'full',
        householdId: null,
        payerUserId: null,
        recurrenceRule: null,
        type: isIncome ? 'income' : 'expense',
        attachments: const [],
        createdAt: now,
        updatedAt: null,
      ),
    ];
  }

  void _showAddSheet(RecurringItemKind kind) {
    showAddRecurringSheet(context, type: kind.sheetType);
  }

  void _showTransactionDetails(RecurringTransaction transaction) {
    showLazyEditRecurringSheet(context, summary: transaction);
  }

  Future<void> _deleteTransaction(
    RecurringTransaction transaction,
    String? householdId,
  ) async {
    final l10n = context.l10n;
    final result = await MonekoAlertDialog.show(
      context: context,
      title: l10n.deleteRecurringTransaction,
      description: l10n.areYouSureYouWantToDeleteThisRecurringTransaction,
      confirmLabel: l10n.delete,
      cancelLabel: l10n.cancel,
      isDestructive: true,
      barrierDismissible: true,
    );

    if (result == null || result.action == MonekoAlertDialogAction.cancel) {
      return;
    }

    if (!mounted) return;

    final failedDeleteMessage = l10n.failedToDeleteRecurringTransaction;
    final hasHistoryMessage = l10n.recurringHasHistoryCannotDelete;
    final deleteMessage = '${l10n.delete}...';
    final recurringDeletedMessage = l10n.recurringTransactionDeleted;
    final unauthenticatedMessage = l10n.userNotAuthenticated;

    final user = ref.read(authProvider);
    if (user.uid.isEmpty) {
      AppToast.error(context, unauthenticatedMessage);

      return;
    }

    final rootNavigator = Navigator.of(context, rootNavigator: true);
    final toastContext = rootNavigator.context;
    var dialogOpen = false;
    void closeDialog() {
      if (!dialogOpen) return;
      if (rootNavigator.canPop()) rootNavigator.pop();
      dialogOpen = false;
    }

    if (!toastContext.mounted) return;

    // Show loading dialog
    showBlockingProcessingDialog(context: toastContext, message: deleteMessage);
    dialogOpen = true;

    try {
      final notifier = ref.read(
        recurringTransactionsProvider(householdId).notifier,
      );

      final operationResult = await notifier.deleteRecurring(
        user.uid,
        transaction.id,
        transaction: transaction,
      );

      if (!mounted) return;

      closeDialog();

      if (operationResult.success) {
        if (!toastContext.mounted) return;
        AppToast.success(toastContext, recurringDeletedMessage);
      } else {
        if (operationResult.error == 'preview_mode_blocked') {
          return;
        }
        final spaceRefusal = recurringSpaceRefusalMessage(
          l10n,
          operationResult.code,
        );
        final message = operationResult.code == recurringHasHistoryCode
            ? hasHistoryMessage
            : spaceRefusal != null
            ? spaceRefusal
            : (operationResult.error != null &&
                  operationResult.error!.trim().isNotEmpty)
            ? operationResult.error!
            : failedDeleteMessage;
        if (!toastContext.mounted) return;
        AppToast.error(toastContext, message);
      }
    } catch (e) {
      closeDialog();
      if (!mounted) return;
      if (!toastContext.mounted) return;

      AppToast.error(toastContext, ErrorHandler.getUserFriendlyMessage(e));
    } finally {
      closeDialog();
    }
  }
}

double _calculateTotalMonthlyCommitted(
  List<RecurringSeriesSummary> summaries,
  String baseCurrency,
  CurrencyRateTable rateTable,
) {
  double total = 0.0;
  for (final summary in summaries) {
    final transaction = summary.transaction;
    final converted = rateTable.convert(
      calculateRecurringMonthlyCommittedAmount(summary),
      transaction.currency.toUpperCase(),
      baseCurrency.toUpperCase(),
    );
    total += converted;
  }
  return total;
}

List<TransactionsFeedCurrencyTypeTotal> _calculateMonthlyCommittedByCurrency(
  List<RecurringSeriesSummary> summaries,
) {
  final amounts = <String, double>{};
  final counts = <String, int>{};

  for (final summary in summaries) {
    final transaction = summary.transaction;
    final currency = transaction.currency.trim().toUpperCase();
    if (currency.isEmpty) continue;
    amounts.update(
      currency,
      (current) => current + calculateRecurringMonthlyCommittedAmount(summary),
      ifAbsent: () => calculateRecurringMonthlyCommittedAmount(summary),
    );
    counts.update(currency, (current) => current + 1, ifAbsent: () => 1);
  }

  return amounts.entries
      .map(
        (entry) => TransactionsFeedCurrencyTypeTotal(
          currency: entry.key,
          expenseTotal: entry.value,
          incomeTotal: 0,
          transactionCount: counts[entry.key] ?? 0,
        ),
      )
      .toList(growable: false);
}

/// A monthly total with its label and active count, for one financial
/// classification.
class _MonthlyFigure {
  const _MonthlyFigure({
    required this.label,
    required this.activeLabel,
    required this.total,
    required this.currencyTotals,
    required this.items,
  });

  final String label;
  final String activeLabel;
  final double total;
  final List<TransactionsFeedCurrencyTypeTotal> currencyTotals;
  final List<RecurringSeriesSummary> items;

  bool get hasNonMonthlySchedule => items.any((summary) {
    final rule = summary.transaction.recurrenceRule;
    return rule != null &&
        (rule.frequency != 'monthly' || (rule.interval ?? 1) > 1);
  });
}

class GroupedRecurringTransactions {
  /// With a payment that is due and neither confirmed nor skipped.
  final List<RecurringSeriesSummary> needsAttention;
  final List<RecurringSeriesSummary> dueIn7Days;
  final List<RecurringSeriesSummary> dueThisMonth;
  final List<RecurringSeriesSummary> dueLater;

  GroupedRecurringTransactions({
    required this.needsAttention,
    required this.dueIn7Days,
    required this.dueThisMonth,
    required this.dueLater,
  });

  factory GroupedRecurringTransactions.fromList(
    List<RecurringSeriesSummary> list,
    DateTime userNow, {
    required bool Function(RecurringSeriesSummary summary) isPaidHere,
  }) {
    bool hasOpenPayment(RecurringSeriesSummary summary) {
      final latest = summary.latestActionableOccurrenceDate;
      if (latest == null || summary.actionableCount == 0) return false;
      // Without an open one the server names the next, which can be paid early.
      final tomorrow = DateTime(userNow.year, userNow.month, userNow.day + 1);
      if (!latest.isBefore(tomorrow)) return false;
      return summary.actionableCount > 1 || !isPaidHere(summary);
    }

    DateTime nextDate(RecurringSeriesSummary summary) =>
        summary.nextOccurrenceDate ??
        summary.transaction.getNextOccurrence(userNow);

    final listCopy = List<RecurringSeriesSummary>.from(list)
      ..sort((a, b) {
        final nextA = nextDate(a);
        final nextB = nextDate(b);
        return nextA.compareTo(nextB);
      });

    final needsAttention = <RecurringSeriesSummary>[];
    final dueIn7Days = <RecurringSeriesSummary>[];
    final dueThisMonth = <RecurringSeriesSummary>[];
    final dueLater = <RecurringSeriesSummary>[];

    final endOf7Days = DateTime(userNow.year, userNow.month, userNow.day + 7);
    final endOfThisMonth = DateTime(userNow.year, userNow.month + 1, 0);

    for (final summary in listCopy) {
      if (!summary.transaction.isActive) {
        dueLater.add(summary);
        continue;
      }
      if (hasOpenPayment(summary)) {
        needsAttention.add(summary);
        continue;
      }
      final nextOccurrence = nextDate(summary);
      final nextDay = DateTime(
        nextOccurrence.year,
        nextOccurrence.month,
        nextOccurrence.day,
      );

      if (nextDay.isBefore(endOf7Days) ||
          nextDay.isAtSameMomentAs(endOf7Days)) {
        dueIn7Days.add(summary);
      } else if (nextDay.isBefore(endOfThisMonth) ||
          nextDay.isAtSameMomentAs(endOfThisMonth)) {
        dueThisMonth.add(summary);
      } else {
        dueLater.add(summary);
      }
    }

    return GroupedRecurringTransactions(
      needsAttention: needsAttention,
      dueIn7Days: dueIn7Days,
      dueThisMonth: dueThisMonth,
      dueLater: dueLater,
    );
  }
}
