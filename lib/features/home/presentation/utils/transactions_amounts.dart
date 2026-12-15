import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:moneko/core/utils/intl_locale.dart';
import 'package:moneko/features/utils/currency.dart';

String formatTransactionsChartShare(BuildContext context, double fraction) =>
    NumberFormat.percentPattern(
      intlSafeLocaleName(Localizations.localeOf(context)),
    ).format(fraction);

/// Use the locale's sign and symbol placement, and the currency's precision.
String formatTransactionsAmount(
  BuildContext context,
  double amount,
  String currency, {
  bool useCurrencyCode = false,
  int? decimalDigits,
}) {
  final locale = intlSafeLocaleName(Localizations.localeOf(context));
  final code = currency.trim().toUpperCase();
  final format = NumberFormat.currency(
    locale: locale,
    name: code,
    symbol: resolveCurrencySymbol(code),
    decimalDigits: decimalDigits,
  );
  final precision = format.decimalDigits!;
  final rounded = double.parse(amount.toStringAsFixed(precision));
  final digits = rounded == rounded.truncateToDouble() ? 0 : precision;
  final value = rounded == 0 ? 0.0 : rounded;
  if (useCurrencyCode) {
    final number = NumberFormat.decimalPatternDigits(
      locale: locale,
      decimalDigits: digits,
    );
    return '${number.format(value)} $code';
  }
  format.minimumFractionDigits = digits;
  format.maximumFractionDigits = digits;
  return format.format(value);
}
