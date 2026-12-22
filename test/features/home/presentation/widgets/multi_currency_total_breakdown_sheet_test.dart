import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/widgets/multi_currency_total_breakdown_sheet.dart';

import '../../../../helpers/small_screen_sheet_harness.dart';

void main() {
  const currencies = [
    'USD', 'EUR', 'GBP', 'JPY', 'MYR', 'SGD', 'THB', 'VND', //
    'IDR', 'PHP', 'AUD', 'NZD', 'CAD', 'CHF', 'SEK',
  ];
  final totals = [
    for (var index = 0; index < currencies.length; index++)
      TransactionsFeedCurrencyTypeTotal(
        currency: currencies[index],
        // Descending, so the last currency is listed last.
        expenseTotal: 1000.0 - index,
        incomeTotal: 0,
        transactionCount: 1,
      ),
  ];
  final rates = CurrencyRateTable(
    baseCurrency: 'USD',
    rates: {for (final currency in currencies) currency: 1},
  );

  for (final entry in sheetThemes.entries) {
    testWidgets(
      'many currencies scroll below the pinned total (${entry.key})',
      (tester) async {
        final theme = entry.value();
        await openSheetOnSmallScreen<void>(
          tester,
          theme: theme,
          open: (context) async => showMultiCurrencyTotalBreakdownSheet(
            context: context,
            colorScheme: Theme.of(context).colorScheme,
            currencyTypeTotals: totals,
            rates: rates,
            targetCurrency: 'USD',
            totalSpent: 14895,
            title: 'Total spent',
          ),
        );
        expect(tester.takeException(), isNull);
        expectSheetBackground(tester, theme);
        expectOnScreen(tester, find.text('Total spent'));

        final last = find.text('SEK');
        await tester.dragUntilVisible(
          last,
          find.byKey(const ValueKey('currency-breakdown-list')),
          const Offset(0, -150),
        );
        await tester.pumpAndSettle();
        expectOnScreen(tester, last);
        expectOnScreen(tester, find.text('Total spent'));
      },
    );
  }
}
