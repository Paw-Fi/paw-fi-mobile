import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/services/currency_preference_service.dart';
import 'package:moneko/features/home/presentation/models/models.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/currency_preference_service_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';

/// Currency filter shared by Home and the other financial tabs.
class HomeFilterState {
  final String? selectedCurrency; // null = "All Currencies"
  final List<String>? selectedCurrencies;
  final bool hasExplicitCurrency;

  HomeFilterState({
    this.selectedCurrency,
    this.selectedCurrencies,
    this.hasExplicitCurrency = false,
  });

  HomeFilterState copyWith({
    String? selectedCurrency,
    List<String>? selectedCurrencies,
    bool? hasExplicitCurrency,
    bool clearCurrency = false,
    bool clearSelectedCurrencies = false,
  }) {
    return HomeFilterState(
      selectedCurrency:
          clearCurrency ? null : (selectedCurrency ?? this.selectedCurrency),
      selectedCurrencies: clearSelectedCurrencies
          ? null
          : (selectedCurrencies ?? this.selectedCurrencies),
      hasExplicitCurrency: clearCurrency
          ? false
          : (hasExplicitCurrency ?? this.hasExplicitCurrency),
    );
  }

  List<String>? get normalizedSelectedCurrencies {
    return _normalizeCurrencies(selectedCurrencies ?? const []);
  }

  bool allowsCurrency(String? currency) {
    final selected = normalizedSelectedCurrencies;
    if (selected == null) {
      final primary = selectedCurrency?.trim().toUpperCase();
      final code = currency?.trim().toUpperCase();
      return primary == null ||
          primary.isEmpty ||
          code == null ||
          code.isEmpty ||
          code == primary;
    }

    final code = currency?.trim().toUpperCase();
    return code == null || code.isEmpty || selected.contains(code);
  }
}

List<String>? _normalizeCurrencies(Iterable<String> currencies) {
  final normalized = <String>{};
  for (final currency in currencies) {
    final code = currency.trim().toUpperCase();
    if (code.isNotEmpty) normalized.add(code);
  }
  return normalized.isEmpty ? null : normalized.toList();
}

typedef CurrencyFilterScope = ({String userId, String? spaceId});

final activeCurrencyFilterSpaceProvider =
    Provider<({CurrencyFilterScope scope, String? defaultCurrency})?>((ref) {
  if (ref.watch(previewModeProvider).isActive) return null;
  final userId = ref.watch(authProvider.select((user) => user.uid));
  if (userId.isEmpty) return null;

  final space = ref.watch(householdScopeProvider);
  final spaceId = space.activeAccountHouseholdId;
  return (
    scope: (userId: userId, spaceId: spaceId),
    defaultCurrency:
        spaceId == null ? null : space.selected.household?.currency,
  );
});

class HomeFilterNotifier extends StateNotifier<HomeFilterState> {
  HomeFilterNotifier([this._preferences]) : super(HomeFilterState());

  final CurrencyPreferenceService? _preferences;
  CurrencyFilterScope? _activeScope;
  String? _spaceDefaultCurrency;
  HomeFilterState _accountDefaults = HomeFilterState();
  HomeFilterState? _sessionSelection;
  bool _primaryOnly = false;

  HomeFilterState get accountDefaults => _accountDefaults;

  void setAccountDefaults(HomeFilterState defaults) {
    _accountDefaults = defaults;
    _publishSelection();
  }

  void _useSpace(CurrencyFilterScope? scope, String? defaultCurrency) {
    if (_activeScope?.userId != scope?.userId) {
      _accountDefaults = HomeFilterState();
      _primaryOnly = false;
    }
    if (_activeScope != scope) _sessionSelection = null;
    _activeScope = scope;
    _spaceDefaultCurrency = defaultCurrency?.trim().toUpperCase();
    _publishSelection();
  }

  void restrictToPrimaryCurrency(bool primaryOnly) {
    if (_primaryOnly == primaryOnly) return;
    _primaryOnly = primaryOnly;
    _publishSelection();
  }

  Future<void> saveSpaceSelection(
    CurrencyFilterScope? scope,
    String primaryCurrency,
    List<String> currencies,
  ) async {
    if (scope != _activeScope) return;
    final selection = _normalizeCurrencies([primaryCurrency, ...currencies]);
    if (selection == null) return;
    if (scope == null) {
      _setSessionSelection(_selectionFromCurrencies(selection)!);
      return;
    }

    await _preferences!.setSpaceSelection(
      scope.userId,
      scope.spaceId,
      selection,
    );
    if (!mounted || _activeScope != scope) return;
    _sessionSelection = null;
    _publishSelection();
  }

  static HomeFilterState? _selectionFromCurrencies(List<String>? currencies) {
    if (currencies == null || currencies.isEmpty) return null;
    return HomeFilterState(
      selectedCurrency: currencies.first,
      selectedCurrencies: currencies,
      hasExplicitCurrency: true,
    );
  }

  HomeFilterState _currentSelection() {
    if (_sessionSelection case final selection?) return selection;
    final scope = _activeScope;
    if (scope == null) return _accountDefaults;

    final saved = _selectionFromCurrencies(
      _preferences?.getSpaceSelection(scope.userId, scope.spaceId),
    );
    if (saved != null) return saved;
    if (scope.spaceId == null) return _accountDefaults;

    final defaultCurrency = _spaceDefaultCurrency;
    final currency = defaultCurrency != null && defaultCurrency.isNotEmpty
        ? defaultCurrency
        : _accountDefaults.selectedCurrency;
    return HomeFilterState(
      selectedCurrency: currency,
      selectedCurrencies: currency == null ? null : [currency],
    );
  }

  void _publishSelection() {
    final selection = _currentSelection();
    final primary = selection.selectedCurrency;
    state = _primaryOnly && primary != null
        ? selection.copyWith(selectedCurrencies: [primary])
        : selection;
  }

  void _setSessionSelection(HomeFilterState selection) {
    _sessionSelection = selection;
    _publishSelection();
  }

  void setSelectedCurrency(String? currency) {
    final normalized = currency?.trim().toUpperCase();
    _setSessionSelection(
      _currentSelection().copyWith(
        selectedCurrency: normalized,
        selectedCurrencies: normalized == null || normalized.isEmpty
            ? null
            : <String>[normalized],
        hasExplicitCurrency: normalized != null && normalized.isNotEmpty,
        clearCurrency: normalized == null || normalized.isEmpty,
        clearSelectedCurrencies: normalized == null || normalized.isEmpty,
      ),
    );
  }

  void bootstrapSelectedCurrency(String currency) {
    final normalized = currency.trim().toUpperCase();
    _setSessionSelection(
      _currentSelection().copyWith(
        selectedCurrency: normalized,
        selectedCurrencies: <String>[normalized],
        hasExplicitCurrency: false,
      ),
    );
  }

  void setSelectedCurrencies(List<String> currencies) {
    final normalized = _normalizeCurrencies(currencies);
    _setSessionSelection(
      _currentSelection().copyWith(
        selectedCurrencies: normalized,
        clearSelectedCurrencies: normalized == null,
      ),
    );
  }
}

final homeFilterProvider =
    StateNotifierProvider<HomeFilterNotifier, HomeFilterState>((ref) {
  final preferences = ref.watch(currencyPreferenceServiceProvider);
  final notifier = HomeFilterNotifier(preferences);
  if (preferences.supportsSpacePreferences) {
    ref.listen(activeCurrencyFilterSpaceProvider, (_, space) {
      notifier._useSpace(space?.scope, space?.defaultCurrency);
    }, fireImmediately: true);
  }
  return notifier;
});

final selectedHomeCurrencyCodeProvider = Provider<String>((ref) {
  final selectedCurrency = ref.watch(homeFilterProvider).selectedCurrency;
  final normalized = selectedCurrency?.trim().toUpperCase();
  if (normalized != null && normalized.isNotEmpty) {
    return normalized;
  }

  final preferredNormalized = ref.watch(appPreferredCurrencyProvider);
  if (preferredNormalized != null && preferredNormalized.isNotEmpty) {
    return preferredNormalized;
  }

  return 'USD';
});

/// Filtered expenses for home page based on local filter (date + currency + view mode)
final homeFilteredExpensesProvider = Provider<List<ExpenseEntry>>((ref) {
  final analyticsData = ref.watch(analyticsProvider);
  final filterState = ref.watch(homeFilterProvider);
  final scope = ref.watch(householdScopeProvider);
  final selectedHouseholdId = scope.selectedHouseholdId;

  // Get all expenses from provider
  final allExpenses = _resolveScopeAwareExpenses(ref, analyticsData, scope);

  // Filter expenses locally by currency AND view mode
  final filtered = allExpenses
      .where((expense) {
        final expCurrency = (expense.currency ?? '').toUpperCase();
        final currencyOk = filterState.allowsCurrency(expCurrency);

        final activeOk = switch (scope.activeAccountType) {
          ActiveWalletType.personal => expense.householdId == null ||
              (expense.householdId?.isEmpty ?? false),
          ActiveWalletType.portfolio =>
            scope.activeAccountHouseholdId != null &&
                expense.householdId == scope.activeAccountHouseholdId,
          ActiveWalletType.household => selectedHouseholdId != null &&
              expense.householdId == selectedHouseholdId,
        };

        return currencyOk && activeOk;
      })
      .where((expense) => expense.effectiveSpendingMultiplier != 0)
      .toList();
  return filtered;
});

/// Filtered transactions (both expense and income) for home page based on local filter
final homeFilteredTransactionsProvider = Provider<List<ExpenseEntry>>((ref) {
  final analyticsData = ref.watch(analyticsProvider);
  final filterState = ref.watch(homeFilterProvider);
  final scope = ref.watch(householdScopeProvider);
  final selectedHouseholdId = scope.selectedHouseholdId;

  final all = _resolveScopeAwareExpenses(ref, analyticsData, scope);
  return all.where((tx) {
    final txCurrency = (tx.currency ?? '').toUpperCase();
    final currencyOk = filterState.allowsCurrency(txCurrency);
    final activeOk = switch (scope.activeAccountType) {
      ActiveWalletType.personal =>
        tx.householdId == null || (tx.householdId?.isEmpty ?? false),
      ActiveWalletType.portfolio => scope.activeAccountHouseholdId != null &&
          tx.householdId == scope.activeAccountHouseholdId,
      ActiveWalletType.household =>
        selectedHouseholdId != null && tx.householdId == selectedHouseholdId,
    };
    return currencyOk && activeOk;
  }).toList();
});

/// Filtered budgets for home page based on local filter (date + currency)
/// Uses most recent budget as fallback if no budget exists for the filtered date range
final homeFilteredBudgetsProvider = Provider<List<DailyBudgetEntry>>((ref) {
  final analyticsData = ref.watch(analyticsProvider);
  final filterState = ref.watch(homeFilterProvider);

  // Get all budgets from provider (sorted by date ascending)
  final allBudgets = analyticsData.allBudgets;

  // If no budgets at all, return empty
  if (allBudgets.isEmpty) {
    return [];
  }

  // Filter budgets by currency (all-time)
  return allBudgets.where((budget) {
    return filterState.allowsCurrency(budget.currency);
  }).toList();
});

/// Unique list of currencies present in expenses/budgets (uppercased)
final availableCurrenciesProvider = Provider<List<String>>((ref) {
  final data = ref.watch(analyticsProvider);
  final set = <String>{};

  for (final e in data.allExpenses) {
    final c = e.currency?.toUpperCase();
    if (c != null && c.isNotEmpty) set.add(c);
  }

  for (final b in data.allBudgets) {
    final c = b.currency?.toUpperCase();
    if (c != null && c.isNotEmpty) set.add(c);
  }

  final list = set.toList()..sort();
  return list;
});

/// Per-currency summaries across all time
final currencySummariesProvider = Provider<List<CurrencySummary>>((ref) {
  final data = ref.watch(analyticsProvider);
  final scope = ref.watch(householdScopeProvider);
  final scopedExpenses = _resolveScopeAwareExpenses(ref, data, scope);

  String? normalizeHouseholdId(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  bool matchesScope(String? householdId) {
    final normalizedId = normalizeHouseholdId(householdId);
    switch (scope.activeAccountType) {
      case ActiveWalletType.personal:
        // Personal view should only include personal (non-household) entries.
        return normalizedId == null;
      case ActiveWalletType.household:
      case ActiveWalletType.portfolio:
        final targetId = scope.activeAccountHouseholdId;
        if (targetId == null || targetId.isEmpty) return false;
        return normalizedId == targetId;
    }
  }

  final byCurExpenses = <String, double>{};
  final byCurIncome = <String, double>{};
  final byCurBudgets = <String, double>{};
  final byCurCount = <String, int>{};

  for (final e in scopedExpenses) {
    if (!matchesScope(e.householdId)) continue;
    final currencyCode = (e.currency ?? '').toUpperCase();
    if (currencyCode.isEmpty) continue;

    final type = (e.type ?? 'expense').toLowerCase();
    if (type == 'income') {
      byCurIncome[currencyCode] =
          (byCurIncome[currencyCode] ?? 0) + e.amount.abs();
    } else {
      byCurExpenses[currencyCode] =
          (byCurExpenses[currencyCode] ?? 0) + e.amount.abs();
    }
    byCurCount[currencyCode] = (byCurCount[currencyCode] ?? 0) + 1;
  }

  final shouldIncludeBudgets =
      scope.activeAccountType == ActiveWalletType.personal;
  if (shouldIncludeBudgets) {
    for (final b in data.allBudgets) {
      final currencyCode = (b.currency ?? '').toUpperCase();
      if (currencyCode.isEmpty) continue;

      byCurBudgets[currencyCode] = (byCurBudgets[currencyCode] ?? 0) + b.amount;
    }
  }

  final codes = {
    ...byCurExpenses.keys,
    ...byCurBudgets.keys,
    ...byCurIncome.keys,
  }.toList()
    ..sort();

  return codes
      .map(
        (code) => CurrencySummary(
          currencyCode: code,
          totalExpenses: byCurExpenses[code] ?? 0,
          totalIncome: byCurIncome[code] ?? 0,
          totalBudget: byCurBudgets[code] ?? 0,
          transactionCount: byCurCount[code] ?? 0,
        ),
      )
      .toList();
});

List<ExpenseEntry> _resolveScopeAwareExpenses(
  Ref ref,
  AnalyticsData analyticsData,
  HouseholdScope scope,
) {
  if (scope.activeAccountType == ActiveWalletType.personal) {
    return analyticsData.allExpenses;
  }

  final activeHouseholdId = scope.activeAccountHouseholdId;
  if (activeHouseholdId == null || activeHouseholdId.isEmpty) {
    return analyticsData.allExpenses;
  }

  final optimistic = ref.watch(
    householdOptimisticExpensesProvider.select(
      (state) => state[activeHouseholdId] ?? const <ExpenseEntry>[],
    ),
  );
  final deletedIds = ref.watch(
    householdOptimisticDeletedExpenseIdsProvider.select(
      (state) => state[activeHouseholdId] ?? const <String>{},
    ),
  );

  if (optimistic.isEmpty && deletedIds.isEmpty) {
    return analyticsData.allExpenses;
  }

  return mergeHouseholdExpenses(
    analyticsData.allExpenses,
    optimistic,
    deletedIds: deletedIds,
  );
}
