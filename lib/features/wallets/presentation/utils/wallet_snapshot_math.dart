import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transaction_binding.dart';

class WalletSnapshot {
  const WalletSnapshot({
    required this.totalIncomeCents,
    required this.totalSpentCents,
    required this.netWorthCents,
    required this.walletBalances,
  });

  final int totalIncomeCents;
  final int totalSpentCents;
  final int netWorthCents;
  final Map<String, int> walletBalances;
}

int retargetWalletBalanceForOpeningChange({
  required int previousOpeningBalanceCents,
  required int nextOpeningBalanceCents,
  required int currentBalanceCents,
}) {
  final transactionDeltaCents =
      currentBalanceCents - previousOpeningBalanceCents;
  return nextOpeningBalanceCents + transactionDeltaCents;
}

List<DateTime> buildWalletAvailableMonths({
  required DateTime now,
  required List<ExpenseEntry> transactions,
  int financialMonthStartDay = 1,
}) {
  final currentMonth = financialCycleStartForDate(
    now,
    startDay: financialMonthStartDay,
  );
  if (transactions.isEmpty) {
    return <DateTime>[currentMonth];
  }

  var earliest = currentMonth;
  for (final tx in transactions) {
    final txMonth = financialCycleStartForDate(
      tx.date,
      startDay: financialMonthStartDay,
    );
    if (txMonth.isBefore(earliest)) {
      earliest = txMonth;
    }
  }

  final months = <DateTime>[];
  var cursor = currentMonth;
  while (!cursor.isBefore(earliest)) {
    months.add(cursor);
    cursor = previousFinancialCycleStart(
      cursor,
      startDay: financialMonthStartDay,
    );
  }
  return months;
}

List<ExpenseEntry> filterWalletTransactions({
  required List<ExpenseEntry> allExpenses,
  required HouseholdScope scope,
  required String selectedCurrency,
  List<String>? selectedCurrencies,
}) {
  final currencySet = selectedCurrencies
      ?.map((currency) => currency.trim().toUpperCase())
      .where((currency) => currency.isNotEmpty)
      .toSet();
  return allExpenses.where((expense) {
    return _isInActiveScope(expense, scope) &&
        !expense.isRecurring &&
        (currencySet != null && currencySet.isNotEmpty
            ? _isInSelectedCurrencies(expense, currencySet)
            : _isInSelectedCurrency(expense, selectedCurrency));
  }).toList(growable: false);
}

WalletSnapshot buildWalletSnapshot({
  required List<WalletEntity> wallets,
  required List<ExpenseEntry> transactions,
  required DateTime endExclusive,
  DateTime? periodStart,
  DateTime? periodEndExclusive,
  String? targetCurrency,
  CurrencyRateTable? rates,
  bool useAuthoritativeCurrentBalances = false,
  List<ExpenseEntry> authoritativeBalancePendingTransactions = const [],
}) {
  final convertCents = _centsConverter(targetCurrency, rates);

  final balanceTransactions = transactions.where((expense) {
    return expense.analyticsIsFinal && expense.date.isBefore(endExclusive);
  }).toList(growable: false);
  final totalPeriodStart = periodStart;
  final totalPeriodEndExclusive = periodEndExclusive ?? endExclusive;
  final periodTransactions = balanceTransactions.where((expense) {
    if (totalPeriodStart != null && expense.date.isBefore(totalPeriodStart)) {
      return false;
    }
    return expense.date.isBefore(totalPeriodEndExclusive);
  }).toList(growable: false);
  final walletsById = <String, WalletEntity>{
    for (final wallet in wallets) wallet.id: wallet,
  };
  final excludedWalletIds = wallets
      .where((wallet) => wallet.excludeFromAnalytics)
      .map((wallet) => wallet.id)
      .toSet();

  var totalIncomeCents = 0;
  var totalSpentCents = 0;
  for (final expense in periodTransactions) {
    final resolvedWalletId = resolveTransactionWalletId(
      transaction: expense,
      wallets: wallets,
    );
    if (resolvedWalletId != null &&
        excludedWalletIds.contains(resolvedWalletId)) {
      continue;
    }
    final sourceCurrency =
        expense.currency ?? walletsById[resolvedWalletId]?.currency;
    final convertedAmountCents = convertCents(
      expense.amountCents.abs(),
      sourceCurrency,
    );
    if (expense.countsTowardIncome) {
      totalIncomeCents += convertedAmountCents;
    } else if (expense.effectiveSpendingMultiplier != 0) {
      totalSpentCents +=
          convertedAmountCents * expense.effectiveSpendingMultiplier;
    }
  }

  final walletBalances = <String, int>{
    for (final wallet in wallets)
      wallet.id: convertCents(wallet.openingBalanceCents, wallet.currency),
  };

  for (final tx in balanceTransactions) {
    final resolvedWalletId = resolveTransactionWalletId(
      transaction: tx,
      wallets: wallets,
    );
    if (resolvedWalletId == null ||
        !walletBalances.containsKey(resolvedWalletId)) {
      continue;
    }

    final sourceCurrency =
        tx.currency ?? walletsById[resolvedWalletId]?.currency;
    final amountCents = convertCents(tx.amountCents.abs(), sourceCurrency);
    final isIncome = (tx.type ?? 'expense').toLowerCase() == 'income';
    final current = walletBalances[resolvedWalletId] ?? 0;
    walletBalances[resolvedWalletId] =
        isIncome ? current + amountCents : current - amountCents;
  }

  if (useAuthoritativeCurrentBalances) {
    for (final wallet in wallets) {
      if (!wallet.hasProviderBalance) continue;
      walletBalances[wallet.id] = convertCents(
        wallet.currentBalanceCents,
        wallet.currency,
      );
    }
    for (final transaction in authoritativeBalancePendingTransactions) {
      final walletId = resolveTransactionWalletId(
        transaction: transaction,
        wallets: wallets,
      );
      final wallet = walletsById[walletId];
      if (walletId == null || wallet?.hasProviderBalance != true) continue;
      final amountCents = convertCents(
        transaction.amountCents.abs(),
        transaction.currency ?? wallet?.currency,
      );
      final current = walletBalances[walletId] ?? 0;
      final isIncome =
          (transaction.type ?? 'expense').toLowerCase() == 'income';
      walletBalances[walletId] =
          isIncome ? current + amountCents : current - amountCents;
    }
  }

  var netWorthCents = 0;
  for (final entry in walletBalances.entries) {
    if (!excludedWalletIds.contains(entry.key)) {
      netWorthCents += entry.value;
    }
  }

  return WalletSnapshot(
    totalIncomeCents: totalIncomeCents,
    totalSpentCents: totalSpentCents,
    netWorthCents: netWorthCents,
    walletBalances: walletBalances,
  );
}

/// Converts an amount in cents into [targetCurrency], one amount at a time, or
/// returns it unchanged when there is nothing to convert to or from.
int Function(int amountCents, String? fromCurrency) _centsConverter(
  String? targetCurrency,
  CurrencyRateTable? rates,
) {
  final normalizedTargetCurrency = targetCurrency?.trim().toUpperCase();
  final rateTable = rates;
  final shouldConvert = normalizedTargetCurrency != null &&
      normalizedTargetCurrency.isNotEmpty &&
      rateTable != null;
  return (int amountCents, String? fromCurrency) {
    if (!shouldConvert) {
      return amountCents;
    }
    final normalizedFromCurrency = fromCurrency?.trim().toUpperCase();
    if (normalizedFromCurrency == null || normalizedFromCurrency.isEmpty) {
      return amountCents;
    }
    final sign = amountCents < 0 ? -1 : 1;
    final converted = rateTable.convert(
      amountCents.abs() / 100.0,
      normalizedFromCurrency,
      normalizedTargetCurrency,
    );
    return (converted * 100).round() * sign;
  };
}

/// Net worth at each of [endsExclusive], in the order given.
///
/// Each value equals `buildWalletSnapshot(endExclusive: end).netWorthCents`
/// for the same wallets, transactions, currency and rates. A snapshot per end
/// reads every transaction once per end; this reads them once in total, which
/// is what a history of many months needs.
List<int> buildWalletNetWorthSeries({
  required List<WalletEntity> wallets,
  required List<ExpenseEntry> transactions,
  required List<DateTime> endsExclusive,
  String? targetCurrency,
  CurrencyRateTable? rates,
}) {
  if (endsExclusive.isEmpty) return const <int>[];
  final convertCents = _centsConverter(targetCurrency, rates);
  final walletsById = <String, WalletEntity>{
    for (final wallet in wallets) wallet.id: wallet,
  };
  var openingCents = 0;
  for (final wallet in walletsById.values) {
    if (!wallet.excludeFromAnalytics) {
      openingCents += convertCents(wallet.openingBalanceCents, wallet.currency);
    }
  }

  // Positions of the ends in time order; a transaction counts toward the
  // first end after its date and every later one.
  final order = List<int>.generate(endsExclusive.length, (index) => index)
    ..sort((a, b) => endsExclusive[a].compareTo(endsExclusive[b]));
  final changes = List<int>.filled(order.length, 0);
  for (final tx in transactions) {
    if (!tx.analyticsIsFinal) continue;
    var low = 0;
    var high = order.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (tx.date.isBefore(endsExclusive[order[middle]])) {
        high = middle;
      } else {
        low = middle + 1;
      }
    }
    if (low == order.length) continue;

    final resolvedWalletId = resolveTransactionWalletId(
      transaction: tx,
      wallets: wallets,
    );
    final wallet = walletsById[resolvedWalletId];
    if (wallet == null || wallet.excludeFromAnalytics) continue;
    final amountCents = convertCents(
      tx.amountCents.abs(),
      tx.currency ?? wallet.currency,
    );
    final isIncome = (tx.type ?? 'expense').toLowerCase() == 'income';
    changes[low] += isIncome ? amountCents : -amountCents;
  }

  final series = List<int>.filled(endsExclusive.length, 0);
  var netWorthCents = openingCents;
  for (var position = 0; position < order.length; position++) {
    netWorthCents += changes[position];
    series[order[position]] = netWorthCents;
  }
  return series;
}

bool _isInSelectedCurrency(ExpenseEntry expense, String currencyCode) {
  final normalized = expense.currency?.trim().toUpperCase();
  return normalized == currencyCode;
}

bool _isInSelectedCurrencies(ExpenseEntry expense, Set<String> currencies) {
  final normalized = expense.currency?.trim().toUpperCase();
  return normalized == null ||
      normalized.isEmpty ||
      currencies.contains(normalized);
}

bool _isInActiveScope(ExpenseEntry expense, HouseholdScope scope) {
  final householdId = expense.householdId;
  switch (scope.activeAccountType) {
    case ActiveWalletType.personal:
      return householdId == null || householdId.isEmpty;
    case ActiveWalletType.portfolio:
      final selected = scope.activeAccountHouseholdId;
      return selected != null && selected.isNotEmpty && householdId == selected;
    case ActiveWalletType.household:
      final selected = scope.selectedHouseholdId;
      return selected != null && selected.isNotEmpty && householdId == selected;
  }
}
