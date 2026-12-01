import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/plaid/plaid_country_flags.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/pockets/presentation/utils/pocket_budget_amount_steps.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/currency_display_names.dart';
import 'package:moneko/features/utils/currency_flags.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const currencies = {
    'BOB': ('Bs.', 'Bolivian Boliviano', 'bolivia', 'BO', 6.91728),
    'KZT': ('₸', 'Kazakhstani Tenge', 'kazakhstan', 'KZ', 469.815452),
    'MVR': ('Rf', 'Maldivian Rufiyaa', 'maldives', 'MV', 15.437493),
    'OMR': ('ر.ع.', 'Omani Rial', 'oman', 'OM', 0.384497),
    'UYU': ('UYU\$', 'Uruguayan Peso', 'uruguay', 'UY', 40.082785),
  };

  test('each currency is selectable, named, validated and convertible', () {
    for (final entry in currencies.entries) {
      final code = entry.key;
      final (symbol, name, _, _, rate) = entry.value;
      expect(getAvailableCurrencyOptions()[code], symbol);
      expect(isSupportedCurrencyCode(code.toLowerCase()), isTrue);
      expect(resolveCurrencySymbol(code), symbol);
      expect(resolveCurrencyDisplayName(code), name);
      expect(canonicalizeCurrencyCode(symbol), code);
      expect(pocketCurrencyBudgetBaselines[code], greaterThan(0));
      expect(CurrencyRates.rates[code], rate);
      expect(CurrencyRates.convert(rate, code, 'USD'), closeTo(1, 0.000001));
      expect(CurrencyRates.convert(1, 'USD', code), closeTo(rate, 0.000001));
    }
  });

  test('each flag is bundled and mapped by currency and country', () async {
    for (final entry in currencies.entries) {
      final (_, _, flag, country, _) = entry.value;
      final path = 'lib/assets/images/flags/$flag.png';
      expect(getCurrencyFlagPath(entry.key.toLowerCase()), path);
      expect(getPlaidCountryFlagPath(country), path);
      expect((await rootBundle.load(path)).lengthInBytes, greaterThan(0));
    }
  });

  test('Omani rial follows existing two decimal amount formatting', () {
    expect(formatCurrency(1.234, 'OMR'), 'ر.ع.1.23');
  });
}
