part of 'moneko_database.dart';

/// What a Space's local copy holds, in the form the server manifest reports:
/// how many records, and the sum of the first 32 bits of each record id.
class LocalSyncScopeDigest {
  const LocalSyncScopeDigest({required this.count, required this.checksum});

  final int count;
  final int checksum;

  @override
  bool operator ==(Object other) =>
      other is LocalSyncScopeDigest &&
      other.count == count &&
      other.checksum == checksum;

  @override
  int get hashCode => Object.hash(count, checksum);

  @override
  String toString() => 'LocalSyncScopeDigest($count, $checksum)';
}

/// The two record kinds a Space is verified for.
enum LocalSyncScopeKind { transactions, transfers }

const int _syncRecordIdLength = 36;

/// The first 32 bits of a canonical record id, or null for an id the server
/// never issued (an optimistic row, for instance).
int? syncRecordIdChecksum(String id) {
  if (id.length != _syncRecordIdLength || id[8] != '-') return null;
  return int.tryParse(id.substring(0, 8), radix: 16);
}

/// Completeness of the local copy of a Space.
///
/// A Space is marked complete only after its confirmed local records were
/// compared with the server's list for the signed-in user. While the mark is
/// set, reads for that Space need no network: the delta keeps it current.
extension MonekoDatabaseSyncScopes on MonekoDatabase {
  bool isSyncScopeComplete({
    required String userId,
    required String? householdId,
    bool includeTransfers = false,
  }) {
    if (userId.isEmpty) return false;
    final scopeKey = localScopeKey(userId: userId, householdId: householdId);
    final rows = _statement('''
      SELECT kind
      FROM local_sync_scopes
      WHERE owner_user_id = ? AND scope_key = ? AND is_complete = 1
      ''').select([userId, scopeKey]);
    final kinds = {for (final row in rows) row['kind'] as String};
    return kinds.contains(LocalSyncScopeKind.transactions.name) &&
        (!includeTransfers ||
            kinds.contains(LocalSyncScopeKind.transfers.name));
  }

  /// Scopes with at least one kind marked complete for [userId].
  Set<String> completeSyncScopeKeys(String userId) {
    return {
      for (final row in _db.select(
        '''
        SELECT DISTINCT scope_key
        FROM local_sync_scopes
        WHERE owner_user_id = ? AND is_complete = 1
        ''',
        [userId],
      ))
        row['scope_key'] as String,
    };
  }

  void markSyncScope({
    required String userId,
    required String scopeKey,
    required LocalSyncScopeKind kind,
    required bool isComplete,
  }) {
    _db.execute(
      '''
      INSERT INTO local_sync_scopes (
        owner_user_id, kind, scope_key, is_complete, verified_at
      ) VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(owner_user_id, kind, scope_key) DO UPDATE SET
        is_complete = excluded.is_complete,
        verified_at = excluded.verified_at
      ''',
      [
        userId,
        kind.name,
        scopeKey,
        isComplete ? 1 : 0,
        _instant(DateTime.now().toUtc()),
      ],
    );
  }

  /// Forgets every mark. Reads fall back to asking the server.
  void clearSyncScopes() {
    _db.execute('DELETE FROM local_sync_scopes');
  }

  /// When [userId]'s Spaces were last compared with the server, or null if a
  /// Space still awaits its first comparison.
  DateTime? lastSyncScopeVerification(String userId) {
    final row = _db
        .select(
          '''
      SELECT MIN(verified_at) AS oldest, MIN(is_complete) AS all_complete
      FROM local_sync_scopes
      WHERE owner_user_id = ?
      ''',
          [userId],
        )
        .first;
    if (row['oldest'] == null || row['all_complete'] != 1) return null;
    return DateTime.tryParse(row['oldest'] as String);
  }

  /// Confirmed record ids held for a Space. Rows with a pending local change
  /// are excluded: the server cannot be compared with them yet.
  Set<String> localSyncScopeRecordIds({
    required String scopeKey,
    required LocalSyncScopeKind kind,
  }) {
    final transfers = kind == LocalSyncScopeKind.transfers;
    final rows = _db.select(
      '''
      SELECT id
      FROM local_transactions
      WHERE scope_key = ? AND sync_status = ?
        AND id ${transfers ? '' : 'NOT '}LIKE 'transfer:%'
      ''',
      [scopeKey, localSyncStatusSynced],
    );
    final ids = <String>{};
    for (final row in rows) {
      final id = row['id'] as String;
      if (transfers) {
        // Each transfer is stored as two rows, 'transfer:<id>:in' and ':out'.
        final parts = id.split(':');
        if (parts.length == 3 && syncRecordIdChecksum(parts[1]) != null) {
          ids.add(parts[1]);
        }
      } else if (syncRecordIdChecksum(id) != null) {
        ids.add(id);
      }
    }
    return ids;
  }

  LocalSyncScopeDigest localSyncScopeDigest({
    required String scopeKey,
    required LocalSyncScopeKind kind,
  }) => syncScopeDigestOf(
    localSyncScopeRecordIds(scopeKey: scopeKey, kind: kind),
  );

  /// Shared-Space scope keys that hold at least one confirmed row.
  Set<String> localHouseholdSyncScopeKeys() {
    return {
      for (final row in _db.select(
        '''
        SELECT DISTINCT scope_key
        FROM local_transactions
        WHERE scope_key LIKE 'household:%' AND sync_status = ?
        ''',
        [localSyncStatusSynced],
      ))
        row['scope_key'] as String,
    };
  }

  /// True while a local transaction or transfer change awaits the server. The
  /// local and server copies legitimately differ until it settles.
  bool hasUnsettledTransactionWrites() {
    if (_db
        .select(
          '''
      SELECT 1 FROM local_mutation_outbox
      WHERE entity_type IN ('transaction', 'wallet')
        AND status IN (?, ?, ?, ?)
      LIMIT 1
      ''',
          [
            localMutationStatusQueued,
            localMutationStatusSyncing,
            localMutationStatusFailed,
            localMutationStatusNeedsReview,
          ],
        )
        .isNotEmpty) {
      return true;
    }
    if (_db.select(
      'SELECT 1 FROM local_transactions WHERE sync_status = ? LIMIT 1',
      [localSyncStatusLocal],
    ).isNotEmpty) {
      return true;
    }
    return _db
        .select(
          '''
      SELECT 1 FROM local_transaction_tombstones
      WHERE status IN (?, ?, ?)
      LIMIT 1
      ''',
          [
            localMutationStatusQueued,
            localMutationStatusSyncing,
            localMutationStatusFailed,
          ],
        )
        .isNotEmpty;
  }

  /// Removes confirmed transfer rows whose transfer the server no longer
  /// lists. Pending rows are never touched.
  Future<int> deleteSyncedTransfersByIds(
    Iterable<String> transferIds, {
    DateTime? writtenBefore,
  }) {
    return deleteSyncedTransactions([
      for (final id in transferIds) ...['transfer:$id:in', 'transfer:$id:out'],
    ], writtenBefore: writtenBefore);
  }

  /// Removes confirmed rows the server no longer lists and returns how many
  /// were removed.
  ///
  /// A server listing describes one moment. A row stored after that moment
  /// ([writtenBefore]) is newer than the listing and is never judged by it.
  Future<int> deleteSyncedTransactions(
    Iterable<String> ids, {
    DateTime? writtenBefore,
  }) async {
    final candidates = ids.toList(growable: false);
    if (candidates.isEmpty) return 0;
    if (writtenBefore == null) {
      await deleteTransactionsByIds(candidates);
      return candidates.length;
    }
    final cutoff = _instant(writtenBefore);
    final removable = <String>[];
    const batchSize = 400;
    for (var start = 0; start < candidates.length; start += batchSize) {
      final batch = candidates.sublist(
        start,
        start + batchSize > candidates.length
            ? candidates.length
            : start + batchSize,
      );
      final rows = _db.select(
        '''
        SELECT id FROM local_transactions
        WHERE sync_status = ?
          AND rtrim(local_updated_at, 'Z') < rtrim(?, 'Z')
          AND id IN (${List.filled(batch.length, '?').join(', ')})
        ''',
        [localSyncStatusSynced, cutoff, ...batch],
      );
      removable.addAll(rows.map((row) => row['id'] as String));
    }
    await deleteTransactionsByIds(removable);
    return removable.length;
  }

  /// Confirmed record ids of a Space stored at or after [since].
  Set<String> syncedRecordIdsWrittenSince({
    required String scopeKey,
    required DateTime since,
  }) {
    return {
      for (final row in _db.select(
        '''
        SELECT id FROM local_transactions
        WHERE scope_key = ? AND sync_status = ?
          AND rtrim(local_updated_at, 'Z') >= rtrim(?, 'Z')
        ''',
        [scopeKey, localSyncStatusSynced, _instant(since)],
      ))
        row['id'] as String,
    };
  }
}

LocalSyncScopeDigest syncScopeDigestOf(Iterable<String> ids) {
  var count = 0;
  var checksum = 0;
  for (final id in ids) {
    final value = syncRecordIdChecksum(id);
    if (value == null) continue;
    count++;
    checksum += value;
  }
  return LocalSyncScopeDigest(count: count, checksum: checksum);
}
