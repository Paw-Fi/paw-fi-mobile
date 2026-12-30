import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:moneko/features/utils/number_format_utils.dart';

import 'currency_codes.dart';
export 'currency_codes.dart';

Map<String, String> getAvailableCurrencyOptions() {
  return Map.unmodifiable(currencyOptions);
}

/// Formats a monetary amount with smart decimal handling:
/// - Whole numbers show without decimals (e.g., 50.00 → "50")
/// - Numbers with cents show 2 decimals (e.g., 50.25 → "50.25")
///
/// Examples:
/// - formatAmount(50.0) → "50"
/// - formatAmount(50.5) → "50.50"
/// - formatAmount(50.25) → "50.25"
/// - formatAmount(0.0) → "0"
String formatAmount(double amount) {
  final roundedAmount = (amount * 100).round() / 100;

  // Check if the rounded amount is a whole number.
  if (roundedAmount == roundedAmount.truncate()) {
    // No decimal places needed
    return roundedAmount.truncate().toString();
  } else {
    // Show 2 decimal places
    return roundedAmount.toStringAsFixed(2);
  }
}

String _formatAmountWithGrouping(double amount) {
  final roundedAmount = (amount * 100).round() / 100;
  final normalizedAmount = roundedAmount == 0 ? 0.0 : roundedAmount;
  final hasFraction = normalizedAmount != normalizedAmount.truncateToDouble();

  try {
    final formatter = NumberFormat.decimalPattern();
    formatter
      ..minimumFractionDigits = hasFraction ? 2 : 0
      ..maximumFractionDigits = hasFraction ? 2 : 0;
    return formatter.format(normalizedAmount);
  } catch (_) {
    return formatAmount(amount);
  }
}

/// Formats a monetary amount with currency symbol and smart decimal handling
///
/// Examples:
/// - formatCurrency(50.0, 'USD') → "$50"
/// - formatCurrency(50.25, 'USD') → "$50.25"
/// - formatCurrency(1000.5, 'EUR') → "€1,000.50"
/// - formatCurrency(-50.0, 'USD') → "-$50"
String formatCurrency(
  double amount,
  String? currencyCode, {
  BuildContext? context,
}) {
  final symbol = resolveCurrencySymbol(currencyCode);
  final formattedAmount = context == null
      ? _formatAmountWithGrouping(amount.abs())
      : formatLocalizedNumber(context, amount.abs());
  return '${_minus(amount, context)}$symbol$formattedAmount';
}

/// Compact currency labels for charts; use [formatCurrency] in exact tooltips.
String formatCompactCurrency(
  double amount,
  String? currencyCode, {
  BuildContext? context,
}) {
  final formattedAmount = context == null
      ? formatCompactNumber(amount.abs())
      : formatLocalizedCompactNumber(context, amount.abs());
  return '${_minus(amount, context)}${resolveCurrencySymbol(currencyCode)}$formattedAmount';
}

/// The sign stands in front of the symbol. Nothing that is shown as 0 has one.
String _minus(double amount, BuildContext? context) =>
    (amount * 100).round() < 0 ? amountSign('-', context: context) : '';

/// A sign to put in front of an amount. Where the text runs to the left, a mark
/// keeps the sign on the left of the number.
String amountSign(String sign, {BuildContext? context}) {
  final isRtl = context == null
      ? Bidi.isRtlLanguage()
      : Directionality.maybeOf(context) == TextDirection.rtl;
  return isRtl ? '\u200e$sign' : sign;
}
