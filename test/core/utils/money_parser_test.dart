import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/utils/money_parser.dart';

const _languages = [
  'en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'nl', 'ru', 'th', 'uk', 'ur', //
  'vi', 'zh', 'zh_TW',
];

void main() {
  group('typed on the system keyboard', () {
    test('a decimal comma is never lost, whatever the app language', () {
      for (final locale in _languages) {
        for (final (text, cents) in [
          ('12,50', 1250),
          ('12.50', 1250),
          ('1.234,56', 123456),
          ('1,234.56', 123456),
          ('1 234,56', 123456),
          ('1\u202f234,56', 123456),
          ("1'234.56", 123456),
          ('1,00,000.50', 10000050),
          ('0,5', 50),
          ('٫5', 50),
          ('۱۲٫۵۰', 1250),
          ('１２.５０', 1250),
        ]) {
          expect(readTypedCents(text, locale), cents, reason: '$locale $text');
          expect(
            tryParseMoneyToCents(text, locale: locale),
            cents,
            reason: '$locale $text',
          );
          expect(
            double.parse(readTypedDecimal(text, locale)!),
            cents / 100,
            reason: '$locale $text',
          );
        }
        expect(readTypedCents('-12,50', locale), -1250, reason: locale);
        expect(readTypedCents('\u200e-12,50', locale), -1250, reason: locale);
      }
    });

    test('the app language decides what one group of three digits is', () {
      expect(readTypedDecimal('1,234', 'en'), '1234');
      expect(readTypedDecimal('1,234', 'de'), '1.234');
      expect(readTypedDecimal('1.234', 'de'), '1234');
      expect(readTypedDecimal('1.234', 'en'), '1.234');
    });

    test('what is no number is not guessed', () {
      for (final locale in _languages) {
        for (final text in [
          '', ' ', '-', ',', 'abc', '1,2,3', '12,34.5', '1.2.3', '1..2', //
          '66 11', r'$5', '5 EUR', '12.3456',
        ]) {
          expect(readTypedCents(text, locale), isNull, reason: '$locale $text');
        }
      }
      expect(readTypedCents('99999999999999999999', 'en'), isNull);
    });
  });

  group('tryParseMoneyToCents', () {
    test('parses integers', () {
      expect(tryParseMoneyToCents('0'), 0);
      expect(tryParseMoneyToCents('12'), 1200);
      expect(tryParseMoneyToCents('1,234'), 123400);
    });

    test('parses dot decimals', () {
      expect(tryParseMoneyToCents('12.3'), 1230);
      expect(tryParseMoneyToCents('12.30'), 1230);
      expect(tryParseMoneyToCents('1,234.56'), 123456);
    });

    test('parses comma decimals', () {
      expect(tryParseMoneyToCents('12,3'), 1230);
      expect(tryParseMoneyToCents('12,30'), 1230);
      expect(tryParseMoneyToCents('1234,56'), 123456);
    });

    test('rounds > 2 decimal digits', () {
      expect(tryParseMoneyToCents('12.344'), 1234);
      expect(tryParseMoneyToCents('12.345'), 1235);
      expect(tryParseMoneyToCents('12.349'), 1235);
    });

    test('ignores currency symbols', () {
      expect(tryParseMoneyToCents(r'$1,234.50'), 123450);
      expect(tryParseMoneyToCents('EUR 99,99'), 9999);
    });

    test('a dot groups thousands where the comma is the decimal separator', () {
      for (final locale in ['de', 'es', 'it', 'nl', 'vi', 'fr', 'ru', 'uk']) {
        int? typed(String text) => tryParseMoneyToCents(text, locale: locale);
        expect(typed('1.234'), 123400, reason: locale);
        expect(typed('-1.234'), -123400, reason: locale);
        expect(typed('12.345.678'), 1234567800, reason: locale);
        expect(typed('1.234,56'), 123456, reason: locale);
        expect(typed('1234,56'), 123456, reason: locale);
        // What the field was filled with keeps its decimals.
        expect(typed('1234.50'), 123450, reason: locale);
        expect(typed('12.3'), 1230, reason: locale);
        expect(typed('0.125'), 13, reason: locale);
      }
    });

    test('a dot stays the decimal point where it is one', () {
      for (final locale in ['en', 'ja', 'ko', 'th', 'zh', 'ur', null]) {
        int? typed(String text) => tryParseMoneyToCents(text, locale: locale);
        expect(typed('1.234'), 123, reason: '$locale');
        expect(typed('1,234'), 123400, reason: '$locale');
        expect(typed('1,234.56'), 123456, reason: '$locale');
      }
    });
  });
}
