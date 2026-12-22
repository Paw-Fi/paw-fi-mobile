import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/home/presentation/widgets/transaction_category_filter_sheet.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

import '../../../../helpers/small_screen_sheet_harness.dart';

void main() {
  final categories = [
    'all',
    for (var index = 0; index < 60; index++) 'custom category $index',
  ];

  for (final entry in sheetThemes.entries) {
    testWidgets(
      'many categories scroll and Reset/Apply stay reachable (${entry.key})',
      (tester) async {
        final theme = entry.value();
        String? chosen;
        var applied = 0;
        var reset = 0;
        // Same presentation as the Transactions page filter sheet.
        await openSheetOnSmallScreen<void>(
          tester,
          theme: theme,
          open: (context) => showModalBottomSheet<void>(
            context: context,
            useSafeArea: true,
            backgroundColor: Theme.of(context).colorScheme.sheetBackground,
            builder: (context) => TransactionCategoryFilterSheet(
              categories: categories,
              selectedCategory: 'all',
              onSelected: (category) => chosen = category,
              onReset: () => reset++,
              onApply: () => applied++,
              onClose: () => Navigator.pop(context),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expectSheetBackground(tester, theme);

        final resetButton = find.widgetWithText(PrimaryAdaptiveButton, 'Reset');
        final applyButton = find.widgetWithText(PrimaryAdaptiveButton, 'Apply');
        expectOnScreen(tester, resetButton);
        expectOnScreen(tester, applyButton);

        // Labels are shown through the category translation (re-cased).
        final last = find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.data?.toLowerCase() == 'custom category 59',
        );
        await tester.dragUntilVisible(
          last,
          find.byKey(const ValueKey('transaction-category-filter-list')),
          const Offset(0, -150),
        );
        await tester.pumpAndSettle();
        expectOnScreen(tester, last);
        await tester.tap(last);
        expect(chosen, 'custom category 59');

        expectOnScreen(tester, resetButton);
        expectOnScreen(tester, applyButton);
        await tester.tap(applyButton);
        await tester.tap(resetButton);
        expect(applied, 1);
        expect(reset, 1);
      },
    );
  }
}
