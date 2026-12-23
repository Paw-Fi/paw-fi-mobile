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
// for LKR and MUR, and "₨" for PKR): such a symbol alone names no single
// currency.
final Set<String> _sharedCurrencySymbols = () {
  final counts = <String, int>{};
  for (final symbol in currencyOptions.values) {
    final normalized = _currencyReadingText(symbol);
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

// For reading statements only, never for display: currency words,
// abbreviations and prefixes that name one currency, and markers several
// currencies are written with beyond their display symbols. Mirrors Desktop
// (import-api.ts).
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
  'TL': 'TRY',
  'ГРН': 'UAH',
  'Đ': 'VND',
  'VNĐ': 'VND',
  'ج.م': 'EGP',
  'บาท': 'THB',
  'ש"ח': 'ILS',
  'ש״ח': 'ILS',
  'שח': 'ILS',
  '\$US': 'USD',
  '\$ US': 'USD',
  '\$CA': 'CAD',
  '\$ CA': 'CAD',
  'ԴՐ': 'AMD',
  'ԴՐԱՄ': 'AMD',
};
final List<String> _statementWordsLongestFirst =
    _statementCurrencyWords.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
// "Fr" (also "₣") is written for the Swiss franc and the CFA francs, as the
// server reads it (shared/currency-normalize.ts). Beyond the server: "lei" for
// the Romanian and Moldovan lei, "रु" for the Nepalese and Indian rupees, the
// CFA notations for both CFA francs, and "р." for the Russian ruble and the
// Belarusian ruble, which is not supported here.
const Map<String, Set<String>> _markerWrittenForms = {
  '元': {'CNY', 'TWD', 'HKD'},
  'RS': {'INR', 'PKR', 'LKR', 'NPR', 'MUR'},
  'DHS': {'AED', 'MAD'},
  'FR': {'CHF', 'XOF', 'XAF'},
  'LEI': {'RON', 'MDL'},
  'रु': {'NPR', 'INR'},
  'Р': {'RUB'},
  'CFA': {'XOF', 'XAF'},
  'FCFA': {'XOF', 'XAF'},
  'F CFA': {'XOF', 'XAF'},
};
final List<String> _ambiguousMarkersLongestFirst =
    _ambiguousCurrencyMarkers.toList()
      ..sort((a, b) => b.length.compareTo(a.length));

final RegExp _currencyCodeShape = RegExp(r'(?<![A-Z])([A-Z]{3})(?![A-Z])');

// Unicode compatibility forms of currency signs, as Unicode NFKC reads them
// (Dart has no Unicode normalization): statements are read as the server and
// Desktop read them.
final Map<int, String> _currencySignCompatibilityForms = {
  0x20A8: 'Rs', // RUPEE SIGN
  0xFDFC: 'ریال', // RIAL SIGN
  0xFE69: r'$', // SMALL DOLLAR SIGN
  0xFFE0: '¢', // FULLWIDTH CENT SIGN
  0xFFE1: '£', // FULLWIDTH POUND SIGN
  0xFFE5: '¥', // FULLWIDTH YEN SIGN
  0xFFE6: '₩', // FULLWIDTH WON SIGN
  for (final MapEntry(key: letter, value: forms)
      in _arabicPresentationForms.entries)
    for (final form in forms.runes) form: letter,
};

// The Arabic letters of the notations above in their presentation forms, as
// some exports write them.
const Map<String, String> _arabicPresentationForms = {
  'أ': '\uFE83\uFE84',
  'إ': '\uFE87\uFE88',
  'ا': '\uFE8D\uFE8E',
  'ج': '\uFE9D\uFE9E\uFE9F\uFEA0',
  'د': '\uFEA9\uFEAA',
  'ر': '\uFEAD\uFEAE',
  'س': '\uFEB1\uFEB2\uFEB3\uFEB4',
  'ع': '\uFEC9\uFECA\uFECB\uFECC',
  'ل': '\uFEDD\uFEDE\uFEDF\uFEE0',
  'م': '\uFEE1\uFEE2\uFEE3\uFEE4',
  'ی': '\uFBFC\uFBFD\uFBFE\uFBFF',
};

// The notations' letters written as a letter and a combining mark.
const Map<String, String> _composedNotationLetters = {
  'C\u030C': 'Č',
  '\u0627\u0655': 'إ',
  '\u0627\u0654': 'أ',
};

/// [text] as currencies are read in statements: compatibility forms as their
/// usual form ("￥" is "¥", "₨" is "Rs", full-width letters as letters), upper
/// case, the franc sign as "FR".
String _currencyReadingText(String text) {
  final buffer = StringBuffer();
  for (final rune in text.runes) {
    final compatible = _currencySignCompatibilityForms[rune];
    if (compatible != null) {
      buffer.write(compatible);
    } else if (rune >= 0xFF01 && rune <= 0xFF5E) {
      buffer.writeCharCode(rune - 0xFEE0);
    } else if (rune == 0x20A3) {
      buffer.write('FR');
    } else {
      buffer.writeCharCode(rune);
    }
  }
  var reading = buffer.toString().trim().toUpperCase();
  for (final MapEntry(key: written, value: letter)
      in _composedNotationLetters.entries) {
    reading = reading.replaceAll(written, letter);
  }
  return reading;
}

// The words of [text], split at spacing.
List<String> _notationWords(String text) {
  final words = <String>[];
  final word = StringBuffer();
  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    if (char.trim().isNotEmpty) {
      word.write(char);
    } else if (word.isNotEmpty) {
      words.add(word.toString());
      word.clear();
    }
  }
  if (word.isNotEmpty) words.add(word.toString());
  return words;
}

/// [text] as a currency notation is looked up: read as currencies are,
/// without dots and with single spaces ("S/." is "S/", "U.S. \$" is "US \$").
String importNotationKey(String text) =>
    _notationWords(_currencyReadingText(text).replaceAll('.', '')).join(' ');

final Set<String> _ambiguousNotations = {
  for (final marker in _ambiguousCurrencyMarkers) importNotationKey(marker),
};

// Notations that name one supported currency: its code, its display symbol
// when no other currency has it, the other notations statements write for it
// and its words in other scripts. Mirrors Desktop (import-api.ts).
final Map<String, String> _notationCurrencies = () {
  final symbolCounts = <String, int>{};
  for (final symbol in currencyOptions.values) {
    final key = importNotationKey(symbol);
    symbolCounts[key] = (symbolCounts[key] ?? 0) + 1;
  }
  final byKey = <String, String>{};
  void add(String notation, String? code) {
    final key = importNotationKey(notation);
    if (key.isEmpty ||
        code == null ||
        !isSupportedCurrencyCode(code) ||
        _ambiguousNotations.contains(key) ||
        byKey.containsKey(key)) {
      return;
    }
    byKey[key] = code;
  }

  for (final code in currencyOptions.keys) {
    add(code, code);
  }
  for (final entry in currencyOptions.entries) {
    if (symbolCounts[importNotationKey(entry.value)] == 1) {
      add(entry.value, entry.key);
    }
  }
  for (final entry in _currencyAliases.entries) {
    add(entry.key, entry.value);
  }
  for (final entry in _statementCurrencyWords.entries) {
    add(entry.key, entry.value);
  }
  return byKey;
}();

typedef ImportNotation = ({String? code, String? marker});

ImportNotation? _lookupNotation(String key) {
  if (_ambiguousNotations.contains(key)) return (code: null, marker: key);
  final code = _notationCurrencies[key];
  return code == null ? null : (code: code, marker: null);
}

final RegExp _currencySign = RegExp(r'\p{Sc}', unicode: true);

/// Whether [char] is a currency sign ("\$", "€") of any currency.
bool isCurrencySign(String char) => _currencySign.hasMatch(char);

/// What each word of the notation [key] (see [importNotationKey]) names: a
/// supported currency (code), an ambiguous marker, or null when it is not read
/// here. A code written against a sign ("CAD\$", "€EUR") is read as the two
/// notations it is. Mirrors Desktop (import-api.ts).
List<ImportNotation?> readImportNotationKey(String key) {
  final whole = _lookupNotation(key);
  if (whole != null) return [whole];
  final found = <ImportNotation?>[];
  for (final word in key.split(' ')) {
    final known = _lookupNotation(word);
    if (known != null) {
      found.add(known);
      continue;
    }
    final runs = <String>[];
    bool? wasSign;
    for (final rune in word.runes) {
      final char = String.fromCharCode(rune);
      final isSign = isCurrencySign(char);
      if (isSign == wasSign) {
        runs.last += char;
      } else {
        runs.add(char);
      }
      wasSign = isSign;
    }
    found.addAll(runs.map(_lookupNotation));
  }
  return found;
}

/// Whether [code] is written with the ambiguous [marker]: its symbol is the
/// marker, an alias names it by the marker, or the marker is "$" and its
/// symbol has one.
bool isCurrencyWrittenWith(String? code, String marker) {
  final canonical = canonicalizeCurrencyCode(code);
  final symbol = canonical == null ? null : currencyOptions[canonical];
  if (symbol == null) return false;
  if (marker == _dollarSign) return symbol.contains(_dollarSign);
  return (_markerWrittenForms[marker]?.contains(canonical) ?? false) ||
      _currencyReadingText(symbol) == marker ||
      _currencyAliases[marker] == canonical;
}

/// The ambiguous marker [text] writes when it names no single currency.
String? ambiguousCurrencyMarker(String? text) {
  if (text == null) return null;
  final raw = _currencyReadingText(text);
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

/// Whether [text] holds a letter or a currency sign, so it can name a currency
/// (or something else an import must not ignore).
bool namesSomething(String text) =>
    _letter.hasMatch(text) || isCurrencySign(text);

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
  final raw = _currencyReadingText(text);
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

/// What an amount in [currencyCode] is written with. A currency without a
/// symbol here is named by its code, never by the sign of another one. Only a
/// missing currency is USD, as in the database.
String resolveCurrencySymbol(String? currencyCode) {
  final text = currencyCode?.trim() ?? '';
  if (text.isEmpty) return _defaultCurrencySymbol;
  final code = canonicalizeCurrencyCode(text) ?? text;
  return currencyOptions[code] ?? code;
}

/// Currencies nobody pays with decimals in (Unicode CLDR: no fraction digits),
/// as in Desktop `lib/currencies.ts`. In them, a typed "50,000" is fifty
/// thousand, never fifty.
const _wholeNumberCurrencies = {
  'CLP',
  'COP',
  'HUF',
  'IDR',
  'IQD',
  'JPY',
  'KRW',
  'MMK',
  'PKR',
  'PYG',
  'SYP',
  'VND',
  'XAF',
  'XOF',
};

bool isWholeNumberCurrency(String? code) =>
    _wholeNumberCurrencies.contains(canonicalizeCurrencyCode(code));

bool isSupportedCurrencyCode(String? code) {
  if (code == null || code.isEmpty) return false;
  final upper = code.toUpperCase().trim();

  // Only allow 3-letter ISO codes
  if (upper.length != 3) return false;

  // Only allow A-Z characters (security: prevents SQL injection and special characters)
  if (!RegExp(r'^[A-Z]{3}$').hasMatch(upper)) return false;

  return currencyOptions.containsKey(upper);
}
