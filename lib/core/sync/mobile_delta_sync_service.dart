import 'dart:convert';

import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

const String mobileDeltaEntityName = 'mobile_delta_v5';
const String mobileDeltaRpcName = 'get_mobile_delta_v6';

/// The index-backed delta. Same cursor, ordering and payload as v6; a backend
/// that does not have it yet is read through [mobileDeltaRpcName].
const String mobileDeltaPreferredRpcName = 'get_mobile_delta_v7';
const String mobileTransferDeltaEntityName = 'mobile_transfer_delta_v1';
const String mobileTransferDeltaRpcName = 'get_mobile_transfer_delta_v1';
const int _maxDeltaPagesPerPull = 20;

typedef MobileDeltaFetcher = Future<MobileDelta> Function({
  required String userId,
  required DateTime? since,
  required String? sinceId,
  required int limit,
});

class MobileDelta {
  const MobileDelta({
    this.transactions = const <ExpenseEntry>[],
    this.deletedTransactionIds = const <String>[],
    this.nextCursor,
    this.nextCursorId,
    this.hasMore = false,
    this.changedLocally = false,
  });

  factory MobileDelta.fromJson(Map<String, dynamic> json) {
    final transactionRows = json['transactions'];
    final deletedRows = json['deletedTransactionIds'];
    final cursor = json['nextCursor']?.toString();

    return MobileDelta(
      transactions: transactionRows is List
          ? transactionRows
              .whereType<Map>()
              .map((row) => ExpenseEntry.fromJson(
                    Map<String, dynamic>.from(row),
                  ))
              .toList(growable: false)
          : const <ExpenseEntry>[],
      deletedTransactionIds: deletedRows is List
          ? deletedRows.map((value) => value.toString()).toList(growable: false)
          : const <String>[],
      nextCursor:
          cursor == null || cursor.isEmpty ? null : DateTime.tryParse(cursor),
      nextCursorId: json['nextCursorId']?.toString(),
      hasMore: json['hasMore'] == true,
    );
  }

  final List<ExpenseEntry> transactions;
  final List<String> deletedTransactionIds;
  final DateTime? nextCursor;
  final String? nextCursorId;
  final bool hasMore;

  /// Whether applying this delta changed anything stored on the device. A
  /// pull that only re-read rows the device already holds leaves it false.
  final bool changedLocally;
}

/// A row saved through one of the caller's contacts can arrive without an
/// owner. In the caller's Personal Space it is theirs. Elsewhere the owner is
/// unknown, and a row that cannot be attributed is not stored.
List<ExpenseEntry> attributableSyncEntries(
  List<ExpenseEntry> entries,
  String userId,
) {
  if (entries.every((entry) => entry.userId?.trim().isNotEmpty == true)) {
    return entries;
  }
  return [
    for (final entry in entries)
      if (entry.userId?.trim().isNotEmpty == true)
        entry
      else if (entry.householdId?.trim().isNotEmpty != true &&
          entry.contactId?.trim().isNotEmpty == true)
        entry.copyWith(userId: userId),
  ];
}

class MobileDeltaSyncService {
  const MobileDeltaSyncService({
    required this.database,
    required this.fetchDelta,
    this.fetchTransferDelta,
    this.overlap = Duration.zero,
  });

  final MonekoDatabase database;
  final MobileDeltaFetcher fetchDelta;
  final MobileDeltaFetcher? fetchTransferDelta;

  /// How far before the stored cursor each pull starts reading again.
  ///
  /// The cursor orders by the time a row was last written. A write that was
  /// still uncommitted when an earlier pull passed its timestamp would
  /// otherwise never be delivered. Re-reading a short window is harmless:
  /// rows the device already holds are left untouched.
  final Duration overlap;

  Future<MobileDelta> pullAndApply({
    required String userId,
    DateTime? since,
    int limit = 500,
  }) async {
    final revision = database.transactionRevision;
    final expenses = await _pullAndApplyEntity(
      userId: userId,
      since: since,
      limit: limit,
      entityName: mobileDeltaEntityName,
      fetch: fetchDelta,
    );
    final transferFetcher = fetchTransferDelta;
    if (transferFetcher == null) {
      return MobileDelta(
        transactions: expenses.transactions,
        deletedTransactionIds: expenses.deletedTransactionIds,
        nextCursor: expenses.nextCursor,
        nextCursorId: expenses.nextCursorId,
        hasMore: expenses.hasMore,
        changedLocally: database.transactionRevision != revision,
      );
    }
    final transfers = await _pullAndApplyEntity(
      userId: userId,
      since: since,
      limit: limit,
      entityName: mobileTransferDeltaEntityName,
      fetch: transferFetcher,
    );
    return MobileDelta(
      transactions: [...expenses.transactions, ...transfers.transactions],
      deletedTransactionIds: [
        ...expenses.deletedTransactionIds,
        ...transfers.deletedTransactionIds
      ],
      nextCursor: expenses.nextCursor,
      nextCursorId: expenses.nextCursorId,
      hasMore: expenses.hasMore || transfers.hasMore,
      changedLocally: database.transactionRevision != revision,
    );
  }

  /// Reads every transfer again from the start and returns the transfer ids
  /// the server listed, or null when the read did not reach the end.
  Future<Set<String>?> pullAllTransfers({
    required String userId,
    int limit = 500,
    int maxPages = 40,
  }) async {
    final fetch = fetchTransferDelta;
    if (fetch == null) return null;
    final seen = <String>{};
    var cursor = const _MobileDeltaStoredCursor(changedAt: null);
    for (var page = 0; page < maxPages; page++) {
      final delta = await fetch(
        userId: userId,
        since: cursor.changedAt,
        sinceId: cursor.id,
        limit: limit,
      );
      if (!_ownsLocalData(userId)) return null;
      final entries = attributableSyncEntries(delta.transactions, userId);
      await database.upsertTransactions(entries);
      await database.deleteTransactionsByIds(delta.deletedTransactionIds);
      for (final entry in entries) {
        final parts = entry.id.split(':');
        if (parts.length == 3) seen.add(parts[1]);
      }
      for (final id in delta.deletedTransactionIds) {
        final parts = id.split(':');
        if (parts.length == 3) seen.remove(parts[1]);
      }
      if (!delta.hasMore || delta.nextCursor == null) return seen;
      cursor = _MobileDeltaStoredCursor(
        changedAt: delta.nextCursor,
        id: delta.nextCursorId,
      );
    }
    return null;
  }

  Future<MobileDelta> _pullAndApplyEntity({
    required String userId,
    required DateTime? since,
    required int limit,
    required String entityName,
    required MobileDeltaFetcher fetch,
  }) async {
    final scopeKey = _cursorScopeKey(userId);
    final storedCursor = since == null
        ? _MobileDeltaStoredCursor.fromValue(
            await database.getSyncCursorValue(
              entityName: entityName,
              scopeKey: scopeKey,
            ),
          )
        : _MobileDeltaStoredCursor(changedAt: since);

    // Start a little before the stored cursor; see [overlap].
    final overlapStart = since == null && overlap > Duration.zero
        ? storedCursor.changedAt?.subtract(overlap)
        : null;
    var pageCursor = overlapStart == null
        ? storedCursor
        : _MobileDeltaStoredCursor(changedAt: overlapStart);
    var savedCursor = storedCursor;
    var lastDelta = const MobileDelta();
    final transactions = <ExpenseEntry>[];
    final deletedTransactionIds = <String>[];

    for (var page = 0; page < _maxDeltaPagesPerPull; page++) {
      final delta = await fetch(
        userId: userId,
        since: pageCursor.changedAt,
        sinceId: pageCursor.id,
        limit: limit,
      );
      // The reply belongs to [userId]; never store it in another account's
      // local data after an account change.
      if (!_ownsLocalData(userId)) break;
      final entries = attributableSyncEntries(delta.transactions, userId);
      await database.upsertTransactions(entries);
      await database.deleteTransactionsByIds(delta.deletedTransactionIds);

      transactions.addAll(entries);
      deletedTransactionIds.addAll(delta.deletedTransactionIds);
      lastDelta = delta;

      if (delta.nextCursor == null) break;

      pageCursor = _MobileDeltaStoredCursor(
        changedAt: delta.nextCursor,
        id: delta.nextCursorId,
      );
      // A page that only re-read the overlap ends before the stored cursor.
      // The stored cursor never moves backwards.
      if (pageCursor.isAfter(savedCursor)) {
        savedCursor = pageCursor;
        await database.setSyncCursorValue(
          entityName: entityName,
          scopeKey: scopeKey,
          cursor: pageCursor.toValue(),
        );
      }

      if (!delta.hasMore) break;
    }

    return MobileDelta(
      transactions: transactions,
      deletedTransactionIds: deletedTransactionIds,
      nextCursor: lastDelta.nextCursor,
      nextCursorId: lastDelta.nextCursorId,
      hasMore: lastDelta.hasMore,
    );
  }

  bool _ownsLocalData(String userId) {
    final owner = database.activeTransactionOwner;
    return owner == null || owner.isEmpty || owner == userId;
  }

  String _cursorScopeKey(String userId) => '$userId:all';
}

MobileDeltaFetcher supabaseMobileDeltaFetcher(
    {String rpcName = mobileDeltaRpcName}) {
  return ({
    required String userId,
    required DateTime? since,
    required String? sinceId,
    required int limit,
  }) async {
    final response = await supabase.rpc(
      rpcName,
      params: {
        'p_user_id': userId,
        'p_since': since?.toUtc().toIso8601String(),
        'p_since_id': sinceId,
        'p_limit': limit,
      },
    );
    final data = response is Map<String, dynamic>
        ? response
        : Map<String, dynamic>.from(response as Map);
    return MobileDelta.fromJson(data);
  };
}

/// True when the backend does not have the called function yet.
bool isMissingRpcFunction(Object error) =>
    error is PostgrestException &&
    (error.code == 'PGRST202' || error.code == '42883');

/// Reads through [preferred], and through [fallback] for the rest of the
/// session once the backend reports it does not have [preferred].
MobileDeltaFetcher mobileDeltaFetcherWithFallback({
  required MobileDeltaFetcher preferred,
  required MobileDeltaFetcher fallback,
}) {
  var preferredAvailable = true;
  return ({
    required String userId,
    required DateTime? since,
    required String? sinceId,
    required int limit,
  }) async {
    if (preferredAvailable) {
      try {
        return await preferred(
          userId: userId,
          since: since,
          sinceId: sinceId,
          limit: limit,
        );
      } catch (error) {
        if (!isMissingRpcFunction(error)) rethrow;
        preferredAvailable = false;
      }
    }
    return fallback(
      userId: userId,
      since: since,
      sinceId: sinceId,
      limit: limit,
    );
  };
}

class _MobileDeltaStoredCursor {
  const _MobileDeltaStoredCursor({
    required this.changedAt,
    this.id,
  });

  factory _MobileDeltaStoredCursor.fromValue(String? value) {
    if (value == null || value.isEmpty) {
      return const _MobileDeltaStoredCursor(changedAt: null);
    }

    try {
      final decoded = jsonDecode(value);
      if (decoded is Map) {
        final json = Map<String, dynamic>.from(decoded);
        final changedAt = json['changedAt']?.toString();
        return _MobileDeltaStoredCursor(
          changedAt: changedAt == null ? null : DateTime.tryParse(changedAt),
          id: json['id']?.toString(),
        );
      }
    } catch (_) {}

    return _MobileDeltaStoredCursor(changedAt: DateTime.tryParse(value));
  }

  final DateTime? changedAt;
  final String? id;

  /// Whether this cursor is later in change order than [other].
  bool isAfter(_MobileDeltaStoredCursor other) {
    final mine = changedAt;
    final theirs = other.changedAt;
    if (mine == null) return false;
    if (theirs == null) return true;
    final order = mine.compareTo(theirs);
    if (order != 0) return order > 0;
    return (id ?? '').compareTo(other.id ?? '') > 0;
  }

  String toValue() {
    return jsonEncode({
      'changedAt': changedAt?.toUtc().toIso8601String(),
      if (id != null && id!.isNotEmpty) 'id': id,
    });
  }
}
