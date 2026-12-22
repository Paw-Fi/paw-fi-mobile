import 'package:flutter/material.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/widget_text_styles.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/utils/transactions_amounts.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/currency_flags.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/sheet_scrollable_body.dart';

void showMultiCurrencyTotalBreakdownSheet({
  required BuildContext context,
  required ColorScheme colorScheme,
  required List<TransactionsFeedCurrencyTypeTotal> currencyTypeTotals,
  required CurrencyRateTable rates,
  required String targetCurrency,
  required double totalSpent,
  String? title,
  bool allowSingleCurrency = false,
}) {
  if (currencyTypeTotals.isEmpty ||
      (!allowSingleCurrency && currencyTypeTotals.length <= 1)) {
    return;
  }

  MonekoBottomSheet.show(
    context: context,
    title: title ?? context.l10n.totalSpent,
    isScrollControlled: true,
    builder: (context) {
      final spending = currencyTypeTotals
          .where((total) => total.expenseTotal != 0)
          .toList()
        ..sort((a, b) => b.expenseTotal.abs().compareTo(a.expenseTotal.abs()));
      final complete = spending.every((total) =>
          rates.tryConvert(
              total.expenseTotal, total.currency, targetCurrency) !=
          null);
      final isEstimated = rates.isStale &&
          spending.any((total) => total.currency != targetCurrency);
      return Padding(
        padding: EdgeInsets.only(
          left: 24,
          right: 24,
          bottom: MediaQuery.of(context).padding.bottom + 24,
        ),
        // The total stays on top; the currency rows scroll when many
        // currencies have spending.
        child: SheetScrollableBody(
          scrollKey: const ValueKey('currency-breakdown-list'),
          header: [
            Text(
              complete
                  ? '${isEstimated ? '≈ ' : ''}${formatTransactionsAmount(context, totalSpent, targetCurrency)}'
                  : context.l10n.failedToLoad,
              style: WidgetTextStyles.roundedNumber(
                Theme.of(context),
                baseStyle: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w700,
                  color: colorScheme.foreground,
                ),
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 32),
          ],
          children: [
            ...spending.map((typeTotal) {
              final converted = rates.tryConvert(
                typeTotal.expenseTotal,
                typeTotal.currency,
                targetCurrency,
              );
              final isTarget = typeTotal.currency == targetCurrency;
              final flagPath = getCurrencyFlagPath(typeTotal.currency);

              return Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: colorScheme.border.withValues(alpha: 0.5),
                        ),
                      ),
                      child: ClipOval(
                        child: flagPath == null
                            ? _CurrencySymbolFallback(
                                symbol: resolveCurrencySymbol(
                                  typeTotal.currency,
                                ),
                              )
                            : Image.asset(
                                flagPath,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) =>
                                    _CurrencySymbolFallback(
                                  symbol: resolveCurrencySymbol(
                                    typeTotal.currency,
                                  ),
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            typeTotal.currency,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.foreground,
                            ),
                          ),
                          Text(
                            formatTransactionsAmount(context,
                                typeTotal.expenseTotal, typeTotal.currency),
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.foreground,
                            ),
                          ),
                          if (!isTarget && converted != null)
                            Text(
                              '≈ ${formatTransactionsAmount(context, converted, targetCurrency)}',
                              style: TextStyle(
                                fontSize: 13,
                                color: colorScheme.mutedForeground,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      );
    },
  );
}

class _CurrencySymbolFallback extends StatelessWidget {
  const _CurrencySymbolFallback({required this.symbol});

  final String symbol;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colorScheme.muted,
      child: Center(
        child: Text(
          symbol,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: colorScheme.foreground,
          ),
        ),
      ),
    );
  }
}
