import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_rollover_breakdown.dart';
import 'package:moneko/features/pockets/presentation/pages/pocket_details_page.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  test(
      'legacy-compatible month rows keep carry, available and remaining amounts',
      () {
    for (final carry in [10000, 0]) {
      final pocket = PocketEnvelope.fromJson({
        'id': 'pocket',
        'name': 'Free-to-spend money',
        'currency': 'USD',
        'budget_amount_cents': 45000,
        'spent_cents': 7000,
        'rollover_from_previous_cents': carry - 5000,
        'opening_rollover_cents': 5000,
        'automatic_incoming_cents': 55000,
        'effective_carry_over_cents': carry,
        'carry_override_cents': carry,
        'rollover_enabled': true,
        'available_budget_cents': 45000 + carry,
        'remaining_cents': 38000 + carry,
      });
      expect(pocket.rolloverFromPreviousCents + pocket.openingRolloverCents,
          carry);
      expect(pocket.availableBudgetCents, 45000 + carry);
      expect(pocket.remainingCents, 38000 + carry);
    }
  });

  testWidgets(
    'confirmed manual carry shows the total and the manual adjustment',
    (tester) async {
      final breakdown = PocketRolloverBreakdown.fromJson({
        'period_month': '2026-12-15',
        'currency': 'USD',
        'total_incoming_rollover_cents': 55000,
        'opening_rollover_cents': 5000,
        'current_rollover_total_cents': 10000,
        'carry_override_cents': 10000,
        'contributions': [],
        'adjustments': [],
        'warnings': [],
      });
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: RolloverContributionCard(
              breakdown: breakdown,
              currency: 'USD',
            ),
          ),
        ),
      );
      expect(find.textContaining('100'), findsOneWidget);
      expect(
        find.text('No rollover has been carried into this month yet.'),
        findsNothing,
      );
      expect(find.text('Manual carry-over adjustment'), findsOneWidget);
    },
  );

  testWidgets('automatic reset explains restored inherited and opening carry', (
    tester,
  ) async {
    Future<void> showBreakdown({required int? override}) async {
      final breakdown = PocketRolloverBreakdown.fromJson({
        'period_month': '2026-12-15',
        'currency': 'USD',
        'total_incoming_rollover_cents': 55000,
        'opening_rollover_cents': 5000,
        'current_rollover_total_cents': override ?? 60000,
        'carry_override_cents': override,
        'contributions': [],
        'adjustments': [],
        'warnings': [],
      });
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: RolloverContributionCard(
              breakdown: breakdown,
              currency: 'USD',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await showBreakdown(override: 0);
    expect(find.text('Manual carry-over adjustment'), findsOneWidget);
    await showBreakdown(override: null);
    expect(find.text('Manual carry-over adjustment'), findsNothing);
    expect(
      find.text('No rollover has been carried into this month yet.'),
      findsNothing,
    );
    expect(find.text('Carry-over from previous month'), findsOneWidget);
    expect(find.text('Opening rollover'), findsOneWidget);
    expect(find.textContaining(r'$550'), findsOneWidget);
    expect(find.textContaining(r'$50'), findsOneWidget);
    expect(find.textContaining(r'$600'), findsOneWidget);
  });
}
