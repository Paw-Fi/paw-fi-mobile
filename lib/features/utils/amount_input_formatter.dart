import 'package:flutter/services.dart';
import 'package:moneko/features/utils/currency_codes.dart';

/// Amounts typed on the system keyboard, like the decimal key of
/// `CalculatorKeypad`: a separator does nothing in a currency without
/// decimals, so "50,000" is fifty thousand, never fifty. Separators already in
/// the text stay.
class AmountInputFormatter extends TextInputFormatter {
  const AmountInputFormatter(this.currency);

  final String? currency;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) =>
      isWholeNumberCurrency(currency) &&
          _separators(newValue.text) > _separators(oldValue.text)
      ? oldValue
      : newValue;

  static int _separators(String text) =>
      text.split('').where(const {'.', ',', '٫'}.contains).length;
}
