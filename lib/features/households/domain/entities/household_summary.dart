/// Member contribution entity
class MemberContribution {
  final String userId;
  final int totalSpentCents;
  final int transactionCount;
  final int splitCount;
  final int balanceCents; // Positive = owed to them, Negative = they owe
  final String? userEmail;
  final String? userName;

  const MemberContribution({
    required this.userId,
    required this.totalSpentCents,
    required this.transactionCount,
    required this.splitCount,
    required this.balanceCents,
    this.userEmail,
    this.userName,
  });
}

/// Category breakdown entity
class CategoryBreakdown {
  final String category;
  final int amountCents;
  final double percentage;
  final int transactionCount;

  const CategoryBreakdown({
    required this.category,
    required this.amountCents,
    required this.percentage,
    required this.transactionCount,
  });
}

/// Budget status entity
class BudgetStatus {
  final String budgetId;
  final String name;
  final String currency;
  final String period;
  final int amountCents;
  final int spentCents;
  final int remainingCents;
  final double percentageUsed;
  final bool isOverBudget;
  final bool isAtWarnThreshold;
  final bool isAtAlertThreshold;

  const BudgetStatus({
    required this.budgetId,
    required this.name,
    required this.currency,
    required this.period,
    required this.amountCents,
    required this.spentCents,
    required this.remainingCents,
    required this.percentageUsed,
    required this.isOverBudget,
    required this.isAtWarnThreshold,
    required this.isAtAlertThreshold,
  });
}

/// Date period for summary
class DatePeriod {
  final String startDate;
  final String endDate;

  const DatePeriod({
    required this.startDate,
    required this.endDate,
  });
}

/// Totals for household summary
class Totals {
  final int totalExpensesCents;
  final int totalIncomeCents;
  final int netCents;
  final int transactionCount;
  final int splitCount;

  const Totals({
    required this.totalExpensesCents,
    required this.totalIncomeCents,
    required this.netCents,
    required this.transactionCount,
    required this.splitCount,
  });
}

/// Household summary entity
class HouseholdSummary {
  final String householdId;
  final String currency;
  final DatePeriod period;
  final Totals totals;
  final List<MemberContribution> memberContributions;
  final List<CategoryBreakdown> categoryBreakdown;
  final List<BudgetStatus> budgets;
  final Map<String, int> balances; // userId -> balance in cents

  const HouseholdSummary({
    required this.householdId,
    required this.currency,
    required this.period,
    required this.totals,
    required this.memberContributions,
    required this.categoryBreakdown,
    required this.budgets,
    required this.balances,
  });
}
