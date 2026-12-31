import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/date_symbols.dart';
import 'package:intl/intl.dart';

import 'package:moneko/core/utils/calendar_date.dart';
import 'package:moneko/core/utils/text_sanitizer.dart';
import 'package:moneko/features/home/presentation/constants/category_names.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'package:moneko/features/utils/currency_codes.dart';
import 'package:moneko/features/import/data/worker_localizations.dart'
    if (dart.library.ui) 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/core/utils/money_parser.dart';

final RegExp _opaqueImportIdPattern = RegExp(
  r'^(?:[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}|[A-Z0-9_-]{10,})$',
  caseSensitive: false,
);

/// The text of a cell on one line, or null.
String? _importText(String? value) {
  if (value == null) return null;
  final text = _onOneLine(sanitizeUtf16(value).trim());
  return text.isEmpty ? null : text;
}

String _onOneLine(String value) => value
    .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
    .replaceAll(RegExp(r'\s{2,}'), ' ');

/// A reference people can read. Only a reference can be an ID: a description or
/// merchant is the user's text and is kept as written.
String? readableImportReference(String? value) {
  final trimmed = _importText(value);
  if (trimmed == null) return null;
  if ((trimmed.startsWith('{') && trimmed.endsWith('}')) ||
      (trimmed.startsWith('[') && trimmed.endsWith(']'))) {
    return null;
  }
  // An ID holds a digit: letters alone, of any script, are a word. Mirrors
  // Desktop (import-api.ts normalizeImportReference).
  if (_opaqueImportIdPattern.hasMatch(trimmed) &&
      trimmed.split('').any(_isAsciiDigits)) {
    return null;
  }
  if (_isAsciiDigits(normalizeImportHeaderToken(trimmed)) &&
      RegExp(r'\d{6,}').hasMatch(trimmed)) {
    return null;
  }
  return trimmed;
}

String normalizeImportTextForMatching(String value) {
  return _normalizeImportNumberGlyphs(sanitizeUtf16(value))
      .toLowerCase()
      .trim();
}

String normalizeImportHeaderToken(String value) {
  return normalizeImportTextForMatching(value).replaceAll(
    RegExp(r'[^\p{L}\p{N}]', unicode: true),
    '',
  );
}

// Invisible characters exports add around numbers: Unicode format characters
// (direction marks, zero-width characters, the byte order mark) and control
// characters other than spacing.
final RegExp _formatCharacter = RegExp(r'\p{Cf}', unicode: true);
final RegExp _controlCharacter = RegExp(r'\p{Cc}', unicode: true);
bool _isInvisibleFormatCharacter(String char) =>
    _formatCharacter.hasMatch(char) ||
    (_controlCharacter.hasMatch(char) && char.trim().isNotEmpty);

String _normalizeImportNumberGlyphs(String value) {
  final buffer = StringBuffer();
  for (final rune in value.runes) {
    if (_isInvisibleFormatCharacter(String.fromCharCode(rune))) continue;
    final digit = _unicodeDecimalDigitValue(rune);
    if (digit != null) {
      buffer.write(digit);
      continue;
    }

    if (rune >= 0xFF01 && rune <= 0xFF5E) {
      buffer.writeCharCode(rune - 0xFEE0);
      continue;
    }

    switch (rune) {
      case 0x2212: // minus sign
      case 0x2010: // hyphen
      case 0x2011: // non-breaking hyphen
      case 0x2012: // figure dash
      case 0x2013: // en dash
      case 0x2014: // em dash
      case 0xFE63: // small hyphen-minus
        buffer.write('-');
        break;
      case 0xFE62: // small plus sign
        buffer.write('+');
        break;
      case 0x066B: // Arabic decimal separator
        buffer.write('.');
        break;
      case 0x066C: // Arabic thousands separator
      case 0x060C: // Arabic comma
      case 0x3001: // ideographic comma
        buffer.write(',');
        break;
      case 0x00A0:
      case 0x202F:
        buffer.write(' ');
        break;
      default:
        buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}

int? _unicodeDecimalDigitValue(int rune) {
  const ranges = <int>[
    0x0030, // ASCII
    0x0660, // Arabic-Indic
    0x06F0, // Extended Arabic-Indic
    0x0966, // Devanagari
    0x09E6, // Bengali
    0x0A66, // Gurmukhi
    0x0AE6, // Gujarati
    0x0B66, // Oriya
    0x0BE6, // Tamil
    0x0C66, // Telugu
    0x0CE6, // Kannada
    0x0D66, // Malayalam
    0x0E50, // Thai
    0x0ED0, // Lao
    0x1040, // Myanmar
    0x17E0, // Khmer
    0x1810, // Mongolian
    0xFF10, // Fullwidth
  ];

  for (final start in ranges) {
    final value = rune - start;
    if (value >= 0 && value <= 9) return value;
  }
  return null;
}

// ---------------------------------------------------------------------------
// Encoding detection & text decoding
// ---------------------------------------------------------------------------

/// The text of a file, or a [FormatException] when its letters cannot be read.
String decodeImportTextFromBytes(Uint8List bytes) {
  if (bytes.isEmpty) return '';

  bool hasPrefix(List<int> prefix) {
    if (bytes.length < prefix.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (bytes[i] != prefix[i]) return false;
    }
    return true;
  }

  // UTF-8 BOM
  if (hasPrefix(const [0xEF, 0xBB, 0xBF])) {
    return utf8.decode(bytes.sublist(3));
  }

  String decodeUtf16({required bool littleEndian, int offset = 0}) {
    final codeUnits = <int>[];
    for (var i = offset; i + 1 < bytes.length; i += 2) {
      final first = bytes[i];
      final second = bytes[i + 1];
      final value =
          littleEndian ? (first | (second << 8)) : ((first << 8) | second);
      codeUnits.add(value);
    }
    return String.fromCharCodes(codeUnits);
  }

  // UTF-16 LE BOM
  if (hasPrefix(const [0xFF, 0xFE])) {
    return decodeUtf16(littleEndian: true, offset: 2);
  }

  // UTF-16 BE BOM
  if (hasPrefix(const [0xFE, 0xFF])) {
    return decodeUtf16(littleEndian: false, offset: 2);
  }

  // Try UTF-8 first, fall back to what Excel on Windows saves.
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return _decodeWindows1252(bytes);
  }
}

/// The characters Windows-1252 has for the bytes 0x80 to 0x9F, a space for each
/// of the five it does not use. Its other bytes are Latin-1.
const _windows1252Marks = '€ ‚ƒ„…†‡ˆ‰Š‹Œ Ž  ‘’“”•–—˜™š›œ žŸ';

/// [bytes] that are not UTF-8, read as Windows-1252 (Western Europe). Bytes
/// that are something else would give wrong letters and are refused: a damaged
/// UTF-8 file, or another alphabet, whose words turn into accented letters only
/// ("Дата" into "Äàòà"). Mirrors Desktop (import-api.ts decodeWindows1252).
String _decodeWindows1252(Uint8List bytes) {
  const refused = FormatException('Unsupported text encoding');
  var valid = 0;
  var broken = 0;
  for (final rune in utf8.decode(bytes, allowMalformed: true).runes) {
    if (rune == 0xFFFD) {
      broken++;
    } else if (rune >= 0x80) {
      valid++;
    }
  }
  if (valid > broken) throw refused;

  final text = StringBuffer();
  // The characters since the last plain one, and how many are letters.
  var accented = 0;
  var letters = 0;
  for (final byte in bytes) {
    accented = byte < 0x80 ? 0 : accented + 1;
    letters = byte < 0x80 ? 0 : letters + (byte < 0xC0 ? 0 : 1);
    if (accented >= 4 && letters >= 2) throw refused;
    final isMark = byte >= 0x80 && byte < 0xA0;
    final char =
        isMark ? _windows1252Marks[byte - 0x80] : String.fromCharCode(byte);
    if (isMark && char == ' ') throw refused;
    text.write(char);
  }
  return text.toString();
}

// ---------------------------------------------------------------------------
// Delimiter detection
// ---------------------------------------------------------------------------

/// Detect the most likely field delimiter by counting occurrences *outside
/// of quoted regions* so that quoted commas in semicolon-delimited files
/// don't skew the count.
String detectDelimiter(String text) {
  // Sample up to the first 4 non-empty lines for better confidence.
  final lines =
      text.split('\n').where((l) => l.trim().isNotEmpty).take(4).toList();

  final candidates = [',', '\t', ';', '|'];
  final scores = <String, int>{for (final c in candidates) c: 0};
  // Every line has the delimiter, except a title without any. A tab in a text
  // or a decimal comma is missing at least from the header line. Mirrors
  // Desktop (import-api.ts parseDelimited).
  final inEveryLine = candidates.toSet();

  for (final line in lines) {
    final found = <String>{};
    for (final c in candidates) {
      final count = _countOutsideQuotes(line, c);
      if (count > 0) found.add(c);
      scores[c] = (scores[c] ?? 0) + count;
    }
    if (found.isNotEmpty) inEveryLine.retainAll(found);
  }

  String best = ',';
  int bestScore = -1;
  for (final c in inEveryLine.isEmpty ? candidates : inEveryLine) {
    if (scores[c]! > bestScore) {
      bestScore = scores[c]!;
      best = c;
    }
  }
  return best;
}

int _countOutsideQuotes(String line, String needle) {
  int count = 0;
  bool inQuote = false;
  final ch = needle.isNotEmpty ? needle[0] : '';
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (c == '"') {
      inQuote = !inQuote;
    } else if (!inQuote && c == ch) {
      count++;
    }
  }
  return count;
}

// ---------------------------------------------------------------------------
// CSV table parsing
// ---------------------------------------------------------------------------

ImportTable parseImportTable(String content, {bool hasHeader = true}) {
  final sanitized = _normalizeImportCsvContent(content);
  if (sanitized.isEmpty) {
    return const ImportTable(headers: [], rows: []);
  }

  final delimiter = detectDelimiter(sanitized);
  final converter = CsvToListConverter(
    fieldDelimiter: delimiter,
    eol: '\n',
    shouldParseNumbers: false,
  );

  final rawRows = converter.convert(sanitized);
  final rows = rawRows
      .where((row) =>
          row.any((value) => (value?.toString() ?? '').trim().isNotEmpty))
      .map((row) => row.map((value) => value?.toString() ?? '').toList())
      .toList();

  if (rows.isEmpty) {
    return ImportTable(
        headers: const [], rows: const [], detectedDelimiter: delimiter);
  }

  final headerLine = hasHeader ? importHeaderLine(rows) : null;
  final List<String> headers;
  final List<List<String>> dataRows;
  if (headerLine != null) {
    headers = rows[headerLine];
    dataRows = rows.sublist(headerLine + 1);
  } else {
    dataRows = rows.sublist(importFirstDataLine(rows));
    final columnCount =
        dataRows.fold(0, (count, row) => math.max(count, row.length));
    headers = List.generate(columnCount, (i) => 'Column ${i + 1}');
  }

  final formatHint = _detectFormatHint(headers);

  return ImportTable(
    headers: headers,
    rows: dataRows,
    detectedDelimiter: delimiter,
    formatHint: formatHint,
    hasHeader: headerLine != null,
  );
}

String _normalizeImportCsvContent(String content) {
  final normalized = content
      .replaceAll('\uFEFF', '')
      .replaceAll('\x00', '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');

  final buffer = StringBuffer();
  final pendingWhitespace = StringBuffer();
  var inQuotes = false;

  void flushPendingWhitespace() {
    if (pendingWhitespace.isEmpty) return;
    buffer.write(pendingWhitespace.toString());
    pendingWhitespace.clear();
  }

  for (var i = 0; i < normalized.length; i++) {
    final char = normalized[i];

    if (char == '"') {
      if (inQuotes && i + 1 < normalized.length && normalized[i + 1] == '"') {
        flushPendingWhitespace();
        buffer.write('""');
        i += 1;
        continue;
      }

      flushPendingWhitespace();
      inQuotes = !inQuotes;
      buffer.write(char);
      continue;
    }

    if (!inQuotes && (char == ' ' || char == '\t')) {
      pendingWhitespace.write(char);
      continue;
    }

    if (!inQuotes &&
        (char == ',' || char == ';' || char == '|' || char == '\n')) {
      pendingWhitespace.clear();
      buffer.write(char);
      continue;
    }

    flushPendingWhitespace();
    buffer.write(char);
  }

  flushPendingWhitespace();
  return buffer.toString().trim();
}

/// How many lines at the top of a file can be title lines ("Account: 123").
const _maxTitleLines = 10;

/// The line that names the columns: of the first lines that look like names,
/// the one with the most cells, since title lines above it have fewer. Null
/// when none names most of the columns. Mirrors Desktop (import-api.ts
/// findImportTableHeader).
int? importHeaderLine(List<List<String>> rows) {
  final counts = [
    for (final row in rows.take(_maxTitleLines))
      row.where((cell) => cell.trim().isNotEmpty).length,
  ];
  int? header;
  var most = counts.fold(0, math.max) ~/ 2;
  for (final (index, count) in counts.indexed) {
    if (count > most && _looksLikeHeaderRow(rows[index])) {
      most = count;
      header = index;
    }
  }
  return header;
}

/// Where the rows of a file without column names start: at the first line with
/// a date. No transaction is taken for a title line.
int importFirstDataLine(List<List<String>> rows) => math.max(
      0,
      rows.take(_maxTitleLines).toList().indexWhere(
          (row) => row.any((cell) => parseDateValue(cell) != null)),
    );

const Set<String> _knownImportHeaderTokens = {
  'item',
  'date',
  'time',
  'datetime',
  'timestamp',
  'description',
  'merchant',
  'merchantname',
  'details',
  'memo',
  'note',
  'notes',
  'amount',
  'expenses',
  'expense',
  'income',
  'debit',
  'credit',
  'category',
  'currency',
  'type',
  'balance',
  'reference',
  'payee',
  'gross',
  'fee',
  'net',
};

final Set<String> _knownImportHeaderTokensForMatching =
    _buildKnownImportHeaderTokensForMatching();

Set<String> _buildKnownImportHeaderTokensForMatching() {
  final tokens = <String>{
    for (final token in _knownImportHeaderTokens)
      normalizeImportHeaderToken(token),
  };

  void add(String value) {
    final normalized = normalizeImportHeaderToken(value);
    if (normalized.isNotEmpty) tokens.add(normalized);
  }

  for (final locale in AppLocalizations.supportedLocales) {
    final l10n = lookupAppLocalizations(locale);
    add(l10n.date);
    add(l10n.amount);
    add(l10n.category);
    add(l10n.notes);
    add(l10n.description);
    add(l10n.currency);
    add(l10n.type);
    add(l10n.account);
    add(l10n.merchant);
    add(l10n.income);
    add(l10n.expense);
  }

  tokens.removeWhere((token) => token.isEmpty);
  return Set<String>.unmodifiable(tokens);
}

bool _looksLikeHeaderRow(List<String> row) {
  final nonEmpty =
      row.map((cell) => cell.trim()).where((cell) => cell.isNotEmpty).toList();
  if (nonEmpty.isEmpty) return false;
  // A line with a date or an amount is a transaction, whatever words it has
  // ("Income").
  if (nonEmpty.any((cell) =>
      parseDateValue(cell) != null || parseAmountCents(cell) != null)) {
    return false;
  }

  final normalized = nonEmpty.map(normalizeImportHeaderToken).toList();
  final matchedHeaderCells = normalized.where((cell) {
    return _knownImportHeaderTokensForMatching.any(
      (token) => _headerTokenMatches(cell, token),
    );
  }).length;
  if (matchedHeaderCells > 0) return true;

  final dataLikeCells =
      nonEmpty.where(_looksLikeDataCellForHeaderDetection).length;
  if (dataLikeCells >= (nonEmpty.length / 2).ceil()) {
    return false;
  }

  final shortTextCells = nonEmpty.where((cell) {
    return RegExp(r'\p{L}', unicode: true).hasMatch(cell) &&
        !RegExp(r'\d').hasMatch(cell) &&
        cell.split(RegExp(r'\s+')).length <= 3;
  }).length;
  return shortTextCells >= (nonEmpty.length / 2).ceil();
}

bool _headerTokenMatches(String cell, String token) {
  if (cell.isEmpty || token.isEmpty) return false;
  if (cell == token) return true;
  if (!_canUseHeaderSubstring(token)) return false;
  return cell.contains(token);
}

bool _canUseHeaderSubstring(String token) {
  final isAscii = RegExp(r'^[a-z0-9]+$').hasMatch(token);
  if (!isAscii) return token.runes.length >= 2;
  return token.length >= 4;
}

bool _looksLikeDataCellForHeaderDetection(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return false;

  if (_normalizeCurrencyCode(trimmed) != null) return true;
  return resolveImportTypeValue(trimmed) != null;
}

// ---------------------------------------------------------------------------
// Bank / app format detection
// ---------------------------------------------------------------------------

CsvFormatHint _detectFormatHint(List<String> headers) {
  final normalized = headers.map((h) => h.trim().toLowerCase()).toSet();

  // PayPal
  if (normalized.containsAll(['date', 'time', 'name', 'gross', 'fee', 'net'])) {
    return CsvFormatHint.paypal;
  }
  // Revolut
  if (normalized.any((h) => h.contains('started (utc)')) ||
      normalized.any((h) => h.contains('completed (utc)'))) {
    return CsvFormatHint.revolutEur;
  }
  // N26
  if (normalized.containsAll(
      ['date', 'payee', 'transaction type', 'payment reference'])) {
    return CsvFormatHint.n26;
  }
  // Wise / TransferWise
  if (normalized.any((h) => h.contains('transferwise')) ||
      normalized.any((h) => h.contains('transfer id'))) {
    return CsvFormatHint.wise;
  }
  // Chase
  if (normalized
      .containsAll(['date', 'description', 'amount', 'type', 'balance'])) {
    return CsvFormatHint.chase;
  }
  // Bank of America
  if (normalized.any((h) => h.contains('running bal'))) {
    return CsvFormatHint.bankOfAmerica;
  }
  // Wells Fargo — typically has no header row at all, but if it does:
  if (normalized.containsAll(['date', 'amount', 'asterisk', 'check number'])) {
    return CsvFormatHint.wellsFargo;
  }
  // Split debit/credit columns
  if ((normalized.contains('debit') ||
          normalized.contains('debit amount') ||
          normalized.contains('withdrawals')) &&
      (normalized.contains('credit') ||
          normalized.contains('credit amount') ||
          normalized.contains('deposits'))) {
    return CsvFormatHint.splitDebitCredit;
  }

  return CsvFormatHint.generic;
}

// ---------------------------------------------------------------------------
// Row parsing
// ---------------------------------------------------------------------------

enum ImportDateOrderHint {
  /// Any order: tells whether a text is a date, not which one.
  auto,
  monthDayYear,
  dayMonthYear,

  /// Two-digit years written first ("26-01-31").
  yearMonthDay,

  /// Not shown by the file: a date that reads two ways ("05/01/2026") is not
  /// read until the user has chosen the order.
  unknown,
}

/// What the user answered about the file, once for all its rows: the order of
/// its dates and the type ("expense", "income") of rows without a known one.
typedef ImportAnswers = ({ImportDateOrderHint? dateOrder, String? type});

const ImportAnswers noImportAnswers = (dateOrder: null, type: null);

/// An instant as the time it was in the user's time zone.
typedef ImportUserTime = DateTime Function(DateTime instant);

/// [defaultCurrency] is the import's currency for rows without their own; it
/// only decides how such a row's amount text is read. The row's currency stays
/// unresolved here and is defaulted later (see `applyImportDefaults`).
/// [unsignedType] is the type of a row that states none and whose amount has
/// no sign; without it the sign decides alone. [userTime] dates a time that
/// states its UTC offset (see [parseDateValue]). [headerCurrencies] is what the
/// headers say of the currency of their amounts ([importHeaderCurrencies]).
ImportParsedRow parseRow(
  List<String> row,
  ImportMapping mapping, {
  int index = 0,
  ImportDateOrderHint dateOrderHint = ImportDateOrderHint.auto,
  String? unsignedType,
  String? defaultCurrency,
  String? chosenCurrency,
  Map<ImportField, ImportNotation> headerCurrencies = const {},
  List<num?>? numericCells,
  ImportUserTime? userTime,
}) {
  final errors = <String>[];

  String? valueFor(ImportField field) {
    final columnIndex = mapping.fieldToColumnIndex[field];
    if (columnIndex == null || columnIndex < 0 || columnIndex >= row.length) {
      return null;
    }
    return row[columnIndex].trim();
  }

  final dateValue = valueFor(ImportField.date);
  final categoryValue = valueFor(ImportField.category);
  final descriptionValue = valueFor(ImportField.description);
  final merchantValue = valueFor(ImportField.merchant);
  final currencyValue = valueFor(ImportField.currency);
  final typeValue = valueFor(ImportField.type);
  final referenceValue = valueFor(ImportField.reference);
  final balanceValue = valueFor(ImportField.balance);
  final amountValue = valueFor(ImportField.amount);
  final debitValue = valueFor(ImportField.debit);
  final creditValue = valueFor(ImportField.credit);

  final parsedDate = parseDateValue(
        dateValue,
        orderHint: dateOrderHint,
        userTime: userTime,
      ) ??
      _spreadsheetDay(dateValue);
  if (parsedDate == null) {
    errors.add('invalid_date');
  }

  // The row's currency decides how a lone separator in its amounts is read.
  // A currency the row states (column, or a marker in its amounts) wins. An
  // ambiguous marker ("$", "Rs", "¥", ...) takes [chosenCurrency], the
  // user's choice for this import, only when that currency is written with
  // it. Anything else stays as stated, so the row is reviewed instead of
  // saved in another currency.
  final amountCell = _splitMoneyCell(amountValue);
  final debitCell = _splitMoneyCell(debitValue);
  final creditCell = _splitMoneyCell(creditValue);
  // Only the cells that give the amount state its currency: another column can
  // be mapped beside them ("Payment method" as money in).
  final amountCells =
      !mapping.hasSplitDebitCredit && (amountValue?.isNotEmpty ?? false)
      ? [amountCell]
      : [debitCell, creditCell];
  final written = _readNotation(amountCells);
  final money = written == _noNotation
      ? _headerNotationOf(headerCurrencies, {
          if (amountCells.length == 1)
            ImportField.amount: amountValue
          else ...{
            ImportField.debit: debitValue,
            ImportField.credit: creditValue,
          },
        })
      : written;
  final hasUnreadText =
      money.review != null || amountCells.any((c) => c.mixed);
  final statedText = _currencyText(currencyValue);
  String? normalizedCurrency;
  String? unrecognizedCurrency;
  String? currencyMarker;
  if (money.review != null) {
    // Text in the transaction's own money cell that is not read here is
    // reviewed, whatever else the row states (owner decision 2026-12-22).
    unrecognizedCurrency = money.review;
  } else if (statedText != null) {
    normalizedCurrency = _normalizeCurrencyCode(currencyValue);
    if (normalizedCurrency == null) {
      // Abbreviations read without their dots ("Bs", "Дин").
      final read = readImportNotationKey(importNotationKey(statedText));
      if (read.length == 1) normalizedCurrency = read.single?.code;
    }
    if (normalizedCurrency == null) {
      currencyMarker = ambiguousCurrencyMarker(statedText);
      if (currencyMarker == null) {
        unrecognizedCurrency = _unrecognizedCurrencyText(currencyValue);
      }
    }
  } else if (money.code != null) {
    normalizedCurrency = money.code;
  } else {
    // Another cell (the balance) only adds a currency it names alone; it
    // never overrides the money cells, and its markers and other text are not
    // read.
    final other = _readNotation([_splitMoneyCell(balanceValue)]).code;
    final marker = money.marker;
    if (marker == null) {
      normalizedCurrency = other;
    } else if (other != null && isCurrencyWrittenWith(other, marker)) {
      normalizedCurrency = other;
    } else {
      currencyMarker = marker;
    }
  }
  if (currencyMarker != null) {
    normalizedCurrency = importCurrencyForMarker(currencyMarker, chosenCurrency);
    if (normalizedCurrency == null) unrecognizedCurrency = currencyMarker;
  }
  final amountCurrency =
      normalizedCurrency ?? _normalizeCurrencyCode(defaultCurrency);

  // The amount a money cell holds; null when it is empty or not read. Choosing
  // a currency later does not read the cell again, so when the import has none
  // a point that only the currency can decide ("1.234") is not read.
  int? amountIn(ImportField field, _MoneyCell cell) {
    final column = mapping.fieldToColumnIndex[field];
    final number = column == null || column >= (numericCells?.length ?? 0)
        ? null
        : numericCells![column];
    if (number != null) return _numberCents(number);
    // The Arabic decimal separator is decided by itself.
    if (amountCurrency == null &&
        defaultCurrency != null &&
        !cell.amount.contains('\u066B') &&
        _isUndecidedPoint(
          _normalizeImportNumberGlyphs(
            cell.amount,
          ).split('').where((char) => !'+-() '.contains(char)).join(),
        )) {
      return null;
    }
    return parseAmountCents(cell.amount, currency: amountCurrency);
  }

  final amountCents = amountIn(ImportField.amount, amountCell);
  final debitCents = amountIn(ImportField.debit, debitCell);
  final creditCents = amountIn(ImportField.credit, creditCell);
  // A money cell with text ("12.00 DR") or a number ("1,2,3") not read here
  // gives no amount: its sign and direction are not guessed. A cell without a
  // digit ("-") is empty.
  bool isUnreadNumber(String? value, int? cents) =>
      cents == null && _holdsDigit(value);
  final isUnread =
      hasUnreadText ||
      (amountCells.length == 1
          ? isUnreadNumber(amountValue, amountCents)
          : isUnreadNumber(debitValue, debitCents) ||
                isUnreadNumber(creditValue, creditCents));

  // Amount resolution: support both single-column and split debit/credit.
  int? parsedAmount;
  if (isUnread) {
    parsedAmount = null;
  } else if (mapping.hasSplitDebitCredit) {
    parsedAmount = _resolveDebitCreditAmount(debitCents, creditCents);
  } else if (amountValue != null && amountValue.isNotEmpty) {
    parsedAmount = amountCents;
  } else if ((debitValue?.isNotEmpty ?? false) ||
      (creditValue?.isNotEmpty ?? false)) {
    parsedAmount = _resolveSingleDirectionalAmount(debitCents, creditCents);
  } else {
    parsedAmount = null;
  }

  if (parsedAmount == null || parsedAmount == 0) {
    errors.add('invalid_amount');
  }

  final finalDescription =
      _importText(descriptionValue) ?? readableImportReference(referenceValue);
  final finalMerchant = _importText(merchantValue);
  final isUnsigned = amountCells.length == 1 && !_hasPlus(amountCell);
  final normalizedType = isUnread
      ? resolveImportTypeValue(typeValue) ?? 'unknown'
      : _resolveType(typeValue, parsedAmount, isUnsigned ? unsignedType : null);
  final normalizedCategory = _resolveCategory(categoryValue);
  if (!isBatchSaveCategorySafe(normalizedCategory)) {
    errors.add('invalid_category');
  }

  return ImportParsedRow(
    index: index,
    date: parsedDate,
    amountCents: parsedAmount?.abs(),
    category: normalizedCategory,
    description: finalDescription,
    merchant: finalMerchant,
    currency: normalizedCurrency ?? unrecognizedCurrency,
    currencyMarker: currencyMarker,
    type: normalizedType,
    errors: errors,
    rawValues: row,
  );
}

bool isBatchSaveCategorySafe(String? value) {
  if (value == null) return false;
  final normalized = _onOneLine(value.toLowerCase().trim()).trim();

  if (normalized.isEmpty) return false;
  if (normalized.length > 96) return false;
  if (normalized.contains('`')) return false;
  if (RegExp(r'[\x00-\x1F\x7F]').hasMatch(normalized)) return false;
  return true;
}

String? _currencyText(String? value) {
  if (value == null) return null;
  final trimmed = value.trim().replaceAll(RegExp("[\"']"), '');
  return trimmed.isEmpty ? null : trimmed;
}

String? _normalizeCurrencyCode(String? value) {
  final text = _currencyText(value);
  return text == null ? null : extractCanonicalCurrencyCode(text);
}

String? _unrecognizedCurrencyText(String? value) =>
    _currencyText(value)?.toUpperCase();

/// [currencyMarker]'s currency for the user's choice [chosenCurrency]: that
/// currency when it is written with the marker, else null (review).
String? importCurrencyForMarker(String currencyMarker, String? chosenCurrency) {
  final chosen = chosenCurrency?.trim().toUpperCase();
  return chosen != null &&
          chosen.isNotEmpty &&
          isCurrencyWrittenWith(chosen, currencyMarker)
      ? chosen
      : null;
}

/// Whether the separator ending [before] starts the number ("\$.99") rather
/// than ending an abbreviation ("Rs.12"): what precedes it is no letter, or is
/// an ISO code, which is not written with a dot. Mirrors Desktop.
bool _startsWithSeparator(List<String> before) {
  if (before.isEmpty || (before.last != '.' && before.last != ',')) {
    return false;
  }
  if (before.length == 1) return true;
  final previous = before[before.length - 2];
  return previous.trim().isEmpty ||
      "+-(),.'’".contains(previous) ||
      isCurrencySign(importNotationKey(previous)) ||
      isSupportedCurrencyCode(
        importNotationKey(
          before.where((glyph) => !'+-(),'.contains(glyph)).join(),
        ),
      );
}

typedef _MoneyCell = ({String amount, List<String> notation, bool mixed});

/// A money cell's amount (its number and signs, as written) and its currency
/// notation (the text before, inside and after the number, without signs and
/// number separators). Text inside the number ("12.00 USD 11.08") makes the
/// cell mixed: it is not one amount. Mirrors Desktop (import-api.ts).
_MoneyCell _splitMoneyCell(String? value) {
  // Each visible character as written, with the glyph it is read as.
  var cell = [
    for (final rune in (value ?? '').trim().runes)
      (
        written: String.fromCharCode(rune),
        glyph: _normalizeImportNumberGlyphs(String.fromCharCode(rune)),
      ),
  ].where((char) => char.glyph.isNotEmpty).toList();
  // Spreadsheets write a number as text with ="…": the quoting is formatting.
  final text = cell.map((char) => char.glyph).join().trim();
  if (text.length > 2 && text.startsWith('="') && text.endsWith('"')) {
    cell = cell.sublist(
      cell.indexWhere((char) => char.glyph == '"') + 1,
      cell.lastIndexWhere((char) => char.glyph == '"'),
    );
  }
  final glyphs = [for (final char in cell) char.glyph];
  String notation(Iterable<String> part) =>
      part.where((glyph) => !"+-(),'’".contains(glyph)).join().trim();
  final first = glyphs.indexWhere(_isAsciiDigits);
  if (first < 0) {
    return (
      amount: cell.map((char) => char.written).join(),
      notation: [notation(glyphs)],
      mixed: false,
    );
  }
  final end = glyphs.lastIndexWhere(_isAsciiDigits) + 1;
  final before = glyphs.sublist(0, first);
  final after = glyphs.sublist(end);
  // What a number is not written with between its first and last digit.
  final insideText = glyphs
      .sublist(first, end)
      .where(
        (glyph) =>
            !_isAsciiDigits(glyph) &&
            !".,'’".contains(glyph) &&
            glyph.trim().isNotEmpty,
      );
  bool isSign(String glyph) => glyph == '+' || glyph == '-';
  // ".50" is 0.50; a separator before anything but one or two digits is not
  // read as an amount.
  final fraction = _startsWithSeparator(before);
  final mixed =
      insideText.isNotEmpty ||
      (fraction &&
          !(end - first <= 2 &&
              glyphs.sublist(first, end).every(_isAsciiDigits)));
  final amount = [
    ...before.where(isSign),
    if (fraction) ...['0', before.last],
    for (final char in cell.sublist(first, end)) char.written,
    ...after.where(isSign),
  ].join();
  // Parentheses around the number make it negative; around notation only
  // ("12.00 (USD)") they mean nothing. An unclosed one is not read.
  int count(String glyph) =>
      [...before, ...after].where((other) => other == glyph).length;
  final isClosed = count('(') == count(')');
  final wrapped = before.contains('(') && after.contains(')');
  return (
    amount: mixed || !isClosed
        ? ''
        : wrapped
        ? '($amount)'
        : amount,
    notation: [notation(before), notation(insideText), notation(after)],
    mixed: mixed,
  );
}

typedef _Notation = ({String? code, String? marker, String? review});

const _Notation _noNotation = (code: null, marker: null, review: null);

/// What money cells' notation says: no currency, one currency ([code]), an
/// ambiguous [marker], or text not read here, kept as the row's currency for
/// [review] (owner decision 2026-12-22): a currency beside such text
/// ("12.00 EUR DR") is reviewed too. A marker beside a currency must be written
/// with it. Mirrors Desktop (import-api.ts).
_Notation _readNotation(Iterable<_MoneyCell> cells) {
  final keys = [
    for (final cell in cells)
      for (final part in cell.notation)
        if (importNotationKey(part).isNotEmpty) importNotationKey(part),
  ];
  final text = keys.join(' ');
  if (text.isEmpty) return _noNotation;
  final codes = <String>{};
  final markers = <String>{};
  var unread = cells.any((cell) => cell.mixed);
  for (final found in keys.expand(readImportNotationKey)) {
    if (found == null) {
      unread = true;
    } else if (found.code != null) {
      codes.add(found.code!);
    } else {
      markers.add(found.marker!);
    }
  }
  final review = (code: null, marker: null, review: text);
  if (unread || codes.length > 1) return review;
  if (codes.length == 1) {
    final code = codes.single;
    return markers.every((marker) => isCurrencyWrittenWith(code, marker))
        ? (code: code, marker: null, review: null)
        : review;
  }
  return markers.length == 1
      ? (code: null, marker: markers.single, review: null)
      : review;
}

bool _holdsDigit(String? value) =>
    _normalizeImportNumberGlyphs(value ?? '').split('').any(_isAsciiDigits);

/// What the header of the one of [cells] that holds the row's amount says of
/// its currency.
_Notation _headerNotationOf(
  Map<ImportField, ImportNotation> headerCurrencies,
  Map<ImportField, String?> cells,
) {
  for (final cell in cells.entries) {
    if (!_holdsDigit(cell.value)) continue;
    final found = headerCurrencies[cell.key];
    return (code: found?.code, marker: found?.marker, review: null);
  }
  return _noNotation;
}

/// The currencies the headers of the money columns name for their cells.
Map<ImportField, ImportNotation> importHeaderCurrencies(
  List<String> headers,
  ImportMapping mapping,
) => {
  for (final field in [
    ImportField.amount,
    ImportField.debit,
    ImportField.credit,
  ])
    if (mapping.fieldToColumnIndex[field] case final column?
        when column >= 0 && column < headers.length)
      if (readHeaderNotation(headers[column]) case final found?) field: found,
};

/// The currency a money column's header names for its cells: in brackets
/// ("Amount (EUR)", "金額（円）"), as a sign or a word of another script
/// ("Betrag €", "Сумма, руб."), or as a code in capitals ("Amount EUR"). Other
/// letters are words ("Try", "Fr"). Mirrors Desktop (import-api.ts
/// headerNotation).
ImportNotation? readHeaderNotation(String header) {
  final text = _normalizeImportNumberGlyphs(
    header,
  ).replaceAll('[', '(').replaceAll(']', ')');
  ImportNotation? read(List<String> notation) {
    final found = _readNotation([
      (amount: '', notation: notation, mixed: false),
    ]);
    return found.code == null && found.marker == null
        ? null
        : (code: found.code, marker: found.marker);
  }

  for (final part in text.split('(').skip(1)) {
    if (read([part.split(')').first]) case final found?) return found;
  }
  bool isPlainWord(String word) => word.codeUnits.every(
    (unit) =>
        unit == 0x2E ||
        (unit >= 0x30 && unit <= 0x39) ||
        (unit >= 0x41 && unit <= 0x5A) ||
        (unit >= 0x61 && unit <= 0x7A),
  );
  return read([
    for (final word in text
        .split('')
        .map((char) => ',:;_()'.contains(char) || char.trim().isEmpty
            ? ' '
            : char)
        .join()
        .split(' '))
      if ((currencyOptions.containsKey(word) || !isPlainWord(word)) &&
          readImportNotationKey(
            importNotationKey(word),
          ).every((found) => found != null))
        word,
  ]);
}

/// Resolves a net amount from separate debit and credit columns.
/// Debit is treated as negative (expense), credit as positive (income).
/// Returns the net in cents, or null if both columns are empty.
int? _resolveDebitCreditAmount(int? debitCents, int? creditCents) {
  if (debitCents == null && creditCents == null) return null;

  final net = (creditCents?.abs() ?? 0) - (debitCents?.abs() ?? 0);
  return net;
}

int? _resolveSingleDirectionalAmount(int? debitCents, int? creditCents) {
  if (debitCents == null && creditCents == null) return null;
  if (debitCents != null && debitCents != 0) {
    return -debitCents.abs();
  }
  if (creditCents != null && creditCents != 0) {
    return creditCents.abs();
  }
  return 0;
}

/// The file's category. A row without one is not given one from the words of its
/// text; the server knows what the user taught it. As Desktop (import-api.ts
/// parseImportRows).
String _resolveCategory(String? rawCategory) {
  final trimmed = rawCategory?.trim() ?? '';
  if (trimmed.isEmpty) return 'uncategorized';
  return resolveBuiltinCategoryKeyAcrossLocales(trimmed) ?? trimmed;
}

// ---------------------------------------------------------------------------
// Date parsing
// ---------------------------------------------------------------------------

/// The date in [value], as written. A time that states its UTC offset is an
/// instant: its day is the one in the user's time zone, told by [userTime]
/// (owner decision 2026-12-24), or in UTC without it.
DateTime? parseDateValue(
  String? value, {
  ImportDateOrderHint orderHint = ImportDateOrderHint.auto,
  ImportUserTime? userTime,
}) {
  if (value == null) return null;
  final written = _dateText(value);
  if (written.isEmpty) return null;

  final numeric = _numericDate(written);
  if (numeric != null) {
    final date = _readNumericDate(numeric, orderHint);
    final rest = numeric.rest;
    final time =
        rest.startsWith('T') || rest.startsWith(',') ? rest.substring(1) : rest;
    return _onUserDay(date, time, userTime);
  }

  final text = _normalizeImportNumberGlyphs(written);

  // Unix seconds, from 1980 up to 2100; whole days are dates without a time
  // (_statedInstant). Mirrors Desktop (import-api.ts parseDate).
  final seconds = _isAsciiDigits(text) ? int.tryParse(text) ?? 0 : 0;
  return seconds > 315532800 && seconds < 4102444800
      ? _userDay(
          DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true),
          seconds % Duration.secondsPerDay == 0 ? null : userTime)
      : null;
}

/// The day a spreadsheet counts from 30 December 1899: 46027 is 5 January 2026.
/// A date column holds it when its cells have no date format, or as text in a
/// CSV file. Only read there: elsewhere it is an amount. Mirrors Desktop
/// (import-api.ts spreadsheetDay).
DateTime? _spreadsheetDay(String? value) {
  final parts = _normalizeImportNumberGlyphs(_dateText(value ?? '')).split('.');
  final days = parts.length <= 2 && parts.every(_isAsciiDigits)
      ? int.tryParse(parts.first) ?? 0
      : 0;
  return days > 20000 && days < 80000 ? DateTime(1899, 12, 30 + days) : null;
}

DateTime _userDay(DateTime instant, ImportUserTime? userTime) {
  final day = userTime?.call(instant) ?? instant;
  return DateTime(day.year, day.month, day.day);
}

/// The written [date], or the user's day when the time beside it in [text]
/// states its UTC offset.
DateTime? _onUserDay(DateTime? date, String text, ImportUserTime? userTime) {
  final instant = date == null ? null : _statedInstant(date, text);
  return instant == null ? date : _userDay(instant, userTime);
}

// The zone names of the internet date format (RFC 5322 4.3) that
// tryParseTimezoneOffsetMinutes does not read, in hours. Mirrors Desktop
// (import-api.ts internetDateZones).
const _internetDateZones = {
  'UT': 0,
  'EST': -5,
  'EDT': -4,
  'CST': -6,
  'CDT': -5,
  'MST': -7,
  'MDT': -6,
  'PST': -8,
  'PDT': -7,
};

/// The instant the time of day in [text] names on [date] when it states its UTC
/// offset ("23:30Z", "11:30 PM +01:00", "16:30 PDT"), else null: any other time
/// is the one where the payment was made. Midnight in UTC is null too: it is how
/// software writes a date without a time ("2026-10-31T00:00:00Z"). Mirrors
/// Desktop (import-api.ts statesUtcOffset, isUtcMidnight).
DateTime? _statedInstant(DateTime date, String text) {
  final words = [
    for (final word in text.split('(').first.toUpperCase().split(' '))
      if (word.isNotEmpty) word,
  ];
  final at = words
      .indexWhere((word) => word.contains(':') && _isAsciiDigits(word[0]));
  if (at < 0) return null;
  // The offset can be attached to the time ("22:30-05:00").
  final time = words[at];
  final attached = time.split('').indexWhere('Z+-'.contains);
  final clock = (attached < 0 ? time : time.substring(0, attached)).split(':');
  var hour = int.tryParse(clock[0]) ?? 99;
  final minute = int.tryParse(clock.elementAtOrNull(1) ?? '') ?? 99;
  int? offset;
  for (final word in [
    if (attached >= 0) time.substring(attached),
    ...words.skip(at + 1),
  ]) {
    if (word == 'AM' || word == 'PM') {
      if (hour > 12) return null;
      hour = hour % 12 + (word == 'PM' ? 12 : 0);
      continue;
    }
    final hours = _internetDateZones[word];
    offset = hours == null ? tryParseTimezoneOffsetMinutes(word) : hours * 60;
    if (offset == null) return null;
  }
  if (offset == null || minute > 59 || hour * 60 + minute > 24 * 60) {
    return null;
  }
  if (offset == 0 &&
      hour == 0 &&
      minute == 0 &&
      (clock.elementAtOrNull(2) ?? '').split('').every('0.'.contains)) {
    return null;
  }
  return DateTime.utc(
      date.year, date.month, date.day, hour, minute - offset);
}

/// A date cell as written, without the quotes and invisible characters some
/// exporters leave in and with every kind of space as a plain one.
String _dateText(String value) => [
  for (final rune in value.runes)
    if (String.fromCharCode(rune) case final char
        when !_isInvisibleFormatCharacter(char) && !'"\'＂＇'.contains(char))
      char.trim().isEmpty ? ' ' : char,
].join().trim();

/// A written date, as it stands in its text from [start] to [end], and the
/// [rest] of the text, such as a time. One with a month name has its year first.
typedef _NumericDate = ({
  int first,
  int second,
  int last,

  /// "2026-01-05": the only order that needs no answer.
  bool isYearFirst,
  bool isShortYear,
  int start,
  int end,
  String rest,
});

/// What stands between the numbers of a date, besides spaces alone.
const _dateMarks = {'/', '-', '.', ',', ''};

/// The date [written] ([_dateText]) gives in numbers, "05/01/2026 14:05",
/// "Mon 5. 1. 26", "2026年1月5日", or with a month name, "5 Jan 2026". Before it
/// only a weekday or a time of day can stand; null for any other text. Mirrors
/// Desktop (import-api.ts numericDate).
_NumericDate? _numericDate(String written) {
  final text = _normalizeImportNumberGlyphs(written);
  final numbers = <({int start, int end})>[];
  for (var i = 0; i < text.length; i++) {
    if (!_isAsciiDigits(text[i])) continue;
    final isNew = numbers.isEmpty || numbers.last.end < i;
    final start = isNew ? i : numbers.removeLast().start;
    numbers.add((start: start, end: i + 1));
  }
  String digits(int i) => text.substring(numbers[i].start, numbers[i].end);
  // What stands after a number, up to the next one.
  String after(int i) => i + 1 < numbers.length
      ? text.substring(numbers[i].end, numbers[i + 1].start).trim()
      : '';
  bool isTime(int i) => after(i) == ':' || (i > 0 && after(i - 1) == ':');
  String nameBefore(int i) =>
      normalizeImportHeaderToken(text.substring(0, numbers[i].start));
  bool isWeekdayOrNone(String name) =>
      name.isEmpty || _weekdayNames.contains(name);
  bool isAfterTime(int i) =>
      i > 0 &&
      Iterable<int>.generate(i).every(isTime) &&
      isWeekdayOrNone(nameBefore(0));

  for (var i = 0; i < numbers.length; i++) {
    if (isTime(i)) continue;
    final name = nameBefore(i);
    if (!isAfterTime(i) && !isWeekdayOrNone(name)) continue;
    final first = digits(i);
    // "20260105"
    if (first.length == 8) {
      return (
        first: int.parse(first.substring(0, 4)),
        second: int.parse(first.substring(4, 6)),
        last: int.parse(first.substring(6)),
        isYearFirst: true,
        isShortYear: false,
        start: numbers[i].start,
        end: numbers[i].end,
        rest: text.substring(numbers[i].end),
      );
    }
    if (i + 2 >= numbers.length) break;
    final second = digits(i + 1);
    final last = digits(i + 2);
    if (second.length > 2) continue;
    final mark = after(i);
    final isSameMark = mark == after(i + 1);
    final isYearFirst =
        first.length == 4 &&
        last.length <= 2 &&
        // Units ("年", "月") differ, but no month name or time is one.
        (isSameMark ||
            (after(i + 1) != ':' &&
                !isTime(i + 2) &&
                _monthOf(_nameWords(mark)) == null));
    final isShortYear = last.length == 2;
    final isYearLast =
        first.length <= 2 &&
        isSameMark &&
        _dateMarks.contains(mark) &&
        (last.length == 4 ||
            // Two digits are a year only where the date ends, and between
            // spaces only without a name: "Mar 5 26 14" has a month.
            (isShortYear &&
                !isTime(i + 2) &&
                (mark.isNotEmpty || name.isEmpty) &&
                (i + 3 >= numbers.length ||
                    after(i + 2) != mark ||
                    isTime(i + 3))));
    if (!isYearFirst && !isYearLast) continue;
    return (
      first: int.parse(first),
      second: int.parse(second),
      last: int.parse(last),
      isYearFirst: isYearFirst,
      isShortYear: isYearLast && isShortYear,
      start: numbers[i].start,
      end: numbers[i + 2].end,
      rest: text.substring(numbers[i + 2].end),
    );
  }

  // With a month name. A date that leaves out its day or its year ("Jan 2026",
  // "5 Jan 14:05") is none: neither is made up.
  List<String> between(int? from, int to) => _nameWords(
    text.substring(from == null ? 0 : numbers[from].end, numbers[to].start),
  );
  for (var i = 0; i + 1 < numbers.length; i++) {
    if (isTime(i)) continue;
    final afterTime = isAfterTime(i);
    final before = between(afterTime ? i - 1 : null, i);
    bool canStandBefore(Iterable<String> words) =>
        afterTime || isWeekdayOrNone(normalizeImportHeaderToken(words.join()));
    // After the first number, "5 Jan 2026" ("5 thg 1, 2026" has a number in the
    // name), or before it, "Mon, January 5, 2026".
    var other = i + 1;
    int? month;
    if (canStandBefore(before)) {
      month = _monthOf(between(i, other));
      if (month == null && i + 2 < numbers.length) {
        month = _monthOf(between(i, i + 2));
        if (month != null) other = i + 2;
      }
    }
    final isMonthFirst = month == null;
    if (isMonthFirst && (isTime(other) || between(i, other).isEmpty)) {
      for (var at = 0; at < before.length && month == null; at++) {
        if (canStandBefore(before.take(at))) month = _monthOf(before.skip(at));
      }
    }
    if (month == null) continue;
    // The year can stand after the time: "Jan 05 14:05:00 GMT 2026".
    var last = other;
    while (last < numbers.length && digits(last).length < 3 && isTime(last)) {
      last++;
    }
    if (last == numbers.length) return null;
    final isYearFirst = !isMonthFirst && digits(i).length == 4;
    final day = digits(isYearFirst ? last : i);
    final year = digits(isYearFirst ? i : last);
    final isYear =
        // Not the offset of "5 Jan 14:05 +0000", nor the hour of "5 Jan 14.05".
        (year.length == 4 && (last == other || year[0] != '0')) ||
        (year.length == 2 &&
            last == other &&
            (last + 1 == numbers.length ||
                ' ,'.contains(text[numbers[last].end])));
    if (day.length > 2 || !isYear) return null;
    return (
      first: _expandTwoDigitYear(int.parse(year)),
      second: month,
      last: int.parse(day),
      isYearFirst: true,
      isShortYear: false,
      start: numbers[i].start,
      end: numbers[last].end,
      rest: last == other
          ? text.substring(numbers[last].end)
          : text.substring(numbers[i].end, numbers[last].start),
    );
  }
  return null;
}

/// The names of the weekdays in every language the date library knows and as
/// files write them. Desktop reads the same ones (import-date-names.json).
final Set<String> _weekdayNames = {
  for (final symbols in dateTimeSymbolMap().values.cast<DateSymbols>())
    for (final name in [
      ...symbols.WEEKDAYS,
      ...symbols.STANDALONEWEEKDAYS,
      ...symbols.SHORTWEEKDAYS,
      ...symbols.STANDALONESHORTWEEKDAYS,
    ])
      normalizeImportHeaderToken(name),
  // "ngày 5 tháng 1 năm 2026"
  'ngày',
  // Other short forms: Thai, Vietnamese, Nynorsk and Punjabi.
  for (final name in [
    'อา.', 'จ.', 'อ.', 'พ.', 'พฤ.', 'ศ.', 'ส.', //
    'th 2', 'th 3', 'th 4', 'th 5', 'th 6', 'th 7',
    'tys', 'tysdag', 'laurdag', 'ਸ਼ਨਿੱਚਰ', 'ਸ਼ਨਿੱਚਰਵਾਰ',
  ])
    normalizeImportHeaderToken(name),
};

DateTime? _readNumericDate(_NumericDate date, ImportDateOrderHint order) {
  if (date.isYearFirst) return _validDate(date.first, date.second, date.last);
  if (order == ImportDateOrderHint.yearMonthDay && date.isShortYear) {
    return _yearFirstReading(date);
  }
  final year = _expandTwoDigitYear(date.last);
  final dayFirst = _validDate(year, date.second, date.first);
  final monthFirst = _validDate(year, date.first, date.second);
  // A number above 12 can only be the day.
  if (dayFirst == null || monthFirst == null) return dayFirst ?? monthFirst;
  return switch (order) {
    ImportDateOrderHint.dayMonthYear => dayFirst,
    ImportDateOrderHint.unknown when dayFirst != monthFirst => null,
    _ => monthFirst,
  };
}

DateTime? _yearFirstReading(_NumericDate date) =>
    _validDate(_expandTwoDigitYear(date.first), date.second, date.last);

DateTime? _validDate(int year, int month, int day) {
  year = _normalizeCalendarYear(year);
  // Excel writes an empty date as 30 December 1899.
  if (year < 1900 || month < 1 || month > 12 || day < 1 || day > 31) {
    return null;
  }
  final parsed = DateTime(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    return null;
  }
  return parsed;
}

int _normalizeCalendarYear(int year) {
  if (year >= 2400 && year <= 2800) return year - 543;
  return year;
}

int _expandTwoDigitYear(int year) {
  if (year >= 100) return year;
  return year >= 70 ? 1900 + year : 2000 + year;
}

/// The words and numbers of [text] in small letters: "5. Jan" is 5 and jan.
/// Accents stay: "ม.ค." is January, "มี.ค." March.
List<String> _nameWords(String text) => [
      for (final word in normalizeImportTextForMatching(text)
          .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]', unicode: true), ' ')
          .split(' '))
        if (word.isNotEmpty) word,
    ];

/// The month [words] name, in any language.
int? _monthOf(Iterable<String> words) => _monthNames[words.join()];

final Map<String, int> _monthNames = _buildMonthNames();

/// The names of the months in every language the date library knows and as files
/// write them. A name that is another month in another language ("lis") is left
/// out. Desktop reads the same ones (import-date-names.json).
Map<String, int> _buildMonthNames() {
  const aliases = <int, List<String>>{
    1: [
      'jan',
      'january',
      'januar',
      'enero',
      'janvier',
      'gennaio',
      'januari',
      'январь',
      'января',
      'янв',
      'січень',
      'січня',
      'січ',
      'جنوری',
      'มกราคม',
      'ม.ค.',
    ],
    2: [
      'feb',
      'february',
      'februar',
      'febrero',
      'février',
      'fevrier',
      'févr',
      'fevr',
      'febbraio',
      'februari',
      'февраль',
      'февраля',
      'фев',
      'лютий',
      'лютого',
      'лют',
      'فروری',
      'กุมภาพันธ์',
      'ก.พ.',
    ],
    3: [
      'mar',
      'march',
      'märz',
      'maerz',
      'marzo',
      'mars',
      'maart',
      'март',
      'марта',
      'мар',
      'березень',
      'березня',
      'бер',
      'مارچ',
      'มีนาคม',
      'มี.ค.',
    ],
    4: [
      'apr',
      'april',
      'abril',
      'avr',
      'avril',
      'aprile',
      'апрель',
      'апреля',
      'апр',
      'квітень',
      'квітня',
      'кві',
      'квіт',
      'اپریل',
      'เมษายน',
      'เม.ย.',
    ],
    5: [
      'may',
      'mai',
      'mayo',
      'maggio',
      'mag',
      'mei',
      'май',
      'мая',
      'травень',
      'травня',
      'тра',
      'трав',
      'مئی',
      'พฤษภาคม',
      'พ.ค.',
    ],
    6: [
      'jun',
      'june',
      'juni',
      'junio',
      'juin',
      'giugno',
      'giu',
      'июнь',
      'июня',
      'июн',
      'червень',
      'червня',
      'чер',
      'جون',
      'มิถุนายน',
      'มิ.ย.',
    ],
    7: [
      'jul',
      'july',
      'juli',
      'julio',
      'juil',
      'juillet',
      'luglio',
      'lug',
      'июль',
      'июля',
      'июл',
      'липень',
      'липня',
      'лип',
      'جولائی',
      'กรกฎาคม',
      'ก.ค.',
    ],
    8: [
      'aug',
      'august',
      'agosto',
      'août',
      'aout',
      'augustus',
      'август',
      'августа',
      'авг',
      'серпень',
      'серпня',
      'сер',
      'اگست',
      'สิงหาคม',
      'ส.ค.',
    ],
    9: [
      'sep',
      'sept',
      'september',
      'septiembre',
      'septembre',
      'settembre',
      'set',
      'сентябрь',
      'сентября',
      'сен',
      'сент',
      'вересень',
      'вересня',
      'вер',
      'ستمبر',
      'กันยายน',
      'ก.ย.',
    ],
    10: [
      'oct',
      'october',
      'okt',
      'oktober',
      'octubre',
      'octobre',
      'ottobre',
      'ott',
      'октябрь',
      'октября',
      'окт',
      'жовтень',
      'жовтня',
      'жов',
      'اکتوبر',
      'ตุลาคม',
      'ต.ค.',
    ],
    11: [
      'nov',
      'november',
      'noviembre',
      'novembre',
      'ноябрь',
      'ноября',
      'ноя',
      'нояб',
      'листопад',
      'листопада',
      'лис',
      'лист',
      'نومبر',
      'พฤศจิกายน',
      'พ.ย.',
    ],
    12: [
      'dec',
      'december',
      'dez',
      'dezember',
      'diciembre',
      'dic',
      'déc',
      'décembre',
      'decembre',
      'dicembre',
      'декабрь',
      'декабря',
      'дек',
      'грудень',
      'грудня',
      'гру',
      'груд',
      'دسمبر',
      'ธันวาคม',
      'ธ.ค.',
    ],
  };

  final months = <String, Set<int>>{};
  void add(int month, String name) =>
      (months[_nameWords(name).join()] ??= {}).add(month);
  for (final entry in aliases.entries) {
    for (final alias in entry.value) {
      add(entry.key, alias);
    }
    add(entry.key, 'tháng ${entry.key} năm');
  }
  for (final symbols in dateTimeSymbolMap().values.cast<DateSymbols>()) {
    for (final names in [
      symbols.MONTHS,
      symbols.STANDALONEMONTHS,
      symbols.SHORTMONTHS,
      symbols.STANDALONESHORTMONTHS,
    ]) {
      for (final (index, name) in names.indexed) {
        add(index + 1, name);
      }
    }
  }
  return {
    for (final MapEntry(key: name, value: numbers) in months.entries)
      // Some languages only number them.
      if (name.isNotEmpty && !_isAsciiDigits(name) && numbers.length == 1)
        name: numbers.single,
  };
}

/// The order the file's dates show by themselves: a number above 12 can only be
/// the day. Without one, or when rows disagree, it is unknown and the user is
/// asked. Mirrors Desktop (import-api.ts inferDateOrder).
ImportDateOrderHint inferDateOrderHint(
  List<List<String>> rows,
  int? dateColumnIndex,
) {
  final dates = [
    for (final value in _cellsOf(rows, dateColumnIndex))
      if (_numericDate(_dateText(value)) case final date?
          when !date.isYearFirst)
        date,
  ];
  if (_isYearFirst(dates)) return ImportDateOrderHint.yearMonthDay;
  final isDayFirst = dates.any((date) => date.first > 12 && date.second <= 12);
  final isMonthFirst = dates.any(
    (date) => date.second > 12 && date.first <= 12,
  );
  if (isDayFirst == isMonthFirst) return ImportDateOrderHint.unknown;
  return isDayFirst
      ? ImportDateOrderHint.dayMonthYear
      : ImportDateOrderHint.monthDayYear;
}

/// Whether two-digit years are written first ("26-01-31"): only then are all
/// years near today.
bool _isYearFirst(List<_NumericDate> dates) {
  if (dates.isEmpty || dates.any((date) => !date.isShortYear)) return false;
  final thisYear = DateTime.now().year;
  bool isRecent(int year) => year > thisYear - 10 && year <= thisYear + 1;
  return dates.any((date) => !isRecent(_expandTwoDigitYear(date.last))) &&
      dates.every((date) {
        final read = _yearFirstReading(date);
        return read != null && isRecent(read.year);
      });
}

/// The first date the file does not show the order of ("05/01/2026"), as
/// written, or null when each date reads one way.
String? ambiguousImportDate(List<List<String>> rows, int? dateColumnIndex) {
  if (inferDateOrderHint(rows, dateColumnIndex) !=
      ImportDateOrderHint.unknown) {
    return null;
  }
  for (final value in _cellsOf(rows, dateColumnIndex)) {
    final written = _dateText(value);
    final date = _numericDate(written);
    if (date != null &&
        _readNumericDate(date, ImportDateOrderHint.auto) != null &&
        _readNumericDate(date, ImportDateOrderHint.unknown) == null) {
      return written.substring(date.start, date.end);
    }
  }
  return null;
}

Iterable<String> _cellsOf(List<List<String>> rows, int? column) =>
    column == null || column < 0
        ? const []
        : [
            for (final row in rows)
              if (column < row.length) row[column].trim(),
          ];

// ---------------------------------------------------------------------------
// Amount parsing
// ---------------------------------------------------------------------------

/// Amount text in cents. With the row's resolved [currency], a lone '.' or
/// ',' before exactly three digits follows that currency's precision (see
/// [_centsOf]); without one, a lone '.' is a decimal point.
int? parseAmountCents(String? value, {String? currency}) {
  if (value == null || value.trim().isEmpty) return null;
  // The Arabic decimal and thousands separators are explicit, never ambiguous.
  final hasExplicitSeparator =
      value.contains('\u066B') || value.contains('\u066C');
  var cleaned = _normalizeImportNumberGlyphs(value.trim());

  // Strip surrounding quotes; an apostrophe inside groups thousands.
  cleaned = cleaned.replaceAll('"', '').trim();
  while (cleaned.startsWith("'")) {
    cleaned = cleaned.substring(1).trim();
  }
  while (cleaned.endsWith("'")) {
    cleaned = cleaned.substring(0, cleaned.length - 1).trim();
  }
  cleaned = cleaned.replaceAll(RegExp(r'[−–—]'), '-');

  // Accounting-style negatives: "(1,234.56)" or "(1.234,56)"
  var negative = false;
  if (cleaned.startsWith('(') && cleaned.endsWith(')')) {
    negative = true;
    cleaned = cleaned.substring(1, cleaned.length - 1).trim();
  }

  // Strip any Unicode currency symbol (Sc category) — covers ALL currencies
  // without maintaining a fixed list. Also strip 3-letter ISO currency codes
  // (e.g. "USD", "EUR") that appear as leading/trailing text.
  cleaned = cleaned.replaceAll(RegExp(r'\p{Sc}', unicode: true), '').trim();
  cleaned = _stripIsoCurrencyCodeFromAmountText(cleaned);

  if (_containsNonCurrencyAmountText(cleaned)) return null;

  cleaned = _extractPotentialAmountNumberText(cleaned);

  // Detect leading minus after symbol stripping.
  if (cleaned.startsWith('-')) {
    negative = true;
    cleaned = cleaned.substring(1).trim();
  } else if (cleaned.startsWith('+')) {
    cleaned = cleaned.substring(1).trim();
  }

  if (cleaned.endsWith('-')) {
    negative = true;
    cleaned = cleaned.substring(0, cleaned.length - 1).trim();
  } else if (cleaned.endsWith('+')) {
    cleaned = cleaned.substring(0, cleaned.length - 1).trim();
  }

  if (cleaned.isEmpty) return null;

  // A lone point is a decimal point unless the currency says otherwise.
  final digits = currency == null || currency.isEmpty
      ? null
      : _decimalDigitsOf(currency);
  final cents = _centsOf(
    cleaned,
    isDecimalWritten: hasExplicitSeparator,
    isPointGrouping: digits == 0 || digits == 2,
  );
  return cents == null || !negative ? cents : -cents;
}

String _stripIsoCurrencyCodeFromAmountText(String value) {
  var result = value.trim();
  result = result
      .replaceFirst(
        RegExp(r'^[A-Z]{3}(?=\s|[+\-]?\d)', caseSensitive: false),
        '',
      )
      .trim();

  final trailing = RegExp(
    r'^(.*\d)\s*[A-Z]{3}$',
    caseSensitive: false,
  ).firstMatch(result);
  if (trailing != null) {
    result = (trailing.group(1) ?? '').trim();
  }

  return result;
}

bool _containsNonCurrencyAmountText(String value) {
  final lettersOnly = value.replaceAll(
    RegExp(r'[^\p{L}]', unicode: true),
    '',
  );
  if (lettersOnly.isEmpty) return false;
  if (extractCanonicalCurrencyCode(value) != null) return false;

  // Short letter clusters cover common currency markers that are not unique
  // ISO symbols, such as "kr", "Rp", "Rs", or regional abbreviated units.
  return normalizeImportHeaderToken(lettersOnly).runes.length > 3;
}

String _extractPotentialAmountNumberText(String value) {
  final buffer = StringBuffer();
  for (final rune in value.runes) {
    final char = String.fromCharCode(rune);
    if ((rune >= 0x30 && rune <= 0x39) ||
        char == '.' ||
        char == ',' ||
        char == '+' ||
        char == '-' ||
        char == '(' ||
        char == ')' ||
        char == '\'' ||
        char == '’') {
      buffer.write(char);
    } else if (RegExp(r'\s').hasMatch(char)) {
      buffer.write(' ');
    }
  }

  return buffer
      .toString()
      .replaceAll(RegExp(r'^[\s.,]+'), '')
      .replaceAll(RegExp(r'[\s.,]+$'), '')
      .trim();
}

final Map<String, int> _currencyDecimalDigits = {};

/// The CLDR decimal digits of a resolved ISO 4217 [currency] code.
int _decimalDigitsOf(String currency) => _currencyDecimalDigits.putIfAbsent(
  currency,
  () => NumberFormat.currency(locale: 'en', name: currency).decimalDigits ?? 2,
);

/// Whether [text] is a number with one '.' before exactly three digits
/// ("1.234", not "0.250"): only its currency says if that groups thousands.
bool _isUndecidedPoint(String text) {
  final point = text.indexOf('.');
  return point >= 1 &&
      point <= 3 &&
      text.length - point == 4 &&
      !text.contains(',') &&
      !text.startsWith('0') &&
      text.indexOf('.', point + 1) < 0;
}

/// A cell's own number in cents, whose '.' is always its decimal point.
int? _numberCents(num number) {
  final cents = _centsOf(
    number.abs().toString(),
    isDecimalWritten: true,
    isPointGrouping: false,
  );
  return cents == null || !number.isNegative ? cents : -cents;
}

/// An unsigned number in cents: the last of '.' and ',' is the decimal
/// separator ("1.234,56", "1,234.56"). A lone ',' before other than one or two
/// digits groups thousands, as does a lone '.' before three
/// ([_isUndecidedPoint]) when [isPointGrouping]; [isDecimalWritten]: a '.' is
/// the decimal separator and a ',' never is. Grouping that fits no number
/// ("1,2,3", "0,250") is not read. Mirrors Desktop (import-api.ts parseAmount).
int? _centsOf(
  String text, {
  required bool isDecimalWritten,
  required bool isPointGrouping,
}) {
  final dot = text.lastIndexOf('.');
  final comma = text.lastIndexOf(',');
  var decimal = math.max(dot, comma);
  if (decimal >= 0 && (dot < 0 || comma < 0)) {
    final isRepeated = text.indexOf(text[decimal]) != decimal;
    final isGrouping = comma >= 0
        ? isDecimalWritten || text.length - decimal - 1 > 2
        : !isDecimalWritten && isPointGrouping && _isUndecidedPoint(text);
    if (isRepeated || isGrouping) decimal = -1;
  }
  final whole = (decimal < 0 ? text : text.substring(0, decimal)).trim();
  final fraction = decimal < 0 ? '' : text.substring(decimal + 1);
  // One grouping separator throughout: '.', ',', an apostrophe or a space.
  final separators = {
    for (final char in whole.split(''))
      if (!_isAsciiDigits(char))
        char == '’'
            ? "'"
            : char.trim().isEmpty
            ? ' '
            : char,
  };
  if (whole.isEmpty ||
      separators.length > 1 ||
      !" .,'".contains(separators.join()) ||
      (decimal >= 0 && separators.contains(text[decimal])) ||
      (fraction.isNotEmpty && !_isAsciiDigits(fraction))) {
    return null;
  }
  final groups = separators.isEmpty
      ? [whole]
      : whole.replaceAll('’', "'").split(separators.single);
  if (!groups.every(_isAsciiDigits) ||
      !_isDigitGrouping(groups, separators.contains(','))) {
    return null;
  }
  final units = int.tryParse(groups.join());
  // Beyond this a double no longer holds every cent.
  const maxCents = 9007199254740991;
  if (units == null || units > maxCents ~/ 100) return null;
  final decimals = fraction.padRight(3, '0');
  final cents =
      units * 100 +
      int.parse(decimals.substring(0, 2)) +
      (decimals.codeUnitAt(2) >= 0x35 ? 1 : 0);
  return cents <= maxCents && (centsToAmount(cents) * 100).round() == cents
      ? cents
      : null;
}

/// Whether [groups] is a number written in thousands ("1", "234", "567") or,
/// [withCommas], in the Indian way ("12", "34", "567").
bool _isDigitGrouping(List<String> groups, bool withCommas) {
  if (groups.length == 1) return true;
  if (groups.first.startsWith('0') || groups.last.length != 3) return false;
  final middle = groups.sublist(1, groups.length - 1);
  return [3, if (withCommas) 2].any(
    (size) =>
        groups.first.length <= size &&
        middle.every((group) => group.length == size),
  );
}

bool _isAsciiDigits(String value) =>
    value.isNotEmpty &&
    value.codeUnits.every((unit) => unit >= 0x30 && unit <= 0x39);

// ---------------------------------------------------------------------------
// Type resolution
// ---------------------------------------------------------------------------

final Set<String> _incomeTypeTokens = _buildImportTypeTokens(isIncome: true);
final Set<String> _expenseTypeTokens = _buildImportTypeTokens(isIncome: false);

Set<String> _buildImportTypeTokens({required bool isIncome}) {
  final tokens = <String>{
    if (isIncome) ...[
      'income',
      'credit',
      'inflow',
      'deposit',
      'dep',
      'cr',
      'c',
      'received',
      'refund',
      'salary',
      'payment received',
      'money in',
      'moneyin',
    ] else ...[
      'expense',
      'debit',
      'db',
      'd',
      'outflow',
      'withdrawal',
      'wd',
      'dr',
      'paid',
      'purchase',
      'payment sent',
      'transfer out',
      'money out',
      'moneyout',
    ],
  };

  for (final locale in AppLocalizations.supportedLocales) {
    final l10n = lookupAppLocalizations(locale);
    tokens.add(isIncome ? l10n.income : l10n.expense);
    if (isIncome) {
      tokens.add(l10n.categoryIncome);
      tokens.add(l10n.categoryRefunds);
    } else {
      tokens.add(l10n.expenses);
    }
  }

  return Set<String>.unmodifiable(tokens.map(normalizeImportHeaderToken));
}

/// The direction a type cell states as a whole. A word inside other text
/// ("Credit Card") states none: the amount's sign decides. Mirrors Desktop.
String? resolveImportTypeValue(String? rawType) {
  // Some banks state the direction as a sign beside an unsigned amount.
  switch (normalizeImportTextForMatching(rawType ?? '')) {
    case '+':
      return 'income';
    case '-':
      return 'expense';
  }
  final token = normalizeImportHeaderToken(rawType ?? '');
  if (token.isEmpty) return null;
  if (_incomeTypeTokens.contains(token)) return 'income';
  if (_expenseTypeTokens.contains(token)) return 'expense';
  return null;
}

bool _hasPlus(_MoneyCell cell) =>
    _normalizeImportNumberGlyphs(cell.amount).contains('+');

/// A type of the file that is not known ("Direct Debit"), or '' without a type
/// column or with an empty one, when the file shows the direction in no other
/// way: no amount has a minus. The user is then asked. Null when nothing is open. Mirrors Desktop
/// (import-api.ts unknownImportType).
String? unknownImportType(ImportTable table, ImportMapping mapping) {
  final typeColumn = mapping.fieldToColumnIndex[ImportField.type];
  final amountColumn = mapping.fieldToColumnIndex[ImportField.amount];
  if (amountColumn == null || mapping.hasSplitDebitCredit) return null;
  String? unknown;
  var statesType = false;
  var isOpen = false;
  for (final (index, row) in table.rows.indexed) {
    if (amountColumn >= row.length) continue;
    final cell = _splitMoneyCell(row[amountColumn]);
    final numbers = table.numericCells?[index];
    final amount = (numbers != null && amountColumn < numbers.length
            ? numbers[amountColumn]
            : null) ??
        parseAmountCents(cell.amount);
    if (amount == null || amount == 0) continue;
    if (amount < 0) return null;
    final type = typeColumn != null && typeColumn < row.length
        ? _importText(row[typeColumn])
        : null;
    statesType = statesType || type != null;
    if (_hasPlus(cell)) continue;
    isOpen = true;
    if (type != null && resolveImportTypeValue(type) == null) unknown ??= type;
  }
  return unknown ?? (isOpen && !statesType ? '' : null);
}

String _resolveType(String? rawType, int? amountCents, String? unsignedType) {
  final explicitType = resolveImportTypeValue(rawType) ?? unsignedType;
  if (explicitType != null) return explicitType;

  // Fall back to sign of amount: negative = expense, positive = income.
  if (amountCents != null && amountCents > 0) return 'income';
  return 'expense';
}
