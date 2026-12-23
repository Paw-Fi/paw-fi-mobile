import 'package:moneko/features/home/presentation/models/expense_entry.dart';

bool _isDigits(String text) =>
    text.codeUnits.every((unit) => unit >= 0x30 && unit <= 0x39);

/// The text a search looks for. Amounts are matched as the server writes
/// them, with a decimal point, so one typed with a decimal comma ("12,50") is
/// read as "12.50". Any other text is searched as typed.
String transactionSearchText(String search) {
  final text = search.trim();
  final parts = text.split(',');
  final isAmount =
      text.length > 1 &&
      parts.length == 2 &&
      parts.last.length <= 2 &&
      parts.every(_isDigits);
  return isAmount ? parts.join('.') : text;
}

/// The server's search rule, for rows it has not seen yet.
bool matchesTransactionSearch(ExpenseEntry entry, String search) {
  final needle = transactionSearchText(search).toLowerCase();
  if (needle.isEmpty) return true;
  final cents = entry.amountCents.abs();
  final amount = '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';
  return [
        entry.category ?? 'uncategorized',
        entry.rawText,
        entry.merchant,
      ].any((value) => value?.toLowerCase().contains(needle) ?? false) ||
      amount.contains(needle);
}
