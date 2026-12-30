/// Filters that identify one shared-budget row without crossing budget types.
Map<String, String> sharedBudgetIdentityFilters({
  required String householdId,
  required String? budgetType,
  required String? userId,
}) {
  final resolvedType = budgetType ?? 'household';
  if (resolvedType != 'household' && resolvedType != 'personal') {
    throw ArgumentError.value(budgetType, 'budgetType');
  }
  if (householdId.trim().isEmpty) {
    throw ArgumentError.value(householdId, 'householdId');
  }
  if (resolvedType == 'personal' && (userId == null || userId.trim().isEmpty)) {
    throw ArgumentError.value(userId, 'userId');
  }
  return {
    'household_id': householdId,
    'budget_type': resolvedType,
    if (resolvedType == 'personal') 'user_id': userId!,
  };
}
