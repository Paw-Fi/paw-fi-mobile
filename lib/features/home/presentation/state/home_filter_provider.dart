import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/services/currency_preference_service.dart';
import 'package:moneko/features/home/presentation/state/currency_preference_service_provider.dart';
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
      selectedCurrency: clearCurrency
          ? null
          : (selectedCurrency ?? this.selectedCurrency),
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
        defaultCurrency: spaceId == null
            ? null
            : space.selected.household?.currency,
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

  /// The currency chosen on this device for Personal, whatever Space is shown.
  String? chosenPersonalCurrency(String userId) =>
      _preferences?.getSpaceSelection(userId, null)?.first ??
      (_accountDefaults.hasExplicitCurrency
          ? _accountDefaults.selectedCurrency?.trim().toUpperCase()
          : null);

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
    return _storedSelectionForSpace(scope, _spaceDefaultCurrency);
  }

  /// Reads a destination's preferences without changing the displayed Space.
  HomeFilterState selectionForSpace(
    CurrencyFilterScope scope,
    String? defaultCurrency,
  ) {
    final selection = _storedSelectionForSpace(scope, defaultCurrency);
    return _applyCurrencyLimit(selection);
  }

  HomeFilterState _storedSelectionForSpace(
    CurrencyFilterScope scope,
    String? defaultCurrency,
  ) {
    final saved = _selectionFromCurrencies(
      _preferences?.getSpaceSelection(scope.userId, scope.spaceId),
    );
    if (saved != null) return saved;
    if (scope.spaceId == null) return _accountDefaults;

    final normalized = defaultCurrency?.trim().toUpperCase();
    final currency = normalized != null && normalized.isNotEmpty
        ? normalized
        : _accountDefaults.selectedCurrency;
    return HomeFilterState(
      selectedCurrency: currency,
      selectedCurrencies: currency == null ? null : [currency],
    );
  }

  HomeFilterState _applyCurrencyLimit(HomeFilterState selection) {
    final primary = selection.selectedCurrency;
    return _primaryOnly && primary != null
        ? selection.copyWith(selectedCurrencies: [primary])
        : selection;
  }

  void _publishSelection() => state = _applyCurrencyLimit(_currentSelection());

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

/// The currency its user chose or saved, or the Space's own; null while the
/// selected one is only the app's fallback.
final chosenHomeCurrencyProvider = Provider<String?>((ref) {
  final filter = ref.watch(homeFilterProvider);
  // A selection that is not explicit may be the fallback, whatever currency the
  // profile got since.
  final chosen = filter.hasExplicitCurrency
      ? filter.selectedCurrency
      : ref.watch(activeCurrencyFilterSpaceProvider)?.defaultCurrency;
  final normalized = chosen?.trim().toUpperCase();
  return normalized == null || normalized.isEmpty
      ? ref.watch(appPreferredCurrencyProvider)
      : normalized;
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
