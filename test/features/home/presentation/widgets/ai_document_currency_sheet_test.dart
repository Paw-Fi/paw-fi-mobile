import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/services/ai_document_currency.dart';
import 'package:moneko/features/home/presentation/widgets/ai_document_currency_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

void main() {
  Future<void> open(
    WidgetTester tester, {
    int rows = 100,
    Size size = const Size(390, 844),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAiDocumentCurrencySheet(context, [
              for (var index = 0; index < rows; index++)
                AiMissingCurrencyRow(
                  index: index,
                  label: 'Bäckerei $index',
                  date: DateTime(2026, 12, 21),
                  amount: 1234.5,
                  written: '',
                ),
            ]),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  for (final (size, textScale) in [
    (const Size(320, 568), 1.0),
    (const Size(320, 568), 2.0),
    (const Size(375, 667), 3.0),
    (const Size(390, 844), 3.0),
  ]) {
    testWidgets('every row can be reached and read on $size at text scale '
        '$textScale', (tester) async {
      await open(tester, size: size, textScale: textScale);
      expect(tester.takeException(), isNull);
      final last = find.text('Bäckerei 99');
      await tester.scrollUntilVisible(
        last,
        800,
        scrollable: find.byType(Scrollable).last,
        maxScrolls: 200,
      );
      await tester.pumpAndSettle();
      expect(last.hitTestable(), findsOneWidget);
      expect(tester.getSize(last).width, greaterThan(80));
      expect(find.byType(PrimaryAdaptiveButton).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the picker offers no currency as already chosen', (
    tester,
  ) async {
    await open(tester, rows: 2);
    await tester.tap(find.byType(OutlinedButton).first);
    await tester.pumpAndSettle();
    ListTile option(String label) =>
        tester.widget(find.widgetWithText(ListTile, label));
    expect(option('AED  د.إ').trailing, isNull);
    // Confirming without choosing leaves the row empty.
    await tester.tap(find.widgetWithText(ListTile, 'Select Currency'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(OutlinedButton, 'Select Currency'),
      findsNWidgets(2),
    );
  });
}
