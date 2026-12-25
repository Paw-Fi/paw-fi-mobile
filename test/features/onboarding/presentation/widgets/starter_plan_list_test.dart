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
