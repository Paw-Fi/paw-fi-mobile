part of 'moneko_database.dart';

/// What a Space's local copy holds, in the form the server reports it: how
/// many records, the sum of the first 32 bits of each record id, and the sum
/// of each record's server revision. Equal digests mean the same records at
/// the same revisions.
class LocalSyncScopeDigest {
  const LocalSyncScopeDigest({
    required this.count,
    required this.idChecksum,
    required this.revisionChecksum,
  });

  static const LocalSyncScopeDigest empty = LocalSyncScopeDigest(
    count: 0,
    idChecksum: 0,
    revisionChecksum: 0,
  );

  final int count;
  final int idChecksum;

  /// Null when a held record has no known server revision; such a copy never
  /// equals a server digest.
  final int? revisionChecksum;

  @override
  bool operator ==(Object other) =>
      other is LocalSyncScopeDigest &&
      other.count == count &&
      other.idChecksum == idChecksum &&
      revisionChecksum != null &&
      other.revisionChecksum == revisionChecksum;

  @override
  int get hashCode => Object.hash(count, idChecksum, revisionChecksum);

  @override
  String toString() =>
      'LocalSyncScopeDigest($count, $idChecksum, $revisionChecksum)';
}

/// What the device remembers between pulls for one account.
class MobileSyncState {
  const MobileSyncState({
    this.cursor = 0,
    this.epoch,
    this.access,
    this.households = const <String>{},
    this.resume,
  });

  /// Every server change below this revision has been applied.
  final int cursor;

  /// The server's remediation epoch the local copy was built under.
  final int? epoch;

  /// Fingerprint of the Spaces and contacts the copy was built for.
  final String? access;
  final Set<String> households;

  /// Where an unfinished pull continues.
  final MobileSyncResume? resume;

  Map<String, dynamic> toJson() => {
    'cursor': cursor,
    'epoch': epoch,
    'access': access,
    'households': households.toList()..sort(),
    if (resume != null)
      'resume': {
        'horizon': resume!.horizon,
        'revision': resume!.revision,
        'id': resume!.id,
      },
  };

  static MobileSyncState fromJson(Map<String, dynamic> json) {
    final households = json['households'];
    final resume = json['resume'];
    return MobileSyncState(
      cursor: (json['cursor'] as num?)?.toInt() ?? 0,
      epoch: (json['epoch'] as num?)?.toInt(),
      access: json['access'] as String?,
      households: {
        if (households is List)
          for (final id in households) id.toString(),
      },
      resume: resume is Map && resume['id'] != null
          ? MobileSyncResume(
              horizon: (resume['horizon'] as num).toInt(),
              revision: (resume['revision'] as num).toInt(),
              id: resume['id'].toString(),
            )
          : null,
    );
  }
}

class MobileSyncResume {
  const MobileSyncResume({
    required this.horizon,
    required this.revision,
    required this.id,
  });

  /// The horizon the pull started with; the cursor it ends on.
  final int horizon;
  final int revision;
  final String id;
}

const String _mobileSyncStateEntity = 'mobile_sync_v1';

/// The server takes each revision modulo this before summing.
const int _syncRevisionModulus = 2147483647;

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

  /// Whether every Space of [userId] holds a verified complete copy, so a
  /// question about all of the account's transactions can be answered here.
  bool isEverySyncScopeComplete(String userId) =>
      userId.isNotEmpty && lastSyncScopeVerification(userId) != null;

  /// Whether the device holds any transaction at all, in any Space.
  bool hasAnyTransaction() => _db
      .select(
        '''
        SELECT 1 FROM local_transactions
        WHERE deleted_at IS NULL AND id NOT LIKE 'transfer:%'
        LIMIT 1
        ''',
      )
      .isNotEmpty;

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
    DateTime? verifiedAt,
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
        _instant(verifiedAt ?? DateTime.now().toUtc()),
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

  /// Confirmed records held for a Space, with the server revision each was
  /// stored at (null when unknown). Rows with a pending local change are
  /// excluded: the server cannot be compared with them yet.
  Map<String, int?> localSyncScopeRecords({
    required String scopeKey,
    required LocalSyncScopeKind kind,
  }) {
    final transfers = kind == LocalSyncScopeKind.transfers;
    final rows = _db.select(
      '''
      SELECT id, server_revision
      FROM local_transactions
      WHERE scope_key = ? AND sync_status = ?
        AND id ${transfers ? '' : 'NOT '}LIKE 'transfer:%'
      ''',
      [scopeKey, localSyncStatusSynced],
    );
    final records = <String, int?>{};
    for (final row in rows) {
      final id = row['id'] as String;
      final revision = row['server_revision'] as int?;
      if (!transfers) {
        if (syncRecordIdChecksum(id) != null) records[id] = revision;
        continue;
      }
      // Each transfer is stored as two rows, 'transfer:<id>:in' and ':out',
      // which carry the transfer's one revision.
      final parts = id.split(':');
      if (parts.length != 3 || syncRecordIdChecksum(parts[1]) == null) continue;
      final transferId = parts[1];
      records[transferId] =
          records.containsKey(transferId) && records[transferId] != revision
          ? null
          : revision;
    }
    return records;
  }

  LocalSyncScopeDigest localSyncScopeDigest({
    required String scopeKey,
    required LocalSyncScopeKind kind,
  }) => syncScopeDigestOf(
    localSyncScopeRecords(scopeKey: scopeKey, kind: kind),
  );

  MobileSyncState mobileSyncState(String userId) {
    final rows = _db.select(
      '''
      SELECT cursor FROM local_sync_cursors
      WHERE entity_name = ? AND scope_key = ?
      ''',
      [_mobileSyncStateEntity, userId],
    );
    final stored = rows.isEmpty ? null : rows.first['cursor'] as String?;
    final json = stored == null ? null : _tryDecodeJsonObject(stored);
    return json == null
        ? const MobileSyncState()
        : MobileSyncState.fromJson(json);
  }

  Future<void> setMobileSyncState(String userId, MobileSyncState state) =>
      setSyncCursorValue(
        entityName: _mobileSyncStateEntity,
        scopeKey: userId,
        cursor: jsonEncode(state.toJson()),
      );

  /// Removes every confirmed row of a Space the caller no longer belongs to,
  /// and what was derived from them. Pending local changes stay queued.
  Future<int> deleteSyncedScope(String scopeKey) async {
    var removed = 0;
    _runInTransaction(() {
      _db.execute(
        'DELETE FROM local_transactions WHERE scope_key = ? AND sync_status = ?',
        [scopeKey, localSyncStatusSynced],
      );
      removed = _db.updatedRows;
      _db.execute('DELETE FROM local_sync_scopes WHERE scope_key = ?', [
        scopeKey,
      ]);
      _rebuildScopeSummaries(scopeKey);
    });
    if (removed > 0) _notifyChanged();
    return removed;
  }

  /// Drops everything the device holds on behalf of other people: confirmed
  /// Shared Space rows that are not [ownerUserId]'s, every completeness mark,
  /// the pull position, and the caches derived from transactions. The
  /// caller's own rows, pending local changes and the outbox are untouched;
  /// the next pull reads again whatever the caller may still hold.
  Future<int> purgeSharedCopies({required String? ownerUserId}) async {
    var removed = 0;
    _runInTransaction(() {
      removed = _purgeSharedCopies(ownerUserId);
    });
    _notifyChanged();
    return removed;
  }

  int _purgeSharedCopies(String? ownerUserId) {
    final scopes = [
      for (final row in _db.select('''
        SELECT DISTINCT scope_key FROM local_transactions
        WHERE scope_key LIKE 'household:%'
        '''))
        row['scope_key'] as String,
    ];
    _db.execute(
      '''
      DELETE FROM local_transactions
      WHERE scope_key LIKE 'household:%'
        AND sync_status = ?
        AND user_id IS NOT ?
        AND id NOT IN (
          SELECT entity_id FROM local_mutation_outbox
          WHERE entity_type = 'transaction' AND status != ?
        )
      ''',
      [localSyncStatusSynced, ownerUserId ?? '', localMutationStatusSynced],
    );
    final removed = _db.updatedRows;
    scopes.forEach(_rebuildScopeSummaries);
    _db.execute('DELETE FROM local_sync_scopes');
    _db.execute(
      "DELETE FROM local_sync_cursors WHERE entity_name LIKE 'mobile_%'",
    );
    _db.execute('DELETE FROM local_transaction_feed_cache');
    _db.execute('DELETE FROM wallet_balance_snapshots');
    _db.execute(
      'DELETE FROM local_json_cache WHERE namespace NOT IN (?, ?)',
      [_keptJsonCacheNamespaces.first, _keptJsonCacheNamespaces.last],
    );
    return removed;
  }

  /// Recomputes a Space's month summaries from the rows it still holds.
  void _rebuildScopeSummaries(String scopeKey) {
    final keys = <_SummaryKey>{
      for (final table in const [
        'monthly_summaries',
        'category_monthly_summaries',
      ])
        for (final row in _db.select(
          'SELECT DISTINCT month, currency FROM $table WHERE scope_key = ?',
          [scopeKey],
        ))
          _SummaryKey(
            scopeKey: scopeKey,
            month: DateTime.parse(row['month'] as String),
            currency: row['currency'] as String,
          ),
    };
    keys.forEach(_rebuildSummary);
  }

  /// The newest confirmed transaction ids of a Space, newest first.
  List<String> newestSyncedTransactionIds({
    required String scopeKey,
    required int limit,
  }) {
    return [
      for (final row in _db.select(
        '''
        SELECT id
        FROM local_transactions
        WHERE scope_key = ? AND sync_status = ? AND id NOT LIKE 'transfer:%'
        ORDER BY date DESC, created_at DESC
        LIMIT ?
        ''',
        [scopeKey, localSyncStatusSynced, limit],
      ))
        if (syncRecordIdChecksum(row['id'] as String) != null)
          row['id'] as String,
    ];
  }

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

  /// Confirmed row ids of a Space stored at or after [since].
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

LocalSyncScopeDigest syncScopeDigestOf(Map<String, int?> records) {
  var count = 0;
  var idChecksum = 0;
  int? revisionChecksum = 0;
  records.forEach((id, revision) {
    final value = syncRecordIdChecksum(id);
    if (value == null) return;
    count++;
    idChecksum += value;
    revisionChecksum = revision == null || revisionChecksum == null
        ? null
        : revisionChecksum! + revision % _syncRevisionModulus;
  });
  return LocalSyncScopeDigest(
    count: count,
    idChecksum: idChecksum,
    revisionChecksum: revisionChecksum,
  );
}

/// Local caches that hold no transaction data and survive a purge.
const List<String> _keptJsonCacheNamespaces = [
  'currency_rates',
  'household_settlement_acknowledgement',
];

/// A session-only record of which Spaces had transactions change, and from
/// which transaction date on. A view built from a date range uses it to tell
/// whether a change can affect it. It lives in a temporary table on this
/// connection and covers every write path.
extension MonekoDatabaseTransactionChangeDates on MonekoDatabase {
  /// Starts recording. Safe to call more than once.
  void startTransactionChangeDateLog() {
    _db.execute('PRAGMA temp_store = MEMORY');
    _db.execute('''
      CREATE TEMP TABLE IF NOT EXISTS local_transaction_change_dates (
        scope_key TEXT NOT NULL,
        date TEXT NOT NULL
      )
    ''');
    for (final (name, event, row, condition) in const [
      ('insert', 'INSERT', 'NEW', ''),
      ('delete', 'DELETE', 'OLD', ''),
      // Recording the server revision of an unchanged row changes nothing a
      // view shows.
      (
        'update_old',
        'UPDATE',
        'OLD',
        'WHEN OLD.server_revision IS NEW.server_revision '
            'OR OLD.local_updated_at IS NOT NEW.local_updated_at',
      ),
      (
        'update_new',
        'UPDATE',
        'NEW',
        'WHEN OLD.server_revision IS NEW.server_revision '
            'OR OLD.local_updated_at IS NOT NEW.local_updated_at',
      ),
    ]) {
      _db.execute('''
        CREATE TEMP TRIGGER IF NOT EXISTS log_local_transaction_date_$name
        AFTER $event ON main.local_transactions
        $condition
        BEGIN
          INSERT INTO local_transaction_change_dates (scope_key, date)
          VALUES ($row.scope_key, $row.date);
        END
      ''');
    }
  }

  /// The earliest transaction date that changed in each Space since the last
  /// call, by scope key; empty when no transaction changed. Call
  /// [startTransactionChangeDateLog] first.
  Map<String, DateTime> takeTransactionChangeDates() {
    final rows = _db.select('''
      SELECT scope_key, MIN(date) AS earliest
      FROM local_transaction_change_dates
      GROUP BY scope_key
      ''');
    if (rows.isEmpty) return const <String, DateTime>{};
    _db.execute('DELETE FROM local_transaction_change_dates');
    return {
      for (final row in rows)
        row['scope_key'] as String: DateTime.parse(row['earliest'] as String),
    };
  }
}

/// How many changed rows a reader applies one by one before a full re-read is
/// the cheaper way to catch up.
const int _maxLoggedTransactionChanges = 2000;
const int _retainedTransactionChanges = 5000;

/// A session-only record of which transaction rows changed, so an in-memory
/// view can apply just those rows instead of reading the whole Space again.
///
/// The record lives in temporary tables and triggers on this connection. It
/// covers every write path, costs one small insert per changed row, and is
/// gone when the database closes; a reader then starts from a full read.
extension MonekoDatabaseTransactionChangeLog on MonekoDatabase {
  /// Starts recording. Safe to call more than once.
  void startTransactionChangeLog() {
    _db.execute('PRAGMA temp_store = MEMORY');
    _db.execute('''
      CREATE TEMP TABLE IF NOT EXISTS local_transaction_changes (
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        id TEXT NOT NULL
      )
    ''');
    for (final (name, event, id) in const [
      ('insert', 'INSERT', 'NEW.id'),
      ('update', 'UPDATE', 'NEW.id'),
      ('delete', 'DELETE', 'OLD.id'),
    ]) {
      _db.execute('''
        CREATE TEMP TRIGGER IF NOT EXISTS log_local_transaction_$name
        AFTER $event ON main.local_transactions
        BEGIN
          INSERT INTO local_transaction_changes (id) VALUES ($id);
        END
      ''');
    }
    _db.execute('''
      CREATE TEMP TRIGGER IF NOT EXISTS log_local_transaction_rename
      AFTER UPDATE OF id ON main.local_transactions
      WHEN OLD.id IS NOT NEW.id
      BEGIN
        INSERT INTO local_transaction_changes (id) VALUES (OLD.id);
      END
    ''');
  }

  /// The position after the latest recorded change.
  int get transactionChangeSequence {
    final row = _db
        .select('SELECT MAX(seq) AS latest FROM local_transaction_changes')
        .first;
    return (row['latest'] as int?) ?? 0;
  }

  /// Ids of rows changed after [sequence], or null when the record no longer
  /// reaches back that far or holds more changes than are worth applying one
  /// by one. A null result means: read the Space again in full.
  List<String>? transactionIdsChangedSince(int sequence) {
    final bounds = _db.select('''
      SELECT MIN(seq) AS oldest, MAX(seq) AS latest
      FROM local_transaction_changes
      ''').first;
    final oldest = bounds['oldest'] as int?;
    final latest = bounds['latest'] as int?;
    if (oldest == null || latest == null || latest <= sequence) {
      return const <String>[];
    }
    if (oldest > sequence + 1) return null;
    final rows = _db.select(
      '''
      SELECT DISTINCT id FROM local_transaction_changes
      WHERE seq > ?
      LIMIT ?
      ''',
      [sequence, _maxLoggedTransactionChanges + 1],
    );
    if (latest - oldest > _retainedTransactionChanges * 2) {
      _db.execute('DELETE FROM local_transaction_changes WHERE seq <= ?', [
        latest - _retainedTransactionChanges,
      ]);
    }
    if (rows.length > _maxLoggedTransactionChanges) return null;
    return [for (final row in rows) row['id'] as String];
  }

  /// The rows among [ids] that [query] would show, in no particular order.
  Future<List<ExpenseEntry>> getTransactionsFeedItemsByIds(
    LocalTransactionsFeedQuery query,
    List<String> ids,
  ) async {
    final filter = _localFeedFilter(query, includeCursor: false);
    final items = <ExpenseEntry>[];
    const batchSize = 400;
    for (var start = 0; start < ids.length; start += batchSize) {
      final batch = ids.sublist(
        start,
        start + batchSize > ids.length ? ids.length : start + batchSize,
      );
      final rows = _db.select(
        '''
        SELECT *
        FROM local_transactions
        WHERE ${filter.whereSql} AND sync_status != ?
          AND id IN (${List.filled(batch.length, '?').join(', ')})
        ''',
        [...filter.args, localSyncStatusFailed, ...batch],
      );
      items.addAll(rows.map(_entryFromTransactionRow));
    }
    return items;
  }
}
