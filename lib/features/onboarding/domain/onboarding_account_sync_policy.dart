bool hasMeaningfulOnboardingData({
  required bool hasExpenses,
  required bool hasBudgetAmounts,
  required bool hasBudgetEnvelopes,
  required bool hasHouseholdMembership,
}) {
  return hasExpenses ||
      hasBudgetAmounts ||
      hasBudgetEnvelopes ||
      hasHouseholdMembership;
}

/// Onboarding never deletes or overwrites a plan, also while its own sync is
/// incomplete: Pockets carry into later months and can hold explicitly
/// chosen expenses, so a month that already has Pockets keeps them.
bool shouldCreateStarterBudget({required bool hasExistingBudgetPockets}) {
  return !hasExistingBudgetPockets;
}
