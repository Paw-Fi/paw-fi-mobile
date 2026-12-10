import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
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

final pendingOrdinaryTransactionEditIdsProvider =
    FutureProvider.autoDispose<Set<String>>((ref) async {
      final userId = ref.watch(authProvider.select((user) => user.uid));
      if (userId.isEmpty) return const {};
      ref.watch(localTransactionRevisionProvider);
      final database = await ref.watch(localDatabaseProvider.future);
      return database.getPendingOrdinaryTransactionEditIds(userId);
    });
