import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/utils/currency.dart';

void main() {
  group('Currency Symbol Resolution', () {
    test('supports Iraqi dinar', () {
      expect(isSupportedCurrencyCode('iىd'), false);
      expect(isSupportedCurrencyCode('iqd'), true);
      expect(resolveCurrencySymbol('IQD'), 'د.ع');
      expect(getAvailableCurrencyOptions()['IQD'], 'د.ع');
      expect(canonicalizeCurrencyCode('د.ع'), 'IQD');
    });
    test('returns correct symbols for major currencies', () {
      expect(resolveCurrencySymbol('USD'), '\$');
      expect(resolveCurrencySymbol('EUR'), '€');
      expect(resolveCurrencySymbol('GBP'), '£');
      expect(resolveCurrencySymbol('JPY'), '¥');
      expect(resolveCurrencySymbol('AUD'), 'A\$');
      expect(resolveCurrencySymbol('CAD'), 'C\$');
      expect(resolveCurrencySymbol('AED'), 'د.إ');
      expect(resolveCurrencySymbol('ILS'), '₪');
      expect(resolveCurrencySymbol('INR'), '₹');
      expect(resolveCurrencySymbol('ZMW'), 'ZK');
      expect(resolveCurrencySymbol('COP'), 'COP\$');
      expect(resolveCurrencySymbol('ETB'), 'Br');
      expect(resolveCurrencySymbol('XOF'), 'CFA');
      expect(resolveCurrencySymbol('MDL'), 'L');
      expect(resolveCurrencySymbol('MUR'), 'Rs');
      expect(resolveCurrencySymbol('HNL'), 'L');
      expect(resolveCurrencySymbol('MAD'), 'د.م.');
      expect(resolveCurrencySymbol('AMD'), '֏');
    });

    test('handles null and empty codes', () {
      expect(resolveCurrencySymbol(null), '\$');
      expect(resolveCurrencySymbol(''), '\$');
      expect(resolveCurrencySymbol('   '), '\$');
    });

    test(
      'names a currency without a symbol by its code, never by a dollar',
      () {
        expect(resolveCurrencySymbol('ISK'), 'ISK');
        expect(resolveCurrencySymbol(' isk '), 'ISK');
        expect(formatCurrency(1500, 'ISK'), 'ISK1,500');
        for (final code in ['INVALID', 'XXX', '123', 'XX', 'USDD']) {
          expect(resolveCurrencySymbol(code), code);
        }
      },
    );

    test(
      'puts the sign in front of the symbol, and none on what shows as 0',
      () {
        expect(formatCurrency(-236301.69, 'USD'), '-\$236,301.69');
        expect(formatCurrency(-240000, 'EUR'), '-€240,000');
        expect(formatCurrency(-0.004, 'USD'), '\$0');
        expect(formatCompactCurrency(-236301.69, 'USD'), '-\$236.3K');
      },
    );

    testWidgets('keeps the sign on the left where the text runs to the left', (
      tester,
    ) async {
      late BuildContext context;
      Future<void> show(TextDirection direction) => tester.pumpWidget(
        Directionality(
          textDirection: direction,
          child: Builder(
            builder: (inner) {
              context = inner;
              return const SizedBox();
            },
          ),
        ),
      );
      await show(TextDirection.rtl);
      expect(formatCurrency(-50, 'USD', context: context), '\u200e-\$50');
      expect(formatCurrency(50, 'USD', context: context), '\$50');
      expect(
        formatCompactCurrency(-50, 'PKR', context: context),
        '\u200e-${resolveCurrencySymbol('PKR')}50',
      );
      expect(amountSign('+', context: context), '\u200e+');
      await show(TextDirection.ltr);
      expect(formatCurrency(-50, 'USD', context: context), '-\$50');
      expect(amountSign('+', context: context), '+');
    });

    test('normalizes to uppercase', () {
      expect(resolveCurrencySymbol('usd'), '\$');
      expect(resolveCurrencySymbol('eur'), '€');
      expect(resolveCurrencySymbol('Gbp'), '£');
      expect(resolveCurrencySymbol('JpY'), '¥');
    });

    test('trims whitespace', () {
      expect(resolveCurrencySymbol(' USD '), '\$');
      expect(resolveCurrencySymbol('  EUR  '), '€');
      expect(resolveCurrencySymbol('\tGBP\n'), '£');
    });
  });

  group('Currency Canonicalization', () {
    test('canonicalizes shared aliases', () {
      expect(canonicalizeCurrencyCode('us\$'), 'USD');
      expect(canonicalizeCurrencyCode('rur'), 'RUB');
      expect(canonicalizeCurrencyCode('₽'), 'RUB');
      expect(canonicalizeCurrencyCode('د.إ'), 'AED');
      expect(canonicalizeCurrencyCode('Moldovan Leu'), 'MDL');
      expect(canonicalizeCurrencyCode('Mauritian Rupee'), 'MUR');
      expect(canonicalizeCurrencyCode('Honduran Lempira'), 'HNL');
      expect(canonicalizeCurrencyCode('د.م.'), 'MAD');
      expect(canonicalizeCurrencyCode('DH'), 'MAD');
      expect(canonicalizeCurrencyCode('Moroccan Dirham'), 'MAD');
      expect(canonicalizeCurrencyCode('֏'), 'AMD');
      expect(canonicalizeCurrencyCode('Armenian Dram'), 'AMD');
    });

    test('extracts canonical currency codes from free-form text', () {
      expect(extractCanonicalCurrencyCode('1 110,00 RUR'), 'RUB');
      expect(extractCanonicalCurrencyCode('Amount: 20.00 USD'), 'USD');
      expect(extractCanonicalCurrencyCode('Total paid €12.50'), 'EUR');
      expect(extractCanonicalCurrencyCode('Settlement in HK\$ 99.00'), 'HKD');
      expect(extractCanonicalCurrencyCode('Total paid ֏12,500'), 'AMD');
    });
  });

  group('Currency Code Validation', () {
    test('validates supported currencies', () {
      expect(isSupportedCurrencyCode('USD'), true);
      expect(isSupportedCurrencyCode('EUR'), true);
      expect(isSupportedCurrencyCode('GBP'), true);
      expect(isSupportedCurrencyCode('AED'), true);
      expect(isSupportedCurrencyCode('ILS'), true);
      expect(isSupportedCurrencyCode('JPY'), true);
      expect(isSupportedCurrencyCode('CNY'), true);
      expect(isSupportedCurrencyCode('COP'), true);
      expect(isSupportedCurrencyCode('ETB'), true);
      expect(isSupportedCurrencyCode('XOF'), true);
      expect(isSupportedCurrencyCode('MDL'), true);
      expect(isSupportedCurrencyCode('MUR'), true);
      expect(isSupportedCurrencyCode('HNL'), true);
      expect(isSupportedCurrencyCode('MAD'), true);
      expect(isSupportedCurrencyCode('AMD'), true);
    });

    test('rejects unsupported currencies', () {
      expect(isSupportedCurrencyCode('XXX'), false);
      expect(isSupportedCurrencyCode('INVALID'), false);
      expect(isSupportedCurrencyCode('ABC'), false);
    });

    test('rejects invalid formats', () {
      expect(isSupportedCurrencyCode(''), false);
      expect(isSupportedCurrencyCode(null), false);
      expect(isSupportedCurrencyCode('US'), false);
      expect(isSupportedCurrencyCode('USDD'), false);
      expect(isSupportedCurrencyCode('12'), false);
      expect(isSupportedCurrencyCode('US1'), false);
      expect(isSupportedCurrencyCode('1USD'), false);
    });

    test('rejects special characters (security test)', () {
      expect(isSupportedCurrencyCode("'; DROP TABLE--"), false);
      expect(isSupportedCurrencyCode('<script>'), false);
      expect(isSupportedCurrencyCode('USD; DELETE'), false);
      expect(isSupportedCurrencyCode('USD\$'), false);
      expect(isSupportedCurrencyCode('USD#'), false);
      expect(isSupportedCurrencyCode('US@'), false);
    });

    test('handles case insensitivity', () {
      expect(isSupportedCurrencyCode('usd'), true);
      expect(isSupportedCurrencyCode('USD'), true);
      expect(isSupportedCurrencyCode('Usd'), true);
      expect(isSupportedCurrencyCode('UsD'), true);
    });

    test('handles whitespace', () {
      expect(isSupportedCurrencyCode(' USD '), true);
      expect(isSupportedCurrencyCode('  EUR  '), true);
      expect(isSupportedCurrencyCode('\tGBP\n'), true);
    });
  });

  group('Available Currency Options', () {
    test('returns immutable map', () {
      final options = getAvailableCurrencyOptions();
      expect(options, isNotEmpty);
      expect(options['USD'], '\$');
      expect(options['EUR'], '€');
      expect(() => options['TEST'] = 'X', throwsUnsupportedError);
    });

    test('contains all expected currencies', () {
      final options = getAvailableCurrencyOptions();
      expect(options.containsKey('USD'), true);
      expect(options.containsKey('EUR'), true);
      expect(options.containsKey('GBP'), true);
      expect(options.containsKey('AED'), true);
      expect(options.containsKey('ILS'), true);
      expect(options.containsKey('JPY'), true);
      expect(options.containsKey('CNY'), true);
      expect(options.containsKey('SGD'), true);
      expect(options.containsKey('INR'), true);
      expect(options.containsKey('ZMW'), true);
      expect(options.containsKey('COP'), true);
      expect(options.containsKey('ETB'), true);
      expect(options.containsKey('XOF'), true);
      expect(options.containsKey('MDL'), true);
      expect(options.containsKey('MUR'), true);
      expect(options.containsKey('HNL'), true);
      expect(options.containsKey('MAD'), true);
      expect(options.containsKey('AMD'), true);
    });

    test('contains correct symbol mappings', () {
      final options = getAvailableCurrencyOptions();
      expect(options['USD'], '\$');
      expect(options['EUR'], '€');
      expect(options['GBP'], '£');
      expect(options['JPY'], '¥');
      expect(options['CNY'], '¥');
      expect(options['INR'], '₹');
      expect(options['AED'], 'د.إ');
      expect(options['ILS'], '₪');
      expect(options['ZMW'], 'ZK');
      expect(options['COP'], 'COP\$');
      expect(options['ETB'], 'Br');
      expect(options['XOF'], 'CFA');
      expect(options['MDL'], 'L');
      expect(options['MUR'], 'Rs');
      expect(options['HNL'], 'L');
      expect(options['MAD'], 'د.م.');
      expect(options['AMD'], '֏');
    });
  });

  group('Integration Tests', () {
    test('resolveCurrencySymbol uses validation internally', () {
      // Valid currencies should return correct symbol
      expect(resolveCurrencySymbol('USD'), '\$');

      // Anything else is shown as it is, never as dollars
      expect(resolveCurrencySymbol('INVALID'), 'INVALID');
      expect(resolveCurrencySymbol('XXX'), 'XXX');
      expect(resolveCurrencySymbol('123'), '123');
      expect(
        resolveCurrencySymbol("'; DROP TABLE expenses;--"),
        "'; DROP TABLE expenses;--",
      );
    });
  });
}
