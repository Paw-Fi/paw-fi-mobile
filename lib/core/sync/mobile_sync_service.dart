import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/monitoring/performance_trace.dart';
import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

const String mobileSyncPullRpcName = 'mobile_sync_pull_v1';
const String mobileSyncIndexRpcName = 'mobile_sync_index_v1';
const String mobileSyncRowsRpcName = 'mobile_sync_rows_v1';

/// One page of server changes.
class MobileSyncPage {
  const MobileSyncPage({
    required this.horizon,
    this.resync = false,
    this.epoch,
    this.access,
    this.households = const <String>{},
    this.transactions = const <ExpenseEntry>[],
    this.removedTransactionIds = const <String>[],
    this.transfers = const <ExpenseEntry>[],
    this.removedTransferIds = const <String>[],
    this.hasMore = false,
    this.nextRevision,
    this.nextId,
    this.manifest,
  });

  factory MobileSyncPage.fromJson(Map<String, dynamic> json) {
    final next = json['next'];
    final households = json['households'];
    final manifest = json['manifest'];
    return MobileSyncPage(
      horizon: (json['horizon'] as num).toInt(),
      resync: json['resync'] == true,
      epoch: (json['epoch'] as num?)?.toInt(),
      access: json['access'] as String?,
      households: {
        if (households is List)
          for (final id in households) id.toString(),
      },
      transactions: _entries(json['transactions']),
      removedTransactionIds: _strings(json['removedTransactionIds']),
      transfers: _entries(json['transfers']),
      removedTransferIds: _strings(json['removedTransferIds']),
      hasMore: json['hasMore'] == true,
      nextRevision: next is Map ? (next['revision'] as num?)?.toInt() : null,
      nextId: next is Map ? next['id']?.toString() : null,
      manifest: manifest is Map
          ? MobileSyncManifest.fromJson(Map<String, dynamic>.from(manifest))
          : null,
    );
  }

  /// Every change below this revision is finished on the server.
  final int horizon;

  /// Removal notes this device still needed were pruned: nothing else in the
  /// reply is set, and the device must recover (see [MobileSyncService]).
  final bool resync;
  final int? epoch;
  final String? access;

  /// Shared Spaces the caller belongs to.
  final Set<String> households;
  final List<ExpenseEntry> transactions;
  final List<String> removedTransactionIds;
  final List<ExpenseEntry> transfers;
  final List<String> removedTransferIds;
  final bool hasMore;
  final int? nextRevision;
  final String? nextId;

  /// Present on the last page of a pull that asked for it.
  final MobileSyncManifest? manifest;
}

/// What the server says a complete device copy holds, per Space, read in the
/// same snapshot as the page it arrived with. The null key is Personal.
class MobileSyncManifest {
  const MobileSyncManifest({
    this.transactions = const <String?, LocalSyncScopeDigest>{},
    this.transfers = const <String?, LocalSyncScopeDigest>{},
  });

  factory MobileSyncManifest.fromJson(Map<String, dynamic> json) {
    Map<String?, LocalSyncScopeDigest> scopes(Object? value) => {
      if (value is List)
        for (final scope in value.whereType<Map>())
          scope['householdId']?.toString(): LocalSyncScopeDigest(
            count: (scope['count'] as num?)?.toInt() ?? 0,
            idChecksum: (scope['idChecksum'] as num?)?.toInt() ?? 0,
            revisionChecksum: (scope['revisionChecksum'] as num?)?.toInt() ?? 0,
          ),
    };

    return MobileSyncManifest(
      transactions: scopes(json['transactions']),
      transfers: scopes(json['transfers']),
    );
  }

  final Map<String?, LocalSyncScopeDigest> transactions;
  final Map<String?, LocalSyncScopeDigest> transfers;

  LocalSyncScopeDigest of(LocalSyncScopeKind kind, String? householdId) =>
      (kind == LocalSyncScopeKind.transfers
          ? transfers
          : transactions)[householdId] ??
      LocalSyncScopeDigest.empty;
}

class MobileSyncIndexPage {
  const MobileSyncIndexPage({required this.revisions, required this.hasMore});

  /// Record id to server revision, in id order.
  final Map<String, int> revisions;
  final bool hasMore;
}

typedef MobileSyncPullFetcher =
    Future<MobileSyncPage> Function({
      required String userId,
      required int cursor,
      required int? afterRevision,
      required String? afterId,
      required int limit,
      required bool verify,
    });
typedef MobileSyncIndexFetcher =
    Future<MobileSyncIndexPage> Function({
      required String userId,
      required LocalSyncScopeKind kind,
      required String? householdId,
      required String? afterId,
      required int limit,
    });
typedef MobileSyncRowsFetcher =
    Future<List<ExpenseEntry>> Function({
      required String userId,
      required LocalSyncScopeKind kind,
      required List<String> ids,
    });

/// Removes the views that were computed from a Shared Space's transactions, or
/// from any with null, and are stored outside the local database.
typedef StoredViewsDropper = Future<void> Function(String? householdId);

class MobileSyncResult {
  const MobileSyncResult({
    this.finished = false,
    this.changedLocally = false,
    this.verified = false,
    this.purged = false,
    this.incompleteScopes = const <String>{},
  });

  /// The pull reached the end of the change stream.
  final bool finished;

  /// Stored rows or completeness marks changed; readers should look again.
  final bool changedLocally;

  /// Every Space was compared with the server in this pass and matched.
  final bool verified;

  /// Copies held on behalf of other people were dropped in this pass.
  final bool purged;
  final Set<String> incompleteScopes;
}

/// Keeps the device's transactions and transfers equal to what the server
/// would give the signed-in user.
///
/// A pull applies every server change at or after the stored cursor and then
/// moves the cursor to the horizon the server reported: the point below which
/// no change is still in flight. Nothing depends on clocks.
///
/// Every so often the pull also asks for a digest of each Space. A Space whose
/// local records match it, id for id and revision for revision, is marked
/// complete and read without the network from then on. A Space that does not
/// match is repaired from the server's index of that Space and compared
/// again; it is only ever marked from a digest, never from the repair itself.
///
/// Removal notes are kept for a limited time. A device that was away longer
/// gets `resync` instead of changes: it forgets every mark, reads everything
/// again from the start, and then removes every confirmed row the server no
/// longer lists. Pending local work is never touched. Until that sweep has
/// finished the recovery stays recorded and resumes on the next pass.
class MobileSyncService {
  MobileSyncService({
    required this.database,
    required this.fetchPage,
    required this.fetchIndex,
    required this.fetchRows,
    required this.dropStoredViews,
    this.pageSize = 1000,
    this.maxPagesPerPass = 400,
    this.maxRepairBatches = 40,
    this.recentRefreshCount = 200,
    this.verificationInterval = const Duration(hours: 12),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final MonekoDatabase database;
  final MobileSyncPullFetcher fetchPage;
  final MobileSyncIndexFetcher fetchIndex;
  final MobileSyncRowsFetcher fetchRows;
  final StoredViewsDropper dropStoredViews;

  /// The server returns at most 1000.
  final int pageSize;

  /// A pass that runs out of pages stores where it stopped; the next one
  /// continues from there.
  final int maxPagesPerPass;

  /// Records are re-read 500 at a time; a pass stops after this many requests.
  final int maxRepairBatches;

  /// How many of a Space's newest transactions are read again after each
  /// comparison. See [_refreshRecent].
  final int recentRefreshCount;
  final Duration verificationInterval;
  final DateTime Function() _now;

  static const int _indexPageSize = 5000;
  static const int _maxIndexPages = 100;
  static const int _rowBatchSize = 500;

  Future<MobileSyncResult>? _running;
  DateTime? _retryVerificationAfter;

  /// The transactions the running pass has read, by id.
  final _readInThisPass = <String>{};

  /// Whether the next pass compares every Space with the server. Complete
  /// copies are compared again occasionally; an incomplete one on every pass,
  /// with a pause after a pass that could not complete it.
  bool isVerificationDue(String userId) {
    if (userId.isEmpty) return false;
    final now = _now();
    final retryAfter = _retryVerificationAfter;
    if (retryAfter != null && now.isBefore(retryAfter)) return false;
    final verifiedAt = database.lastSyncScopeVerification(userId);
    return verifiedAt == null ||
        now.toUtc().difference(verifiedAt) >= verificationInterval;
  }

  /// A pass is running; it may have read before a write that just finished.
  bool get isSyncing => _running != null;

  /// How many passes have begun, the running one included.
  int get begunPasses => _begunPasses;
  int _begunPasses = 0;

  /// Pulls server changes and, when due, verifies every Space. Concurrent
  /// callers share one pass.
  Future<MobileSyncResult> sync({required String userId}) {
    final running = _running;
    if (running != null) return running;
    _begunPasses++;
    return _running =
        PerformanceTrace.measureAsync(
          'sync.pass',
          () => _sync(userId),
        ).whenComplete(() {
          _running = null;
          _readInThisPass.clear();
        });
  }

  /// A pass that began after [begun] of them had. A change the caller heard
  /// of at that moment is on the server by then; a pass that was already
  /// running may have read before it.
  Future<MobileSyncResult> syncAfter(
    int begun, {
    required String userId,
  }) async {
    final running = _running;
    if (running != null && _begunPasses <= begun) {
      try {
        await running;
      } catch (_) {
        // Whoever began it hears of it. The pass asked for here is still due.
      }
    }
    return sync(userId: userId);
  }

  Future<MobileSyncResult> _sync(String userId) async {
    if (userId.isEmpty || !_ownsLocalData(userId)) {
      return const MobileSyncResult();
    }
    final revision = database.transactionRevision;
    final marksBefore = database.completeSyncScopeKeys(userId);
    var purged = false;
    final affected = <String>{};

    var pull = await _pull(
      userId,
      verify: isVerificationDue(userId),
      affected: affected,
    );
    if (pull.resync) {
      await _startRecovery(userId);
      pull = await _pull(userId, verify: true, affected: affected);
    }
    if (pull.finished &&
        database.mobileSyncState(userId).recovering &&
        _ownsLocalData(userId)) {
      if (await PerformanceTrace.measureAsync(
        'sync.recovery-sweep',
        () => _sweepUnlisted(userId, pull.households),
      )) {
        final state = database.mobileSyncState(userId);
        await database.setMobileSyncState(
          userId,
          state.copyWith(recovering: false),
        );
      }
    }
    if (pull.epochChanged) {
      // The server asked every device to drop what it holds for other people.
      await dropStoredViews(null);
      await database.purgeSharedCopies(ownerUserId: userId);
      purged = true;
      pull = await _pull(userId, verify: true, affected: affected);
    }
    var verified = false;
    final incomplete = <String>{};
    if (pull.finished && pull.accessChanged && pull.manifest == null) {
      // What the caller may hold changed; compare now instead of when due.
      pull = await _pull(userId, verify: true, affected: affected);
    }
    final manifest = pull.manifest;
    if (pull.finished && manifest != null && _mayCompare(userId)) {
      final repaired = await PerformanceTrace.measureAsync(
        'sync.compare-and-repair',
        () => _compare(
          userId: userId,
          households: pull.households,
          manifest: manifest,
          repair: true,
          incomplete: incomplete,
        ),
      );
      if (repaired && _ownsLocalData(userId)) {
        // The repair read rows at other moments than the digest. Only a
        // digest that arrives with a pull can mark a Space complete.
        incomplete.clear();
        final confirm = await _pull(userId, verify: true, affected: affected);
        final confirmed = confirm.manifest;
        if (confirm.finished && confirmed != null && _mayCompare(userId)) {
          await _compare(
            userId: userId,
            households: confirm.households,
            manifest: confirmed,
            repair: false,
            incomplete: incomplete,
          );
        } else {
          incomplete.add(localScopeKey(userId: userId, householdId: null));
        }
      }
      verified = incomplete.isEmpty;
      // A pass that could not finish waits before asking the server again.
      _retryVerificationAfter = verified
          ? null
          : _now().add(const Duration(minutes: 10));
    }

    final marksAfter = database.completeSyncScopeKeys(userId);
    return MobileSyncResult(
      finished: pull.finished,
      changedLocally:
          purged ||
          affected.isNotEmpty ||
          database.transactionRevision != revision ||
          marksAfter.length != marksBefore.length ||
          !marksAfter.containsAll(marksBefore),
      verified: verified,
      purged: purged,
      incompleteScopes: incomplete,
    );
  }

  /// Forgets every mark and the cursor, keeping the Spaces and the access the
  /// copy was built for, and records that a removal sweep is owed.
  Future<void> _startRecovery(String userId) async {
    database.clearSyncScopes();
    final state = database.mobileSyncState(userId);
    await database.setMobileSyncState(
      userId,
      MobileSyncState(
        epoch: state.epoch,
        access: state.access,
        households: state.households,
        recovering: true,
      ),
    );
  }

  /// Removes every confirmed row and transfer the server no longer lists for
  /// any of the caller's Spaces. Rows with pending local work are never
  /// touched. Returns whether every Space was swept.
  Future<bool> _sweepUnlisted(String userId, Set<String> households) async {
    for (final householdId in <String?>{null, ...households}) {
      final scopeKey = localScopeKey(userId: userId, householdId: householdId);
      for (final kind in LocalSyncScopeKind.values) {
        final listedAt = DateTime.now().toUtc();
        final server = await _serverIndex(userId, kind, householdId);
        if (server == null || !_ownsLocalData(userId)) return false;
        await _removeUnlisted(userId, kind, [
          for (final id
              in database
                  .localSyncScopeRecords(scopeKey: scopeKey, kind: kind)
                  .keys)
            if (!server.containsKey(id)) id,
        ], listedAt);
      }
    }
    return true;
  }

  Future<void> _removeUnlisted(
    String userId,
    LocalSyncScopeKind kind,
    List<String> ids,
    DateTime listedAt,
  ) async {
    if (kind == LocalSyncScopeKind.transfers) {
      await database.deleteSyncedTransfersByIds(ids, writtenBefore: listedAt);
      return;
    }
    await _dropViews(
      database.householdsOfOtherMembersRows(ownerUserId: userId, ids: ids),
    );
    await database.deleteSyncedTransactions(ids, writtenBefore: listedAt);
  }

  /// Drops the stored views (dashboards, reports, Pocket months) of Spaces the
  /// caller left, or in which another member's row was deleted or restricted:
  /// they may show what the caller can no longer see. This comes before the
  /// rows go. Without them, a pass after a failed one could not tell anymore.
  Future<void> _dropViews(Iterable<String> households) async {
    for (final householdId in households) {
      await database.deleteDerivedCachesForHousehold(householdId);
      await dropStoredViews(householdId);
    }
  }

  /// Reads every waiting page. Whoever shows transactions looks again once,
  /// after the last one: a first sync can bring twenty.
  Future<_PullOutcome> _pull(
    String userId, {
    required bool verify,
    required Set<String> affected,
  }) {
    final pages = database.announceOnce(
      () => _pullPages(userId, verify: verify, affected: affected),
    );
    void end() => _incomingPages = null;
    _incomingPages = pages.then((_) => end(), onError: (_) => end());
    return pages;
  }

  /// Ends when the pages being read are stored and announced, or when reading
  /// them failed. Null when none are being read.
  Future<void>? get incomingPages => _incomingPages;
  Future<void>? _incomingPages;

  Future<_PullOutcome> _pullPages(
    String userId, {
    required bool verify,
    required Set<String> affected,
  }) async {
    var state = database.mobileSyncState(userId);
    final resume = state.resume;
    int? afterRevision = resume?.revision;
    String? afterId = resume?.id;
    // The cursor a finished pull ends on is the horizon of its first page.
    int? horizon = resume?.horizon;
    var accessChanged = false;
    var households = state.households;
    Future<MobileSyncPage> read(int page) => PerformanceTrace.measureAsync(
      'sync.pull-page',
      () => fetchPage(
        userId: userId,
        // Removals from this point on are needed. A first sync has stored
        // nothing from before its first page. Without that point the server
        // has to assume that some are missing, and answers `resync`.
        cursor: state.cursor == 0 ? horizon ?? 0 : state.cursor,
        afterRevision: afterRevision,
        afterId: afterId,
        limit: pageSize,
        verify: verify,
      ),
      identity: () => {
        'page': page,
        'verify': verify,
        'resumed': afterRevision != null,
      },
    );

    Future<MobileSyncPage>? next;
    for (var page = 0; page < maxPagesPerPass; page++) {
      final reply = await (next ?? read(page));
      PerformanceTrace.event(
        'sync.pull-page-rows',
        () => {
          'transactions': reply.transactions.length,
          'removed': reply.removedTransactionIds.length,
          'transfers': reply.transfers.length,
          'hasMore': reply.hasMore,
          'resync': reply.resync,
        },
      );
      // The reply belongs to [userId]; never store it in another account's
      // local data after an account change.
      if (!_ownsLocalData(userId)) return const _PullOutcome();
      if (reply.resync) return const _PullOutcome(resync: true);

      if (state.epoch != null &&
          reply.epoch != null &&
          reply.epoch != state.epoch) {
        return const _PullOutcome(epochChanged: true);
      }
      if (reply.access != state.access || reply.epoch != state.epoch) {
        if (state.access != null) {
          accessChanged = true;
          // Nothing verified under the old access still stands.
          database.clearSyncScopes();
        }
        final left = state.households.difference(reply.households);
        await _dropViews(left);
        affected.addAll(left);
        for (final householdId in left) {
          await database.deleteSyncedScope(
            localScopeKey(userId: userId, householdId: householdId),
          );
        }
        state = state.copyWith(
          epoch: reply.epoch,
          access: reply.access,
          households: reply.households,
        );
        await database.setMobileSyncState(userId, state);
      }
      households = reply.households;

      horizon ??= reply.horizon;
      afterRevision = reply.nextRevision;
      afterId = reply.nextId;
      final done = !reply.hasMore || afterRevision == null || afterId == null;
      if (!done && page + 1 < maxPagesPerPass) {
        // The next page is on its way while this one is stored. If storing
        // fails, nobody waits for it.
        next = read(page + 1)..ignore();
      }

      _readInThisPass.addAll(reply.transactions.map((entry) => entry.id));
      await database.upsertTransactions(_storable(reply.transactions));
      final withOthersRows = database.householdsOfOtherMembersRows(
        ownerUserId: userId,
        ids: reply.removedTransactionIds,
      );
      await _dropViews(withOthersRows);
      affected.addAll(withOthersRows);
      await database.deleteTransactionsByIds(reply.removedTransactionIds);
      await database.upsertTransactions(_storable(reply.transfers));
      await database.deleteTransactionsByIds([
        for (final id in reply.removedTransferIds) ...[
          'transfer:$id:in',
          'transfer:$id:out',
        ],
      ]);

      state = MobileSyncState(
        cursor: done ? _later(horizon, state.cursor) : state.cursor,
        epoch: state.epoch,
        access: state.access,
        households: state.households,
        recovering: state.recovering,
        resume: done
            ? null
            : MobileSyncResume(
                horizon: horizon,
                revision: afterRevision,
                id: afterId,
              ),
      );
      await database.setMobileSyncState(userId, state);
      if (done) {
        return _PullOutcome(
          finished: true,
          accessChanged: accessChanged,
          households: households,
          manifest: reply.manifest,
        );
      }
    }
    return _PullOutcome(accessChanged: accessChanged, households: households);
  }

  /// Compares every Space with [manifest] and marks each one. With [repair],
  /// a Space that differs is brought in line with the server's index first.
  /// Returns whether anything was repaired.
  Future<bool> _compare({
    required String userId,
    required Set<String> households,
    required MobileSyncManifest manifest,
    required bool repair,
    required Set<String> incomplete,
  }) async {
    final scopes = <String?>{
      null,
      ...households,
      ...manifest.transactions.keys,
      ...manifest.transfers.keys,
    };
    var repaired = false;
    var batches = 0;
    for (final householdId in scopes) {
      final scopeKey = localScopeKey(userId: userId, householdId: householdId);
      for (final kind in LocalSyncScopeKind.values) {
        final matches =
            database.localSyncScopeDigest(scopeKey: scopeKey, kind: kind) ==
            manifest.of(kind, householdId);
        database.markSyncScope(
          userId: userId,
          scopeKey: scopeKey,
          kind: kind,
          isComplete: matches,
          verifiedAt: _now().toUtc(),
        );
        if (matches) continue;
        incomplete.add(scopeKey);
        if (!repair) continue;
        final used = await database.announceOnce(
          () => _repair(
            userId: userId,
            householdId: householdId,
            scopeKey: scopeKey,
            kind: kind,
            batchesLeft: maxRepairBatches - batches,
          ),
        );
        if (used == null) return repaired;
        batches += used;
        repaired = true;
      }
      if (repair && !incomplete.contains(scopeKey)) {
        await _refreshRecent(userId, scopeKey);
      }
    }
    return repaired;
  }

  /// Brings one Space in line with the server's index of it: removes rows the
  /// server no longer lists and reads again every record that is missing or
  /// held at another revision. Returns the row requests used, or null when
  /// the pass must stop.
  Future<int?> _repair({
    required String userId,
    required String? householdId,
    required String scopeKey,
    required LocalSyncScopeKind kind,
    required int batchesLeft,
  }) async {
    // The index describes this moment; rows stored later are newer than it.
    final listedAt = DateTime.now().toUtc();
    final server = await _serverIndex(userId, kind, householdId);
    if (server == null || !_mayCompare(userId)) return null;

    final local = database.localSyncScopeRecords(
      scopeKey: scopeKey,
      kind: kind,
    );
    await _removeUnlisted(userId, kind, [
      for (final id in local.keys)
        if (!server.containsKey(id)) id,
    ], listedAt);

    final wanted = [
      for (final entry in server.entries)
        if (local[entry.key] != entry.value) entry.key,
    ]..sort();
    var used = 0;
    for (
      var start = 0;
      start < wanted.length && used < batchesLeft;
      start += _rowBatchSize
    ) {
      used++;
      final end = start + _rowBatchSize;
      final rows = await fetchRows(
        userId: userId,
        kind: kind,
        ids: wanted.sublist(start, end > wanted.length ? wanted.length : end),
      );
      if (!_mayCompare(userId)) return null;
      await database.upsertTransactions(_storable(rows));
    }
    return used;
  }

  /// Reads a Space's newest transactions again.
  ///
  /// A few fields a row shows come from other records: a merchant's logo, or
  /// whether a bank marked the payment as recurring. They can change without
  /// the transaction changing, so no pull mentions them and no digest sees
  /// them. This keeps the rows people look at current. Rows this pass has just
  /// read are.
  Future<void> _refreshRecent(String userId, String scopeKey) async {
    if (recentRefreshCount <= 0) return;
    try {
      final ids = [
        for (final id in database.newestSyncedTransactionIds(
          scopeKey: scopeKey,
          limit: recentRefreshCount,
        ))
          if (!_readInThisPass.contains(id)) id,
      ];
      if (ids.isEmpty) return;
      final rows = await fetchRows(
        userId: userId,
        kind: LocalSyncScopeKind.transactions,
        ids: ids,
      );
      if (_mayCompare(userId)) {
        await database.upsertTransactions(_storable(rows));
      }
    } catch (_) {
      // The Space is verified either way; the next comparison reads them again.
    }
  }

  Future<Map<String, int>?> _serverIndex(
    String userId,
    LocalSyncScopeKind kind,
    String? householdId,
  ) async {
    final revisions = <String, int>{};
    String? afterId;
    for (var page = 0; page < _maxIndexPages; page++) {
      final result = await fetchIndex(
        userId: userId,
        kind: kind,
        householdId: householdId,
        afterId: afterId,
        limit: _indexPageSize,
      );
      revisions.addAll(result.revisions);
      if (!result.hasMore || result.revisions.isEmpty) return revisions;
      afterId = result.revisions.keys.last;
    }
    return null;
  }

  /// A row the local store can place: it names its owner or its Space.
  List<ExpenseEntry> _storable(List<ExpenseEntry> entries) => [
    for (final entry in entries)
      if (entry.userId?.trim().isNotEmpty == true ||
          entry.householdId?.trim().isNotEmpty == true)
        entry,
  ];

  bool _ownsLocalData(String userId) {
    final owner = database.activeTransactionOwner;
    return owner == null || owner.isEmpty || owner == userId;
  }

  /// The local and server copies legitimately differ while a local change
  /// still awaits the server, so nothing is compared or repaired then.
  bool _mayCompare(String userId) =>
      _ownsLocalData(userId) && !database.hasUnsettledTransactionWrites();

  int _later(int a, int b) => a > b ? a : b;
}

class _PullOutcome {
  const _PullOutcome({
    this.finished = false,
    this.resync = false,
    this.epochChanged = false,
    this.accessChanged = false,
    this.households = const <String>{},
    this.manifest,
  });

  final bool finished;
  final bool resync;
  final bool epochChanged;
  final bool accessChanged;
  final Set<String> households;
  final MobileSyncManifest? manifest;
}

List<ExpenseEntry> _entries(Object? rows) => [
  if (rows is List)
    for (final row in rows.whereType<Map>())
      ExpenseEntry.fromJson(Map<String, dynamic>.from(row)),
];

List<String> _strings(Object? values) => [
  if (values is List)
    for (final value in values) value.toString(),
];

Map<String, dynamic> _jsonObject(Object? response) =>
    response is Map<String, dynamic>
    ? response
    : Map<String, dynamic>.from(response as Map);

Future<MobileSyncPage> supabaseMobileSyncPullFetcher({
  required String userId,
  required int cursor,
  required int? afterRevision,
  required String? afterId,
  required int limit,
  required bool verify,
}) async {
  final response = await supabase.rpc(
    mobileSyncPullRpcName,
    params: {
      'p_user_id': userId,
      'p_cursor': cursor,
      'p_after_revision': afterRevision,
      'p_after_id': afterId,
      'p_limit': limit,
      'p_verify': verify,
    },
  );
  return MobileSyncPage.fromJson(_jsonObject(response));
}

Future<MobileSyncIndexPage> supabaseMobileSyncIndexFetcher({
  required String userId,
  required LocalSyncScopeKind kind,
  required String? householdId,
  required String? afterId,
  required int limit,
}) async {
  final data = _jsonObject(
    await supabase.rpc(
      mobileSyncIndexRpcName,
      params: {
        'p_user_id': userId,
        'p_kind': kind.name,
        'p_household_id': householdId,
        'p_after_id': afterId,
        'p_limit': limit,
      },
    ),
  );
  final entries = data['entries'];
  return MobileSyncIndexPage(
    revisions: {
      if (entries is List)
        for (final entry in entries.whereType<List>())
          if (entry.length >= 2) entry[0].toString(): (entry[1] as num).toInt(),
    },
    hasMore: data['hasMore'] == true,
  );
}

Future<List<ExpenseEntry>> supabaseMobileSyncRowsFetcher({
  required String userId,
  required LocalSyncScopeKind kind,
  required List<String> ids,
}) async {
  final data = _jsonObject(
    await supabase.rpc(
      mobileSyncRowsRpcName,
      params: {'p_user_id': userId, 'p_kind': kind.name, 'p_ids': ids},
    ),
  );
  return _entries(data['rows']);
}
