import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/ui/widgets/transaction_currency_picker.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  testWidgets('an entry keeps its currency although it is not offered', (
    tester,
  ) async {
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await showCurrencyPicker(
              context: context,
              currentCurrency: 'ISK',
            ),
            child: const Text('Open picker'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open picker'));
    await tester.pumpAndSettle();

    // The checked row is what "Done" on an iPhone picks.
    final checked = find.ancestor(
      of: find.byIcon(Icons.check),
      matching: find.byType(ListTile),
    );
    await tester.scrollUntilVisible(
      find.text('ISK'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(
      find.descendant(of: checked, matching: find.text('ISK')),
      findsOneWidget,
    );
    await tester.tap(find.text('ISK'));
    await tester.pumpAndSettle();
    expect(picked, 'ISK');
  });
}
