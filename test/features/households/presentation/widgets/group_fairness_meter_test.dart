import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/households/domain/entities/household_summary.dart';
import 'package:moneko/features/households/presentation/widgets/group_fairness_meter.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  Future<void> show(WidgetTester tester, List<int> spentCents) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: GroupFairnessMeter(
            summary: HouseholdSummary(
              currency: 'EUR',
              totals: const Totals(totalExpensesCents: 0, transactionCount: 0),
              memberContributions: [
                for (final (index, cents) in spentCents.indexed)
                  MemberContribution(
                    userId: 'user-$index',
                    totalSpentCents: cents,
                    transactionCount: 1,
                  ),
              ],
              budgets: const [],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a period with more refunds than spending has nothing to share', (
    tester,
  ) async {
    await show(tester, [3501, 3499]);
    expect(find.textContaining('35.00'), findsOneWidget);
    expect(find.text('No spending yet'), findsNothing);

    await show(tester, [-1500, -1501]);
    expect(find.textContaining('-15'), findsNothing);
    expect(find.text('No spending yet'), findsOneWidget);
  });
}
