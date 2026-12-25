import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/services/ai_document_currency.dart';

void main() {
  group('CurrencyRateTable', () {
    test('bundled Iraqi dinar fallback uses the configured USD rate', () {
      expect(CurrencyRates.rates['IQD'], 1516);
      expect(CurrencyRates.convert(1516, 'IQD', 'USD'), 1);
    });
    test('bundled fallback includes Moldovan and Mauritian rates', () {
      expect(CurrencyRates.rates['MDL'], greaterThan(0));
      expect(CurrencyRates.rates['MUR'], greaterThan(0));
      expect(CurrencyRates.rates['AMD'], 368.228568);
    });

    test('every currency an entry can have comes with a built-in rate', () {
      // Without one, its amounts are added to a total one to one.
      final letters = [
        for (var i = 65; i <= 90; i += 1) String.fromCharCode(i),
      ];
      final recorded = [
        for (final a in letters)
          for (final b in letters)
            for (final c in letters)
              if (isDocumentCurrency('$a$b$c')) '$a$b$c',
      ];
      expect(recorded.length, greaterThan(100));
      expect(
        recorded.where((code) => !((CurrencyRates.rates[code] ?? 0) > 0)),
        isEmpty,
      );
    });

    test('converts between currencies using live USD-based rates', () {
      const table = CurrencyRateTable(
        baseCurrency: 'USD',
        rates: {'USD': 1.0, 'EUR': 0.8, 'JPY': 160.0},
      );

      expect(table.convert(20, 'EUR', 'USD'), closeTo(25, 0.0001));
      expect(table.convert(25, 'USD', 'EUR'), closeTo(20, 0.0001));
      expect(table.convert(20, 'EUR', 'JPY'), closeTo(4000, 0.0001));
    });

    test('falls back to original amount for unsupported currencies', () {
      const table = CurrencyRateTable(
        baseCurrency: 'USD',
        rates: {'USD': 1.0, 'EUR': 0.8},
      );

      expect(table.convert(12, 'ABC', 'USD'), 12);
      expect(table.convert(12, 'USD', 'XYZ'), 12);
    });
  });
}
