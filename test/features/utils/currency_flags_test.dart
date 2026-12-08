import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/plaid/plaid_country_flags.dart';
import 'package:moneko/features/utils/currency_flags.dart';

void main() {
  group('Currency Flag Path Resolution', () {
    test('uses the Iraqi flag for IQD and Iraq', () {
      expect(getCurrencyFlagPath('iqd'), 'lib/assets/images/flags/iraq.png');
      expect(getPlaidCountryFlagPath('iq'), 'lib/assets/images/flags/iraq.png');
    });
    test('returns correct paths for currencies with flags', () {
      expect(getCurrencyFlagPath('USD'), 'lib/assets/images/flags/us.png');
      expect(getCurrencyFlagPath('EUR'), 'lib/assets/images/flags/europe.png');
      expect(getCurrencyFlagPath('GBP'), 'lib/assets/images/flags/uk.png');
      expect(
        getCurrencyFlagPath('AED'),
        'lib/assets/images/flags/uae.png',
      ); // Fixed typo!
      expect(getCurrencyFlagPath('ILS'), 'lib/assets/images/flags/israel.png');
      expect(getCurrencyFlagPath('JPY'), 'lib/assets/images/flags/jp.png');
      expect(getCurrencyFlagPath('CNY'), 'lib/assets/images/flags/cn.png');
      expect(getCurrencyFlagPath('AUD'), 'lib/assets/images/flags/au.png');
      expect(getCurrencyFlagPath('CAD'), 'lib/assets/images/flags/ca.png');
      expect(getCurrencyFlagPath('JMD'), 'lib/assets/images/flags/jamaica.png');
      expect(getCurrencyFlagPath('MWK'), 'lib/assets/images/flags/malawi.png');
      expect(getCurrencyFlagPath('MDL'), 'lib/assets/images/flags/moldova.png');
      expect(
        getCurrencyFlagPath('MUR'),
        'lib/assets/images/flags/mauritius.png',
      );
      expect(getCurrencyFlagPath('ZMW'), 'lib/assets/images/flags/zambia.png');
      expect(getCurrencyFlagPath('MAD'), 'lib/assets/images/flags/morocco.png');
      expect(
        getCurrencyFlagPath('HNL'),
        'lib/assets/images/flags/honduras.png',
      );
      expect(getCurrencyFlagPath('AMD'), 'lib/assets/images/flags/armenia.png');
    });

    test('returns null for currencies without flags', () {
      // Test unmapped or non-existent currencies
      expect(getCurrencyFlagPath('INVALID'), null);
      expect(getCurrencyFlagPath('XXX'), null);
    });

    test('handles case insensitivity', () {
      expect(getCurrencyFlagPath('usd'), 'lib/assets/images/flags/us.png');
      expect(getCurrencyFlagPath('Eur'), 'lib/assets/images/flags/europe.png');
      expect(getCurrencyFlagPath('GbP'), 'lib/assets/images/flags/uk.png');
      expect(getCurrencyFlagPath('aed'), 'lib/assets/images/flags/uae.png');
      expect(getCurrencyFlagPath('ils'), 'lib/assets/images/flags/israel.png');
      expect(getCurrencyFlagPath('jmd'), 'lib/assets/images/flags/jamaica.png');
      expect(getCurrencyFlagPath('mwk'), 'lib/assets/images/flags/malawi.png');
      expect(getCurrencyFlagPath('zmw'), 'lib/assets/images/flags/zambia.png');
      expect(getCurrencyFlagPath('mad'), 'lib/assets/images/flags/morocco.png');
      expect(
        getCurrencyFlagPath('hnl'),
        'lib/assets/images/flags/honduras.png',
      );
      expect(getCurrencyFlagPath('amd'), 'lib/assets/images/flags/armenia.png');
    });

    test('handles empty and special input', () {
      expect(getCurrencyFlagPath(''), null);
      expect(getCurrencyFlagPath('   '), null);
    });

    test('returns correct paths for all mapped currencies', () {
      final mappedCurrencies = {
        'USD': 'us',
        'EUR': 'europe',
        'GBP': 'uk',
        'AUD': 'au',
        'CAD': 'ca',
        'CNY': 'cn',
        'COP': 'colombia',
        'JPY': 'jp',
        'JMD': 'jamaica',
        'HKD': 'hk',
        'ILS': 'israel',
        'SGD': 'sg',
        'NZD': 'nz',
        'CZK': 'cz',
        'CHF': 'switzerland',
        'KRW': 'kr',
        'INR': 'india',
        'RUB': 'russia',
        'BRL': 'brazil',
        'MXN': 'mexico',
        'ZAR': 'south_africa',
        'SEK': 'sweden',
        'NOK': 'norway',
        'DKK': 'denmark',
        'PLN': 'poland',
        'THB': 'thailand',
        'IDR': 'indonesia',
        'MYR': 'my',
        'MWK': 'malawi',
        'MDL': 'moldova',
        'MUR': 'mauritius',
        'ZMW': 'zambia',
        'PHP': 'philippines',
        'TRY': 'turkey',
        'AED': 'uae', // Corrected from 'uab'
        'SAR': 'saudi_arabia',
        'EGP': 'egypt',
        'ETB': 'ethiopia',
        'NGN': 'nigeria',
        'PKR': 'pakistan',
        'KES': 'kenya',
        'GHS': 'ghana',
        'VND': 'vietnam',
        'DOP': 'dominican',
        'XOF': 'senegal',
        'MAD': 'morocco',
        'HNL': 'honduras',
        'AMD': 'armenia',
      };

      for (final entry in mappedCurrencies.entries) {
        expect(
          getCurrencyFlagPath(entry.key),
          'lib/assets/images/flags/${entry.value}.png',
          reason: 'Currency ${entry.key} should map to ${entry.value}.png',
        );
      }
    });
  });

  group('AED Flag Regression Test', () {
    test('AED maps to uae, not uab (bug fix verification)', () {
      final path = getCurrencyFlagPath('AED');
      expect(path, 'lib/assets/images/flags/uae.png');
      expect(path, isNot('lib/assets/images/flags/uab.png'));
    });
  });

  group('Country Flag Resolution', () {
    test('maps Moldova and Mauritius to their native currency flags', () {
      expect(
        getPlaidCountryFlagPath('MD'),
        'lib/assets/images/flags/moldova.png',
      );
      expect(
        getPlaidCountryFlagPath('MU'),
        'lib/assets/images/flags/mauritius.png',
      );
      expect(
        getPlaidCountryFlagPath('MA'),
        'lib/assets/images/flags/morocco.png',
      );
      expect(
        getPlaidCountryFlagPath('AM'),
        'lib/assets/images/flags/armenia.png',
      );
      expect(
        getPlaidCountryFlagPath('HN'),
        'lib/assets/images/flags/honduras.png',
      );
    });
  });
}
