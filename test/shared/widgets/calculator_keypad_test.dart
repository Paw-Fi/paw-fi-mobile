import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:moneko/core/utils/money_parser.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';

void main() {
  for (final scenario in [
    (initial: '', keys: ['-', '1', '0', '0'], expected: '-100'),
    (initial: '-100', keys: <String>[], expected: '-100'),
    (initial: '100', keys: ['-', '2', '5'], expected: '75'),
    (initial: '-100', keys: ['+', '5', '0'], expected: '-50'),
    (initial: '100', keys: ['+', '5', '0', '+'], expected: '150'),
    (initial: '', keys: ['-'], expected: '0'),
    (initial: '', keys: ['-', '1', 'AC', '2', '5'], expected: '25'),
    (initial: '', keys: ['-', '1', 'backspace'], expected: '0'),
    (
      initial: '',
      keys: ['1', '+', '1', '=', 'backspace', '-', '5'],
      expected: '-5'
    ),
  ]) {
    testWidgets('signed calculator ${scenario.initial} ${scenario.keys}',
        (tester) async {
      String? confirmed;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: CalculatorKeypad(
            initialValue: scenario.initial,
            allowNegative: true,
            onConfirm: (value) => confirmed = value,
          ),
        ),
      ));
      for (final key in scenario.keys) {
        final icon = switch (key) {
          '-' => Icons.remove,
          '+' => Icons.add,
          'AC' => Icons.refresh,
          'backspace' => Icons.backspace_outlined,
          _ => null,
        };
        await tester
            .tap(icon == null ? find.text(key).last : find.byIcon(icon));
        await tester.pump();
      }
      await tester.tap(find.byIcon(Icons.check));
      expect(confirmed, scenario.expected);
    });
  }

  for (final locale in [const Locale('en'), const Locale('de')]) {
    testWidgets('signed fractional entry retains its sign in $locale',
        (tester) async {
      String? confirmed;
      await tester.pumpWidget(MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('en'), Locale('de')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: CalculatorKeypad(
            allowNegative: true,
            onConfirm: (value) => confirmed = value,
          ),
        ),
      ));
      await tester.tap(find.byIcon(Icons.remove));
      await tester.tap(find.text(locale.languageCode == 'de' ? ',' : '.'));
      await tester.tap(find.text('5'));
      await tester.pump();
      expect(find.text(locale.languageCode == 'de' ? '-0,5' : '-0.5'),
          findsOneWidget);
      await tester.tap(find.byIcon(Icons.check));
      expect(confirmed, '-0.5');
    });
  }

  // A large zero-decimal amount (e.g. VND) entered with each locale's decimal
  // key reaches the money parser canonically, and re-editing keeps it.
  for (final locale in const [
    Locale('vi'),
    Locale('de'),
    Locale('fr'),
    Locale('hi'),
    Locale('ar'),
    Locale('ja'),
  ]) {
    testWidgets('large amounts survive entry and re-edit in $locale',
        (tester) async {
      final confirmed = <String>[];
      Future<void> pumpKeypad(String initial) => tester.pumpWidget(MaterialApp(
            key: ValueKey(initial),
            locale: locale,
            supportedLocales: [locale],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: CalculatorKeypad(
                initialValue: initial,
                onConfirm: confirmed.add,
              ),
            ),
          ));
      Finder key(String label) => find.descendant(
            of: find.byType(InkWell),
            matching: find.text(label),
          );

      await pumpKeypad('');
      for (final digit in '123456789'.split('')) {
        await tester.tap(key(digit));
      }
      await tester.tap(key(
        NumberFormat.decimalPattern(locale.toString()).symbols.DECIMAL_SEP,
      ));
      await tester.tap(key('5'));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.check));
      expect(confirmed.single, '123456789.5');
      final cents = tryParseMoneyToCents(confirmed.single);
      expect(cents, 12345678950);

      // Re-opening the amount, as the transaction sheet does, then confirming.
      await pumpKeypad(formatAmount(centsToAmount(cents!)));
      await tester.tap(find.byIcon(Icons.check));
      expect(tryParseMoneyToCents(confirmed.last), 12345678950);
    });
  }

  for (final locale in const [Locale('vi'), Locale('en'), Locale('id')]) {
    for (final (currency, typed, confirmed, cents) in [
      ('VND', '50,000', '50000', 5000000),
      ('VND', '1,250,000', '1250000', 125000000),
      ('IDR', '50,000', '50000', 5000000),
      ('EUR', '50,25', '50.25', 5025),
    ]) {
      testWidgets('$typed $currency is $confirmed in $locale', (tester) async {
        String? value;
        await tester.pumpWidget(MaterialApp(
          locale: locale,
          supportedLocales: [locale],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: CalculatorKeypad(
              currency: currency,
              onConfirm: (result) => value = result,
            ),
          ),
        ));
        final decimalKey =
            NumberFormat.decimalPattern(locale.toString()).symbols.DECIMAL_SEP;
        for (final key in typed.split('')) {
          await tester.tap(find.descendant(
            of: find.byType(InkWell),
            matching: find.text(key == ',' ? decimalKey : key),
          ));
          await tester.pump();
        }
        await tester.tap(find.byIcon(Icons.check));
        expect(value, confirmed);
        expect(tryParseMoneyToCents(value!), cents);
      });
    }
  }

  for (final (currency, keys, confirmed) in [
    ('VND', '100000÷3', '33333'),
    ('VND', '100000×1.1', '110000'),
    ('VND', '2×50.000', '100000'),
    ('VND', '2×3+50.000', '50006'),
    // Two decimals at most: fifty never reads "50.000".
    ('EUR', '50.000', '50.00'),
    ('EUR', '100×1.125', '112.5'),
  ]) {
    testWidgets('$keys in $currency is $confirmed', (tester) async {
      String? value;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: CalculatorKeypad(
            currency: currency,
            onConfirm: (result) => value = result,
          ),
        ),
      ));
      for (final key in keys.split('')) {
        await tester.tap(switch (key) {
          '×' => find.byIcon(Icons.close),
          '+' => find.byIcon(Icons.add),
          _ => find.descendant(
              of: find.byType(InkWell),
              matching: find.text(key),
            ),
        });
        await tester.pump();
      }
      await tester.tap(find.byIcon(Icons.check));
      expect(value, confirmed);
    });
  }

  for (final initial in ['100', '-100']) {
    testWidgets('confirming a trailing operator preserves $initial',
        (tester) async {
      String? confirmed;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: CalculatorKeypad(
            initialValue: initial,
            onConfirm: (value) => confirmed = value,
          ),
        ),
      ));
      await tester.tap(find.byIcon(Icons.remove));
      await tester.tap(find.byIcon(Icons.check));
      expect(confirmed, initial);
    });
  }
}
