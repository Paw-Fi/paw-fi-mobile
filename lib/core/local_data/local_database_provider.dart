import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';

final localDatabaseProvider = FutureProvider<MonekoDatabase>((ref) async {
  final database = await MonekoDatabase.openDefault();
  database.bindTransactionSession(ref.read(authProvider).uid);
  ref.listen(authProvider.select((user) => user.uid), (_, userId) {
    database.bindTransactionSession(userId);
    ref.invalidate(householdOptimisticExpensesProvider);
    ref.invalidate(householdOptimisticSplitsProvider);
    ref.invalidate(householdOptimisticDeletedExpenseIdsProvider);
  });
  ref.onDispose(() {
    database.close();
  });
  return database;
});

/// Monotonic local transaction revision for transaction-derived surfaces.
///
/// This deliberately represents committed SQLite changes only. It lets a
/// persisted dashboard snapshot merge a newer locally reconciled transaction
/// while preserving stale-while-revalidate network behavior.
final localTransactionRevisionProvider = StreamProvider<int>((ref) async* {
  final database = await ref.watch(localDatabaseProvider.future);
  var revision = 0;
  await for (final _ in database.transactionChanges) {
    yield ++revision;
  }
});

/// Counts failed outbox attempts so sync indicators can move between Pending
/// and Not synced without refreshing transaction-derived data.
final localOutboxAttemptRevisionProvider = StreamProvider<int>((ref) async* {
  final database = await ref.watch(localDatabaseProvider.future);
  var revision = 0;
  await for (final _ in database.outboxAttemptChanges) {
    yield ++revision;
  }
});

/// Local sync state of a transaction row with unconfirmed manual changes.
enum TransactionSyncState {
  /// Queued, sending or retrying within the normal budget, including offline.
  pending,

  /// The server has failed repeatedly. The change is kept and still retried.
  notSynced,
}

/// The signed-in owner's rows with unconfirmed manual creates or edits.
final transactionSyncStatesProvider =
    FutureProvider.autoDispose<Map<String, TransactionSyncState>>((ref) async {
      final userId = ref.watch(authProvider.select((user) => user.uid));
      if (userId.isEmpty) return const {};
      ref.watch(localTransactionRevisionProvider);
      ref.watch(localOutboxAttemptRevisionProvider);
      final database = await ref.watch(localDatabaseProvider.future);
      final mutations = await database.getActiveManualTransactionMutations(
        userId,
      );
      final futureAmountEdits = await database.getActiveFutureAmountEdits(
        userId,
      );
      return {
        ...transactionSyncStatesFor([...mutations, ...futureAmountEdits]),
        // Also on the series: its amount changed, and once the payment is
        // deleted (a delete that waits for the edit) no other row is left.
        for (final MapEntry(key: id, value: state) in transactionSyncStatesFor(
          futureAmountEdits,
          targetIds: MonekoDatabase.recurringSeriesIdsOf,
        ).entries)
          id: state,
        // Held for review: kept locally, not saved until corrected.
        for (final mutation in await database.getReviewedTransactionCreates(
          userId,
        ))
          mutation.entityId: TransactionSyncState.notSynced,
      };
    });

/// Folds the queued writes for each row; a row that needs attention for any
/// queued write is not synced. The state follows the attempt history, so a
/// retry in flight or a session pause does not flip it back to Pending.
Map<String, TransactionSyncState> transactionSyncStatesFor(
  Iterable<LocalMutationOutboxData> mutations, {
  Set<String> Function(LocalMutationOutboxData) targetIds =
      MonekoDatabase.transactionMutationTargetIds,
}) {
  final states = <String, TransactionSyncState>{};
  for (final mutation in mutations) {
    final state =
        transactionSyncNeedsAttention(
          attemptCount: mutation.attemptCount,
          lastError: mutation.lastError,
        )
        ? TransactionSyncState.notSynced
        : TransactionSyncState.pending;
    for (final id in targetIds(mutation)) {
      if (states[id] != TransactionSyncState.notSynced) states[id] = state;
    }
  }
  return states;
}
