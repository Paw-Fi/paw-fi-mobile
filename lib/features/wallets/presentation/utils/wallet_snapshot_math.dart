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
    this.walletsWithoutBalance = const <String>{},
    this.hasNetWorth = true,
  });

  final int totalIncomeCents;
  final int totalSpentCents;

  /// Without [hasNetWorth] this adds up only the wallets that have a balance
  /// and must not be shown as the net worth.
  final int netWorthCents;

  /// Each wallet's balance in the wallet's own currency.
  final Map<String, int> walletBalances;

  /// Bank wallets whose balance is not known: the snapshot ends before their
  /// first imported entry. They are missing from [walletBalances].
  final Set<String> walletsWithoutBalance;

  /// False when a wallet that counts toward the net worth has no balance.
  final bool hasNetWorth;
}

/// How a bank wallet's past balances follow from the balance the bank reports
/// today: today's balance without the later entries, back to the first
/// imported one.
///
/// Only the bank's own rows move its balance; rows added by hand and transfers
/// recorded in the app are left out. Rows older than the current link no longer
/// name their bank account (the bank was reconnected), so those all count.
class _BankBalanceHistory {
  const _BankBalanceHistory({
    required this.bankAccountId,
    required this.linkedSince,
    required this.start,
  });

  final String? bankAccountId;

  /// Day of the first row imported by the current link.
  final DateTime? linkedSince;

  /// Day of the first imported entry; null when nothing was imported.
  final DateTime? start;

  bool isKnownAt(DateTime endExclusive) =>
      start != null && start!.isBefore(endExclusive);

  bool countsRow(ExpenseEntry row) =>
      _isImportedBy(row, bankAccountId) ||
      !row.id.startsWith('transfer:') &&
          (linkedSince == null || row.date.isBefore(linkedSince!));
}

bool _isImportedBy(ExpenseEntry row, String? bankAccountId) =>
    bankAccountId != null && row.bankAccountId?.trim() == bankAccountId;

/// The history of every wallet in [wallets] whose balance the bank reports.
Map<String, _BankBalanceHistory> _bankBalanceHistories(
  Iterable<WalletEntity> wallets,
  List<ExpenseEntry> transactions,
) {
  final bankWallets = <String, WalletEntity>{
    for (final wallet in wallets)
      if (wallet.hasProviderBalance) wallet.id: wallet,
  };
  if (bankWallets.isEmpty) return const <String, _BankBalanceHistory>{};
  final linkedSince = <String, DateTime>{};
  for (final row in transactions) {
    final wallet = bankWallets[row.walletId?.trim()];
    if (wallet == null || !_isImportedBy(row, wallet.linkedBankAccountId)) {
      continue;
    }
    final first = linkedSince[wallet.id];
    if (first == null || row.date.isBefore(first)) {
      linkedSince[wallet.id] = row.date;
    }
  }
  return <String, _BankBalanceHistory>{
    for (final wallet in bankWallets.values)
      wallet.id: _BankBalanceHistory(
        bankAccountId: wallet.linkedBankAccountId,
        linkedSince: linkedSince[wallet.id],
        start: wallet.bankHistoryStart ?? linkedSince[wallet.id],
      ),
  };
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

/// Balances at [endExclusive] and the period's totals.
///
/// [transactions] must reach up to today when a wallet's balance comes from the
/// bank: its past balances are worked out backwards from today's.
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
  int convertCents(int amountCents, String? fromCurrency) =>
      _convertCents(amountCents, fromCurrency, targetCurrency, rates);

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

  final bankHistories = _bankBalanceHistories(wallets, transactions);
  final walletBalances = <String, int>{
    for (final wallet in wallets)
      wallet.id: bankHistories.containsKey(wallet.id)
          ? wallet.currentBalanceCents
          : wallet.openingBalanceCents,
  };

  for (final tx in transactions) {
    if (!tx.analyticsIsFinal) continue;
    final resolvedWalletId = resolveTransactionWalletId(
      transaction: tx,
      wallets: wallets,
    );
    if (resolvedWalletId == null ||
        !walletBalances.containsKey(resolvedWalletId)) {
      continue;
    }
    // Opening balances move forward, bank balances back from today.
    final bankHistory = bankHistories[resolvedWalletId];
    final isBeforeEnd = tx.date.isBefore(endExclusive);
    if (bankHistory == null
        ? !isBeforeEnd
        : isBeforeEnd || !bankHistory.countsRow(tx)) {
      continue;
    }

    final amountCents = _convertCents(
      tx.amountCents.abs(),
      tx.currency,
      walletsById[resolvedWalletId]?.currency,
      rates,
    );
    final isIncome = (tx.type ?? 'expense').toLowerCase() == 'income';
    final adds = isIncome == (bankHistory == null);
    final current = walletBalances[resolvedWalletId] ?? 0;
    walletBalances[resolvedWalletId] =
        adds ? current + amountCents : current - amountCents;
  }

  final walletsWithoutBalance = <String>{};
  if (!useAuthoritativeCurrentBalances) {
    for (final MapEntry(key: walletId, value: history)
        in bankHistories.entries) {
      if (history.isKnownAt(endExclusive)) continue;
      walletsWithoutBalance.add(walletId);
      walletBalances.remove(walletId);
    }
  } else {
    for (final transaction in authoritativeBalancePendingTransactions) {
      final walletId = resolveTransactionWalletId(
        transaction: transaction,
        wallets: wallets,
      );
      final wallet = walletsById[walletId];
      if (walletId == null || wallet?.hasProviderBalance != true) continue;
      final amountCents = _convertCents(
        transaction.amountCents.abs(),
        transaction.currency,
        wallet?.currency,
        rates,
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
      netWorthCents +=
          convertCents(entry.value, walletsById[entry.key]?.currency);
    }
  }

  return WalletSnapshot(
    totalIncomeCents: totalIncomeCents,
    totalSpentCents: totalSpentCents,
    netWorthCents: netWorthCents,
    walletBalances: walletBalances,
    walletsWithoutBalance: walletsWithoutBalance,
    hasNetWorth: excludedWalletIds.containsAll(walletsWithoutBalance),
  );
}

/// [amountCents] in [toCurrency], or unchanged when there is nothing to convert
/// to or from.
int _convertCents(
  int amountCents,
  String? fromCurrency,
  String? toCurrency,
  CurrencyRateTable? rates,
) {
  final from = fromCurrency?.trim().toUpperCase() ?? '';
  final to = toCurrency?.trim().toUpperCase() ?? '';
  if (rates == null || from.isEmpty || to.isEmpty || from == to) {
    return amountCents;
  }
  final sign = amountCents < 0 ? -1 : 1;
  final converted = rates.convert(amountCents.abs() / 100.0, from, to);
  return (converted * 100).round() * sign;
}

/// Net worth at each of [endsExclusive], in the order given.
///
/// Each value equals `buildWalletSnapshot(endExclusive: end).netWorthCents`
/// for the same wallets, transactions, currency and rates, or null where that
/// snapshot has no net worth. A snapshot per end reads every transaction once
/// per end; this reads them once in total, which is what a history of many
/// months needs.
List<int?> buildWalletNetWorthSeries({
  required List<WalletEntity> wallets,
  required List<ExpenseEntry> transactions,
  required List<DateTime> endsExclusive,
  String? targetCurrency,
  CurrencyRateTable? rates,
}) {
  if (endsExclusive.isEmpty) return const <int?>[];
  final walletsById = <String, WalletEntity>{
    for (final wallet in wallets) wallet.id: wallet,
  };

  // Positions of the ends in time order; a transaction counts toward the
  // first end after its date and every later one.
  final order = List<int>.generate(endsExclusive.length, (index) => index)
    ..sort((a, b) => endsExclusive[a].compareTo(endsExclusive[b]));
  final changesByWallet = <String, List<int>>{
    for (final wallet in walletsById.values)
      if (!wallet.excludeFromAnalytics)
        wallet.id: List<int>.filled(order.length, 0),
  };
  final bankHistories = _bankBalanceHistories(wallets, transactions);
  // What each bank wallet's rows add up to until today.
  final bankTotals = <String, int>{};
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

    final resolvedWalletId = resolveTransactionWalletId(
      transaction: tx,
      wallets: wallets,
    );
    final changes = changesByWallet[resolvedWalletId];
    if (resolvedWalletId == null || changes == null) continue;
    final bankHistory = bankHistories[resolvedWalletId];
    if (bankHistory == null
        ? low == order.length
        : !bankHistory.countsRow(tx)) {
      continue;
    }
    final amountCents = _convertCents(
      tx.amountCents.abs(),
      tx.currency,
      walletsById[resolvedWalletId]?.currency,
      rates,
    );
    final isIncome = (tx.type ?? 'expense').toLowerCase() == 'income';
    final effectCents = isIncome ? amountCents : -amountCents;
    if (low < order.length) changes[low] += effectCents;
    if (bankHistory != null) {
      bankTotals[resolvedWalletId] =
          (bankTotals[resolvedWalletId] ?? 0) + effectCents;
    }
  }

  final series = List<int?>.filled(endsExclusive.length, 0);
  for (final MapEntry(key: walletId, value: changes)
      in changesByWallet.entries) {
    final wallet = walletsById[walletId]!;
    final bankHistory = bankHistories[walletId];
    var balanceCents = bankHistory == null
        ? wallet.openingBalanceCents
        : wallet.currentBalanceCents - (bankTotals[walletId] ?? 0);
    for (var position = 0; position < order.length; position++) {
      balanceCents += changes[position];
      final index = order[position];
      final sum = series[index];
      if (sum == null) continue;
      series[index] =
          bankHistory != null && !bankHistory.isKnownAt(endsExclusive[index])
              ? null
              : sum +
                  _convertCents(
                    balanceCents,
                    wallet.currency,
                    targetCurrency,
                    rates,
                  );
    }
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
