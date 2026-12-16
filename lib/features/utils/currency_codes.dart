const Map<String, String> currencyOptions = {
  'AED': 'د.إ',
  'AMD': '֏',
  'ARS': 'ARS\$',
  'AUD': 'A\$',
  'BDT': '৳',
  'BZD': 'BZ\$',
  'BRL': 'R\$',
  'CAD': 'C\$',
  'CHF': 'CHF',
  'CLP': 'CLP\$',
  'CNY': '¥',
  'COP': 'COP\$',
  'CZK': 'Kč',
  'DKK': 'kr',
  'DOP': 'RD\$',
  'DZD': 'د.ج',
  'EGP': 'E£',
  'ETB': 'Br',
  'EUR': '€',
  'GBP': '£',
  'GHS': '₵',
  'GTQ': 'Q',
  'HKD': 'HK\$',
  'HNL': 'L',
  'HUF': 'Ft',
  'IDR': 'Rp',
  'ILS': '₪',
  'INR': '₹',
  'IQD': 'د.ع',
  'JPY': '¥',
  'JMD': 'J\$',
  'KES': 'KSh',
  'KRW': '₩',
  'LKR': 'Rs',
  'MDL': 'L',
  'MOP': 'MOP\$',
  'MUR': 'Rs',
  'MXN': 'MX\$',
  'MYR': 'RM',
  'MWK': 'MK',
  'NGN': '₦',
  'NOK': 'kr',
  'NPR': 'रू',
  'NZD': 'NZ\$',
  'PHP': '₱',
  'PEN': 'S/',
  'PLN': 'zł',
  'PKR': '₨',
  'PYG': '₲',
  'RSD': 'Дин.',
  'RON': 'RON',
  'RUB': '₽',
  'SAR': 'ر.س',
  'SEK': 'kr',
  'SGD': 'S\$',
  'THB': '฿',
  'TWD': 'NT\$',
  'TRY': '₺',
  'UAH': '₴',
  'USD': '\$',
  'VND': '₫',
  'ZAR': 'R',
  'MMK': 'Ks',
  'JOD': 'د.أ',
  'SYP': '£S',
  'ZMW': 'ZK',
  'XOF': 'CFA',
  'CRC': '₡',
  'XAF': 'FCFA',
  'MAD': 'د.م.',
  'BOB': 'Bs.',
  'KZT': '₸',
  'MVR': 'Rf',
  'OMR': 'ر.ع.',
  'UYU': 'UYU\$',
};

const String _defaultCurrencySymbol = r'$';

String _normalizeCurrencyToken(String value) => value.trim().toUpperCase();

final Map<String, String> _currencyAliases = _buildCurrencyAliases();
// These short display symbols can occur inside unrelated text; only resolve
// them as exact currency tokens, not as substrings in free-form text.
final List<String> _searchableCurrencyAliases =
    _currencyAliases.keys
        .where(
          (token) =>
              !const {'BS.', '₸', 'RF', 'ر.ع.', 'UYU\$'}.contains(token) &&
              !_ambiguousCurrencyMarkers.contains(token) &&
              (token.length > 1 ||
                  RegExp(r'[^A-Z0-9]', unicode: true).hasMatch(token)),
        )
        .toList()
      ..sort((a, b) => b.length.compareTo(a.length));

// Display symbols that several supported currencies use (for example "Rs"
// for LKR and MUR): such a symbol alone names no single currency.
final Set<String> _sharedCurrencySymbols = () {
  final counts = <String, int>{};
  for (final symbol in currencyOptions.values) {
    final normalized = _normalizeCurrencyToken(symbol);
    counts[normalized] = (counts[normalized] ?? 0) + 1;
  }
  return {
    for (final entry in counts.entries)
      if (entry.value > 1) entry.key
  };
}();

// A bare "$" is written by many currencies (USD, CAD, MXN, ...); only a
// prefixed form such as "US$" or "C$" names one.
const String _dollarSign = r'$';

// Markers that several currencies write, so they name none by themselves:
// symbols the table shares ("Rs", "kr", "¥", "L"), the bare "$", "R" (the
// rand, and how "R$", "Rs" and "Rp" begin) and "Dhs" (Moroccan and UAE).
final Set<String> _ambiguousCurrencyMarkers = {
  ..._sharedCurrencySymbols,
  _dollarSign,
  'R',
  'DHS',
  ..._markerWrittenForms.keys,
};

// For reading statements only, never for display: currency words and
// prefixes that name one currency, and markers several currencies are
// written with beyond their display symbols.
const Map<String, String> _statementCurrencyWords = {
  '원': 'KRW',
  '円': 'JPY',
  '美元': 'USD',
  '日元': 'JPY',
  '港元': 'HKD',
  '欧元': 'EUR',
  '人民币': 'CNY',
  'US \$': 'USD',
  'U.S. \$': 'USD',
  'U.S.\$': 'USD',
};
final List<String> _statementWordsLongestFirst =
    _statementCurrencyWords.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
const Map<String, Set<String>> _markerWrittenForms = {
  '元': {'CNY', 'TWD', 'HKD'},
  'RS': {'INR', 'PKR', 'LKR', 'NPR', 'MUR'},
  'DHS': {'AED', 'MAD'},
};
final List<String> _ambiguousMarkersLongestFirst =
    _ambiguousCurrencyMarkers.toList()
      ..sort((a, b) => b.length.compareTo(a.length));

final RegExp _currencyCodeShape = RegExp(r'(?<![A-Z])([A-Z]{3})(?![A-Z])');
final RegExp _currencySign = RegExp(r'\p{Sc}', unicode: true);

/// Whether [code] is written with the ambiguous [marker]: its symbol is the
/// marker, an alias names it by the marker, or the marker is "$" and its
/// symbol has one.
bool isCurrencyWrittenWith(String? code, String marker) {
  final canonical = canonicalizeCurrencyCode(code);
  final symbol = canonical == null ? null : currencyOptions[canonical];
  if (symbol == null) return false;
  if (marker == _dollarSign) return symbol.contains(_dollarSign);
  return (_markerWrittenForms[marker]?.contains(canonical) ?? false) ||
      _normalizeCurrencyToken(symbol) == marker ||
      _currencyAliases[marker] == canonical;
}

/// The ambiguous marker [text] writes when it names no single currency.
String? ambiguousCurrencyMarker(String? text) {
  if (text == null) return null;
  final raw = _normalizeCurrencyToken(text);
  if (raw.isEmpty || extractCanonicalCurrencyCode(raw) != null) return null;
  for (final marker in _ambiguousMarkersLongestFirst) {
    if (marker == _dollarSign
        ? _hasBareDollarSign(raw)
        : _containsStandaloneAlias(raw, marker)) {
      return marker;
    }
  }
  return null;
}

/// Whether [text] states a currency at all: a supported or ambiguous one, a
/// currency sign, or a code-shaped token that may name no supported currency.
bool containsCurrencyMarker(String? text) {
  if (text == null) return false;
  final raw = _normalizeCurrencyToken(text);
  return extractCanonicalCurrencyCode(raw) != null ||
      ambiguousCurrencyMarker(raw) != null ||
      _currencySign.hasMatch(raw) ||
      _currencyCodeShape.hasMatch(raw);
}

// A "$" right after a letter belongs to a prefix ("US$", or an unknown one),
// not a bare "$".
bool _hasBareDollarSign(String text) {
  for (var at = text.indexOf(_dollarSign);
      at >= 0;
      at = text.indexOf(_dollarSign, at + 1)) {
    if (at == 0 || !_isLetter(text[at - 1])) return true;
  }
  return false;
}

// A letter of any script next to an alias makes it part of another word or
// code ("RM" inside "RMB", "元" inside "美元").
final RegExp _letter = RegExp(r'\p{L}', unicode: true);
bool _isLetter(String char) => char.isNotEmpty && _letter.hasMatch(char);

bool _containsStandaloneAlias(String text, String token) {
  for (var at = text.indexOf(token);
      at >= 0;
      at = text.indexOf(token, at + 1)) {
    final end = at + token.length;
    final before = at == 0 ? '' : text[at - 1];
    final after = end >= text.length ? '' : text[end];
    if (!_isLetter(before) && !_isLetter(after)) return true;
  }
  return false;
}

Map<String, String> _buildCurrencyAliases() {
  final aliases = <String, String>{};

  for (final code in currencyOptions.keys) {
    aliases[_normalizeCurrencyToken(code)] = code;
  }

  final symbolCounts = <String, int>{};
  for (final symbol in currencyOptions.values) {
    final normalized = _normalizeCurrencyToken(symbol);
    symbolCounts[normalized] = (symbolCounts[normalized] ?? 0) + 1;
  }

  for (final entry in currencyOptions.entries) {
    final normalizedSymbol = _normalizeCurrencyToken(entry.value);
    if (symbolCounts[normalizedSymbol] == 1) {
      aliases[normalizedSymbol] = entry.key;
    }
  }

  aliases.addAll(const {
    'US\$': 'USD',
    'A\$': 'AUD',
    'AU\$': 'AUD',
    'C\$': 'CAD',
    'CA\$': 'CAD',
    'RMB': 'CNY',
    'S\$': 'SGD',
    'HK\$': 'HKD',
    'MOP\$': 'MOP',
    'NZ\$': 'NZD',
    'MX\$': 'MXN',
    'ARS\$': 'ARS',
    'CLP\$': 'CLP',
    'BZ\$': 'BZD',
    'RD\$': 'DOP',
    'NT\$': 'TWD',
    'R\$': 'BRL',
    'RM': 'MYR',
    'RP': 'IDR',
    'KS': 'MMK',
    '₪': 'ILS',
    'R': 'ZAR',
    'RS': 'LKR',
    'RUR': 'RUB',
    'РУБ': 'RUB',
    'РУБ.': 'RUB',
    'KSH': 'KES',
    'J\$': 'JMD',
    'MK': 'MWK',
    'HONDURAN LEMPIRA': 'HNL',
    'MOLDOVAN LEU': 'MDL',
    'MAURITIAN RUPEE': 'MUR',
    '£S': 'SYP',
    'ZK': 'ZMW',
    'DH': 'MAD',
    'DHS': 'MAD',
    'MOROCCAN DIRHAM': 'MAD',
    'ARMENIAN DRAM': 'AMD',
  });

  return aliases;
}

/// Canonicalize various currency notations/symbols to 3-letter ISO codes
/// Returns uppercased 3-letter code if recognized, otherwise returns the
/// original uppercased trimmed input (which may or may not be valid).
String? canonicalizeCurrencyCode(String? code) {
  if (code == null) return null;
  final raw = _normalizeCurrencyToken(code);
  if (raw.isEmpty) return null;

  final aliased = _currencyAliases[raw];
  if (aliased != null) {
    return aliased;
  }

  // Preserve previous behavior for unknown 3-letter inputs.
  if (raw.length == 3) {
    return raw;
  }

  // Fallback: unknown non-ISO string → null (will resolve to default symbol)
  return null;
}

String? extractCanonicalCurrencyCode(String? text) {
  if (text == null) return null;
  final raw = _normalizeCurrencyToken(text);
  if (raw.isEmpty) return null;

  final exact = _ambiguousCurrencyMarkers.contains(raw)
      ? null
      : canonicalizeCurrencyCode(raw);
  if (exact != null && isSupportedCurrencyCode(exact)) {
    return exact;
  }

  final isoMatch = _currencyCodeShape.allMatches(raw);
  for (final match in isoMatch) {
    if (_ambiguousCurrencyMarkers.contains(match.group(1))) continue;
    final candidate = canonicalizeCurrencyCode(match.group(1));
    if (candidate != null && isSupportedCurrencyCode(candidate)) {
      return candidate;
    }
  }

  for (final token in _searchableCurrencyAliases) {
    if (!_containsStandaloneAlias(raw, token)) continue;
    final candidate = _currencyAliases[token];
    if (candidate != null && isSupportedCurrencyCode(candidate)) {
      return candidate;
    }
  }

  for (final word in _statementWordsLongestFirst) {
    if (_containsStandaloneAlias(raw, word)) {
      return _statementCurrencyWords[word];
    }
  }

  return null;
}

String resolveCurrencySymbol(String? currencyCode) {
  final code = canonicalizeCurrencyCode(currencyCode);
  if (code == null || code.isEmpty) {
    return _defaultCurrencySymbol;
  }

  // Validate currency code before use
  if (!isSupportedCurrencyCode(code)) {
    return _defaultCurrencySymbol;
  }

  return currencyOptions[code]!; // Safe to use ! now after validation
}

bool isSupportedCurrencyCode(String? code) {
  if (code == null || code.isEmpty) return false;
  final upper = code.toUpperCase().trim();

  // Only allow 3-letter ISO codes
  if (upper.length != 3) return false;

  // Only allow A-Z characters (security: prevents SQL injection and special characters)
  if (!RegExp(r'^[A-Z]{3}$').hasMatch(upper)) return false;

  return currencyOptions.containsKey(upper);
}
