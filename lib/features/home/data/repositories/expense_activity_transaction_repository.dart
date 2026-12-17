import 'dart:async';

import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_sync_service.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum ExpenseActivityTransactionStatus {
  /// The transaction is on this device (or was just read from the server).
  found,

  /// The capture's transaction is not written or confirmed yet.
  saving,

  /// Deleted, turned recurring, someone else's or in a Space the owner no
  /// longer belongs to, established locally or by a successful server read.
  unavailable,

  /// The server could not be asked; nothing is known about the row.
  unreachable,
}

typedef ExpenseActivityTransaction = ({
  ExpenseActivityTransactionStatus status,
  ExpenseEntry? entry,
});

/// A server row found by its save key, as the owner may read it.
typedef ExpenseSaveKeyMatch = ({
  String id,
  String? userId,
  bool isRecurring,
  bool isDeleted,
});

typedef ExpenseSaveKeyLookup =
    Future<List<ExpenseSaveKeyMatch>> Function({
      required String userId,
      required List<String> saveKeys,
    });

typedef SpaceMembershipLookup =
    Future<bool> Function({
      required String userId,
      required String householdId,
    });

/// Finds the transaction an Expense Activity entry advertises.
///
/// The device's copy answers first, by every id and save key the capture's
/// rows carry. A capture whose save is still being written or confirmed is
/// reported as saving, after briefly waiting for its local write.
///
/// A confirmed save missing on this device is asked of the server under the
/// signed-in owner's session, never from the device's absence alone: a
/// confirmed row can be missing locally while the sync cursor is already past
/// it. The save key resolves its server id ([findBySaveKeys], row-level
/// security, owner only) when no server id is known; the canonical row is
/// then read by id ([fetchRows], `mobile_sync_rows_v1`, which checks
/// `auth.uid()`). A row in a Space is opened only while the owner is still a
/// member ([isSpaceMember]). Nothing pending is discarded or rewritten here.
class ExpenseActivityTransactionRepository {
  ExpenseActivityTransactionRepository({
    required this.database,
    required this.fetchRows,
    required this.findBySaveKeys,
    required this.isSpaceMember,
    this.writeWait = const Duration(seconds: 2),
    this.networkWait = const Duration(seconds: 15),
  });

  final MonekoDatabase database;
  final MobileSyncRowsFetcher fetchRows;
  final ExpenseSaveKeyLookup findBySaveKeys;
  final SpaceMembershipLookup isSpaceMember;

  /// How long an entry whose analysis is back waits for its local write.
  final Duration writeWait;

  /// Bound on all server reads of one tap (at most three small sequential
  /// reads: save key, row, membership). Each normally answers within a
  /// second; 15 s leaves room for a slow mobile connection and a session
  /// refresh, yet ends a stalled request while the user still watches the
  /// spinner. The reads change nothing, so abandoning them is safe.
  final Duration networkWait;

  static const ExpenseActivityTransaction _unreachable = (
    status: ExpenseActivityTransactionStatus.unreachable,
    entry: null,
  );

  Future<ExpenseActivityTransaction> resolve({
    required String userId,
    required String captureId,
    String? transactionId,
  }) async {
    if (userId.isEmpty || captureId.isEmpty) {
      return (
        status: ExpenseActivityTransactionStatus.unavailable,
        entry: null,
      );
    }
    final local = await _readOrAwaitWrite(
      () => database.readAiCaptureTransaction(
        userId: userId,
        captureId: captureId,
        transactionId: transactionId,
      ),
    );
    if (local.visible != null) return _found(local.visible!);
    if (local.removed) return _unavailable(userId, captureId);
    if (local.pending) {
      return (status: ExpenseActivityTransactionStatus.saving, entry: null);
    }

    // Confirmed by the server but not on this device.
    final serverIds = [
      for (final id in local.ids)
        if (syncRecordIdChecksum(id) != null) id,
    ];
    // Nothing to ask with is not evidence of a deletion.
    if (serverIds.isEmpty && local.saveKeys.isEmpty) return _unreachable;
    final ExpenseEntry? row;
    try {
      // One bound for every request of this tap; a stalled network leaves
      // nothing decided and the entry as it is.
      row = await _readFromServer(
        userId: userId,
        serverIds: serverIds,
        saveKeys: local.saveKeys,
      ).timeout(networkWait);
    } catch (_) {
      return _unreachable;
    }
    if (row == null) return _unavailable(userId, captureId);
    // Stored revisions are kept when newer; pending local work is untouched.
    await database.upsertTransactions([row]);
    final stored = await database.getTransactionByIdOrClientRecordId(
      row.id,
      visibleOnly: true,
    );
    return _found(stored ?? row);
  }

  /// The owner's current row as the server gives it, or null when a
  /// successful read establishes it is deleted, recurring, not theirs or in
  /// a Space they left. Throws when the server could not answer.
  Future<ExpenseEntry?> _readFromServer({
    required String userId,
    required List<String> serverIds,
    required Set<String> saveKeys,
  }) async {
    var ids = serverIds;
    if (ids.isEmpty) {
      final matches = await findBySaveKeys(
        userId: userId,
        saveKeys: saveKeys.toList(growable: false),
      );
      ids = [
        for (final match in matches)
          if (match.userId == userId &&
              !match.isDeleted &&
              !match.isRecurring &&
              syncRecordIdChecksum(match.id) != null)
            match.id,
      ];
      // The owner's save key matches no current, non-recurring row.
      if (ids.isEmpty) return null;
    }
    final rows = await fetchRows(
      userId: userId,
      kind: LocalSyncScopeKind.transactions,
      ids: ids,
    );
    final row = rows
        .where((row) => row.userId == userId && !row.isRecurring)
        .firstOrNull;
    if (row == null) return null;
    final householdId = row.householdId?.trim();
    if (householdId != null &&
        householdId.isNotEmpty &&
        !await isSpaceMember(userId: userId, householdId: householdId)) {
      return null;
    }
    return row;
  }

  static ExpenseActivityTransaction _found(ExpenseEntry entry) =>
      (status: ExpenseActivityTransactionStatus.found, entry: entry);

  ExpenseActivityTransaction _unavailable(String userId, String captureId) {
    // The pill stops advertising it. Only a handed-off capture is affected.
    database.dismissSettledAiExpenseActivity(userId, captureId);
    return (status: ExpenseActivityTransactionStatus.unavailable, entry: null);
  }

  /// Reads again on every local change while the save is still being
  /// written, for at most [writeWait].
  Future<_LocalTransaction> _readOrAwaitWrite(
    _LocalTransaction Function() read,
  ) async {
    final changes = StreamController<void>();
    // Listen before the first read so a write in between is not missed.
    final subscriptions = [
      database.transactionChanges.listen(changes.add),
      database.aiInputChanges.listen(changes.add),
      database.outboxAttemptChanges.listen(changes.add),
    ];
    final events = StreamIterator(changes.stream);
    final elapsed = Stopwatch()..start();
    try {
      var local = read();
      while (local.visible == null && !local.removed && local.pending) {
        final remaining = writeWait - elapsed.elapsed;
        if (remaining <= Duration.zero) break;
        final changed = await events.moveNext().timeout(
          remaining,
          onTimeout: () => false,
        );
        if (!changed) break;
        local = read();
      }
      return local;
    } finally {
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
      await events.cancel();
      unawaited(changes.close());
    }
  }
}

typedef _LocalTransaction = ({
  ExpenseEntry? visible,
  bool removed,
  bool pending,
  Set<String> ids,
  Set<String> saveKeys,
});

/// The owner's transactions saved under [saveKeys], read with the caller's
/// own session: row-level security limits it to rows the caller may see
/// and hides deleted ones, and the owner filter keeps it to their own saves.
Future<List<ExpenseSaveKeyMatch>> supabaseExpenseSaveKeyLookup(
  SupabaseClient client, {
  required String userId,
  required List<String> saveKeys,
}) async {
  if (userId.isEmpty || saveKeys.isEmpty) return const [];
  final rows = await client
      .from('expenses')
      .select('id, user_id, is_recurring, deleted_at')
      .eq('user_id', userId)
      .inFilter('idempotency_key', saveKeys);
  return [
    for (final row in rows)
      (
        id: row['id'].toString(),
        userId: row['user_id']?.toString(),
        isRecurring: row['is_recurring'] == true,
        isDeleted: row['deleted_at'] != null,
      ),
  ];
}

/// Whether [userId] still belongs to the Space, read with their own session.
Future<bool> supabaseSpaceMembershipLookup(
  SupabaseClient client, {
  required String userId,
  required String householdId,
}) async {
  final rows = await client
      .from('household_members')
      .select('household_id')
      .eq('household_id', householdId)
      .eq('user_id', userId)
      .limit(1);
  return rows.isNotEmpty;
}
