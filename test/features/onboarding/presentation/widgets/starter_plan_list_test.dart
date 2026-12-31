import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/onboarding/domain/budget_recommender.dart';
import 'package:moneko/features/onboarding/presentation/widgets/starter_plan_list.dart';
import 'package:moneko/features/pockets/presentation/constants/budget_templates.dart';
import 'package:moneko/l10n/app_localizations.dart';

double _contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  return (math.max(first, second) + 0.05) / (math.min(first, second) + 0.05);
}

void main() {
  testWidgets('the monthly amount can be typed with a comma keyboard', (
    tester,
  ) async {
    double? amount;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => amount = await showBudgetAmountDialog(
                context,
                initialAmount: 0,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    final l10n = lookupAppLocalizations(const Locale('en'));
    for (final (text, expected) in [
      ('12,50', 12.5),
      ('1.234,56', 1234.56),
      ('1 234,56', 1234.56),
    ]) {
      amount = null;
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), '1,2,3');
      await tester.tap(find.text(l10n.save));
      await tester.pumpAndSettle();
      expect(
        find.text(l10n.onboardingPreAuthAdjustBudgetValidation),
        findsOneWidget,
      );
      await tester.enterText(find.byType(EditableText), text);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.save));
      await tester.pumpAndSettle();
      expect(amount, expected, reason: text);
    }
  });

  testWidgets('every Pocket icon of the plan stands out in the dark theme', (
    tester,
  ) async {
    final theme = AppTheme.darkTheme();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: StarterPlanList(
              currency: 'EUR',
              isEstimate: true,
              plan: OnboardingBudgetRecommendation(
                recommendedTemplateId: 'test',
                pockets: [
                  for (final pocket in StarterPocket.values)
                    PocketTemplate(
                      name: pocket.name,
                      weight: 1,
                      iconName: pocket.icon,
                      color: pocket.color,
                    ),
                ],
                fixedCostsExceedBudget: false,
                blockingError: null,
                totalBudget: 1600,
                fixedCostsTotal: 0,
                leftoverAfterFixed: 1600,
              ),
            ),
          ),
        ),
      ),
    );

    for (final pocket in StarterPocket.values) {
      final row = find.ancestor(
        of: find.text(pocket.name),
        matching: find.byType(Row),
      );
      final icon = tester.widget<Icon>(
        find.descendant(of: row.first, matching: find.byType(Icon)).first,
      );
      expect(
        _contrast(icon.color!, theme.colorScheme.cardSurface),
        greaterThanOrEqualTo(3),
        reason: pocket.name,
      );
    }
  });
}
