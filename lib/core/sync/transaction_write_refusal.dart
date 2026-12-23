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

/// Another member's Shared-Space recurring series (owner decision
/// 2026-12-22): only its creator, the Space owner or a Space admin deletes,
/// stops or replaces it or sets a new future amount while recording a
/// payment.
const _recurringSeriesFunctions = {
  'delete-recurring-template',
  'recurring-lifecycle',
  'confirm-recurring-occurrence',
  'update-recurring-occurrence',
  'save-recurring-occurrence-override',
};

/// The same refusal as answered by the occurrence and lifecycle endpoints:
/// installed apps treat only OCCURRENCE_ codes as final for those durable
/// writes.
const occurrenceSpaceRoleRequiredCode = 'OCCURRENCE_SPACE_ROLE_REQUIRED';

/// A new future amount on a split Space series whose shared split the series
/// editor would not re-split either (a settled line, a payer who left the
/// Space): final (400), nothing was recorded.
const recurringSharedSplitReviewCode =
    'OCCURRENCE_SHARED_SPLIT_REVIEW_REQUIRED';

/// The edit chose a wallet that is archived: 400 `VALIDATION_ERROR` with this
/// as its `reason`. A transaction already in one keeps it through every edit.
const walletUnavailableCode = 'WALLET_UNAVAILABLE';

/// Client-side code: [spaceRoleRequiredCode] or
/// [occurrenceSpaceRoleRequiredCode] answered for a recurring series, so the
/// app explains it with the recurring copy.
const recurringSpaceRoleRequiredCode = 'RECURRING_SPACE_ROLE_REQUIRED';

/// The refusal code when [functionName] answered [status] with [code] because
/// the expense is settled, the user may not change another member's expense
/// or ([reason]) the chosen wallet is archived; otherwise null.
String? transactionWriteRefusalCode(
  String? functionName,
  int status,
  String? code, {
  String? reason,
}) {
  if (_recurringSeriesFunctions.contains(functionName)) {
    if (code == recurringSharedSplitReviewCode && status == 400) {
      return recurringSharedSplitReviewCode;
    }
    return (code == spaceRoleRequiredCode ||
                code == occurrenceSpaceRoleRequiredCode) &&
            status == 403
        ? recurringSpaceRoleRequiredCode
        : null;
  }
  if (!_refusingFunctions.contains(functionName)) return null;
  if (code == settledExpenseLockedCode &&
      functionName == 'delete-expense' &&
      status == 422) {
    return settledExpenseLockedCode;
  }
  if (code == spaceRoleRequiredCode && status == 403) {
    return spaceRoleRequiredCode;
  }
  if (reason == walletUnavailableCode && status == 400) {
    return walletUnavailableCode;
  }
  return null;
}

bool isTransactionWriteRefusalCode(String? code) =>
    code == settledExpenseLockedCode ||
    code == spaceRoleRequiredCode ||
    code == walletUnavailableCode ||
    code == recurringSpaceRoleRequiredCode ||
    code == recurringSharedSplitReviewCode;

/// An edit or undo of a recurring payment the server no longer has: deleted,
/// or undone, on another device or before the change was sent. Final (400);
/// the local copy is dropped, never restored.
const occurrenceNotConfirmedCode = 'OCCURRENCE_NOT_CONFIRMED';

/// A recurring series with due or recorded occurrences cannot be deleted; it
/// is stopped instead. The server answers 403 with this code
/// (delete-recurring-template, delete-expense): a rule, not a permission.
const recurringHasHistoryCode = 'RECURRING_HAS_HISTORY';

/// A queued keyed save was refused because the user no longer belongs to the
/// Shared Space it names (save-expense 403 UNAUTHORIZED, nothing stored). A
/// client-side code: the draft is held for the user to save it to Personal
/// or discard it, never deleted and never filed as Personal on its own.
const spaceAccessRevokedCode = 'SPACE_ACCESS_REVOKED';

/// Whether a refused keyed save named a Shared Space the caller may not use.
bool isSpaceAccessSaveRefusal(
  int status,
  String? code,
  Map<String, dynamic> requestBody,
) {
  final householdId = requestBody['householdId'];
  return status == 403 &&
      code == 'UNAUTHORIZED' &&
      householdId is String &&
      householdId.trim().isNotEmpty;
}

/// A keyed save that WAS stored, in a Space the user has left since (403; its
/// reply was lost before they left). Nothing is left to send or to review, and
/// saving it elsewhere would record it twice. UNAUTHORIZED instead means that
/// nothing was stored.
const savedNotAccessibleCode = 'SAVED_NOT_ACCESSIBLE';

bool isSavedNotAccessibleReply(int? status, Object? code) =>
    status == 403 && code == savedNotAccessibleCode;

/// Client-side: the server refused rows of a file import for a reason of their
/// own, after the import screen was gone. They are held for the user to try
/// again or discard.
const importRowsNotSavedCode = 'IMPORT_ROWS_NOT_SAVED';

/// Client-side: the server refused a queued new transaction itself. It is held
/// for the user to edit and save again, or discard.
const saveRefusedCode = 'SAVE_REFUSED';
