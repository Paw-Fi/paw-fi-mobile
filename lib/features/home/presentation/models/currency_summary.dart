/// Represents a summary of expenses/income and budgets for a specific currency
class CurrencySummary {
  final String currencyCode; // e.g., USD, EUR, GBP
  final double totalExpenses;
  final double totalIncome;
  final double totalBudget;
  final int transactionCount;

  const CurrencySummary({
    required this.currencyCode,
    required this.totalExpenses,
    required this.totalIncome,
    required this.totalBudget,
    required this.transactionCount,
  });
}
