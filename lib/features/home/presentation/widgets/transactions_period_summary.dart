import 'package:flutter/material.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/widget_text_styles.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/utils/transactions_amounts.dart';

class TransactionsPeriodSummary extends StatelessWidget {
  const TransactionsPeriodSummary({
    super.key,
    required this.selectedType,
    required this.periodLabel,
    required this.summary,
    required this.currencyCode,
    this.hasError = false,
    this.incomeUnavailable = false,
    this.spendingUnavailable = false,
    this.isFxLoading = false,
    this.incomeEstimated = false,
    this.spendingEstimated = false,
  });

  final String selectedType;
  final String periodLabel;
  final TransactionsFeedSummary? summary;
  final String currencyCode;
  final bool hasError;
  final bool incomeUnavailable;
  final bool spendingUnavailable;
  final bool isFxLoading;
  final bool incomeEstimated;
  final bool spendingEstimated;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final metrics = [
      if (selectedType != 'expense')
        _PeriodTotal(
          label: context.l10n.totalIncome,
          icon: Icons.south_west_rounded,
          amount: incomeUnavailable ? null : summary?.incomeTotal,
          currencyCode: currencyCode,
          hasError: hasError ||
              (summary != null && incomeUnavailable && !isFxLoading),
          isEstimated: incomeEstimated,
        ),
      if (selectedType != 'income')
        _PeriodTotal(
          label: context.l10n.totalSpent,
          icon: Icons.north_east_rounded,
          amount: spendingUnavailable ? null : summary?.expenseTotal,
          currencyCode: currencyCode,
          hasError: hasError ||
              (summary != null && spendingUnavailable && !isFxLoading),
          isEstimated: spendingEstimated,
        ),
    ];

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(periodLabel,
              style: theme.textTheme.labelLarge
                  ?.copyWith(color: colors.foreground)),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(builder: (context, constraints) {
          if (metrics.length == 1) return metrics.single;
          final sideBySide = constraints.maxWidth >=
              MediaQuery.textScalerOf(context).scale(288);
          final separator = Divider(color: colors.outlineVariant);
          return sideBySide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: metrics.first),
                    const SizedBox(width: 16),
                    Expanded(child: metrics.last),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [metrics.first, separator, metrics.last],
                );
        }),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: reduceMotion
            ? content
            : AnimatedSize(
                alignment: AlignmentDirectional.topStart,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: content,
              ),
      ),
    );
  }
}

class _PeriodTotal extends StatelessWidget {
  const _PeriodTotal({
    required this.label,
    required this.icon,
    required this.amount,
    required this.currencyCode,
    required this.hasError,
    required this.isEstimated,
  });

  final String label;
  final IconData icon;
  final double? amount;
  final String currencyCode;
  final bool hasError;
  final bool isEstimated;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final amount = this.amount;
    final amountStyle = WidgetTextStyles.roundedNumber(theme,
        baseStyle: WidgetTextStyles.amount.copyWith(color: colors.foreground));
    final errorLabel = context.l10n.failedToLoad;
    final approximation = isEstimated ? '≈ ' : '';
    final value = switch (amount) {
      final amount? => Text(
          key: ValueKey((amount, currencyCode)),
          '$approximation${formatTransactionsAmount(context, amount, currencyCode)}',
          style: amountStyle,
        ),
      null when hasError => Text(
          key: const ValueKey('error'),
          errorLabel,
          style: theme.textTheme.bodyMedium?.copyWith(color: colors.foreground),
        ),
      null => SizedBox(
          key: const ValueKey('loading'),
          height:
              MediaQuery.textScalerOf(context).scale(amountStyle.fontSize!) *
                  amountStyle.height!,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Container(
              width: 88,
              height: 16,
              decoration: BoxDecoration(
                color: colors.muted,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
        ),
    };

    return Semantics(
      container: true,
      excludeSemantics: true,
      label: label,
      value: amount != null
          ? '$approximation${formatTransactionsAmount(context, amount, currencyCode, useCurrencyCode: true)}'
          : hasError
              ? errorLabel
              : context.l10n.loading,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: colors.foreground),
              const SizedBox(width: 6),
              Flexible(
                child: Text(label,
                    style: theme.textTheme.labelLarge
                        ?.copyWith(color: colors.foreground)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (MediaQuery.disableAnimationsOf(context))
            value
          else
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              // Don't keep a previous filter's amount visible while changing.
              layoutBuilder: (current, _) => current ?? const SizedBox.shrink(),
              child: value,
            ),
        ],
      ),
    );
  }
}
