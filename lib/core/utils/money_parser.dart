import 'package:intl/intl.dart';

/// Money parsing utilities for user-entered amounts.
///
/// We intentionally avoid `double.parse` for persistence/validation because
/// floating point can introduce rounding errors (e.g. extra cents).
///
/// This parser accepts common user input formats:
/// - "1234"
/// - "1,234"
/// - "1234.56"
/// - "1,234.56"
/// - "1234,56" (comma decimal)
/// - with optional leading currency symbol (ignored)
///
/// [locale] is given for text typed on the system keyboard, which is read as
/// [readTypedDecimal] does. Without it a lone dot is a decimal point, as in the
/// amounts the calculator and `formatAmount` write.
int? tryParseMoneyToCents(String input, {String? locale}) {
  var raw = input.trim();
  if (raw.isEmpty) return null;

  // Keep leading sign, but strip everything else that's not a digit or separator.
  var sign = 1;
  if (raw.startsWith('-')) {
    sign = -1;
    raw = raw.substring(1);
  } else if (raw.startsWith('+')) {
    raw = raw.substring(1);
  }

  if (locale != null) {
    final typed = _readTypedMoney(
      String.fromCharCodes(raw.runes.where(_isNumberCharacter)).trim(),
      locale,
    );
    if (typed == null) return null;
    raw = typed;
  }

  raw = raw.replaceAll(RegExp(r'\s+'), '').replaceAll(RegExp(r'[^0-9,\.]'), '');
  if (raw.isEmpty) return null;

  final lastDot = raw.lastIndexOf('.');
  final lastComma = raw.lastIndexOf(',');

  String normalized;
  if (lastDot != -1 && lastComma != -1) {
    // Both present: treat the last one as decimal separator.
    if (lastDot > lastComma) {
      // Dot decimals: remove commas.
      normalized = raw.replaceAll(',', '');
    } else {
      // Comma decimals: remove dots, replace comma with dot.
      normalized = raw.replaceAll('.', '').replaceAll(',', '.');
    }
  } else if (lastComma != -1) {
    // Only comma present: decide if it's decimal or thousands.
    final digitsAfter = raw.length - lastComma - 1;
    if (digitsAfter >= 1 && digitsAfter <= 2 && raw.indexOf(',') == lastComma) {
      normalized = raw.replaceAll(',', '.');
    } else {
      normalized = raw.replaceAll(',', '');
    }
  } else {
    // Dot only or none.
    normalized = raw;
  }

  final parts = normalized.split('.');
  if (parts.length > 2) return null;

  final wholePart = parts[0].isEmpty ? '0' : parts[0];
  final fracPart = parts.length == 2 ? parts[1] : '';

  final whole = int.tryParse(wholePart);
  if (whole == null) return null;

  int cents = whole.abs() * 100;

  if (fracPart.isNotEmpty) {
    final digits = fracPart.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) {
      // nothing
    } else if (digits.length == 1) {
      cents += int.parse(digits) * 10;
    } else {
      cents += int.parse(digits.substring(0, 2));
      if (digits.length > 2) {
        final third = int.parse(digits[2]);
        if (third >= 5) {
          cents += 1;
        }
      }
    }
  }

  return sign * cents;
}

/// A number typed on the system keyboard, as a plain decimal ("1234.5"), or
/// null when it can't be read. The app language decides first: "1,234" is a
/// thousand in English, "1.234" in German. What is no number there is read as
/// English, then as German: "12,50" and "1.234,56" are the same everywhere.
/// Digits of any script, groups of thousands or lakhs (1,00,000) and spaces
/// between groups are understood. Mirrors `readDecimal` on Desktop.
String? readTypedDecimal(String text, String locale) =>
    _readDecimalIn(locale, text) ??
    _readDecimalIn('en', text) ??
    _readDecimalIn('de', text);

/// The cents of an amount typed on the system keyboard, or null when it is no
/// amount: nothing is ignored or rounded, so more than two decimals are none.
int? readTypedCents(String text, String locale) {
  final typed = String.fromCharCodes(
    text.runes.where((rune) => !_directionMarks.contains(rune)),
  ).trim();
  final isNegative = typed.startsWith('-') || typed.startsWith('\u2212');
  final isSigned = isNegative || typed.startsWith('+');
  final value = _readTypedMoney(isSigned ? typed.substring(1) : typed, locale);
  if (value == null) return null;
  final [whole, ...decimals] = value.split('.');
  final fraction = decimals.isEmpty ? '' : decimals.single;
  if (fraction.length > 2) return null;
  final cents = int.tryParse('$whole${fraction.padRight(2, '0')}');
  // The largest whole number every client and the server keep exactly.
  if (cents == null || cents > 9007199254740991) return null;
  return isNegative ? -cents : cents;
}

const _directionMarks = {0x200e, 0x200f, 0x61c};
const _apostrophes = {0x27, 0x2019};
const _arabicDecimal = 0x66b;
const _arabicGroup = 0x66c;

/// Zero in the scripts a keyboard writes digits in: Latin, Arabic, Persian and
/// Urdu, Devanagari, Thai and full-width.
const _zeroDigits = [0x30, 0x660, 0x6f0, 0x966, 0xe50, 0xff10];

int? _digit(int rune) {
  for (final zero in _zeroDigits) {
    if (rune >= zero && rune <= zero + 9) return rune - zero;
  }
  return null;
}

bool _isSpace(int rune) => String.fromCharCode(rune).trim().isEmpty;

bool _isSeparator(int rune) =>
    rune == 0x2c || rune == 0x2e || rune == _arabicDecimal;

bool _isNumberCharacter(int rune) =>
    _digit(rune) != null ||
    _isSeparator(rune) ||
    rune == _arabicGroup ||
    _apostrophes.contains(rune) ||
    _isSpace(rune);

String? _readTypedMoney(String text, String locale) {
  // Half-typed, "12," is twelve.
  final number = text.isNotEmpty && _isSeparator(text.runes.last)
      ? text.substring(0, text.length - 1)
      : text;
  // Money has two decimals: where the comma is the decimal separator, a dot
  // before three digits groups thousands, also where a space usually does.
  return _dotGroupsThousands(number, locale)
      ? number.replaceAll('.', '')
      : readTypedDecimal(number, locale);
}

String? _readDecimalIn(String locale, String text) {
  final symbols = NumberFormat.decimalPattern(locale).symbols;
  final number = StringBuffer();
  for (final rune in text.trim().runes) {
    final digit = _digit(rune);
    if (digit != null) {
      number.write(digit);
    } else if (rune == _arabicDecimal) {
      number.write(symbols.DECIMAL_SEP);
    } else if (rune == _arabicGroup ||
        _apostrophes.contains(rune) ||
        _isSpace(rune)) {
      number.write(symbols.GROUP_SEP);
    } else {
      number.writeCharCode(rune);
    }
  }
  final parts = number.toString().split(symbols.DECIMAL_SEP);
  if (parts.length > 2) return null;
  final groups = parts.first.split(symbols.GROUP_SEP);
  if (groups.length > 1 &&
      (groups.first.isEmpty ||
          groups.first.length > 3 ||
          groups.first.startsWith('0') ||
          groups.last.length != 3 ||
          groups
              .sublist(1, groups.length - 1)
              .any((group) => group.length != 2 && group.length != 3))) {
    return null;
  }
  final whole = groups.join();
  final fraction = parts.length == 2 ? parts.last : null;
  // ".5" is a half.
  if (whole.isEmpty && fraction == null) return null;
  if (!_isPlainDigits(whole) || fraction != null && fraction.isEmpty) {
    return null;
  }
  if (fraction == null) return whole;
  if (!_isPlainDigits(fraction)) return null;
  return '${whole.isEmpty ? '0' : whole}.$fraction';
}

bool _isPlainDigits(String text) =>
    text.runes.every((rune) => rune >= 0x30 && rune <= 0x39);

bool _dotGroupsThousands(String digits, String locale) {
  if (NumberFormat.decimalPattern(locale).symbols.DECIMAL_SEP == '.') {
    return false;
  }
  final groups = digits.split('.');
  return groups.length > 1 &&
      groups.first.isNotEmpty &&
      groups.first.length <= 3 &&
      !groups.first.startsWith('0') &&
      groups.skip(1).every((group) => group.length == 3);
}

double centsToAmount(int cents) => cents / 100.0;
