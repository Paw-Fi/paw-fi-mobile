import 'package:moneko/features/households/domain/entities/shared_budget.dart';

/// Member contribution entity
class MemberContribution {
  final String userId;
  final int totalSpentCents;
  final int transactionCount;
  final String? userEmail;
  final String? userName;

  const MemberContribution({
    required this.userId,
    required this.totalSpentCents,
    required this.transactionCount,
    this.userEmail,
    this.userName,
  });
}

/// Budget status entity
class BudgetStatus {
  final String name;

  /// What [spentCents] covers: the budget's own day, week, month or year.
  final BudgetPeriod period;
  final int amountCents;
  final int spentCents;
  final int remainingCents;
  final bool isOverBudget;

  const BudgetStatus({
    required this.name,
    required this.period,
    required this.amountCents,
    required this.spentCents,
    required this.remainingCents,
    required this.isOverBudget,
  });
}

/// Totals for household summary
class Totals {
  final int totalExpensesCents;
  final int transactionCount;

  const Totals({
    required this.totalExpensesCents,
    required this.transactionCount,
  });
}

/// Household summary entity
class HouseholdSummary {
  final String currency;
  final Totals totals;
  final List<MemberContribution> memberContributions;
  final List<BudgetStatus> budgets;

  const HouseholdSummary({
    required this.currency,
    required this.totals,
    required this.memberContributions,
    required this.budgets,
  });
}
