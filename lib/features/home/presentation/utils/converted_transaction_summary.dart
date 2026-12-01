import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';

TransactionsFeedSummary summarizeTransactionsInCurrency(
  List<ExpenseEntry> entries, {
  required String targetCurrency,
  required CurrencyRateTable rates,
  String intervalGranularity = 'yearly',
  bool roundEachRow = true,
}) {
  final summaryEntries = entries
      .where((entry) => !_isWalletTransferFeedEntry(entry))
      .toList(growable: false);
  if (summaryEntries.isEmpty) return const TransactionsFeedSummary.empty();

  final normalizedTarget = targetCurrency.trim().toUpperCase();
  final currencies = <String>{};
  final categoryTotals = <String, TransactionsFeedCategorySummary>{};
  final yearlyTotals = <DateTime, double>{};
  final periodTotals = <DateTime, double>{};
  final currencyTypeTotalsMap = <String, TransactionsFeedCurrencyTypeTotal>{};
  var expenseTotal = 0.0;
  var incomeTotal = 0.0;

  for (final entry in summaryEntries) {
    final sourceCurrency =
        (entry.currency?.trim().toUpperCase().isNotEmpty == true)
            ? entry.currency!.trim().toUpperCase()
            : normalizedTarget;
    currencies.add(sourceCurrency);

    // Aggregate the same monetary units the UI can display: convert and round
    // each native row to target-currency cents before adding it to any total.
    final convertedAbsolute = roundEachRow
        ? convertAmountCentsToCurrency(
              entry.amountCents.abs(),
              fromCurrency: sourceCurrency,
              targetCurrency: normalizedTarget,
              rates: rates,
            ).abs() /
            100.0
        : rates.convert(entry.amount.abs(), sourceCurrency, normalizedTarget);
    final spendingEffect =
        convertedAbsolute * entry.effectiveSpendingMultiplier;

    final currentTypeTotal = currencyTypeTotalsMap[sourceCurrency] ??
        TransactionsFeedCurrencyTypeTotal(
          currency: sourceCurrency,
          expenseTotal: 0,
          incomeTotal: 0,
          transactionCount: 0,
        );

    if (entry.countsTowardIncome) {
      incomeTotal += convertedAbsolute;
      currencyTypeTotalsMap[sourceCurrency] = TransactionsFeedCurrencyTypeTotal(
        currency: sourceCurrency,
        expenseTotal: currentTypeTotal.expenseTotal,
        incomeTotal: currentTypeTotal.incomeTotal + entry.amount.abs(),
        transactionCount: currentTypeTotal.transactionCount + 1,
      );
      continue;
    }

    if (entry.effectiveSpendingMultiplier == 0) {
      currencyTypeTotalsMap[sourceCurrency] = TransactionsFeedCurrencyTypeTotal(
        currency: sourceCurrency,
        expenseTotal: currentTypeTotal.expenseTotal,
        incomeTotal: currentTypeTotal.incomeTotal,
        transactionCount: currentTypeTotal.transactionCount + 1,
      );
      continue;
    }

    expenseTotal += spendingEffect;
    currencyTypeTotalsMap[sourceCurrency] = TransactionsFeedCurrencyTypeTotal(
      currency: sourceCurrency,
      expenseTotal: currentTypeTotal.expenseTotal + entry.spendingEffect,
      incomeTotal: currentTypeTotal.incomeTotal,
      transactionCount: currentTypeTotal.transactionCount + 1,
    );

    final category = canonicalizeCategoryKey(entry.category);
    final current = categoryTotals[category] ??
        TransactionsFeedCategorySummary(
          category: category,
          amount: 0,
          transactionCount: 0,
        );
    categoryTotals[category] = current.copyWith(
      amount: current.amount + spendingEffect,
      transactionCount: current.transactionCount + 1,
    );

    final yearlyBucket = DateTime(entry.date.year);
    yearlyTotals[yearlyBucket] =
        (yearlyTotals[yearlyBucket] ?? 0) + spendingEffect;
    final periodBucket = _periodBucket(entry.date, intervalGranularity);
    periodTotals[periodBucket] =
        (periodTotals[periodBucket] ?? 0) + spendingEffect;
  }

  return TransactionsFeedSummary(
    transactionCount: summaryEntries.length,
    expenseTotal: expenseTotal,
    incomeTotal: incomeTotal,
    hasMultipleCurrencies: currencies.length > 1,
    categorySummaries: categoryTotals.values.toList()
      ..sort((left, right) => right.amount.compareTo(left.amount)),
    yearlyPeriodTotals: yearlyTotals,
    periodTotals: periodTotals,
    currencyTypeTotals: currencyTypeTotalsMap.values.toList(),
  );
}

bool _isWalletTransferFeedEntry(ExpenseEntry entry) =>
    entry.id.startsWith('transfer:');

TransactionsFeedSummary? summarizeTransactionRollupsInCurrency(
  TransactionsFeedSummary summary, {
  required String targetCurrency,
  required CurrencyRateTable rates,
  bool skipUnavailableRates = false,
}) {
  if (summary.currencyTypeTotals.isEmpty) {
    return null;
  }

  final normalizedTarget = targetCurrency.trim().toUpperCase();
  final categoryTotals = <String, TransactionsFeedCategorySummary>{};
  final yearlyTotals = <DateTime, double>{};
  final periodTotals = <DateTime, double>{};
  var expenseTotal = 0.0;
  var incomeTotal = 0.0;
  double convert(double amount, String currency) => skipUnavailableRates
      ? rates.tryConvert(amount, currency, normalizedTarget) ?? 0
      : rates.convert(amount, currency, normalizedTarget);

  for (final total in summary.currencyTypeTotals) {
    expenseTotal += convert(total.expenseTotal, total.currency);
    incomeTotal += convert(total.incomeTotal, total.currency);
  }

  for (final category in summary.currencyCategorySummaries) {
    final converted = convert(category.amount, category.currency);
    final current = categoryTotals[category.category] ??
        TransactionsFeedCategorySummary(
          category: category.category,
          amount: 0,
          transactionCount: 0,
        );
    categoryTotals[category.category] = current.copyWith(
      amount: current.amount + converted,
      transactionCount: current.transactionCount + category.transactionCount,
    );
  }

  for (final bucket in summary.currencyYearlyPeriodTotals) {
    yearlyTotals[bucket.bucketStart] = (yearlyTotals[bucket.bucketStart] ?? 0) +
        convert(bucket.amount, bucket.currency);
  }

  final sourcePeriodTotals = summary.currencyPeriodTotals.isEmpty
      ? summary.currencyYearlyPeriodTotals
      : summary.currencyPeriodTotals;
  for (final bucket in sourcePeriodTotals) {
    periodTotals[bucket.bucketStart] = (periodTotals[bucket.bucketStart] ?? 0) +
        convert(bucket.amount, bucket.currency);
  }

  return TransactionsFeedSummary(
    transactionCount: summary.transactionCount,
    expenseTotal: expenseTotal,
    incomeTotal: incomeTotal,
    hasMultipleCurrencies: summary.hasMultipleCurrencies,
    categorySummaries: categoryTotals.values.toList(growable: false)
      ..sort((left, right) => right.amount.compareTo(left.amount)),
    yearlyPeriodTotals: yearlyTotals,
    periodTotals: periodTotals,
    currencyCategorySummaries: summary.currencyCategorySummaries,
    currencyYearlyPeriodTotals: summary.currencyYearlyPeriodTotals,
    currencyPeriodTotals: summary.currencyPeriodTotals,
    currencyTypeTotals: summary.currencyTypeTotals,
  );
}

TransactionsFeedSummary addConvertedExpensesToSummary(
  TransactionsFeedSummary summary,
  List<ExpenseEntry> entries, {
  required String targetCurrency,
  required CurrencyRateTable rates,
  String intervalGranularity = 'yearly',
  bool roundEachRow = true,
}) {
  if (entries.isEmpty) {
    return summary;
  }

  return combineTransactionSummaries(
    summary,
    summarizeTransactionsInCurrency(
      entries,
      targetCurrency: targetCurrency,
      rates: rates,
      intervalGranularity: intervalGranularity,
      roundEachRow: roundEachRow,
    ),
  );
}

TransactionsFeedSummary addProjectedTransactionsToSummary(
  TransactionsFeedSummary summary,
  List<ExpenseEntry> projectedEntries, {
  String? targetCurrency,
  CurrencyRateTable? rates,
  String intervalGranularity = 'yearly',
  bool roundEachRow = true,
}) {
  if (targetCurrency == null) {
    return summary.addingExpenses(projectedEntries);
  }
  if (rates == null) {
    throw ArgumentError.notNull('rates');
  }

  return addConvertedExpensesToSummary(
    summary,
    projectedEntries,
    targetCurrency: targetCurrency,
    rates: rates,
    intervalGranularity: intervalGranularity,
    roundEachRow: roundEachRow,
  );
}

TransactionsFeedSummary combineTransactionSummaries(
  TransactionsFeedSummary base,
  TransactionsFeedSummary extra,
) {
  if (extra.transactionCount == 0) {
    return base;
  }
  if (base.transactionCount == 0 &&
      base.expenseTotal == 0 &&
      base.incomeTotal == 0 &&
      base.categorySummaries.isEmpty &&
      base.yearlyPeriodTotals.isEmpty &&
      base.periodTotals.isEmpty) {
    return extra;
  }

  final categoryTotals = <String, TransactionsFeedCategorySummary>{};
  for (final summary in [
    ...base.categorySummaries,
    ...extra.categorySummaries
  ]) {
    final category = canonicalizeCategoryKey(summary.category);
    final current = categoryTotals[category] ??
        TransactionsFeedCategorySummary(
          category: category,
          amount: 0,
          transactionCount: 0,
        );
    categoryTotals[category] = current.copyWith(
      amount: current.amount + summary.amount,
      transactionCount: current.transactionCount + summary.transactionCount,
    );
  }

  final currencyTypeTotalsMap = <String, TransactionsFeedCurrencyTypeTotal>{};
  for (final summary in [
    ...base.currencyTypeTotals,
    ...extra.currencyTypeTotals,
  ]) {
    final current = currencyTypeTotalsMap[summary.currency] ??
        TransactionsFeedCurrencyTypeTotal(
          currency: summary.currency,
          expenseTotal: 0,
          incomeTotal: 0,
          transactionCount: 0,
        );
    currencyTypeTotalsMap[summary.currency] = TransactionsFeedCurrencyTypeTotal(
      currency: summary.currency,
      expenseTotal: current.expenseTotal + summary.expenseTotal,
      incomeTotal: current.incomeTotal + summary.incomeTotal,
      transactionCount: current.transactionCount + summary.transactionCount,
    );
  }

  return TransactionsFeedSummary(
    transactionCount: base.transactionCount + extra.transactionCount,
    expenseTotal: base.expenseTotal + extra.expenseTotal,
    incomeTotal: base.incomeTotal + extra.incomeTotal,
    hasMultipleCurrencies: base.hasMultipleCurrencies ||
        extra.hasMultipleCurrencies ||
        currencyTypeTotalsMap.length > 1,
    categorySummaries: categoryTotals.values.toList(growable: false)
      ..sort((left, right) => right.amount.compareTo(left.amount)),
    yearlyPeriodTotals: _combinePeriodTotals(
      base.yearlyPeriodTotals,
      extra.yearlyPeriodTotals,
    ),
    periodTotals: _combinePeriodTotals(
      base.periodTotals,
      extra.periodTotals,
    ),
    currencyCategorySummaries: base.currencyCategorySummaries,
    currencyYearlyPeriodTotals: base.currencyYearlyPeriodTotals,
    currencyPeriodTotals: base.currencyPeriodTotals,
    currencyTypeTotals: currencyTypeTotalsMap.values.toList(),
  );
}

Map<DateTime, double> _combinePeriodTotals(
  Map<DateTime, double> base,
  Map<DateTime, double> extra,
) {
  final combined = Map<DateTime, double>.from(base);
  for (final entry in extra.entries) {
    combined[entry.key] = (combined[entry.key] ?? 0) + entry.value;
  }
  return combined;
}

List<ExpenseEntry> convertTransactionsToCurrency(
  List<ExpenseEntry> entries, {
  required String targetCurrency,
  required CurrencyRateTable rates,
}) {
  final normalizedTarget = targetCurrency.trim().toUpperCase();
  return entries.map((entry) {
    final sourceCurrency =
        (entry.currency?.trim().toUpperCase().isNotEmpty == true)
            ? entry.currency!.trim().toUpperCase()
            : normalizedTarget;
    return entry.copyWith(
      amountCents: convertAmountCentsToCurrency(
        entry.amountCents,
        fromCurrency: sourceCurrency,
        targetCurrency: normalizedTarget,
        rates: rates,
      ),
      currency: normalizedTarget,
    );
  }).toList(growable: false);
}

int convertAmountCentsToCurrency(
  int amountCents, {
  required String fromCurrency,
  required String targetCurrency,
  required CurrencyRateTable rates,
}) {
  final sign = amountCents < 0 ? -1 : 1;
  final converted = rates.convert(
    amountCents.abs() / 100.0,
    fromCurrency,
    targetCurrency,
  );
  return (converted * 100).round() * sign;
}

DateTime _periodBucket(DateTime date, String intervalGranularity) {
  switch (intervalGranularity.trim().toLowerCase()) {
    case 'daily':
      return DateTime(date.year, date.month, date.day);
    case 'weekly':
      return DateTime(date.year, date.month, date.day).subtract(Duration(
          days: DateTime(date.year, date.month, date.day).weekday - 1));
    case 'monthly':
      return DateTime(date.year, date.month);
    case 'yearly':
    default:
      return DateTime(date.year);
  }
}
