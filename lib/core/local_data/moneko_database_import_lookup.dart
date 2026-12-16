part of 'moneko_database.dart';

/// Reads for the import wizard's duplicate check.
extension MonekoDatabaseImportLookup on MonekoDatabase {
  /// The rows the transactions feed lists for one Space, dated [first] to
  /// [last] (both included), in one read on the Space's date index.
  ///
  /// The same rows [getTransactionsFeedPage] pages through for that range: no
  /// recurring templates, no deleted or failed rows, and local rows only while
  /// their change is still queued. Unordered.
  Future<List<ExpenseEntry>> getFeedTransactionsDatedBetween({
    required String userId,
    required String? householdId,
    required DateTime first,
    required DateTime last,
  }) async {
    final filter = _localFeedFilter(
      LocalTransactionsFeedQuery(
        userId: userId,
        householdId: householdId,
        startDate: first,
        endDate: last,
      ),
      includeCursor: false,
    );
    final rows = _db.select(
      '''
      SELECT *
      FROM local_transactions
      WHERE ${filter.whereSql} AND sync_status != ?
      ''',
      [...filter.args, localSyncStatusFailed],
    );
    return rows.map(_entryFromTransactionRow).toList(growable: false);
  }

  /// The ids of the rows [getFeedTransactionsDatedBetween] lists whose change
  /// is still queued: they are not on the server yet.
  Future<Set<String>> getQueuedTransactionIdsDatedBetween({
    required String userId,
    required String? householdId,
    required DateTime first,
    required DateTime last,
  }) async {
    final filter = _localFeedFilter(
      LocalTransactionsFeedQuery(
        userId: userId,
        householdId: householdId,
        startDate: first,
        endDate: last,
      ),
      includeCursor: false,
    );
    final rows = _db.select(
      '''
      SELECT local_transactions.id AS id
      FROM local_transactions
      WHERE ${filter.whereSql} AND sync_status = ?
      ''',
      [...filter.args, localSyncStatusLocal],
    );
    return {for (final row in rows) row['id'] as String};
  }
}
