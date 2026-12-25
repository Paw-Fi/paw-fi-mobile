import 'package:shared_preferences/shared_preferences.dart';

/// Service for managing currency preferences in local storage
/// Provides a clean abstraction over SharedPreferences for currency-related settings
class CurrencyPreferenceService {
  static const String _selectedCurrencyKey = 'selected_currency';
  static const String _selectedCurrenciesKey = 'selected_currencies';
  static const String _currencyOrderKey = 'currency_order';

  CurrencyPreferenceService({SharedPreferences? preferences})
    : _preferences = preferences;

  final SharedPreferences? _preferences;
  final _spaceSelections = <String, List<String>?>{};
  final _pendingSpaceWrites = <String, Future<void>>{};

  bool get supportsSpacePreferences => _preferences != null;

  String _spaceKey(String userId, String? spaceId) =>
      'currency_filter_v1:$userId:${spaceId ?? 'personal'}';

  /// The first currency is the display currency and is also included in the filter.
  List<String>? getSpaceSelection(String userId, String? spaceId) {
    final key = _spaceKey(userId, spaceId);
    return _spaceSelections.putIfAbsent(key, () {
      final stored = _preferences?.getStringList(key);
      if (stored == null) return null;
      final normalized = _normalizeCurrencyList(stored);
      return normalized.isEmpty ? null : List.unmodifiable(normalized);
    });
  }

  Future<void> setSpaceSelection(
    String userId,
    String? spaceId,
    List<String> currencies,
  ) async {
    final key = _spaceKey(userId, spaceId);
    final normalized = _normalizeCurrencyList(currencies);
    final preferences = _preferences;
    if (preferences == null || normalized.isEmpty) {
      throw StateError(
        'A Space currency selection requires local preferences.',
      );
    }
    // SharedPreferences updates its cache before the platform write completes.
    // Keep serving the last confirmed value while that write is pending.
    getSpaceSelection(userId, spaceId);
    final previousWrite = _pendingSpaceWrites[key];
    final write = () async {
      try {
        await previousWrite;
      } catch (_) {
        // A failed attempt can be followed by a newer selection.
      }
      if (!await preferences.setStringList(key, normalized)) {
        throw StateError('Could not save the Space currency selection.');
      }
      _spaceSelections[key] = List.unmodifiable(normalized);
    }();
    _pendingSpaceWrites[key] = write;
    try {
      await write;
    } finally {
      if (identical(_pendingSpaceWrites[key], write)) {
        _pendingSpaceWrites.remove(key);
      }
    }
  }

  // In-memory cache to reduce SharedPreferences reads
  String? _cachedCurrency;
  List<String>? _cachedSelectedCurrencies;
  List<String>? _cachedOrder;

  /// Get the selected currency (cached for performance)
  /// Returns null if no currency has been selected
  Future<String?> getSelectedCurrency() async {
    if (_cachedCurrency != null) return _cachedCurrency;

    final prefs = await SharedPreferences.getInstance();
    _cachedCurrency = prefs.getString(_selectedCurrencyKey);
    return _cachedCurrency;
  }

  /// Set the selected currency and update cache
  Future<void> setSelectedCurrency(String currency) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_selectedCurrencyKey, currency);
    _cachedCurrency = currency;
  }

  /// Clear the selected currency preference
  Future<void> clearSelectedCurrency() async {
    final prefs = await SharedPreferences.getInstance();
    _cachedCurrency = null;
    await prefs.remove(_selectedCurrencyKey);
  }

  /// Get locally selected currencies for filtering dashboards and lists.
  /// Returns null if the user has not configured a multi-currency selection.
  Future<List<String>?> getSelectedCurrencies() async {
    if (_cachedSelectedCurrencies != null) return _cachedSelectedCurrencies;

    final prefs = await SharedPreferences.getInstance();
    final values = prefs.getStringList(_selectedCurrenciesKey);
    if (values == null) return null;

    _cachedSelectedCurrencies = _normalizeCurrencyList(values);
    return _cachedSelectedCurrencies;
  }

  /// Set the local multi-currency filter selection.
  Future<void> setSelectedCurrencies(List<String> currencies) async {
    final normalized = _normalizeCurrencyList(currencies);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_selectedCurrenciesKey, normalized);
    _cachedSelectedCurrencies = normalized;
  }

  /// Clear only the local multi-currency filter selection.
  Future<void> clearSelectedCurrencies() async {
    final prefs = await SharedPreferences.getInstance();
    _cachedSelectedCurrencies = null;
    await prefs.remove(_selectedCurrenciesKey);
  }

  /// Get custom currency display order
  /// Returns null if no custom order has been set
  Future<List<String>?> getCurrencyOrder() async {
    if (_cachedOrder != null) return _cachedOrder;

    final prefs = await SharedPreferences.getInstance();
    final orderString = prefs.getString(_currencyOrderKey);
    if (orderString != null && orderString.isNotEmpty) {
      _cachedOrder = orderString.split(',');
    }
    return _cachedOrder;
  }

  /// Set custom currency display order
  Future<void> setCurrencyOrder(List<String> order) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_currencyOrderKey, order.join(','));
    _cachedOrder = order;
  }

  /// Clear all currency preferences that are kept for the device, whoever is
  /// signed in. A Space's own selection has its account in the key and stays.
  Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    _cachedCurrency = null;
    _cachedSelectedCurrencies = null;
    _cachedOrder = null;
    // Each removal is visible at once, so whoever signs in next reads none.
    await Future.wait([
      prefs.remove(_selectedCurrencyKey),
      prefs.remove(_selectedCurrenciesKey),
      prefs.remove(_currencyOrderKey),
    ]);
  }

  List<String> _normalizeCurrencyList(List<String> currencies) {
    final seen = <String>{};
    final normalized = <String>[];
    for (final currency in currencies) {
      final code = currency.trim().toUpperCase();
      if (code.isEmpty || seen.contains(code)) continue;
      seen.add(code);
      normalized.add(code);
    }
    return normalized;
  }
}
