import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/insights/presentation/widgets/scenario_result_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  testWidgets('the quick stats show the numbers ai-scenario-planner sends', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showScenarioResultSheet(
                context,
                'You can afford it.',
                // The names of the function's answer (metaPayload.stats).
                const {
                  'stats': {
                    'netCashflowToDate': 1250.5,
                    'projectedNetCashflowByTarget': 1875,
                    'avgDailyNetCashflow': 12.5,
                    'daysWithData': 40,
                  },
                },
                selectedCurrency: 'EUR',
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    for (final (label, amount) in [
      ('Net cash flow', '€1,250.50'),
      ('Projected (No Change)', '€1,875'),
      ('Avg Daily Net', '€12.50'),
    ]) {
      final row = find.ancestor(
        of: find.text(label),
        matching: find.byType(Flex),
      );
      expect(
        find.descendant(of: row.first, matching: find.text(amount)),
        findsOneWidget,
        reason: label,
      );
    }

    await tester.pumpWidget(const SizedBox());
  });
}
