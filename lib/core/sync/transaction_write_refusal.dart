/// Final refusals of a Space transaction edit or delete. The server never
/// accepts the same request later, so the queued write is cancelled at once,
/// the row is restored and the user is told why.
const settledExpenseLockedCode = 'SETTLED_EXPENSE_LOCKED';
const spaceRoleRequiredCode = 'SPACE_ROLE_REQUIRED';

const _refusingFunctions = {
  'update-expense',
  'delete-expense',
  'update-transactions-batch',
};

/// The refusal code when [functionName] answered [status] with [code] because
/// the expense is settled or the user may not change another member's
/// expense; otherwise null.
String? transactionWriteRefusalCode(
  String? functionName,
  int status,
  String? code,
) {
  if (!_refusingFunctions.contains(functionName)) return null;
  if (code == settledExpenseLockedCode &&
      functionName == 'delete-expense' &&
      status == 422) {
    return settledExpenseLockedCode;
  }
  if (code == spaceRoleRequiredCode && status == 403) {
    return spaceRoleRequiredCode;
  }
  return null;
}

bool isTransactionWriteRefusalCode(String? code) =>
    code == settledExpenseLockedCode || code == spaceRoleRequiredCode;
