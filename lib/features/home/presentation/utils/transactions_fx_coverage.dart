import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';

/// Tracks unavailable metrics independently; a missing income quote must not
/// hide complete spending, and a zero net may still have non-zero chart data.
class TransactionsFxCoverage {
  TransactionsFxCoverage(this.rates, this.target);

  final CurrencyRateTable rates;
  final String target;
  bool incomeUnavailable = false;
  bool spendingUnavailable = false;
  bool chartUnavailable = false;
  bool incomeUsesFx = false;
  bool spendingUsesFx = false;

  bool _usesFx(double amount, String? currency) =>
      amount != 0 && currency?.trim().toUpperCase() != target;

  void checkRollups(TransactionsFeedSummary summary) {
    bool missing(double amount, String code) =>
        rates.tryConvert(amount, code, target) == null;
    for (final row in summary.currencyTypeTotals) {
      incomeUsesFx |= _usesFx(row.incomeTotal, row.currency);
      spendingUsesFx |= _usesFx(row.expenseTotal, row.currency);
      incomeUnavailable |= missing(row.incomeTotal, row.currency);
      spendingUnavailable |= missing(row.expenseTotal, row.currency);
    }
    chartUnavailable |= spendingUnavailable ||
        summary.currencyCategorySummaries
            .any((r) => missing(r.amount, r.currency)) ||
        summary.currencyYearlyPeriodTotals
            .any((r) => missing(r.amount, r.currency)) ||
        summary.currencyPeriodTotals.any((r) => missing(r.amount, r.currency));
  }

  /// Keep only rows safe for the shared converter. A rejected row belonging
  /// to a metric invalidates that metric instead of publishing a partial sum.
  List<ExpenseEntry> convertibleRows(Iterable<ExpenseEntry> entries) {
    return entries.where((entry) {
      if (entry.id.startsWith('transfer:')) return false;
      final income = entry.countsTowardIncome;
      if (!income && entry.spendingEffect == 0) return false;
      if (income) {
        incomeUsesFx |= _usesFx(entry.amount, entry.currency);
      } else {
        spendingUsesFx |= _usesFx(entry.amount, entry.currency);
      }
      final converted =
          rates.tryConvert(entry.amount.abs(), entry.currency, target);
      if (converted != null && (converted * 100).isFinite) return true;
      if (income) {
        incomeUnavailable = true;
      } else {
        spendingUnavailable = chartUnavailable = true;
      }
      return false;
    }).toList(growable: false);
  }
}

double? convertedTransactionDayNet(
  Iterable<ExpenseEntry> entries,
  CurrencyRateTable rates,
  String target,
) {
  var total = 0.0;
  for (final entry in entries) {
    if (entry.id.startsWith('transfer:')) continue;
    final effect =
        entry.countsTowardIncome ? 1 : -entry.effectiveSpendingMultiplier;
    if (effect == 0) continue;
    final converted =
        rates.tryConvert(entry.amount.abs(), entry.currency, target);
    if (converted == null || !(converted * 100).isFinite) return null;
    total += converted * effect;
  }
  return total;
}
