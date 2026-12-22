import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/plaid/widgets/plaid_sync_review_page.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';

import '../../../helpers/small_screen_sheet_harness.dart';

void main() {
  const classes = [
    'consumer_spend',
    'income',
    'transfer_out',
    'transfer_in',
    'debt_payment',
    'loan_disbursement',
    'refund_or_reversal',
    'bank_fee',
    'cash_movement',
    'unknown',
  ];

  for (final entry in sheetThemes.entries) {
    testWidgets(
      'every class and the restore row are reachable (${entry.key})',
      (tester) async {
        final theme = entry.value();
        // Same presentation as the classification override sheet.
        final result = await openSheetOnSmallScreen<String>(
          tester,
          theme: theme,
          open: (context) => MonekoBottomSheet.show<String>(
            context: context,
            isScrollControlled: true,
            title: 'Override classification',
            onClose: () => Navigator.of(context).pop(),
            builder: (sheetContext) => PlaidClassificationOptions(
              analyticsClasses: classes,
              currentClass: 'unknown',
              needsReview: true,
              canRestoreProvider: true,
              onSelected: (value) => Navigator.of(sheetContext).pop(value),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expectSheetBackground(tester, theme);
        expectOnScreen(tester, find.text('Override classification'));

        final restore = find.byIcon(Icons.restore);
        await tester.dragUntilVisible(
          restore,
          find.byKey(const ValueKey('plaid-classification-list')),
          const Offset(0, -150),
        );
        await tester.pumpAndSettle();
        expectOnScreen(tester, restore);

        await tester.tap(restore);
        await tester.pumpAndSettle();
        expect(await result, 'provider');
      },
    );
  }
}
