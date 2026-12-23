import 'package:shared_preferences/shared_preferences.dart';

/// The revision of stored caches that this build trusts. Raise it to make
/// every device discard caches derived from transactions once, at startup.
///
/// Revision 1: earlier server reads could return rows another member of a
/// Shared Space had restricted. Anything computed from those reads goes.
///
/// Revision 2: stored split groups don't say which ones are a shared income,
/// so balances computed from them would still count it as a debt.
const int transactionDerivedCacheRevision = 2;

const String _revisionKey = 'transaction_derived_cache_revision';

/// Stored caches that are computed from transactions, by key prefix.
const List<String> transactionDerivedCachePrefixes = <String>[
  'dashboard:calendar:',
  'dashboard:recent:',
  'dashboard:currency-summaries:',
  'dashboard:currency-transaction-counts:',
  'pockets:month:',
  'households:expenses:',
  'households:splits:',
  'households:summary:',
  // Settlement history: since the settlement privacy migration only the two
  // members of a pair can read its events.
  'households:settlement-payments:',
];

/// Removes every stored cache derived from transactions.
Future<void> purgeTransactionDerivedCaches(SharedPreferences preferences) async {
  final keys = preferences
      .getKeys()
      .where((key) => transactionDerivedCachePrefixes.any(key.startsWith))
      .toList(growable: false);
  for (final key in keys) {
    await preferences.remove(key);
  }
}

/// Removes the stored caches derived from one Shared Space's transactions.
/// Their keys name the Space.
Future<void> purgeTransactionDerivedCachesForHousehold(
  SharedPreferences preferences,
  String householdId,
) async {
  if (householdId.isEmpty) return;
  final keys = preferences
      .getKeys()
      .where(
        (key) =>
            key.contains(householdId) &&
            transactionDerivedCachePrefixes.any(key.startsWith),
      )
      .toList(growable: false);
  for (final key in keys) {
    await preferences.remove(key);
  }
}

/// Runs [purgeTransactionDerivedCaches] once per cache revision. Call it
/// before anything reads a stored cache.
Future<void> applyTransactionDerivedCacheRevision(
  SharedPreferences preferences,
) async {
  final stored = preferences.getInt(_revisionKey) ?? 0;
  if (stored >= transactionDerivedCacheRevision) return;
  await purgeTransactionDerivedCaches(preferences);
  await preferences.setInt(_revisionKey, transactionDerivedCacheRevision);
}
