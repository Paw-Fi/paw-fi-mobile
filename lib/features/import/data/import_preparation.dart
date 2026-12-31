import 'dart:math' as math;

import 'package:moneko/core/utils/calendar_date.dart';
import 'package:moneko/core/utils/text_sanitizer.dart';
import 'package:moneko/features/utils/currency_codes.dart';
import '../domain/import_models.dart';
import 'import_parser.dart';

String? resolveImportAccountIdForCurrency({
  required String? accountId,
  required String? accountCurrency,
  required String transactionCurrency,
}) {
  final normalizedAccountId = accountId?.trim();
  final normalizedAccountCurrency = accountCurrency?.trim().toUpperCase();
  final normalizedTransactionCurrency =
      transactionCurrency.trim().toUpperCase();
  if (normalizedAccountId == null ||
      normalizedAccountId.isEmpty ||
      normalizedAccountCurrency == null ||
      normalizedAccountCurrency.isEmpty ||
      normalizedTransactionCurrency.isEmpty ||
      normalizedAccountCurrency != normalizedTransactionCurrency) {
    return null;
  }
  return normalizedAccountId;
}

({List<Map<String, dynamic>> transactions, int invalid})
    prepareImportTransactions(List<ImportParsedRow> rows,
        {required bool skipDuplicates,
        required String defaultCurrency,
        String? selectedAccountId,
        String? selectedAccountCurrency,
        DateTime Function(DateTime)? timestampForDate}) {
  // 1. Filter importable rows, counting invalid ones upfront.
  final importableRows = <ImportParsedRow>[];
  int preFilterFailed = 0;

  for (final row in rows) {
    if (!row.isValid) {
      preFilterFailed += 1;
      continue;
    }
    if (skipDuplicates && row.isDuplicate) {
      continue;
    }
    importableRows.add(row);
  }

  // 2. Convert rows to transaction maps for the batch endpoint.
  final transactions = importableRows.map((row) {
    final currency = row.currency ?? defaultCurrency;
    final accountId = resolveImportAccountIdForCurrency(
      accountId: selectedAccountId,
      accountCurrency: selectedAccountCurrency,
      transactionCurrency: currency,
    );
    final amount = (row.amountCents ?? 0) / 100.0;
    final dateOnly = formatDateOnlyYmd(row.date!);
    final safeTimestamp =
        DateTime(row.date!.year, row.date!.month, row.date!.day, 12);
    final description =
        row.description == null ? null : sanitizeUtf16(row.description!).trim();
    final merchant =
        row.merchant == null ? null : sanitizeUtf16(row.merchant!).trim();
    final merchantLabel = (merchant ?? description)?.trim();
    final hasValidMerchantLabel = merchantLabel != null &&
        merchantLabel.isNotEmpty &&
        merchantLabel.length <= 255;
    // The server refuses a longer merchant: its text is then the note, unless
    // the row has one. Desktop does the same (import-api.ts).
    final note = description != null && description.isNotEmpty
        ? description
        : hasValidMerchantLabel
            ? null
            : merchant;

    return <String, dynamic>{
      'type': row.type ?? 'expense',
      'amount': amount,
      'category': row.category ?? 'uncategorized',
      'currency': currency,
      'date': dateOnly,
      'accountId': accountId,
      'clientCreatedAt':
          (timestampForDate?.call(row.date!) ?? safeTimestamp.toUtc())
              .toIso8601String(),
      if (note != null && note.isNotEmpty) 'description': note,
      if (hasValidMerchantLabel) 'merchant': merchantLabel,
      if (row.merchantAutoResolutionBlocked)
        'merchantAutoResolutionBlocked': true,
      // The series itself is the server's; a file holds only its payments.
      'isRecurring': false,
    };
  }).toList(growable: false);

  return (transactions: transactions, invalid: preFilterFailed);
}

// The server skips a row as a stored duplicate per occurrence within one
// request: identical rows in one file are all imported. Rows the server could
// key as the same transaction are therefore sent in the same request; split
// across two, the second would count the first one's rows as stored and skip
// its copies.
//
// The server's key also holds the description and category, normalized in the
// database (how depends on the database locale, and the category may be
// resolved again). No reading of that text here could match it, so the group
// leaves the text out: it holds only fields both sides read the same way.
// Rows that differ only in text may share a group; that only moves a request
// boundary.
String _sameTransactionGroup(Map<String, dynamic> tx) => [
      tx['type'] == 'income' ? 'income' : 'expense',
      ((tx['amount'] as num) * 100).round(),
      (tx['currency'] as String? ?? '').trim().toUpperCase(),
      tx['date'],
      tx['accountId'] ?? '',
    ].join('\u0000');

// Within a group, rows with the same description (ignoring case and
// surrounding space) are the likeliest copies of one transaction. They are
// kept adjacent so a group too large for one request is split between them.
String _sameDescription(Map<String, dynamic> tx) =>
    (tx['description'] as String? ?? '').trim().toLowerCase();

/// [transactions] with rows that could be the same transaction adjacent, in
/// first-appearance order; within those, rows with the same description
/// adjacent.
List<Map<String, dynamic>> groupImportTransactions(
    List<Map<String, dynamic>> transactions) {
  final groups = <String, Map<String, List<Map<String, dynamic>>>>{};
  for (final tx in transactions) {
    groups
        .putIfAbsent(_sameTransactionGroup(tx), () => {})
        .putIfAbsent(_sameDescription(tx), () => [])
        .add(tx);
  }
  return [
    for (final group in groups.values)
      for (final rows in group.values) ...rows,
  ];
}

/// The most rows save-transactions-batch accepts in one request.
const int maxImportRequestSize = 500;

/// The end of the request starting at [start]: at most [maxSize] rows, ended
/// early rather than splitting a group of rows that could be the same
/// transaction. A group that alone exceeds [maxSize] is sent whole, up to
/// [limit] rows (default [maxSize]). A group larger than [limit] is split
/// between rows with different descriptions where it can be.
int importBatchEnd(
    List<Map<String, dynamic>> transactions, int start, int maxSize,
    {int? limit}) {
  var end = start + maxSize;
  if (end >= transactions.length) return transactions.length;
  final straddling = _sameTransactionGroup(transactions[end]);
  var groupStart = end;
  while (groupStart > start &&
      _sameTransactionGroup(transactions[groupStart - 1]) == straddling) {
    groupStart--;
  }
  if (groupStart > start) return groupStart;
  // The request is one group larger than [maxSize].
  final last = math.min(transactions.length, start + (limit ?? maxSize));
  while (end < last && _sameTransactionGroup(transactions[end]) == straddling) {
    end++;
  }
  if (end == transactions.length ||
      _sameTransactionGroup(transactions[end]) != straddling) {
    return end;
  }
  // The group does not fit: end before the run of same-description rows the
  // limit would cut, unless that run alone fills the request.
  final description = _sameDescription(transactions[end]);
  var runStart = end;
  while (runStart > start &&
      _sameDescription(transactions[runStart - 1]) == description) {
    runStart--;
  }
  return runStart > start ? runStart : end;
}

ImportTable analyzedItemsToImportTable(List<dynamic> items) {
  final blockedRowIndices = <int>{};
  final normalized = items.asMap().entries.map((entry) {
    final rawItem = entry.value;
    final item = rawItem is Map
        ? Map<String, dynamic>.from(rawItem)
        : <String, dynamic>{};
    if (item['merchant_auto_resolution_blocked'] == true) {
      blockedRowIndices.add(entry.key);
    }
    final rawAmount = item['amount'];
    final amountText = rawAmount == null ? '' : rawAmount.toString();
    final dateText = item['date']?.toString() ?? '';
    final category = item['category']?.toString() ?? '';
    final description = item['description']?.toString() ?? '';
    final merchant = item['merchant']?.toString() ?? '';
    final currency = item['currency']?.toString() ?? '';
    final type = item['type']?.toString() ?? '';

    return <String>[
      dateText,
      amountText,
      category,
      description,
      merchant,
      currency,
      type,
    ];
  }).toList(growable: false);

  return ImportTable(
    headers: const [
      'date',
      'amount',
      'category',
      'description',
      'merchant',
      'currency',
      'type',
    ],
    rows: normalized,
    isAnalyzed: true,
    numericCells: [
      for (final item in items)
        [
          null,
          if (item is Map && item['amount'] is num) item['amount'] as num,
        ],
    ],
    merchantAutoResolutionBlockedRowIndices:
        Set<int>.unmodifiable(blockedRowIndices),
  );
}

/// The user's currency choice for this import: the chosen wallet's currency,
/// or without a wallet the import currency.
String importChosenCurrency(
        {String? accountCurrency, required String importCurrency}) =>
    (accountCurrency?.trim().isNotEmpty ?? false)
        ? accountCurrency!.trim().toUpperCase()
        : importCurrency.trim().toUpperCase();

/// Re-resolves a row whose currency came from an ambiguous marker after the
/// import's currency choice changed.
ImportParsedRow retargetCurrencyMarkerRow(ImportParsedRow row,
    {String? accountCurrency, required String importCurrency}) {
  final marker = row.currencyMarker;
  if (marker == null) return row;
  final chosen = importChosenCurrency(
      accountCurrency: accountCurrency, importCurrency: importCurrency);
  return validateImportRow(
      row.copyWith(currency: importCurrencyForMarker(marker, chosen) ?? marker));
}

/// The table's rows parsed and validated, before duplicates are marked. [accountCurrency] is the chosen wallet's currency.
/// [answers] fill what the file does not show. Until the user has answered, a
/// date that reads two ways ([ambiguousImportDate]) and the type of a row
/// without a known one ([unknownImportType]) are not read, so the row cannot
/// be imported. [userTime] dates times that state their UTC offset.
List<ImportParsedRow> parseImportTableRows(
    ImportTable table, ImportMapping mapping,
    {required String defaultCurrency,
    String? accountCurrency,
    ImportAnswers answers = noImportAnswers,
    ImportUserTime? userTime,
    Set<int> deletedRowIndices = const {}}) {
  final chosenCurrency = importChosenCurrency(
      accountCurrency: accountCurrency, importCurrency: defaultCurrency);
  final rows = <ImportParsedRow>[];
  final dateColumn = mapping.fieldToColumnIndex[ImportField.date];
  final shownOrder = inferDateOrderHint(table.rows, dateColumn);
  final dateOrderHint = shownOrder == ImportDateOrderHint.unknown
      ? answers.dateOrder ?? shownOrder
      : shownOrder;
  final unsignedType = unknownImportType(table, mapping) == null
      ? null
      : answers.type ?? 'unknown';
  final headerCurrencies = importHeaderCurrencies(table.headers, mapping);
  for (var i = 0; i < table.rows.length; i++) {
    final parsed = applyImportDefaults(
      parseRow(
        table.rows[i],
        mapping,
        index: i,
        dateOrderHint: dateOrderHint,
        unsignedType: unsignedType,
        defaultCurrency: defaultCurrency,
        chosenCurrency: chosenCurrency,
        headerCurrencies: headerCurrencies,
        numericCells: table.numericCells?[i],
        userTime: userTime,
      ).copyWith(
        merchantAutoResolutionBlocked:
            table.merchantAutoResolutionBlockedRowIndices.contains(i),
      ),
      defaultCurrency,
    );
    if (!table.isAnalyzed && _isSummaryFooterRow(parsed, dateColumn)) {
      continue;
    }
    rows.add(parsed);
  }

  final effectiveDeletedRowIndices = deletedRowIndices;

  return effectiveDeletedRowIndices.isEmpty
      ? rows
      : rows
          .where((row) => !effectiveDeletedRowIndices.contains(row.index))
          .toList(growable: false);
}

/// A preview row after the user's answer changed how the file reads it from
/// [before] to [after]. What the user edited in the preview stays.
ImportParsedRow applyImportAnswer(ImportParsedRow row,
    {required ImportParsedRow before, required ImportParsedRow after}) {
  final followsType = row.type == before.type;
  return validateImportRow(row.copyWith(
    date: row.date == before.date ? after.date : row.date,
    type: followsType ? after.type : row.type,
    // The category can come from the type (parseRow).
    category: followsType && row.category == before.category
        ? after.category
        : row.category,
  ));
}

ImportParsedRow validateImportRow(ImportParsedRow row) {
  final errors = <String>[];
  final issues = <RowIssue>[];
  if (row.date == null) {
    errors.add('invalid_date');
    issues.add(RowIssue.invalidDate);
  }
  final amountCents = row.amountCents;
  if (amountCents == null || amountCents <= 0) {
    errors.add('invalid_amount');
    issues.add(RowIssue.invalidAmount);
  }
  if (!isBatchSaveCategorySafe(row.category ?? 'uncategorized')) {
    errors.add('invalid_category');
    issues.add(RowIssue.invalidCategory);
  }
  final currency = row.currency?.trim();
  if (currency == null || currency.isEmpty) {
    // Neither the row nor the user named a currency.
    errors.add('missing_currency');
    issues.add(RowIssue.missingCurrency);
  } else if (!isSupportedCurrencyCode(currency)) {
    errors.add('invalid_currency');
    issues.add(RowIssue.missingCurrency);
  }
  final normalizedType = row.type?.trim().toLowerCase();
  if (normalizedType != 'expense' && normalizedType != 'income') {
    errors.add('unknown_type');
    issues.add(RowIssue.unknownType);
  }
  return row.copyWith(errors: errors, issues: issues);
}

ImportParsedRow applyImportDefaults(
    ImportParsedRow row, String fallbackCurrency) {
  final normalizedCurrency = row.currency?.trim().toUpperCase();
  final effectiveCurrency =
      normalizedCurrency != null && normalizedCurrency.isNotEmpty
          ? normalizedCurrency
          : fallbackCurrency;
  return validateImportRow(row.copyWith(currency: effectiveCurrency));
}

bool _isSummaryFooterRow(ImportParsedRow row, int? dateColumn) {
  if (row.date != null) return false;

  final totalLikePattern = RegExp(
    r'^(?:sub\s*total|subtotal|grand\s*total|total)\b',
    caseSensitive: false,
  );
  bool isTotalLabel(String cell) =>
      totalLikePattern.hasMatch(cell.trim().replaceAll(':', ''));

  final cells = row.rawValues ?? const <String>[];
  final written = dateColumn != null && dateColumn < cells.length
      ? cells[dateColumn].trim()
      : '';
  // Other text where the date belongs is a date: one the user has still to
  // choose the order of, or one that cannot be read. The row is then shown as a
  // payment, also from a shop named "Total Wine".
  return written.isEmpty ? cells.any(isTotalLabel) : isTotalLabel(written);
}
