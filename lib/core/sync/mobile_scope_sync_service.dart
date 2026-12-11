import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/core/sync/mobile_delta_sync_service.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

const String mobileSyncManifestRpcName = 'get_mobile_sync_manifest_v1';
const String mobileSyncScopeIdsRpcName = 'get_mobile_sync_scope_ids_v1';
const String mobileSyncTransactionsByIdsRpcName =
    'get_mobile_sync_transactions_by_ids_v1';

/// What the server says a complete device copy must contain, per Space. The
/// null key is the Personal Space.
class MobileSyncManifest {
  const MobileSyncManifest({
    required this.households,
    required this.transactions,
    required this.transfers,
  });

  factory MobileSyncManifest.fromJson(Map<String, dynamic> json) {
    Map<String?, LocalSyncScopeDigest> scopes(Object? value) {
      return {
        if (value is List)
          for (final scope in value.whereType<Map>())
            scope['householdId']?.toString(): LocalSyncScopeDigest(
              count: (scope['count'] as num?)?.toInt() ?? 0,
              checksum: (scope['checksum'] as num?)?.toInt() ?? 0,
            ),
      };
    }

    final households = json['households'];
    return MobileSyncManifest(
      households: {
        if (households is List)
          for (final id in households) id.toString(),
      },
      transactions: scopes(json['transactions']),
      transfers: scopes(json['transfers']),
    );
  }

  /// Shared Spaces the caller belongs to.
  final Set<String> households;
  final Map<String?, LocalSyncScopeDigest> transactions;
  final Map<String?, LocalSyncScopeDigest> transfers;
}

class MobileSyncScopeIdsPage {
  const MobileSyncScopeIdsPage({required this.ids, required this.hasMore});

  final List<String> ids;
  final bool hasMore;
}

typedef MobileSyncManifestFetcher =
    Future<MobileSyncManifest> Function(String userId);
typedef MobileSyncScopeIdsFetcher =
    Future<MobileSyncScopeIdsPage> Function({
      required String userId,
      required String? householdId,
      required String? afterId,
      required int limit,
    });
typedef MobileSyncTransactionsFetcher =
    Future<List<ExpenseEntry>> Function({
      required String userId,
      required List<String> ids,
    });
typedef MobileSyncTransfersPuller =
    Future<Set<String>?> Function({required String userId});

enum MobileScopeVerificationOutcome {
  /// Every Space the caller can see now holds a verified complete copy.
  complete,

  /// At least one Space could not be completed in this pass.
  incomplete,

  /// A local change still awaits the server; nothing was compared.
  pendingLocalWrites,

  /// The backend does not offer the comparison yet.
  unsupported,
}

class MobileScopeVerification {
  const MobileScopeVerification({
    required this.outcome,
    this.completeScopes = const <String>{},
    this.incompleteScopes = const <String>{},
    this.fetchedTransactions = 0,
    this.removedTransactions = 0,
  });

  final MobileScopeVerificationOutcome outcome;
  final Set<String> completeScopes;
  final Set<String> incompleteScopes;
  final int fetchedTransactions;
  final int removedTransactions;
}

/// Proves that the local copy of each Space equals what the server would give
/// the signed-in user, and repairs the difference when it does not.
///
/// The delta keeps a device current but cannot show that nothing was ever
/// missed: a Space joined after the cursor passed its rows, a row hidden by a
/// privacy change that predates the device, or an interrupted first sync all
/// leave a copy that looks plausible and is not complete. Only a Space that
/// passes this comparison is read without asking the server.
class MobileScopeSyncService {
  MobileScopeSyncService({
    required this.database,
    required this.fetchManifest,
    required this.fetchScopeIds,
    required this.fetchTransactions,
    this.pullAllTransfers,
    this.maxRepairBatches = 20,
    this.recentRefreshCount = 200,
    this.verificationInterval = const Duration(hours: 12),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final MonekoDatabase database;
  final MobileSyncManifestFetcher fetchManifest;
  final MobileSyncScopeIdsFetcher fetchScopeIds;
  final MobileSyncTransactionsFetcher fetchTransactions;
  final MobileSyncTransfersPuller? pullAllTransfers;

  /// Missing transactions are fetched 500 at a time; a pass stops after this
  /// many requests and the next pass continues.
  final int maxRepairBatches;

  /// How many of a Space's newest transactions are read again after it
  /// passes, to pick up fields that come from other records. See
  /// [_refreshRecent].
  final int recentRefreshCount;
  final Duration verificationInterval;
  final DateTime Function() _now;

  static const int _idPageSize = 5000;
  static const int _maxIdPages = 60;
  static const int _fetchBatchSize = 500;

  bool _unsupported = false;
  Future<MobileScopeVerification>? _running;
  DateTime? _retryAfter;

  /// Whether a comparison is due. Complete copies are re-checked occasionally;
  /// an incomplete one is retried on the next sync, with a pause after a pass
  /// that could not finish.
  bool isVerificationDue(String userId) {
    if (_unsupported || userId.isEmpty) return false;
    final now = _now();
    final retryAfter = _retryAfter;
    if (retryAfter != null && now.isBefore(retryAfter)) return false;
    final verifiedAt = database.lastSyncScopeVerification(userId);
    return verifiedAt == null ||
        now.toUtc().difference(verifiedAt) >= verificationInterval;
  }

  /// Compares every Space with the server. Call only after a delta pull
  /// reached the end of the change stream.
  Future<MobileScopeVerification> verify({required String userId}) {
    return _running ??= _verify(userId).whenComplete(() => _running = null);
  }

  Future<MobileScopeVerification> _verify(String userId) async {
    const pending = MobileScopeVerification(
      outcome: MobileScopeVerificationOutcome.pendingLocalWrites,
    );
    if (_unsupported) {
      return const MobileScopeVerification(
        outcome: MobileScopeVerificationOutcome.unsupported,
      );
    }
    if (database.hasUnsettledTransactionWrites()) return pending;

    final MobileSyncManifest manifest;
    try {
      manifest = await fetchManifest(userId);
    } catch (error) {
      if (!isMissingRpcFunction(error)) rethrow;
      _unsupported = true;
      return const MobileScopeVerification(
        outcome: MobileScopeVerificationOutcome.unsupported,
      );
    }
    if (!_mayWrite(userId)) return pending;

    final personalScope = localScopeKey(userId: userId, householdId: null);
    String scopeKeyOf(String? householdId) =>
        localScopeKey(userId: userId, householdId: householdId);

    // Every Space the caller belongs to is expected, even when it is empty.
    final expected = <String?>{
      null,
      ...manifest.households,
      ...manifest.transactions.keys,
      ...manifest.transfers.keys,
    };
    final expectedKeys = {for (final id in expected) scopeKeyOf(id)};

    var fetched = 0;
    var removed = 0;
    var repairBatches = 0;
    final complete = <String>{};
    final incomplete = <String>{};

    // A Space the server no longer lists holds nothing the caller may keep.
    for (final scopeKey in database.localHouseholdSyncScopeKeys()) {
      if (expectedKeys.contains(scopeKey) || scopeKey == personalScope) {
        continue;
      }
      for (final kind in LocalSyncScopeKind.values) {
        final ids = database.localSyncScopeRecordIds(
          scopeKey: scopeKey,
          kind: kind,
        );
        removed += kind == LocalSyncScopeKind.transfers
            ? await database.deleteSyncedTransfersByIds(ids)
            : await database.deleteSyncedTransactions(ids);
        _mark(
          userId: userId,
          scopeKey: scopeKey,
          kind: kind,
          isComplete: false,
        );
      }
    }

    for (final householdId in expected) {
      final scopeKey = scopeKeyOf(householdId);
      const kind = LocalSyncScopeKind.transactions;
      final wanted =
          manifest.transactions[householdId] ??
          const LocalSyncScopeDigest(count: 0, checksum: 0);
      var local = database.localSyncScopeRecordIds(
        scopeKey: scopeKey,
        kind: kind,
      );
      if (syncScopeDigestOf(local) != wanted) {
        // Readers fall back to the server while the copy is being repaired.
        _mark(
          userId: userId,
          scopeKey: scopeKey,
          kind: kind,
          isComplete: false,
        );
        // The listing describes this moment; rows stored later are newer.
        final listedAt = DateTime.now().toUtc();
        final server = await _serverIds(userId, householdId);
        if (server == null || !_mayWrite(userId)) {
          incomplete.add(scopeKey);
          continue;
        }
        local = database.localSyncScopeRecordIds(
          scopeKey: scopeKey,
          kind: kind,
        );
        final extra = local.difference(server);
        final isMember =
            householdId == null || manifest.households.contains(householdId);
        if (isMember && extra.length > _removalLimit(local.length)) {
          // Far more local rows than a missed removal explains. Keep them and
          // keep asking the server for this Space.
          incomplete.add(scopeKey);
          continue;
        }
        removed += await database.deleteSyncedTransactions(
          extra,
          writtenBefore: listedAt,
        );
        final missing = server.difference(local).toList()..sort();
        for (
          var start = 0;
          start < missing.length && repairBatches < maxRepairBatches;
          start += _fetchBatchSize
        ) {
          repairBatches++;
          final batch = missing.sublist(
            start,
            start + _fetchBatchSize > missing.length
                ? missing.length
                : start + _fetchBatchSize,
          );
          final rows = attributableSyncEntries(
            await fetchTransactions(userId: userId, ids: batch),
            userId,
          );
          if (!_mayWrite(userId)) break;
          await database.upsertTransactions(rows);
          fetched += rows.length;
        }
        final repaired = database.localSyncScopeRecordIds(
          scopeKey: scopeKey,
          kind: kind,
        );
        final unlisted = repaired.difference(server);
        final newer = unlisted.isEmpty
            ? const <String>{}
            : database.syncedRecordIdsWrittenSince(
                scopeKey: scopeKey,
                since: listedAt,
              );
        if (!repaired.containsAll(server) || !newer.containsAll(unlisted)) {
          incomplete.add(scopeKey);
          continue;
        }
      }
      _mark(userId: userId, scopeKey: scopeKey, kind: kind, isComplete: true);
      complete.add(scopeKey);
      await _refreshRecent(userId, scopeKey);
    }

    removed += await _verifyTransfers(
      userId: userId,
      manifest: manifest,
      expected: expected,
      scopeKeyOf: scopeKeyOf,
    );

    // A pass that made progress continues on the next sync; one that could
    // not move forward waits before asking the server again.
    _retryAfter = incomplete.isEmpty || fetched > 0
        ? null
        : _now().add(const Duration(minutes: 30));
    return MobileScopeVerification(
      outcome: incomplete.isEmpty
          ? MobileScopeVerificationOutcome.complete
          : MobileScopeVerificationOutcome.incomplete,
      completeScopes: complete,
      incompleteScopes: incomplete,
      fetchedTransactions: fetched,
      removedTransactions: removed,
    );
  }

  /// Reads a verified Space's newest transactions again.
  ///
  /// A few fields a row shows come from other records: a merchant's logo, or
  /// whether a bank marked the payment as recurring. They can change without
  /// the transaction itself changing, so the delta never mentions them. While
  /// a Space was reconciled with the server on every visit, its first page
  /// picked such changes up; this keeps the rows people look at as current.
  Future<void> _refreshRecent(String userId, String scopeKey) async {
    if (recentRefreshCount <= 0) return;
    try {
      final ids = database.newestSyncedTransactionIds(
        scopeKey: scopeKey,
        limit: recentRefreshCount,
      );
      if (ids.isEmpty) return;
      final rows = attributableSyncEntries(
        await fetchTransactions(userId: userId, ids: ids),
        userId,
      );
      if (_mayWrite(userId)) await database.upsertTransactions(rows);
    } catch (_) {
      // The Space is verified either way; the next pass reads them again.
    }
  }

  /// Transfers are few, so a mismatch is repaired by reading them all again.
  Future<int> _verifyTransfers({
    required String userId,
    required MobileSyncManifest manifest,
    required Set<String?> expected,
    required String Function(String? householdId) scopeKeyOf,
  }) async {
    const kind = LocalSyncScopeKind.transfers;
    LocalSyncScopeDigest wanted(String? householdId) =>
        manifest.transfers[householdId] ??
        const LocalSyncScopeDigest(count: 0, checksum: 0);
    bool matches(String? householdId) =>
        database.localSyncScopeDigest(
          scopeKey: scopeKeyOf(householdId),
          kind: kind,
        ) ==
        wanted(householdId);

    var removed = 0;
    if (!expected.every(matches)) {
      for (final householdId in expected.where((id) => !matches(id))) {
        _mark(
          userId: userId,
          scopeKey: scopeKeyOf(householdId),
          kind: kind,
          isComplete: false,
        );
      }
      final listedAt = DateTime.now().toUtc();
      final listed = await pullAllTransfers?.call(userId: userId);
      if (listed != null && _mayWrite(userId)) {
        for (final householdId in expected) {
          final stale = database
              .localSyncScopeRecordIds(
                scopeKey: scopeKeyOf(householdId),
                kind: kind,
              )
              .difference(listed);
          removed += await database.deleteSyncedTransfersByIds(
            stale,
            writtenBefore: listedAt,
          );
        }
      }
    }
    for (final householdId in expected) {
      _mark(
        userId: userId,
        scopeKey: scopeKeyOf(householdId),
        kind: kind,
        isComplete: matches(householdId),
      );
    }
    return removed;
  }

  /// Records a comparison result, stamped with this service's clock so that
  /// [isVerificationDue] measures against the same clock.
  void _mark({
    required String userId,
    required String scopeKey,
    required LocalSyncScopeKind kind,
    required bool isComplete,
  }) {
    database.markSyncScope(
      userId: userId,
      scopeKey: scopeKey,
      kind: kind,
      isComplete: isComplete,
      verifiedAt: _now().toUtc(),
    );
  }

  /// The comparison may change local rows only while they still belong to the
  /// caller and no local change is waiting for the server.
  bool _mayWrite(String userId) {
    final owner = database.activeTransactionOwner;
    return (owner == null || owner.isEmpty || owner == userId) &&
        !database.hasUnsettledTransactionWrites();
  }

  Future<Set<String>?> _serverIds(String userId, String? householdId) async {
    final ids = <String>{};
    String? afterId;
    for (var page = 0; page < _maxIdPages; page++) {
      final result = await fetchScopeIds(
        userId: userId,
        householdId: householdId,
        afterId: afterId,
        limit: _idPageSize,
      );
      ids.addAll(result.ids);
      if (!result.hasMore || result.ids.isEmpty) return ids;
      afterId = result.ids.last;
    }
    return null;
  }

  /// A handful of missed removals is repaired; a large share of a Space
  /// disappearing is not something to act on from one comparison.
  int _removalLimit(int localCount) {
    final share = localCount ~/ 5;
    return share > 25 ? share : 25;
  }
}

Map<String, dynamic> _jsonObject(Object? response) =>
    response is Map<String, dynamic>
    ? response
    : Map<String, dynamic>.from(response as Map);

Future<MobileSyncManifest> supabaseMobileSyncManifestFetcher(
  String userId,
) async {
  final response = await supabase.rpc(
    mobileSyncManifestRpcName,
    params: {'p_user_id': userId},
  );
  return MobileSyncManifest.fromJson(_jsonObject(response));
}

Future<MobileSyncScopeIdsPage> supabaseMobileSyncScopeIdsFetcher({
  required String userId,
  required String? householdId,
  required String? afterId,
  required int limit,
}) async {
  final data = _jsonObject(
    await supabase.rpc(
      mobileSyncScopeIdsRpcName,
      params: {
        'p_user_id': userId,
        'p_household_id': householdId,
        'p_after_id': afterId,
        'p_limit': limit,
      },
    ),
  );
  final ids = data['ids'];
  return MobileSyncScopeIdsPage(
    ids: [
      if (ids is List)
        for (final id in ids) id.toString(),
    ],
    hasMore: data['hasMore'] == true,
  );
}

Future<List<ExpenseEntry>> supabaseMobileSyncTransactionsFetcher({
  required String userId,
  required List<String> ids,
}) async {
  final data = _jsonObject(
    await supabase.rpc(
      mobileSyncTransactionsByIdsRpcName,
      params: {'p_user_id': userId, 'p_ids': ids},
    ),
  );
  final rows = data['transactions'];
  return [
    if (rows is List)
      for (final row in rows.whereType<Map>())
        ExpenseEntry.fromJson(Map<String, dynamic>.from(row)),
  ];
}
