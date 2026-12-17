/// Request body keys that only describe the scope of an edit. On their own
/// they change nothing, and update-expense refuses an edit whose `updates`
/// is empty.
const _scopeOnlyExtraBodyKeys = {'isPortfolio'};

/// Whether saving the transaction sheet would send nothing to change: no
/// field updates and no extra instruction (split, merchant evidence) beyond
/// the scope marker.
bool isNoOpTransactionEdit({
  required Map<String, dynamic> updates,
  required Map<String, dynamic>? extraBody,
}) {
  if (updates.isNotEmpty) return false;
  if (extraBody == null) return true;
  return extraBody.keys.every(_scopeOnlyExtraBodyKeys.contains);
}
