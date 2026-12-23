import 'package:moneko/core/utils/calendar_date.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/utils/currency.dart';

/// What the server also records (shared/currency-symbols.ts), beyond the
/// currencies this app offers: a document that names one is saved in it.
const _otherRecordedCurrencies = {
  'BBD', 'BIF', 'BND', 'BSD', 'CDF', 'DJF', 'FJD', 'FKP', 'GIP', //
  'GNF', 'GYD', 'ISK', 'KPW', 'KYD', 'LBP', 'LRD', 'NAD', 'RWF',
  'SCR', 'SDG', 'SHP', 'SRD', 'SSP', 'TTD', 'XCD', 'XPF',
};

/// Whether a row can be saved in it: "", "$" or "XYZ" is no currency.
bool isDocumentCurrency(String? currency) {
  final code = currency?.trim().toUpperCase();
  return isSupportedCurrencyCode(code) ||
      _otherRecordedCurrencies.contains(code);
}

/// The accounting day of an analyzed item, or null when it names none.
DateTime? parseAiItemDate(Object? value) {
  final text = value?.toString();
  final day = tryParseDateOnlyYmd(text);
  if (day != null) return day;
  final instant = DateTime.tryParse(text ?? '');
  if (instant == null) return null;
  final local = instant.isUtc ? instant.toLocal() : instant;
  return DateTime(local.year, local.month, local.day);
}

/// A document row whose currency only its user can choose.
class AiMissingCurrencyRow {
  const AiMissingCurrencyRow({
    required this.index,
    required this.label,
    required this.date,
    required this.amount,
    required this.written,
  });

  /// Its position in the analyzed document.
  final int index;
  final String label;
  final DateTime date;
  final double amount;

  /// What the document shows instead of a currency ("$", "XYZ"), or "".
  final String written;
}

/// The rows of [items] that need a currency, or only those at [indexes].
/// [isUsdAssumed]: a USD may be the app's guess, so it is asked as well. A row
/// without an amount or a date is no transaction and never saved.
List<AiMissingCurrencyRow> missingCurrencyRows(
  List<dynamic> items, {
  bool isUsdAssumed = false,
  Set<int>? indexes,
}) {
  final rows = <AiMissingCurrencyRow>[];
  for (final (index, item) in items.indexed) {
    if (item is! Map || (indexes != null && !indexes.contains(index))) continue;
    final rawAmount = item['amount'];
    final amount = rawAmount is num
        ? rawAmount.toDouble()
        : double.tryParse('$rawAmount'.trim());
    final date = parseAiItemDate(item['date']);
    if (amount == null || date == null) continue;
    final currency = item['currency']?.toString().trim() ?? '';
    final isKnown = isDocumentCurrency(currency);
    if (indexes == null &&
        isKnown &&
        !(isUsdAssumed && currency.toUpperCase() == 'USD')) {
      continue;
    }
    rows.add(
      AiMissingCurrencyRow(
        index: index,
        label: [item['merchant'], item['description']]
            .whereType<String>()
            .map((text) => text.trim())
            .firstWhere((text) => text.isNotEmpty, orElse: () => ''),
        date: date,
        amount: amount,
        written: isKnown ? '' : currency,
      ),
    );
  }
  return rows;
}

/// The analyzed document with the chosen [currencies], by row index.
Map<String, dynamic> responseWithCurrencies(
  Map<String, dynamic> response,
  Map<int, String> currencies,
) {
  final data = Map<String, dynamic>.from(response['data'] as Map);
  return {
    ...response,
    'data': {
      ...data,
      'items': [
        for (final (index, item) in (data['items'] as List).indexed)
          if (currencies[index] case final code?)
            {
              ...(item as Map),
              'currency': code,
              'currencySymbol': resolveCurrencySymbol(code),
            }
          else
            item,
      ],
    },
  };
}

/// The chosen currencies by row index; `by` is the row whose choice set it.
typedef AiRowCurrencies = Map<int, ({String code, int by})>;

/// The choices after the user picks [code] for the row [index]. It also fills
/// the rows that show the same sign or none and are still empty or were filled
/// from this row; a row set by hand is its own.
AiRowCurrencies chooseRowCurrency(
  List<AiMissingCurrencyRow> rows,
  AiRowCurrencies choices,
  int index,
  String code,
) {
  final sign = rows.firstWhere((row) => row.index == index).written;
  bool follows(AiMissingCurrencyRow row) {
    if (row.index == index) return true;
    final current = choices[row.index];
    return current == null
        ? row.written.isEmpty || row.written == sign
        : current.by == index;
  }

  return {
    ...choices,
    for (final row in rows)
      if (follows(row)) row.index: (code: code, by: index),
  };
}

/// What the USD of a document held by an older build may be.
enum AiAssumedCurrency {
  /// The user still has no currency, so it was a guess.
  none,

  /// The user has another currency now; only they know what it was.
  unsure,
}

/// Whether a stored input's USD may only be a guess. Builds before the
/// currency review stored a guess and a choice alike (and no
/// `reviewMissingCurrency`), so it counts as a choice only with a wallet the
/// user picked, or while [chosenCurrency], their Personal one, is USD. An input
/// other than a document never stores a guess now, and has no such field.
AiAssumedCurrency? olderCaptureGuess(
  AiInputCapture capture, {
  required String? chosenCurrency,
}) {
  final body = capture.body;
  final target = capture.payload['target'];
  final householdId = target is Map ? target['householdId'] : null;
  // Only Personal can lack a currency; every other Space has its own.
  if ((householdId is String && householdId.isNotEmpty) ||
      body.containsKey('reviewMissingCurrency') ||
      '${body['currency'] ?? 'USD'}'.toUpperCase() != 'USD' ||
      (target is Map &&
          target['walletExplicit'] == true &&
          target['accountId'] != null)) {
    return null;
  }
  return switch (chosenCurrency) {
    'USD' => null,
    null => AiAssumedCurrency.none,
    _ => AiAssumedCurrency.unsure,
  };
}

/// Sets the currency an input is read in; null names none.
void setRequestCurrency(Map<String, dynamic> body, String? currency) {
  final context = body['captureContext'];
  for (final fields in [
    body,
    if (context is Map) body['captureContext'] = {...context},
  ]) {
    currency == null
        ? fields.remove('currency')
        : fields['currency'] = currency;
  }
}

/// Sets the currency a document is read in; null names none, so its rows
/// without one come back for review.
void setDocumentCurrency(Map<String, dynamic> body, String? currency) {
  setRequestCurrency(body, currency);
  body['reviewMissingCurrency'] = currency == null;
}
