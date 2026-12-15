import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/widget_text_styles.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/utils/transactions_amounts.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/recurring_month_summary.dart';
import 'package:moneko/features/recurring/presentation/widgets/recurring_transaction_card.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/transaction_category_avatar.dart';

void showRecurringMonthlyBreakdownSheet({
  required BuildContext context,
  required String title,
  required String currencyCode,
  required List<RecurringSeriesSummary> items,
  required CurrencyRateTable rateTable,
  ValueChanged<BuildContext>? onShowCurrencyDetails,
}) {
  MonekoBottomSheet.show<void>(
    context: context,
    title: title,
    isScrollControlled: true,
    builder: (context) {
      final groups = <String, List<RecurringSeriesSummary>>{};
      for (final item in items) {
        final frequency = getLocalizedFrequencyText(context, item.transaction);
        (groups[frequency] ??= []).add(item);
      }

      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: CustomScrollView(
            primary: false,
            shrinkWrap: true,
            slivers: [
              for (final group in groups.entries)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _FrequencyGroup(
                      frequency: group.key,
                      currencyCode: currencyCode,
                      items: group.value,
                      rateTable: rateTable,
                    ),
                  ),
                ),
              if (onShowCurrencyDetails != null)
                SliverToBoxAdapter(
                  child: Center(
                    child: TextButton(
                      onPressed: () => onShowCurrencyDetails(context),
                      child: Text(
                        context.l10n.recurringMonthlyCurrencyBreakdown,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

class _FrequencyGroup extends StatelessWidget {
  const _FrequencyGroup({
    required this.frequency,
    required this.currencyCode,
    required this.items,
    required this.rateTable,
  });

  final String frequency;
  final String currencyCode;
  final List<RecurringSeriesSummary> items;
  final CurrencyRateTable rateTable;

  double? _totalFor(double Function(RecurringSeriesSummary) amountOf) {
    var total = 0.0;
    for (final item in items) {
      final converted = rateTable.tryConvert(
        amountOf(item),
        item.transaction.currency,
        currencyCode,
      );
      if (converted == null) return null;
      total += converted;
    }
    return total;
  }

  String _frequencySuffix(BuildContext context, RecurrenceRule? rule) {
    final l10n = context.l10n;
    final storedInterval = rule?.interval ?? 1;
    final interval = rule?.frequency == 'biweekly'
        ? 2
        : (storedInterval > 0 ? storedInterval : 1);
    final unit = switch (rule?.frequency) {
      'daily' => l10n.recurrenceDaysUnit(interval),
      'weekly' || 'biweekly' => l10n.recurrenceWeeksUnit(interval),
      'monthly' => l10n.recurrenceMonthsUnit(interval),
      'yearly' => l10n.recurrenceYearsUnit(interval),
      _ => null,
    };
    if (unit == null) return '';
    return interval == 1
        ? '/$unit'
        : '/${formatLocalizedNumber(context, interval)} $unit';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final symbol = resolveCurrencySymbol(currencyCode);
    final rule = items.first.transaction.recurrenceRule;
    final suffix = _frequencySuffix(context, rule);
    final cadenceTotal = _totalFor((item) => item.transaction.amount);
    final monthlyTotal = _totalFor(calculateRecurringMonthlyCommittedAmount);
    final usesConversion = items.any(
      (item) => item.transaction.currency.toUpperCase() != currencyCode,
    );
    final cadenceAmount = cadenceTotal == null
        ? '—'
        : '${usesConversion ? '~' : ''}$symbol'
              '${formatLocalizedNumber(context, cadenceTotal)}$suffix';
    final isMonthly =
        rule?.frequency == 'monthly' && (rule?.interval ?? 1) <= 1;
    const shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(12)),
    );

    return AdaptiveExpansionTile(
      key: PageStorageKey(frequency),
      initiallyExpanded: false,
      shape: shape,
      collapsedShape: shape,
      clipBehavior: Clip.antiAlias,
      tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      childrenPadding: EdgeInsets.zero,
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      collapsedBackgroundColor: colors.muted,
      backgroundColor: colors.muted,
      iconColor: colors.mutedForeground,
      collapsedIconColor: colors.mutedForeground,
      title: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 4,
        children: [
          Text(
            frequency,
            style: theme.textTheme.titleMedium?.copyWith(
              color: colors.foreground,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            cadenceAmount,
            style: WidgetTextStyles.roundedNumber(
              theme,
              baseStyle: theme.textTheme.bodyMedium?.copyWith(
                color: colors.foreground,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      children: [
        ColoredBox(
          color: colors.sheetBackground,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final item in items)
                _BreakdownRow(
                  item: item,
                  displayCurrency: currencyCode,
                  frequencySuffix: suffix,
                ),
              if (monthlyTotal != null &&
                  (!isMonthly || monthlyTotal != cadenceTotal))
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
                  child: Text(
                    '~$symbol${formatLocalizedNumber(context, monthlyTotal)}'
                    '${context.l10n.perMonth}',
                    textAlign: TextAlign.end,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.mutedForeground,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _BreakdownRow extends StatelessWidget {
  const _BreakdownRow({
    required this.item,
    required this.displayCurrency,
    required this.frequencySuffix,
  });

  final RecurringSeriesSummary item;
  final String displayCurrency;
  final String frequencySuffix;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final transaction = item.transaction;
    final description = transaction.description?.trim();
    final name = description == null || description.isEmpty
        ? getCategoryTranslation(context, transaction.category)
        : description;
    final currency = transaction.currency.toUpperCase();
    final amount = formatTransactionsAmount(
      context,
      transaction.amount,
      currency,
      useCurrencyCode: currency != displayCurrency,
      decimalDigits: 2,
    );
    final price = '$amount$frequencySuffix';
    final priceStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.mutedForeground,
    );
    final title = Text(
      name,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodyMedium,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Row(
        children: [
          TransactionCategoryAvatar(
            category: transaction.category,
            merchantId: transaction.merchantId,
            merchantDomain: transaction.merchantDomain,
            merchantLogoUrl: transaction.merchantLogoUrl,
            merchantStructuredName: transaction.merchantStructuredName,
            merchantName: transaction.merchant,
            useCustomCategoryStyleOverrides:
                transaction.householdId?.trim().isEmpty ?? true,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                const gap = 12.0;
                final priceWidth = TextPainter.computeMaxIntrinsicWidth(
                  text: TextSpan(
                    text: price,
                    style: DefaultTextStyle.of(context).style.merge(priceStyle),
                  ),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                  locale: Localizations.maybeLocaleOf(context),
                );
                if (priceWidth + gap > constraints.maxWidth / 2) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      title,
                      const SizedBox(height: 3),
                      Text(price, style: priceStyle),
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: title),
                    const SizedBox(width: gap),
                    Text(price, style: priceStyle),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
