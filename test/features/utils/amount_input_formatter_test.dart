import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/utils/amount_input_formatter.dart';
import 'package:moneko/features/utils/currency_codes.dart';

void main() {
  Future<String> typed(
    WidgetTester tester,
    String currency,
    String initial,
    String keys,
  ) async {
    final controller = TextEditingController(text: initial);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: TextField(
            controller: controller,
            inputFormatters: [AmountInputFormatter(currency)],
          ),
        ),
      ),
    );
    for (final key in keys.split('')) {
      await tester.enterText(find.byType(TextField), controller.text + key);
    }
    return controller.text;
  }

  for (final (currency, initial, keys, expected) in [
    ('VND', '', '50.000', '50000'),
    ('IDR', '', '1,250,000', '1250000'),
    ('EUR', '', '50.25', '50.25'),
    // Stored with decimals, for example by an import: kept.
    ('IDR', '134019.3', '1', '134019.31'),
  ]) {
    testWidgets('$currency "$initial" + "$keys" is $expected', (tester) async {
      expect(await typed(tester, currency, initial, keys), expected);
    });
  }

  test('only currencies without decimals are whole numbers', () {
    expect(['VND', 'vnd', '₫', 'JPY', 'IDR'].map(isWholeNumberCurrency), [
      true,
      true,
      true,
      true,
      true,
    ]);
    expect(
      ['EUR', 'USD', 'JOD', '', null].map(isWholeNumberCurrency),
      everyElement(isFalse),
    );
  });
}
