import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:skeletonizer/skeletonizer.dart';

import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/models/models.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/home/presentation/widgets/widgets.dart';
import 'package:moneko/features/home/presentation/widgets/transactions_period_summary.dart';
import 'package:intl/intl.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/utils/chart_interval_utils.dart';
import 'package:moneko/features/home/presentation/utils/converted_transaction_summary.dart';
import 'package:moneko/features/home/presentation/utils/transaction_exporter.dart';
import 'package:moneko/features/home/presentation/utils/transaction_grouping.dart';
import 'package:moneko/features/home/presentation/utils/transactions_amounts.dart';
import 'package:moneko/features/home/presentation/utils/transactions_fx_coverage.dart';
import 'package:moneko/features/home/presentation/utils/transactions_page_derived_data.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:moneko/shared/widgets/auto_paginated_scroll.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart'
    show supabaseClientProvider;
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/app/router.dart';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:moneko/shared/widgets/transaction_list_tile.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:moneko/features/recurring/presentation/widgets/add_recurring_sheet.dart';
import 'package:moneko/features/recurring/presentation/widgets/upcoming_recurring_banner.dart';
import 'package:moneko/features/home/presentation/enums/date_range_filter.dart';
import 'package:moneko/features/home/presentation/utils/transaction_display_datetime.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/shared/widgets/transaction_details_sheet_router.dart';

import 'package:moneko/shared/widgets/status_bar_overlay_region.dart';

// ============================================================================
// TRANSACTIONS PAGE
// ============================================================================

class TransactionsPage extends ConsumerStatefulWidget {
  final String? householdId;
  final bool enableDateFilter;
  final DateRangeFilter? initialDateFilter;
  final DateTime? initialStartDate;
  final DateTime? initialEndDate;

  const TransactionsPage({
    super.key,
    this.householdId,
    this.enableDateFilter = false,
    this.initialDateFilter,
    this.initialStartDate,
    this.initialEndDate,
  });

  @override
  ConsumerState<TransactionsPage> createState() => _TransactionsPageState();
}

bool shouldShowTransactionsChartSkeleton({
  required bool isFeedLoading,
  required bool isMultiCurrencySelection,
  required AsyncValue<List<ExpenseEntry>>? chartSourceState,
  bool hasResolvedInitialFeedLoad = false,
}) {
  if (isFeedLoading && !hasResolvedInitialFeedLoad) {
    return true;
  }

  return isMultiCurrencySelection &&
      chartSourceState?.valueOrNull == null &&
      (chartSourceState?.isLoading ?? false);
}

class _TransactionsPageState extends ConsumerState<TransactionsPage> {
  String searchQuery = '';
  String _debouncedSearchQuery = '';
  String selectedCategory = 'all';
  String selectedType = 'all'; // all | expense | income
  int currentChartIndex = 0;

  // Date Filter State
  DateRangeFilter _selectedDateFilter = DateRangeFilter.last7Days;
  DateTime? _customStart;
  DateTime? _customEnd;

  // Selection Mode State
  bool _isSelectionMode = false;
  final Set<String> _selectedIds = {};
  final Set<String> _optimisticallyDeletedIds = {};

  final TextEditingController _searchController = TextEditingController();
  final PageController _chartPageController = PageController();
  final ScrollController _scrollController = ScrollController();
  final ScrollController _dateFilterScrollController = ScrollController();
  final GlobalKey _dateFilterScrollViewKey = GlobalKey();
  final Map<DateRangeFilter, GlobalKey> _dateFilterChipKeys = {
    for (final filter in _dateFilterOptions) filter: GlobalKey(),
  };
  Timer? _searchDebounce;
  bool _didScrollInitialDateFilterIntoView = false;

  TransactionsFeedQuery? _activeFeedQuery;
  _TransactionsDerivedCacheKey? _derivedCacheKey;
  TransactionsPageDerivedData? _cachedDerivedData;
  _TransactionRenderCacheKey? _renderCacheKey;
  _TransactionRenderCacheResult? _cachedRenderResult;
  TransactionsFeedQuery? _chartLoadingFeedQuery;
  bool _hasSeenInitialChartFeedLoading = false;
  bool _hasResolvedInitialChartFeedLoad = false;

  static const _dateFilterOptions = [
    DateRangeFilter.last7Days,
    DateRangeFilter.today,
    DateRangeFilter.yesterday,
    DateRangeFilter.thisWeek,
    DateRangeFilter.lastWeek,
    DateRangeFilter.thisMonth,
    DateRangeFilter.lastMonth,
    DateRangeFilter.last3Months,
    DateRangeFilter.last30Days,
    DateRangeFilter.thisYear,
    DateRangeFilter.allTime,
    DateRangeFilter.custom,
  ];

  String _dateFilterPrefKey(String userId) =>
      'transactions_date_filter:$userId';
  String _dateFilterCustomStartPrefKey(String userId) =>
      'transactions_date_filter_custom_start:$userId';
  String _dateFilterCustomEndPrefKey(String userId) =>
      'transactions_date_filter_custom_end:$userId';

  @override
  void initState() {
    super.initState();
    if (widget.enableDateFilter &&
        (widget.initialDateFilter != null ||
            (widget.initialStartDate != null &&
                widget.initialEndDate != null))) {
      _applyInitialDateFilter();
    } else {
      _loadDateFilterPreference();
    }
  }

  void _applyInitialDateFilter() {
    final initialFilter = widget.initialDateFilter ?? DateRangeFilter.custom;
    _selectedDateFilter = initialFilter;
    _customStart = initialFilter == DateRangeFilter.custom
        ? widget.initialStartDate
        : null;
    _customEnd =
        initialFilter == DateRangeFilter.custom ? widget.initialEndDate : null;
    _scheduleInitialDateFilterScroll();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _chartPageController.dispose();
    _scrollController.dispose();
    _dateFilterScrollController.dispose();
    super.dispose();
  }

  Future<void> _loadDateFilterPreference() async {
    final userId = ref.read(authProvider).uid;
    final prefs = ref.read(sharedPreferencesProvider);
    final savedFilterName = prefs.getString(_dateFilterPrefKey(userId));
    if (savedFilterName == null || savedFilterName.isEmpty) {
      return;
    }

    DateRangeFilter? savedFilter;
    for (final filter in DateRangeFilter.values) {
      if (filter.name == savedFilterName) {
        savedFilter = filter;
        break;
      }
    }

    if (savedFilter == null) {
      return;
    }

    DateTime? customStart;
    DateTime? customEnd;
    if (savedFilter == DateRangeFilter.custom) {
      final savedStartMillis =
          prefs.getInt(_dateFilterCustomStartPrefKey(userId));
      final savedEndMillis = prefs.getInt(_dateFilterCustomEndPrefKey(userId));
      if (savedStartMillis != null && savedEndMillis != null) {
        customStart = DateTime.fromMillisecondsSinceEpoch(savedStartMillis);
        customEnd = DateTime.fromMillisecondsSinceEpoch(savedEndMillis);
      } else {
        return;
      }
    }

    if (!mounted) return;
    setState(() {
      _selectedDateFilter = savedFilter!;
      _customStart = customStart;
      _customEnd = customEnd;
    });
    _scheduleInitialDateFilterScroll();
  }

  void _scheduleInitialDateFilterScroll() {
    if (_didScrollInitialDateFilterIntoView) {
      return;
    }
    _didScrollInitialDateFilterIntoView = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollSelectedDateFilterIntoView();
    });
  }

  void _scrollSelectedDateFilterIntoView() {
    if (!mounted || !_dateFilterScrollController.hasClients) {
      return;
    }

    final chipContext =
        _dateFilterChipKeys[_selectedDateFilter]?.currentContext;
    final scrollContext = _dateFilterScrollViewKey.currentContext;
    if (chipContext == null || scrollContext == null) {
      return;
    }

    final chipBox = chipContext.findRenderObject() as RenderBox?;
    final scrollBox = scrollContext.findRenderObject() as RenderBox?;
    if (chipBox == null || scrollBox == null) {
      return;
    }

    final chipLeft = chipBox.localToGlobal(Offset.zero).dx;
    final scrollLeft = scrollBox.localToGlobal(Offset.zero).dx;
    final targetOffset = (_dateFilterScrollController.offset +
            chipLeft -
            scrollLeft -
            (scrollBox.size.width - chipBox.size.width) / 2)
        .clamp(0.0, _dateFilterScrollController.position.maxScrollExtent)
        .toDouble();

    _dateFilterScrollController.animateTo(
      targetOffset,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _persistDateFilterPreference() async {
    final userId = ref.read(authProvider).uid;
    final prefs = ref.read(sharedPreferencesProvider);

    await prefs.setString(_dateFilterPrefKey(userId), _selectedDateFilter.name);

    if (_selectedDateFilter == DateRangeFilter.custom &&
        _customStart != null &&
        _customEnd != null) {
      await prefs.setInt(
        _dateFilterCustomStartPrefKey(userId),
        _customStart!.millisecondsSinceEpoch,
      );
      await prefs.setInt(
        _dateFilterCustomEndPrefKey(userId),
        _customEnd!.millisecondsSinceEpoch,
      );
      return;
    }

    await prefs.remove(_dateFilterCustomStartPrefKey(userId));
    await prefs.remove(_dateFilterCustomEndPrefKey(userId));
  }

  List<ExpenseEntry> _baseExpenses = const [];

  String? get _recurringScopeHouseholdId {
    final householdScope = ref.read(householdScopeProvider);
    return widget.householdId ??
        (householdScope.activeAccountType == ActiveWalletType.personal
            ? null
            : householdScope.activeAccountHouseholdId);
  }

  void _onSearchChanged(String value) {
    setState(() {
      searchQuery = value;
    });

    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      setState(() {
        _debouncedSearchQuery = value;
      });
    });
  }

  Future<void> _loadMoreTransactions() async {
    final query = _activeFeedQuery;
    if (query == null) {
      return;
    }

    await ref.read(transactionsFeedProvider(query).notifier).loadMore();
  }

  TransactionsPageDerivedData _resolveDerivedData({
    required HouseholdScope householdScope,
    required String? selectedCurrency,
    required List<String>? selectedCurrencies,
    required DateTime userNow,
    required List<ExpenseEntry> projectedRecurringExpenses,
  }) {
    final dayAnchor = DateTime(userNow.year, userNow.month, userNow.day);
    final financialMonthStartDay = ref.read(financialMonthStartDayProvider);
    final filterCacheKey = _TransactionsFilterCacheKey(
      searchQuery: _debouncedSearchQuery,
      selectedCategory: selectedCategory,
      selectedType: selectedType,
      selectedCurrency: selectedCurrency?.toUpperCase(),
      selectedCurrencies: selectedCurrencies,
      selectedDateFilter: _selectedDateFilter,
      customStart: _customStart,
      customEnd: _customEnd,
      pinnedHouseholdId: widget.householdId,
      activeAccountType: householdScope.activeAccountType,
      activeAccountHouseholdId: householdScope.activeAccountHouseholdId,
      selectedHouseholdId: householdScope.selectedHouseholdId,
      dayAnchor: dayAnchor,
      financialMonthStartDay: financialMonthStartDay,
    );
    final derivedCacheKey = _TransactionsDerivedCacheKey(
      baseExpensesSignature: _expenseEntriesSignature(_baseExpenses),
      projectedRecurringExpensesSignature:
          _expenseEntriesSignature(projectedRecurringExpenses),
      filterCacheKey: filterCacheKey,
    );

    if (_cachedDerivedData != null && _derivedCacheKey == derivedCacheKey) {
      return _cachedDerivedData!;
    }

    final derivedData = deriveTransactionsPageData(
      TransactionsPageFilterInput(
        baseExpenses: _baseExpenses,
        projectedRecurringExpenses: projectedRecurringExpenses,
        searchQuery: _debouncedSearchQuery,
        selectedCategory: selectedCategory,
        selectedType: selectedType,
        selectedCurrency: selectedCurrency,
        selectedCurrencies: selectedCurrencies,
        selectedDateFilter: _selectedDateFilter,
        customStart: _customStart,
        customEnd: _customEnd,
        now: userNow,
        financialMonthStartDay: financialMonthStartDay,
        pinnedHouseholdId: widget.householdId,
        activeAccountType: householdScope.activeAccountType,
        activeAccountHouseholdId: householdScope.activeAccountHouseholdId,
        selectedHouseholdId: householdScope.selectedHouseholdId,
      ),
    );

    _derivedCacheKey = derivedCacheKey;
    _cachedDerivedData = derivedData;

    return derivedData;
  }

  _TransactionRenderCacheResult _resolveTransactionRenderItems(
    TransactionsPageDerivedData displayDerivedData,
  ) {
    final cacheKey = _TransactionRenderCacheKey(
      displayExpensesSignature:
          _expenseEntriesSignature(displayDerivedData.filteredExpenses),
    );

    if (_cachedRenderResult != null && _renderCacheKey == cacheKey) {
      return _cachedRenderResult!;
    }

    final items = buildVisibleTransactionRenderItems(
      monthGroups: displayDerivedData.monthGroups,
      visibleExpenseCount: displayDerivedData.filteredExpenses.length,
    );
    final indexByKey = buildTransactionRenderItemIndexByKey(items);
    final result = _TransactionRenderCacheResult(
      items: items,
      indexByKey: indexByKey,
    );

    _renderCacheKey = cacheKey;
    _cachedRenderResult = result;
    return result;
  }

  bool _shouldShowChartSkeleton({
    required TransactionsFeedQuery feedQuery,
    required TransactionsFeedState feedState,
    required bool isMultiCurrencySelection,
    required AsyncValue<List<ExpenseEntry>>? chartSourceState,
  }) {
    if (_chartLoadingFeedQuery != feedQuery) {
      _chartLoadingFeedQuery = feedQuery;
      _hasSeenInitialChartFeedLoading = false;
      _hasResolvedInitialChartFeedLoad = false;
    }

    if (feedState.isLoading) {
      _hasSeenInitialChartFeedLoading = true;
    } else if (_hasSeenInitialChartFeedLoading) {
      _hasResolvedInitialChartFeedLoad = true;
    }

    return shouldShowTransactionsChartSkeleton(
      isFeedLoading: feedState.isLoading && !feedState.hasLoadedInitial,
      isMultiCurrencySelection: isMultiCurrencySelection,
      chartSourceState: chartSourceState,
      hasResolvedInitialFeedLoad: _hasResolvedInitialChartFeedLoad,
    );
  }

  int _expenseEntriesSignature(List<ExpenseEntry> expenses) {
    return transactionEntriesContentSignature(expenses);
  }

  String _selectedPeriodLabel(BuildContext context) {
    if (_selectedDateFilter == DateRangeFilter.custom &&
        _customStart != null &&
        _customEnd != null) {
      final locale = Localizations.localeOf(context).toString();
      final formatter = _customStart!.year == _customEnd!.year
          ? DateFormat.MMMd(locale)
          : DateFormat.yMMMd(locale);
      final startLabel = formatter.format(_customStart!);
      final endLabel = formatter.format(_customEnd!);
      return startLabel == endLabel ? startLabel : '$startLabel - $endLabel';
    }

    return _selectedDateFilter.getLabel(context);
  }

  void _showRootSuccessToast(String message) {
    final rootContext = rootNavigatorKey.currentContext;
    if (rootContext == null) return;

    AppToast.success(rootContext, message);
  }

  void _showRootErrorToast(String message) {
    final rootContext = rootNavigatorKey.currentContext;
    if (rootContext == null) return;

    AppToast.error(rootContext, message);
  }

  Future<void> _refreshActiveFeed() async {
    if (!mounted) return;
    final query = _activeFeedQuery;
    if (query == null) {
      return;
    }
    await ref.read(transactionsFeedProvider(query).notifier).refresh();
    if (!mounted || _activeFeedQuery != query) return;
    ref.invalidate(transactionsFeedAllItemsProvider(query));
  }

  Future<void> _exportTransactions(
    TransactionsFeedQuery query, {
    required List<ExpenseEntry> projectedRecurringExpenses,
  }) async {
    final householdScope = ref.read(householdScopeProvider);
    final allExpenses =
        await ref.read(transactionsFeedServiceProvider).fetchAllPages(
              query,
            );
    final exportData = deriveTransactionsPageData(
      TransactionsPageFilterInput(
        baseExpenses: allExpenses,
        projectedRecurringExpenses: projectedRecurringExpenses,
        searchQuery: '',
        selectedCategory: 'all',
        selectedType: 'all',
        selectedCurrency: null,
        selectedDateFilter: DateRangeFilter.allTime,
        customStart: null,
        customEnd: null,
        now: DateTime.now(),
        pinnedHouseholdId: widget.householdId,
        activeAccountType: householdScope.activeAccountType,
        activeAccountHouseholdId: householdScope.activeAccountHouseholdId,
        selectedHouseholdId: householdScope.selectedHouseholdId,
      ),
    );

    if (!mounted) {
      return;
    }

    await exportTransactionsAsExcelSheet(
      context,
      exportData.filteredExpenses,
      client: ref.read(supabaseClientProvider),
      preferredTimezone: ref.read(analyticsProvider).contact?.preferredTimezone,
      fileNamePrefix: widget.householdId != null
          ? 'household_transactions'
          : 'transactions',
    );
  }

  void _openRecurringTransactionEditor(RecurringTransaction transaction) {
    showAddRecurringSheet(
      context,
      type: transaction.type,
      existingTransaction: transaction,
    );
  }

  Widget _buildUpcomingRecurringBannerSliver(ColorScheme colorScheme) {
    final hasActivePageFilters = searchQuery.isNotEmpty ||
        selectedCategory != 'all' ||
        selectedType != 'all' ||
        _selectedDateFilter != DateRangeFilter.allTime;
    if (hasActivePageFilters) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    final filterState = ref.watch(homeFilterProvider);
    final selectedCurrencies = filterState.normalizedSelectedCurrencies;
    final upcoming = ref.watch(
      upcomingRecurringTransactionProvider(
        UpcomingRecurringScope(
          householdId: _recurringScopeHouseholdId,
          currency: filterState.selectedCurrency,
          selectedCurrencies: selectedCurrencies,
        ),
      ),
    );

    if (upcoming == null) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: UpcomingRecurringBanner(
          upcoming: upcoming,
          onTap: () => _openRecurringTransactionEditor(upcoming.transaction),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final analyticsContact =
        ref.watch(analyticsProvider.select((state) => state.contact));
    final householdScope = ref.watch(householdScopeProvider);
    final filterState = ref.watch(homeFilterProvider);
    final selectedCurrency = filterState.selectedCurrency;
    final selectedCurrencies = filterState.normalizedSelectedCurrencies;
    final userCategoryLists = ref.watch(userCategoryListsProvider).valueOrNull;
    final userNow = effectiveNow(
      preferredTimezone: analyticsContact?.preferredTimezone,
    );
    final financialMonthStartDay = ref.watch(financialMonthStartDayProvider);
    final range = _selectedDateFilter == DateRangeFilter.allTime
        ? null
        : getDateRangeFromFilter(
            _selectedDateFilter,
            _customStart,
            _customEnd,
            now: userNow,
            financialMonthStartDay: financialMonthStartDay,
          );
    final recurringTransactions = ref
            .watch(recurringTransactionsProvider(_recurringScopeHouseholdId))
            .data
            .valueOrNull ??
        const <RecurringTransaction>[];
    final projectedRecurringExpenses = recurringTransactions.isEmpty
        ? const <ExpenseEntry>[]
        : projectRecurringTransactionsAsExpenseEntries(
            recurringTransactions: recurringTransactions,
            rangeStart: range?['from'] ??
                recurringTransactions
                    .map((transaction) =>
                        transaction.recurrenceRule?.anchorDate ??
                        transaction.date)
                    .reduce(
                        (left, right) => left.isBefore(right) ? left : right),
            rangeEnd: range?['to']?.isBefore(userNow) == true
                ? range!['to']!
                : userNow,
            selectedCurrency: selectedCurrency,
            selectedCurrencies: selectedCurrencies,
          );
    final recurringTransactionsById = {
      for (final transaction in recurringTransactions)
        transaction.id: transaction,
    };
    final currentUserId = ref.watch(authProvider.select((state) => state.uid));
    final scopedAccounts =
        ref.watch(scopedWalletsProvider).valueOrNull ?? const <WalletEntity>[];
    final accountLabelsById = {
      for (final account in scopedAccounts)
        if (account.id.isNotEmpty) account.id: account.name,
    };
    final effectiveHouseholdId = widget.householdId ??
        (householdScope.activeAccountType == ActiveWalletType.personal
            ? null
            : householdScope.activeAccountHouseholdId);
    final occurrenceResolution = ref.watch(
      recurringOccurrenceProjectionResolutionProvider(
        RecurringOccurrenceProjectionResolutionQuery(
          userId: currentUserId,
          householdId: effectiveHouseholdId,
          startDate: range?['from'] ?? DateTime(2000),
          endDate: range?['to'] ?? userNow,
        ),
      ),
    );
    final feedQuery = TransactionsFeedQuery(
      userId: currentUserId,
      householdId: effectiveHouseholdId,
      selectedCurrency: selectedCurrency,
      selectedCurrencies: selectedCurrencies,
      selectedCategory: selectedCategory == 'all' ? null : selectedCategory,
      selectedType: selectedType,
      searchQuery: _debouncedSearchQuery,
      startDate: range?['from'],
      endDate: range?['to'],
      summaryIntervalGranularity:
          getSummaryIntervalGranularityFromFilter(_selectedDateFilter),
    );
    _activeFeedQuery = feedQuery;

    final feedState = ref.watch(transactionsFeedProvider(feedQuery));
    final displayCurrency =
        feedQuery.normalizedCurrency?.toUpperCase() ?? 'USD';
    final shouldConvertChart = (feedQuery.normalizedCurrencies
                ?.any((currency) => currency != displayCurrency) ??
            (feedState.summary.transactionCount > 0)) ||
        feedState.summary.currencyTypeTotals
            .any((row) => row.currency.trim().toUpperCase() != displayCurrency);
    final ratesState = ref.watch(currencyRateTableProvider);
    final rateTable = ratesState.valueOrNull ??
        const CurrencyRateTable(baseCurrency: 'USD', rates: {});
    final isFxLoading = ratesState.valueOrNull == null && ratesState.isLoading;
    final fxCoverage = TransactionsFxCoverage(rateTable, displayCurrency)
      ..checkRollups(feedState.summary);
    final convertedRollupChartSummary = shouldConvertChart
        ? summarizeTransactionRollupsInCurrency(
            feedState.summary,
            targetCurrency: displayCurrency,
            rates: rateTable,
            skipUnavailableRates: true,
          )
        : null;
    _baseExpenses = feedState.items
        .where((entry) => !_optimisticallyDeletedIds.contains(entry.id))
        .toList(growable: false);
    final shouldLoadCompleteGroupTotals = range != null &&
        range['from']!.year == range['to']!.year &&
        range['from']!.month == range['to']!.month;
    final shouldLoadFilteredActualExpenses = shouldLoadCompleteGroupTotals ||
        (shouldConvertChart && convertedRollupChartSummary == null);
    final filteredActualExpensesState = shouldLoadFilteredActualExpenses
        ? ref.watch(transactionsFeedAllItemsProvider(feedQuery))
        : null;
    final chartSourceState =
        shouldConvertChart && convertedRollupChartSummary == null
            ? filteredActualExpensesState
            : null;
    final completeActualExpensesState =
        shouldLoadCompleteGroupTotals ? filteredActualExpensesState : null;
    final completeActualExpenses = completeActualExpensesState?.valueOrNull;
    final shouldSuppressHeaderTotals = shouldLoadCompleteGroupTotals &&
        feedState.hasMore &&
        completeActualExpenses == null;

    final recurringDedupeQuery = TransactionsFeedQuery(
      userId: currentUserId,
      householdId: effectiveHouseholdId,
      selectedCurrency: null,
      selectedCurrencies: null,
      selectedCategory: null,
      selectedType: 'all',
      searchQuery: '',
      startDate: range?['from'],
      endDate: range?['to'],
      pageSize: feedQuery.pageSize,
    );
    final recurringActualExpensesState = projectedRecurringExpenses.isEmpty
        ? null
        : ref.watch(transactionsFeedAllItemsProvider(recurringDedupeQuery));
    final recurringActualExpenses = recurringActualExpensesState?.valueOrNull;
    final occurrenceSuppressionEntries =
        occurrenceResolution.suppressionEntries;
    final dedupeActualExpenses = [
      ...?recurringActualExpenses,
      ...occurrenceSuppressionEntries,
    ];
    final projectedRecurringForDisplay = dedupeActualExpenses.isEmpty
        ? projectedRecurringExpenses
        : dedupeProjectedRecurringExpenseEntries(
            projectedExpenses: projectedRecurringExpenses,
            actualExpenses: dedupeActualExpenses,
          );
    final derivedData = _resolveDerivedData(
      householdScope: householdScope,
      selectedCurrency: selectedCurrency,
      selectedCurrencies: selectedCurrencies,
      userNow: userNow,
      projectedRecurringExpenses: projectedRecurringForDisplay,
    );
    final completeGroupTotals = completeActualExpenses == null
        ? const CompleteTransactionGroupTotals()
        : () {
            final completeDerivedData = deriveTransactionsPageData(
              TransactionsPageFilterInput(
                baseExpenses: completeActualExpenses,
                projectedRecurringExpenses: projectedRecurringForDisplay,
                searchQuery: _debouncedSearchQuery,
                selectedCategory: selectedCategory,
                selectedType: selectedType,
                selectedCurrency: selectedCurrency,
                selectedCurrencies: selectedCurrencies,
                selectedDateFilter: _selectedDateFilter,
                customStart: _customStart,
                customEnd: _customEnd,
                now: userNow,
                financialMonthStartDay: financialMonthStartDay,
                pinnedHouseholdId: widget.householdId,
                activeAccountType: householdScope.activeAccountType,
                activeAccountHouseholdId:
                    householdScope.activeAccountHouseholdId,
                selectedHouseholdId: householdScope.selectedHouseholdId,
              ),
            );
            return buildCompleteTransactionGroupTotals(
              groupTransactionsByMonth(
                completeDerivedData.filteredExpenses,
                financialMonthStartDay: financialMonthStartDay,
              ),
            );
          }();
    final groupCompleteness = resolveTransactionGroupCompleteness(
      loadedExpenses: feedState.items,
      hasMore: feedState.hasMore,
    );

    final chartActualExpenses = chartSourceState?.valueOrNull;
    final chartExpenses = shouldConvertChart && chartActualExpenses != null
        ? deriveTransactionsPageData(
            TransactionsPageFilterInput(
              baseExpenses: chartActualExpenses,
              projectedRecurringExpenses: const [],
              searchQuery: _debouncedSearchQuery,
              selectedCategory: selectedCategory,
              selectedType: selectedType,
              selectedCurrency: selectedCurrency,
              selectedCurrencies: selectedCurrencies,
              selectedDateFilter: _selectedDateFilter,
              customStart: _customStart,
              customEnd: _customEnd,
              now: userNow,
              financialMonthStartDay: financialMonthStartDay,
              pinnedHouseholdId: widget.householdId,
              activeAccountType: householdScope.activeAccountType,
              activeAccountHouseholdId: householdScope.activeAccountHouseholdId,
              selectedHouseholdId: householdScope.selectedHouseholdId,
            ),
          ).filteredExpenses
        : const <ExpenseEntry>[];

    final intervalGranularity =
        feedQuery.normalizedSummaryIntervalGranularity ?? 'yearly';
    final actualChartSummary = shouldConvertChart
        ? convertedRollupChartSummary ??
            summarizeTransactionsInCurrency(
              fxCoverage.convertibleRows(chartExpenses),
              targetCurrency: displayCurrency,
              rates: rateTable,
              intervalGranularity: intervalGranularity,
              roundEachRow: false,
            )
        : feedState.summary;
    final projectedChartExpenses = derivedData.filteredExpenses
        .where((expense) =>
            extractRecurringTransactionIdFromProjectedExpenseId(expense.id) !=
            null)
        .toList(growable: false);
    final chartSummary = addProjectedTransactionsToSummary(
      actualChartSummary,
      fxCoverage.convertibleRows(projectedChartExpenses),
      targetCurrency: displayCurrency,
      rates: rateTable,
      intervalGranularity: intervalGranularity,
      roundEachRow: false,
    );
    final isRecurringDedupeLoading = projectedRecurringExpenses.isNotEmpty &&
        recurringActualExpenses == null &&
        (recurringActualExpensesState?.isLoading ?? false);
    final isChartSourceLoading = isRecurringDedupeLoading ||
        _shouldShowChartSkeleton(
          feedQuery: feedQuery,
          feedState: feedState,
          isMultiCurrencySelection: shouldConvertChart,
          chartSourceState: chartSourceState,
        );
    final isChartSourceError = (chartSourceState?.valueOrNull == null &&
            (chartSourceState?.hasError ?? false)) ||
        (recurringActualExpenses == null &&
            (recurringActualExpensesState?.hasError ?? false));

    final availableCategories =
        _resolveAvailableCategories(
      userCategoryLists,
      feedState.items,
      chartSummary.categorySummaries,
    );
    final shouldShowCurrencyFlag = (selectedCurrencies?.length ?? 0) > 1;

    return _buildMainScaffold(
      colorScheme: colorScheme,
      contact: analyticsContact,
      feedQuery: feedQuery,
      feedState: feedState,
      derivedData: derivedData,
      fxCoverage: fxCoverage,
      isFxLoading: isFxLoading,
      groupCompleteness: groupCompleteness,
      completeGroupTotals: completeGroupTotals,
      shouldSuppressHeaderTotals: shouldSuppressHeaderTotals,
      chartSummary: chartSummary,
      isChartSourceLoading: isChartSourceLoading,
      isChartSourceError: isChartSourceError,
      availableCategories: availableCategories,
      currentUserId: currentUserId,
      accountLabelsById: accountLabelsById,
      recurringTransactionsById: recurringTransactionsById,
      occurrenceResolution: occurrenceResolution,
      shouldShowCurrencyFlag: shouldShowCurrencyFlag,
    );
  }

  List<String> _resolveAvailableCategories(
    UserCategoryLists? lists,
    List<ExpenseEntry> currentItems,
    List<TransactionsFeedCategorySummary> categorySummaries,
  ) {
    final expenseCategories =
        lists?.expenseCategories ?? getExpenseCategories();
    final incomeCategories = lists?.incomeCategories ?? getIncomeCategories();

    final merged = switch (selectedType) {
      'expense' => expenseCategories,
      'income' => incomeCategories,
      _ => {...expenseCategories, ...incomeCategories}.toList()..sort(),
    };

    return [
      'all',
      ...{
        ...merged,
        for (final item in currentItems) canonicalizeCategoryKey(item.category),
        for (final summary in categorySummaries)
          canonicalizeCategoryKey(summary.category),
        selectedCategory,
      }.where((category) => category.isNotEmpty && category != 'all'),
    ];
  }

  Widget _buildMainScaffold({
    required ColorScheme colorScheme,
    required UserContact? contact,
    required TransactionsFeedQuery feedQuery,
    required TransactionsFeedState feedState,
    required TransactionsPageDerivedData derivedData,
    required TransactionsFxCoverage fxCoverage,
    required bool isFxLoading,
    required TransactionGroupCompleteness groupCompleteness,
    required CompleteTransactionGroupTotals completeGroupTotals,
    required bool shouldSuppressHeaderTotals,
    required TransactionsFeedSummary chartSummary,
    required bool isChartSourceLoading,
    required bool isChartSourceError,
    required List<String> availableCategories,
    required String currentUserId,
    required Map<String, String> accountLabelsById,
    required Map<String, RecurringTransaction> recurringTransactionsById,
    required RecurringOccurrenceProjectionResolution occurrenceResolution,
    required bool shouldShowCurrencyFlag,
  }) {
    final expensesToExport = derivedData.filteredExpenses;
    final renderResult = _resolveTransactionRenderItems(derivedData);
    final visibleListItems = renderResult.items;
    final visibleListItemIndexByKey = renderResult.indexByKey;
    final isInitialTransactionsLoad =
        feedState.isLoading && !feedState.hasLoadedInitial;
    final hasSummaryError = isChartSourceError ||
        (!feedState.hasLoadedInitial && feedState.error != null);
    final hasResolvedSummary =
        feedState.hasLoadedInitial && !isChartSourceLoading && !hasSummaryError;
    final spendingCharts = selectedType == 'income'
        ? const SizedBox.shrink()
        : _buildSpendingCharts(
            colorScheme,
            chartSummary,
            intervalGranularity:
                feedQuery.normalizedSummaryIntervalGranularity ?? 'yearly',
            currency: fxCoverage.target,
            estimated: fxCoverage.rates.isStale && fxCoverage.spendingUsesFx,
            isLoading: (!hasResolvedSummary && !hasSummaryError) ||
                (hasResolvedSummary &&
                    fxCoverage.chartUnavailable &&
                    isFxLoading),
            hasError: hasSummaryError ||
                (hasResolvedSummary &&
                    fxCoverage.chartUnavailable &&
                    !isFxLoading),
          );

    String typeLabel(String type) => switch (type) {
          'expense' => context.l10n.expenses,
          'income' => context.l10n.income,
          _ => context.l10n.all,
        };

    final filterItems = <AdaptivePopupMenuItem>[
      ...['all', 'expense', 'income'].map((type) {
        final isSelected = selectedType == type;
        return AdaptivePopupMenuItem(
          label: '${context.l10n.type}: ${typeLabel(type)}',
          icon: isSelected
              ? (PlatformInfo.isIOS26OrHigher() ? 'checkmark' : Icons.check)
              : null,
          value: 'type_$type',
        );
      }),
    ];

    return StatusBarOverlayRegion(
        child: AdaptiveScaffold(
      // Remove default AppBar to use SliverAppBar for custom actions logic
      // appBar: null,
      body: Material(
        color: colorScheme.appleGroupedBackground,
        child: RefreshIndicator(
          onRefresh: _refreshActiveFeed,
          child: AutoPaginatedScroll(
            hasMore: feedState.hasMore,
            isLoading: feedState.isLoading,
            isLoadingMore: feedState.isLoadingMore,
            onLoadMore: _loadMoreTransactions,
            child: CustomScrollView(
              controller: _scrollController,
              key: const PageStorageKey('transactions_scroll'),
              slivers: [
                SliverAppBar(
                  pinned: true,
                  floating: true,
                  snap: true,
                  backgroundColor: colorScheme.appleGroupedBackground,
                  surfaceTintColor: colorScheme.surface.withValues(alpha: 0.0),
                  title: Text(
                    _isSelectionMode
                        ? '${_selectedIds.length} Selected'
                        : context.l10n.transactions,
                    style: TextStyle(
                        color: colorScheme.foreground,
                        fontWeight: FontWeight.bold),
                  ),
                  iconTheme: IconThemeData(color: colorScheme.foreground),
                  actions: [
                    if (!_isSelectionMode) ...[
                      if (expensesToExport.isNotEmpty)
                        IconButton(
                          icon: Icon(Icons.checklist_rounded,
                              color: colorScheme.foreground),
                          onPressed: () {
                            setState(() {
                              _isSelectionMode = true;
                              _selectedIds.clear();
                            });
                          },
                        ),
                      Semantics(
                        button: true,
                        label: context.l10n.type,
                        value: typeLabel(selectedType),
                        child: AdaptivePopupMenuButton.widget(
                          items: filterItems,
                          onSelected: (index, item) async {
                            final value = item.value as String;
                            if (value.startsWith('type_')) {
                              setState(() => selectedType = value.substring(5));
                            } else if (value == 'category_filter') {
                              _showFilterSheet(
                                context,
                                colorScheme,
                                availableCategories,
                              );
                            }
                          },
                          child: SizedBox.square(
                            dimension: 48,
                            child: Icon(Icons.filter_list_rounded,
                                color: colorScheme.foreground),
                          ),
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.file_download_rounded,
                            color: colorScheme.foreground),
                        onPressed: () => _exportTransactions(
                          feedQuery,
                          projectedRecurringExpenses: derivedData
                              .filteredExpenses
                              .where((expense) =>
                                  extractRecurringTransactionIdFromProjectedExpenseId(
                                    expense.id,
                                  ) !=
                                  null)
                              .toList(),
                        ),
                      ),
                    ] else ...[
                      IconButton(
                        icon: Icon(Icons.close, color: colorScheme.foreground),
                        onPressed: () {
                          setState(() {
                            _isSelectionMode = false;
                            _selectedIds.clear();
                          });
                        },
                      ),
                    ]
                  ],
                ),

                _buildUpcomingRecurringBannerSliver(colorScheme),

                // Search Bar
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      decoration: BoxDecoration(
                        color: colorScheme.card,
                        borderRadius: BorderRadius.circular(10),
                        boxShadow: [
                          BoxShadow(
                            color: colorScheme.homeCardShadow,
                            blurRadius: 10,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: TextField(
                        controller: _searchController,
                        onChanged: _onSearchChanged,
                        style: TextStyle(
                          color: colorScheme.foreground,
                          fontSize: 14,
                        ),
                        decoration: InputDecoration(
                          hintText: context.l10n.search,
                          hintStyle: TextStyle(
                            color: colorScheme.mutedForeground,
                            fontSize: 14,
                          ),
                          prefixIcon: Icon(Icons.search,
                              color: colorScheme.mutedForeground, size: 22),
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 8),
                        ),
                      ),
                    ),
                  ),
                ),

                // Date Filter Chips
                SliverToBoxAdapter(
                  child: _buildDateFilterChips(colorScheme),
                ),

                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: TransactionsPeriodSummary(
                      selectedType: selectedType,
                      periodLabel: _selectedPeriodLabel(context),
                      summary: hasResolvedSummary ? chartSummary : null,
                      currencyCode: fxCoverage.target,
                      hasError: hasSummaryError,
                      incomeUnavailable: fxCoverage.incomeUnavailable,
                      spendingUnavailable: fxCoverage.spendingUnavailable,
                      isFxLoading: isFxLoading,
                      incomeEstimated:
                          fxCoverage.rates.isStale && fxCoverage.incomeUsesFx,
                      spendingEstimated:
                          fxCoverage.rates.isStale && fxCoverage.spendingUsesFx,
                    ),
                  ),
                ),

                // Spending breakdown and trends are not income views.
                SliverToBoxAdapter(
                  child: MediaQuery.disableAnimationsOf(context)
                      ? spendingCharts
                      : AnimatedSize(
                          alignment: Alignment.topCenter,
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          child: spendingCharts,
                        ),
                ),

                // Transactions List Groups
                if (expensesToExport.isEmpty)
                  SliverToBoxAdapter(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32.0),
                        child: isInitialTransactionsLoad
                            ? const CircularProgressIndicator()
                            : Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.receipt_long_outlined,
                                    size: 64,
                                    color: colorScheme.mutedForeground,
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    feedState.error == null
                                        ? context.l10n.noTransactionsFound
                                        : context.l10n
                                            .failedToLoadHouseholdTransactions,
                                    style: TextStyle(
                                      fontSize: 16,
                                      color: feedState.error == null
                                          ? colorScheme.mutedForeground
                                          : colorScheme.destructive,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  )
                else
                  SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final item = visibleListItems[index];
                        if (item.isMonthHeader) {
                          return _buildMonthHeader(
                            context,
                            item.monthGroup!,
                            colorScheme,
                            key: ValueKey(item.key),
                          );
                        }
                        if (item.isDayHeader) {
                          final completeDayGroup = completeGroupTotals
                              .dayGroupFor(item.dayGroup!.date);
                          return _buildDayHeader(
                            context,
                            item.dayGroup!,
                            colorScheme,
                            key: ValueKey(item.key),
                            preferredTimezone: contact?.preferredTimezone,
                            fxCoverage: fxCoverage,
                            isFxLoading: isFxLoading,
                            isTotalComplete: !shouldSuppressHeaderTotals &&
                                groupCompleteness.isDayComplete(
                                  item.dayGroup!.date,
                                ),
                            totalOverrideGroup: completeDayGroup,
                          );
                        }

                        final displayExpense = item.expense!;
                        return _buildTransactionRow(
                          context,
                          displayExpense,
                          contact,
                          colorScheme,
                          key: ValueKey(item.key),
                          originalExpense: displayExpense,
                          currentUserId: currentUserId,
                          accountLabelsById: accountLabelsById,
                          recurringTransactionsById: recurringTransactionsById,
                          occurrenceResolution: occurrenceResolution,
                          shouldShowCurrencyFlag: shouldShowCurrencyFlag,
                          isFirst: item.isFirst,
                          isLast: item.isLast,
                        );
                      },
                      childCount: visibleListItems.length,
                      findChildIndexCallback: (key) {
                        final valueKey = key;
                        if (valueKey is! ValueKey<String>) {
                          return null;
                        }
                        return visibleListItemIndexByKey[valueKey.value];
                      },
                    ),
                  ),

                PaginatedLoadMoreSliverIndicator(
                  show: feedState.isLoadingMore,
                ),

                const SliverToBoxAdapter(child: SizedBox(height: 80)),
              ],
            ),
          ),
        ),
      ),
      floatingActionButton: _isSelectionMode && _selectedIds.isNotEmpty
          ? FloatingActionButton.extended(
              onPressed: _handleBulkDelete,
              backgroundColor: colorScheme.error,
              foregroundColor: colorScheme.onError,
              elevation: 4,
              icon: const Icon(Icons.delete_outline_rounded),
              label: Text('${context.l10n.delete} (${_selectedIds.length})'),
            )
          : null,
    ));
  }

  Widget _buildMonthHeader(
    BuildContext context,
    MonthTransactionGroup group,
    ColorScheme colorScheme, {
    Key? key,
  }) {
    final locale = Localizations.localeOf(context).toString();
    final dateLabel = formatMonthHeader(group.monthStart, locale: locale);

    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Text(
        dateLabel,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: colorScheme.mutedForeground,
          letterSpacing: -0.2,
        ),
      ),
    );
  }

  Widget _buildDayHeader(
    BuildContext context,
    DayTransactionGroup group,
    ColorScheme colorScheme, {
    Key? key,
    required String? preferredTimezone,
    required TransactionsFxCoverage fxCoverage,
    required bool isFxLoading,
    bool isTotalComplete = true,
    DayTransactionGroup? totalOverrideGroup,
  }) {
    final now = effectiveNow(preferredTimezone: preferredTimezone);
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final date = DateTime(group.date.year, group.date.month, group.date.day);
    String dateLabel;

    if (date == today) {
      dateLabel = context.l10n.today;
    } else if (date == yesterday) {
      dateLabel = context.l10n.yesterday;
    } else {
      final locale = Localizations.localeOf(context).toString();
      dateLabel = DateFormat.MMMd(locale).format(date);
    }

    final hasFullGroup = isTotalComplete || totalOverrideGroup != null;
    final entries = (totalOverrideGroup ?? group).expenses;
    final total = hasFullGroup
        ? convertedTransactionDayNet(
            entries, fxCoverage.rates, fxCoverage.target)
        : null;
    final approximate = fxCoverage.rates.isStale &&
        entries.any((entry) =>
            !entry.id.startsWith('transfer:') &&
            entry.amount != 0 &&
            (entry.countsTowardIncome || entry.spendingEffect != 0) &&
            entry.currency?.trim().toUpperCase() != fxCoverage.target);
    final prefix = approximate ? '≈ ' : '';
    final totalString = total != null
        ? '$prefix${formatTransactionsAmount(context, total, fxCoverage.target)}'
        : hasFullGroup && !isFxLoading
            ? context.l10n.failedToLoad
            : null;

    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Row(
        children: [
          Flexible(
              child: Text(
            dateLabel,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: colorScheme.mutedForeground,
            ),
          )),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              height: 1,
              color: colorScheme.outline.withValues(alpha: 0.15),
            ),
          ),
          if (totalString != null) ...[
            const SizedBox(width: 8),
            Flexible(
                child: Text(
              totalString,
              textAlign: TextAlign.end,
              semanticsLabel: total == null
                  ? null
                  : '$prefix${formatTransactionsAmount(context, total, fxCoverage.target, useCurrencyCode: true)}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: colorScheme.mutedForeground,
              ),
            )),
          ],
        ],
      ),
    );
  }

  Widget _buildTransactionRow(
    BuildContext context,
    ExpenseEntry item,
    UserContact? contact,
    ColorScheme colorScheme, {
    Key? key,
    required ExpenseEntry originalExpense,
    required String currentUserId,
    required Map<String, String> accountLabelsById,
    required Map<String, RecurringTransaction> recurringTransactionsById,
    required RecurringOccurrenceProjectionResolution occurrenceResolution,
    required bool shouldShowCurrencyFlag,
    required bool isFirst,
    required bool isLast,
  }) {
    final radius = BorderRadius.vertical(
      top: isFirst ? const Radius.circular(10) : Radius.zero,
      bottom: isLast ? const Radius.circular(10) : Radius.zero,
    );
    final shouldShadow = isFirst || isLast;

    return Container(
      key: key,
      margin: EdgeInsets.fromLTRB(16, 0, 16, isLast ? 16 : 0),
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        color: colorScheme.homeCardSurface,
        borderRadius: radius,
        boxShadow:
            Theme.of(context).brightness == Brightness.dark || !shouldShadow
                ? null
                : [
                    BoxShadow(
                      color: colorScheme.homeCardShadow,
                      blurRadius: 32,
                      offset: const Offset(0, 8),
                      spreadRadius: -4,
                    )
                  ],
      ),
      child: _buildTransactionItem(
        context,
        item,
        contact,
        originalExpense: originalExpense,
        currentUserId: currentUserId,
        accountLabelsById: accountLabelsById,
        recurringTransactionsById: recurringTransactionsById,
        occurrenceResolution: occurrenceResolution,
        shouldShowCurrencyFlag: shouldShowCurrencyFlag,
        isLast: isLast,
      ),
    );
  }

  Future<void> _handleBulkDelete() async {
    if (_selectedIds.isEmpty) return;

    final dialogResult = await MonekoAlertDialog.show(
      context: context,
      title:
          '${context.l10n.delete} ${_selectedIds.length} ${context.l10n.transactions}?',
      description: context.l10n.confirmDeleteExpense,
      confirmLabel: context.l10n.delete,
      cancelLabel: context.l10n.cancel,
      isDestructive: true,
    );

    final confirmed = dialogResult?.confirmed == true;

    if (!confirmed) return;

    final selectedIds = Set<String>.from(_selectedIds);
    final selectedExpenses = _baseExpenses
        .where((expense) => selectedIds.contains(expense.id))
        .toList(growable: false);
    if (selectedExpenses.isEmpty) return;

    setState(() {
      _optimisticallyDeletedIds.addAll(selectedIds);
      _isSelectionMode = false;
      _selectedIds.clear();
    });
    _showRootSuccessToast('Transactions deleted successfully');

    final success = await ref
        .read(transactionEditProvider.notifier)
        .deleteExpensesOptimistically(selectedExpenses);

    if (!mounted) return;

    if (!success) {
      setState(() {
        _optimisticallyDeletedIds.removeAll(selectedIds);
      });
      final error = ref.read(transactionEditProvider).error;
      _showRootErrorToast(
        ErrorHandler.getUserFriendlyMessage(
          error,
          context: BackendErrorContext.deleteExpense,
        ),
      );
    } else {
      await _refreshActiveFeed();
    }
  }

  Future<void> _handleSingleDelete(ExpenseEntry expense) async {
    final l10n = context.l10n;

    final result = await MonekoAlertDialog.show(
      context: context,
      title: l10n.delete,
      description: l10n.confirmDeleteExpense,
      confirmLabel: l10n.delete,
      isDestructive: true,
    );

    if (result?.confirmed != true) return;

    setState(() {
      _optimisticallyDeletedIds.add(expense.id);
    });
    _showRootSuccessToast(l10n.transactionDeleted);

    final success = await ref
        .read(transactionEditProvider.notifier)
        .deleteExpensesOptimistically([expense]);

    if (!mounted) return;

    if (!success) {
      setState(() {
        _optimisticallyDeletedIds.remove(expense.id);
      });
      final error = ref.read(transactionEditProvider).error;
      _showRootErrorToast(
        ErrorHandler.getUserFriendlyMessage(
          error,
          context: BackendErrorContext.deleteExpense,
        ),
      );
    } else {
      await _refreshActiveFeed();
    }
  }

  Widget _buildDateFilterChips(ColorScheme colorScheme) {
    return Padding(
      padding: const EdgeInsets.only(top: 8.0),
      child: SingleChildScrollView(
        key: _dateFilterScrollViewKey,
        controller: _dateFilterScrollController,
        scrollDirection: Axis.horizontal,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              for (final filter in _dateFilterOptions) ...[
                _buildDateFilterChip(colorScheme, filter),
                if (filter != _dateFilterOptions.last) const SizedBox(width: 8),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDateFilterChip(
    ColorScheme colorScheme,
    DateRangeFilter filter,
  ) {
    final isSelected = _selectedDateFilter == filter;

    String label;
    if (filter == DateRangeFilter.custom &&
        _customStart != null &&
        _customEnd != null &&
        isSelected) {
      label = _selectedPeriodLabel(context);
    } else {
      label = filter.getLabel(context);
    }

    return Semantics(
      key: _dateFilterChipKeys[filter],
      selected: isSelected,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () async {
          if (filter == DateRangeFilter.custom) {
            final result = await showDateRangePicker(
              context: context,
              firstDate: DateTime(2000),
              lastDate: effectiveNow(
                preferredTimezone:
                    ref.read(analyticsProvider).contact?.preferredTimezone,
              ),
              initialDateRange: _customStart != null && _customEnd != null
                  ? DateTimeRange(start: _customStart!, end: _customEnd!)
                  : null,
            );
            if (!mounted) return;
            if (result != null) {
              setState(() {
                _selectedDateFilter = DateRangeFilter.custom;
                _customStart = result.start;
                _customEnd = result.end;
              });
              unawaited(_persistDateFilterPreference());
            }
          } else {
            setState(() {
              _selectedDateFilter = filter;
              _customStart = null;
              _customEnd = null;
            });
            unawaited(_persistDateFilterPreference());
          }
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: isSelected ? colorScheme.primary : colorScheme.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isSelected
                  ? colorScheme.primary
                  : colorScheme.border.withValues(alpha: 0.4),
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
              color: isSelected
                  ? colorScheme.primaryForeground
                  : colorScheme.foreground,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSpendingCharts(
    ColorScheme colorScheme,
    TransactionsFeedSummary summary, {
    required String intervalGranularity,
    required String currency,
    required bool estimated,
    required bool isLoading,
    required bool hasError,
  }) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Stack(
        children: [
          ExcludeSemantics(
            excluding: hasError || isLoading,
            child: IgnorePointer(
              ignoring: hasError || isLoading,
              child: _buildChart(
                colorScheme,
                summary,
                intervalGranularity: intervalGranularity,
                currency: currency,
                estimated: estimated,
                isLoading: isLoading,
              ),
            ),
          ),
          if (hasError)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colorScheme.card.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Center(
                  child: Text(
                    context.l10n.failedToLoad,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colorScheme.destructive),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildChart(
    ColorScheme colorScheme,
    TransactionsFeedSummary summary, {
    required String intervalGranularity,
    required String currency,
    required bool estimated,
    required bool isLoading,
  }) {
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final pageHeights = [
      TransactionsPieChart.contentHeight(largeText) + 24,
      280.0,
      280.0
    ];
    final l10n = context.l10n;
    final chartLabels = [
      l10n.spendingBreakdown,
      l10n.spendingTrend,
      l10n.spending
    ];
    final hasPeriodTotals = summary.periodTotals.isNotEmpty;
    final periods =
        hasPeriodTotals ? summary.periodTotals : summary.yearlyPeriodTotals;
    final granularity = hasPeriodTotals ? intervalGranularity : 'yearly';
    String displayAmount(double amount) =>
        '${estimated ? '≈ ' : ''}${formatTransactionsAmount(context, amount, currency)}';

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.card,
        borderRadius: BorderRadius.circular(10), // Radius 10
        boxShadow: Theme.of(context).brightness == Brightness.dark
            ? null
            : [
                BoxShadow(
                  color: Theme.of(context).shadowColor.withValues(alpha: 0.08),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                )
              ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _ExpandablePageView(
            controller: _chartPageController,
            currentPage: currentChartIndex,
            pageHeights: pageHeights,
            itemCount: 3,
            onPageChanged: (index) {
              setState(() {
                currentChartIndex = index;
              });
            },
            itemBuilder: (context, index) {
              switch (index) {
                case 0:
                  return Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: _buildPieChart(
                        colorScheme, summary, isLoading, currency, estimated),
                  );
                case 1:
                  return Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: _buildLineChart(
                      colorScheme,
                      periods,
                      granularity,
                      isLoading,
                      displayAmount,
                    ),
                  );
                default:
                  return Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: _buildBarChart(
                      colorScheme,
                      periods,
                      granularity,
                      isLoading,
                      displayAmount,
                    ),
                  );
              }
            },
          ),
          const SizedBox(height: 16),
          // Carousel indicators
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(chartLabels.length, (index) {
              return Semantics(
                selected: currentChartIndex == index,
                child: IconButton(
                  tooltip: chartLabels[index],
                  color: currentChartIndex == index
                      ? colorScheme.primary
                      : colorScheme.foreground,
                  onPressed: () {
                    if (!_chartPageController.hasClients) return;
                    if (MediaQuery.disableAnimationsOf(context)) {
                      _chartPageController.jumpToPage(index);
                    } else {
                      _chartPageController.animateToPage(
                        index,
                        duration: const Duration(milliseconds: 280),
                        curve: Curves.easeInOut,
                      );
                    }
                  },
                  icon: Icon([
                    Icons.donut_small_rounded,
                    Icons.show_chart_rounded,
                    Icons.bar_chart_rounded,
                  ][index]),
                ),
              );
            }),
          ),
          if (!isLoading && currentChartIndex != 0 && periods.isNotEmpty)
            _buildChartDetails(periods, granularity, displayAmount),
        ],
      ),
    );
  }

  Widget _buildPieChart(
    ColorScheme colorScheme,
    TransactionsFeedSummary summary,
    bool isLoading,
    String currency,
    bool estimated,
  ) {
    final categorySummaries = summary.categorySummaries
        .map(
          (category) => CategorySummary(
            category: category.category,
            amount: category.amount,
            transactionCount: category.transactionCount,
            color: getCategoryColor(category.category, context),
          ),
        )
        .toList();

    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: TransactionsPieChart(
        colorScheme: colorScheme,
        expenses: const <ExpenseEntry>[],
        selectedCurrency: currency,
        isEstimated: estimated,
        periodLabel: _selectedPeriodLabel(context),
        categorySummariesOverride: categorySummaries,
        totalSpentOverride: summary.expenseTotal,
        currencyTypeTotals: summary.currencyTypeTotals,
        initialDateFilter: _selectedDateFilter,
        initialStartDate: _customStart,
        initialEndDate: _customEnd,
        isLoading: isLoading,
      ),
    );
  }

  String _formatYAxisValue(double value) =>
      formatLocalizedCompactNumber(context, value);

  Widget _buildChartDetails(Map<DateTime, double> periods, String granularity,
      String Function(double) displayAmount) {
    final dates = periods.keys.toList()..sort();
    var cumulative = 0.0;
    return Material(
      type: MaterialType.transparency,
      child: ExpansionTile(
        key: const PageStorageKey<String>('transactions-spending-chart-details'),
        title: Text(context.l10n.details),
        childrenPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final date in dates)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('${_formatChartPeriod(date, granularity)} · '
                  '${displayAmount(currentChartIndex == 1 ? cumulative += periods[date]! : periods[date]!)}'),
            ),
        ],
      ),
    );
  }

  String _formatChartPeriod(DateTime date, String intervalGranularity) {
    final locale = Localizations.localeOf(context).toString();
    switch (intervalGranularity) {
      case 'daily':
      case 'weekly':
        return DateFormat.yMMMd(locale).format(date);
      case 'monthly':
        return DateFormat.yMMM(locale).format(date);
      case 'yearly':
      default:
        return DateFormat.y(locale).format(date);
    }
  }

  Widget _buildLineChart(
    ColorScheme colorScheme,
    Map<DateTime, double> periodTotals,
    String chartIntervalType,
    bool isLoading,
    String Function(double) displayAmount,
  ) {
    var sortedDates = periodTotals.keys.toList()..sort();
    var isEmptyChart = false;

    if (isLoading && sortedDates.isEmpty) {
      final now = DateTime.now();
      sortedDates =
          List.generate(6, (i) => DateTime(now.year, now.month - (5 - i), 1))
            ..sort();
      periodTotals = {for (var d in sortedDates) d: 0.0};
    } else if (sortedDates.isEmpty) {
      final now = DateTime.now();
      sortedDates =
          List.generate(6, (i) => DateTime(now.year, now.month - (5 - i), 1))
            ..sort();
      periodTotals = {for (var d in sortedDates) d: 0.0};
      isEmptyChart = true;
    }

    // Calculate cumulative spending
    double cumulative = 0;
    final cumulativeData = <FlSpot>[];
    for (var i = 0; i < sortedDates.length; i++) {
      final date = sortedDates[i];
      cumulative += periodTotals[date] ?? 0;
      cumulativeData.add(FlSpot(i.toDouble(), cumulative));
    }

    return Skeletonizer(
      enabled: isLoading,
      child: Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: LineChart(
          LineChartData(
            lineTouchData: LineTouchData(
              enabled: !isLoading && !isEmptyChart,
              touchTooltipData: LineTouchTooltipData(
                fitInsideHorizontally: true,
                fitInsideVertically: true,
                getTooltipColor: (_) => colorScheme.card,
                tooltipBorder: BorderSide(color: colorScheme.border),
                getTooltipItems: (spots) => spots.map((spot) {
                  final index = spot.spotIndex;
                  if (index < 0 || index >= sortedDates.length) return null;
                  return LineTooltipItem(
                    '${_formatChartPeriod(sortedDates[index], chartIntervalType)}\n'
                    '${displayAmount(cumulativeData[index].y)}',
                    TextStyle(color: colorScheme.foreground),
                  );
                }).toList(),
              ),
            ),
            gridData: FlGridData(
              show: true,
              drawVerticalLine: false,
              horizontalInterval: cumulative > 0 ? cumulative / 4 : 100,
              getDrawingHorizontalLine: (value) {
                return FlLine(
                  color: colorScheme.border.withValues(alpha: 0.3),
                  strokeWidth: 1,
                  dashArray: [5, 5],
                );
              },
            ),
            titlesData: FlTitlesData(
              leftTitles:
                  const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              rightTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 50,
                  getTitlesWidget: (value, meta) {
                    return Text(
                      _formatYAxisValue(value),
                      style: TextStyle(
                        fontSize: 10,
                        color: colorScheme.mutedForeground,
                      ),
                    );
                  },
                ),
              ),
              topTitles:
                  const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  interval:
                      1, // Show all data points (already bucketed to 6-7 points)
                  getTitlesWidget: (value, meta) {
                    if (value.toInt() >= sortedDates.length) {
                      return const SizedBox();
                    }
                    final date = sortedDates[value.toInt()];
                    return Text(
                      _formatChartPeriod(date, chartIntervalType),
                      style: TextStyle(
                        fontSize: 10,
                        color: colorScheme.mutedForeground,
                      ),
                    );
                  },
                ),
              ),
            ),
            borderData: FlBorderData(show: false),
            lineBarsData: [
              LineChartBarData(
                spots: cumulativeData,
                isCurved: true,
                color: isEmptyChart
                    ? colorScheme.muted.withValues(alpha: 0.72)
                    : AppTheme.monekoPrimary,
                barWidth: isEmptyChart ? 2 : 3,
                dotData: FlDotData(
                  show: !isEmptyChart,
                  getDotPainter: (spot, percent, barData, index) {
                    if (index == cumulativeData.length - 1) {
                      return FlDotCirclePainter(
                        radius: 7,
                        color: AppTheme.danger,
                        strokeWidth: 3,
                        strokeColor: colorScheme.onError,
                      );
                    }
                    return FlDotCirclePainter(
                      radius: 0,
                      color: colorScheme.surface.withValues(alpha: 0.0),
                    );
                  },
                ),
                belowBarData: BarAreaData(
                  show: true,
                  gradient: LinearGradient(
                    colors: [
                      isEmptyChart
                          ? colorScheme.muted.withValues(alpha: 0.08)
                          : AppTheme.monekoPrimary.withValues(alpha: 0.28),
                      isEmptyChart
                          ? colorScheme.muted.withValues(alpha: 0.0)
                          : AppTheme.monekoPrimary.withValues(alpha: 0.0),
                    ],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
              ),
            ],
            minY: cumulativeData.fold(0.0, (minY, spot) => min(minY, spot.y)) *
                1.25,
            maxY: max(
                1.0,
                cumulativeData.fold(0.0, (maxY, spot) => max(maxY, spot.y)) *
                    1.25),
          ),
        ),
      ),
    );
  }

  Widget _buildBarChart(
    ColorScheme colorScheme,
    Map<DateTime, double> periodTotals,
    String chartIntervalType,
    bool isLoading,
    String Function(double) displayAmount,
  ) {
    final periodDates = <String, DateTime>{};
    final periodLabels = <String, double>{};
    var isEmptyChart = false;

    if (isLoading && periodTotals.isEmpty) {
      final now = DateTime.now();
      for (var i = 0; i < 6; i++) {
        final date = DateTime(now.year, now.month - (5 - i), 1);
        final label = _formatChartPeriod(date, chartIntervalType);
        periodDates[label] = date;
        periodLabels[label] = 100.0; // dummy value for skeleton
      }
    } else if (periodTotals.isEmpty) {
      isEmptyChart = true;
      final now = DateTime.now();
      for (var i = 0; i < 6; i++) {
        final date = DateTime(now.year, now.month - (5 - i), 1);
        final label = _formatChartPeriod(date, chartIntervalType);
        periodDates[label] = date;
        periodLabels[label] = 0.25;
      }
    } else {
      for (final entry in periodTotals.entries) {
        final label = _formatChartPeriod(entry.key, chartIntervalType);
        periodDates[label] = entry.key;
        periodLabels[label] = entry.value;
      }
    }

    final sortedPeriods = periodLabels.keys.toList()
      ..sort(
          (left, right) => periodDates[left]!.compareTo(periodDates[right]!));
    final barData = BarChartPeriodData(
      periodTotals: periodLabels,
      periodDates: periodDates,
      sortedPeriods: sortedPeriods,
    );

    final maxValue =
        barData.periodTotals.values.reduce((a, b) => a > b ? a : b);
    final minValue = barData.periodTotals.values.fold(0.0, min);

    // Calculate dynamic Y-axis max and interval to prevent overlapping
    double chartMaxY;
    double interval;

    if (maxValue <= 0) {
      chartMaxY = 10;
      interval = 2;
    } else if (maxValue <= 50) {
      // For small values (0-50), use increments of 10
      chartMaxY = ((maxValue / 10).ceil() * 10).toDouble();
      interval = chartMaxY / 5;
    } else if (maxValue <= 100) {
      // For values 50-100, use increments of 20
      chartMaxY = ((maxValue / 20).ceil() * 20).toDouble();
      interval = chartMaxY / 5;
    } else if (maxValue <= 500) {
      // For values 100-500, use increments of 100
      chartMaxY = ((maxValue / 100).ceil() * 100).toDouble();
      interval = chartMaxY / 5;
    } else if (maxValue <= 1000) {
      // For values 500-1000, use increments of 200
      chartMaxY = ((maxValue / 200).ceil() * 200).toDouble();
      interval = chartMaxY / 5;
    } else {
      // For larger values, round to nearest significant figure
      final magnitude = (maxValue / 5).ceilToDouble();
      final powerOf10 = pow(10, (log(magnitude) / ln10).floor());
      interval = ((magnitude / powerOf10).ceil() * powerOf10).toDouble();
      chartMaxY = interval * 5;
    }

    if (minValue < 0) interval = max(interval, -minValue / 5);
    final chartMinY = (minValue / interval).floor() * interval;

    return Skeletonizer(
      enabled: isLoading,
      child: Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: BarChart(
          BarChartData(
            barTouchData: BarTouchData(
              enabled: !isLoading && !isEmptyChart,
              touchTooltipData: BarTouchTooltipData(
                fitInsideHorizontally: true,
                fitInsideVertically: true,
                getTooltipColor: (_) => colorScheme.card,
                tooltipBorder: BorderSide(color: colorScheme.border),
                getTooltipItem: (group, groupIndex, rod, rodIndex) {
                  if (group.x < 0 || group.x >= barData.sortedPeriods.length) {
                    return null;
                  }
                  final period = barData.sortedPeriods[group.x];
                  return BarTooltipItem(
                    '$period\n'
                    '${displayAmount(barData.periodTotals[period]!)}',
                    TextStyle(color: colorScheme.foreground),
                  );
                },
              ),
            ),
            alignment: BarChartAlignment.spaceAround,
            minY: chartMinY,
            maxY: chartMaxY,
            barGroups: barData.sortedPeriods.asMap().entries.map((entry) {
              final index = entry.key;
              final period = entry.value;
              final value = barData.periodTotals[period] ?? 0;

              return BarChartGroupData(
                x: index,
                barRods: [
                  BarChartRodData(
                    toY: value,
                    color: isEmptyChart
                        ? colorScheme.muted.withValues(alpha: 0.44)
                        : colorScheme.success,
                    width: 40,
                    borderRadius: value < 0
                        ? const BorderRadius.vertical(
                            bottom: Radius.circular(4))
                        : const BorderRadius.vertical(top: Radius.circular(4)),
                  ),
                ],
              );
            }).toList(),
            titlesData: FlTitlesData(
              leftTitles:
                  const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              rightTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 50,
                  interval: interval,
                  getTitlesWidget: (value, meta) {
                    // Only show labels at intervals to avoid clutter
                    if ((value % interval).abs() > 0.01) {
                      return const SizedBox();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Text(
                        _formatYAxisValue(value),
                        style: TextStyle(
                          fontSize: 10,
                          color: colorScheme.mutedForeground,
                        ),
                      ),
                    );
                  },
                ),
              ),
              topTitles:
                  const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  getTitlesWidget: (value, meta) {
                    if (value.toInt() >= barData.sortedPeriods.length) {
                      return const SizedBox();
                    }
                    return Text(
                      barData.sortedPeriods[value.toInt()],
                      style: TextStyle(
                        fontSize: 10,
                        color: colorScheme.mutedForeground,
                      ),
                    );
                  },
                ),
              ),
            ),
            gridData: FlGridData(
              show: true,
              drawVerticalLine: false,
              horizontalInterval: interval,
              getDrawingHorizontalLine: (value) {
                return FlLine(
                  color: colorScheme.border.withValues(alpha: 0.3),
                  strokeWidth: 1,
                  dashArray: [5, 5],
                );
              },
            ),
            borderData: FlBorderData(show: false),
          ),
        ),
      ),
    );
  }

  Widget _buildTransactionItem(
    BuildContext context,
    ExpenseEntry expense,
    UserContact? contact, {
    required ExpenseEntry originalExpense,
    required String currentUserId,
    required Map<String, String> accountLabelsById,
    required Map<String, RecurringTransaction> recurringTransactionsById,
    required RecurringOccurrenceProjectionResolution occurrenceResolution,
    required bool shouldShowCurrencyFlag,
    bool isLast = false,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final displayDateTime = composeTransactionDisplayDateTime(
      transactionDate: expense.date,
      createdAt: expense.createdAt,
      preferredTimezone: contact?.preferredTimezone,
    );

    final isIncome = (expense.type ?? 'expense').toLowerCase() == 'income';
    final isYou = widget.householdId != null &&
        expense.userId != null &&
        expense.userId == currentUserId;

    final isSelected = _selectedIds.contains(expense.id);
    final recurringId = extractRecurringTransactionIdFromProjectedExpenseId(
      expense.id,
    );
    final projectedRecurringTransaction =
        recurringId == null ? null : recurringTransactionsById[recurringId];
    final isProjectedRecurring = projectedRecurringTransaction != null;
    final accountLabel =
        (expense.walletId != null && expense.walletId!.isNotEmpty)
            ? accountLabelsById[expense.walletId!] ?? expense.accountName
            : expense.accountName;

    return Slidable(
      key: ValueKey(expense.id),
      enabled: !_isSelectionMode && !isProjectedRecurring,
      endActionPane: ActionPane(
        motion: const ScrollMotion(),
        extentRatio: 0.22,
        children: [
          SlidableAction(
            onPressed: (_) => _handleSingleDelete(originalExpense),
            backgroundColor: colorScheme.error,
            foregroundColor: colorScheme.onError,
            icon: Icons.delete,
            spacing: 2,
            borderRadius: BorderRadius.zero,
          ),
        ],
      ),
      child: Material(
        color: isSelected
            ? colorScheme.primary.withValues(alpha: 0.1)
            : colorScheme.surface.withValues(alpha: 0.0),
        child: InkWell(
          onTap: () {
            if (_isSelectionMode) {
              if (isProjectedRecurring) return;
              setState(() {
                if (isSelected) {
                  _selectedIds.remove(expense.id);
                } else {
                  _selectedIds.add(expense.id);
                }
              });
            } else {
              if (isProjectedRecurring) {
                _openRecurringTransactionEditor(projectedRecurringTransaction);
              } else {
                unawaited(
                  showTransactionDetailsSheet(
                    context,
                    expense: originalExpense,
                    recurringTransactionsById: recurringTransactionsById,
                    recurringOccurrence: occurrenceResolution
                        .occurrencesByActualTransactionId[originalExpense.id],
                    recurringIdForOccurrence: occurrenceResolution
                        .recurringIdsByActualTransactionId[originalExpense.id],
                    contact: contact,
                  ).then((didMutate) async {
                    if (!mounted || didMutate != true) {
                      return;
                    }
                    await _refreshActiveFeed();
                  }),
                );
              }
            }
          },
          onLongPress: () {
            if (isProjectedRecurring) return;
            if (_isSelectionMode) {
              setState(() {
                if (isSelected) {
                  _selectedIds.remove(expense.id);
                } else {
                  _selectedIds.add(expense.id);
                }
              });
              return;
            }

            setState(() {
              _isSelectionMode = true;
              _selectedIds.add(expense.id);
            });
          },
          child: Container(
            padding: EdgeInsets.zero,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 0),
                  child: Row(
                    children: [
                      // Selection Checkbox
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        width: _isSelectionMode ? 32 : 0,
                        height: _isSelectionMode ? 56 : 0,
                        margin:
                            EdgeInsets.only(right: _isSelectionMode ? 12 : 0),
                        child: _isSelectionMode
                            ? Center(
                                child: Container(
                                  width: 22,
                                  height: 22,
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? colorScheme.primary
                                        : colorScheme.surface
                                            .withValues(alpha: 0.0),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: isSelected
                                          ? colorScheme.primary
                                          : colorScheme.outline
                                              .withValues(alpha: 0.5),
                                      width: 2,
                                    ),
                                  ),
                                  child: isSelected
                                      ? Icon(Icons.check,
                                          size: 16,
                                          color: colorScheme.onPrimary)
                                      : null,
                                ),
                              )
                            : null,
                      ),
                      Expanded(
                        child: TransactionListTile(
                          onTap: null, // Tap handled by parent InkWell
                          category: expense.category ?? 'uncategorized',
                          title: getCategoryTranslation(
                              context, expense.category ?? 'uncategorized'),
                          description: expense.rawText,
                          date: displayDateTime,
                          amount: expense.amount,
                          currency: expense.currency ?? 'USD',
                          useLocalizedAmount: true,
                          isIncome: isIncome,
                          showYouLabel: isYou,
                          showRecurringChip:
                              shouldShowRecurringChipForExpense(expense),
                          showPendingChip: expense.isProviderPending,
                          showCurrencyFlag: shouldShowCurrencyFlag,
                          accountLabel: accountLabel,
                          merchantId: expense.merchantId,
                          merchantDomain: expense.merchantDomain,
                          merchantLogoUrl: expense.merchantLogoUrl,
                          merchantStructuredName:
                              expense.merchantStructuredName,
                          merchantName: expense.merchant,
                          categoryIconKey: expense.categoryIconKey,
                          useCustomCategoryStyleOverrides:
                              expense.householdId?.trim().isEmpty ?? true,
                        ),
                      ),
                    ],
                  ),
                ),
                // Inset Divider
                if (!isLast)
                  Divider(
                    height: 1,
                    thickness: 0.5,
                    indent: 56, // Indent 56px per spec
                    color: colorScheme.border.withValues(alpha: 0.2),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showFilterSheet(
    BuildContext context,
    ColorScheme colorScheme,
    List<String> availableCategories,
  ) {
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      backgroundColor: colorScheme.sheetBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        context.l10n.filterTransactions,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: colorScheme.foreground,
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.close, color: colorScheme.foreground),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    context.l10n.category,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.foreground,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: availableCategories.map((category) {
                      final isSelected = selectedCategory == category;
                      return GestureDetector(
                        onTap: () {
                          setState(() {
                            selectedCategory = category;
                          });
                          setModalState(() {});
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 8),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? colorScheme.primary
                                : colorScheme.muted,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: isSelected
                                  ? colorScheme.primary
                                  : colorScheme.border,
                            ),
                          ),
                          child: Text(
                            category.toLowerCase() == 'all'
                                ? context.l10n.allCategories
                                : getCategoryTranslation(context, category),
                            style: TextStyle(
                              color: isSelected
                                  ? colorScheme.primaryForeground
                                  : colorScheme.foreground,
                              fontWeight: isSelected
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: PrimaryAdaptiveButton(
                          onPressed: () {
                            setState(() {
                              selectedCategory = 'all';
                              searchQuery = '';
                              _debouncedSearchQuery = '';
                              _searchDebounce?.cancel();
                              _searchController.clear();
                              _selectedDateFilter = DateRangeFilter.last7Days;
                              _customStart = null;
                              _customEnd = null;
                            });
                            unawaited(_persistDateFilterPreference());
                            Navigator.pop(context);
                          },
                          child: Text(context.l10n.reset),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: PrimaryAdaptiveButton(
                          onPressed: () => Navigator.pop(context),
                          child: Text(context.l10n.apply),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _TransactionsFilterCacheKey {
  final String searchQuery;
  final String selectedCategory;
  final String selectedType;
  final String? selectedCurrency;
  final List<String>? selectedCurrencies;
  final DateRangeFilter selectedDateFilter;
  final DateTime? customStart;
  final DateTime? customEnd;
  final String? pinnedHouseholdId;
  final ActiveWalletType activeAccountType;
  final String? activeAccountHouseholdId;
  final String? selectedHouseholdId;
  final DateTime dayAnchor;
  final int financialMonthStartDay;

  const _TransactionsFilterCacheKey({
    required this.searchQuery,
    required this.selectedCategory,
    required this.selectedType,
    required this.selectedCurrency,
    required this.selectedCurrencies,
    required this.selectedDateFilter,
    required this.customStart,
    required this.customEnd,
    required this.pinnedHouseholdId,
    required this.activeAccountType,
    required this.activeAccountHouseholdId,
    required this.selectedHouseholdId,
    required this.dayAnchor,
    required this.financialMonthStartDay,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }

    return other is _TransactionsFilterCacheKey &&
        searchQuery == other.searchQuery &&
        selectedCategory == other.selectedCategory &&
        selectedType == other.selectedType &&
        selectedCurrency == other.selectedCurrency &&
        _listEquals(selectedCurrencies, other.selectedCurrencies) &&
        selectedDateFilter == other.selectedDateFilter &&
        customStart == other.customStart &&
        customEnd == other.customEnd &&
        pinnedHouseholdId == other.pinnedHouseholdId &&
        activeAccountType == other.activeAccountType &&
        activeAccountHouseholdId == other.activeAccountHouseholdId &&
        selectedHouseholdId == other.selectedHouseholdId &&
        dayAnchor == other.dayAnchor &&
        financialMonthStartDay == other.financialMonthStartDay;
  }

  @override
  int get hashCode => Object.hash(
        searchQuery,
        selectedCategory,
        selectedType,
        selectedCurrency,
        Object.hashAll(selectedCurrencies ?? const <String>[]),
        selectedDateFilter,
        customStart,
        customEnd,
        pinnedHouseholdId,
        activeAccountType,
        activeAccountHouseholdId,
        selectedHouseholdId,
        dayAnchor,
        financialMonthStartDay,
      );
}

bool _listEquals(List<String>? left, List<String>? right) {
  if (identical(left, right)) return true;
  if (left == null || right == null || left.length != right.length) {
    return false;
  }
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

class _TransactionsDerivedCacheKey {
  final int baseExpensesSignature;
  final int projectedRecurringExpensesSignature;
  final _TransactionsFilterCacheKey filterCacheKey;

  const _TransactionsDerivedCacheKey({
    required this.baseExpensesSignature,
    required this.projectedRecurringExpensesSignature,
    required this.filterCacheKey,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }

    return other is _TransactionsDerivedCacheKey &&
        baseExpensesSignature == other.baseExpensesSignature &&
        projectedRecurringExpensesSignature ==
            other.projectedRecurringExpensesSignature &&
        filterCacheKey == other.filterCacheKey;
  }

  @override
  int get hashCode => Object.hash(
        baseExpensesSignature,
        projectedRecurringExpensesSignature,
        filterCacheKey,
      );
}

class _TransactionRenderCacheKey {
  final int displayExpensesSignature;

  const _TransactionRenderCacheKey({
    required this.displayExpensesSignature,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }

    return other is _TransactionRenderCacheKey &&
        displayExpensesSignature == other.displayExpensesSignature;
  }

  @override
  int get hashCode => displayExpensesSignature;
}

class _TransactionRenderCacheResult {
  final List<TransactionRenderItem> items;
  final Map<String, int> indexByKey;

  const _TransactionRenderCacheResult({
    required this.items,
    required this.indexByKey,
  });
}

class _ExpandablePageView extends StatefulWidget {
  final PageController controller;
  final int currentPage;
  final ValueChanged<int> onPageChanged;
  final int itemCount;
  final List<double> pageHeights;
  final IndexedWidgetBuilder itemBuilder;

  const _ExpandablePageView({
    required this.controller,
    required this.currentPage,
    required this.onPageChanged,
    required this.itemCount,
    required this.pageHeights,
    required this.itemBuilder,
  });

  @override
  State<_ExpandablePageView> createState() => _ExpandablePageViewState();
}

class _ExpandablePageViewState extends State<_ExpandablePageView> {
  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeInOut,
      child: SizedBox(
        height: widget.pageHeights[widget.currentPage],
        child: PageView.builder(
          key: const PageStorageKey('transactions-spending-chart'),
          controller: widget.controller,
          onPageChanged: widget.onPageChanged,
          itemCount: widget.itemCount,
          itemBuilder: widget.itemBuilder,
        ),
      ),
    );
  }
}
