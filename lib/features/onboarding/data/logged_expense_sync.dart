import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';

/// Where a just logged entry is on its way to the server.
enum LoggedExpenseSync { waiting, saved, refused }

/// Follows the entries with these local ids, joined by commas because a family
/// needs a comparable key. An entry whose state is unknown counts as waiting.
final loggedExpenseSyncProvider = FutureProvider.autoDispose
    .family<List<LoggedExpenseSync>, String>((ref, ids) async {
      ref.watch(localTransactionRevisionProvider);
      final database = await ref.watch(localDatabaseProvider.future);
      return [
        for (final id in ids.split(','))
          switch (await database.transactionCreateStatus(id)) {
            localMutationStatusSynced => LoggedExpenseSync.saved,
            localMutationStatusCancelled => LoggedExpenseSync.refused,
            _ => LoggedExpenseSync.waiting,
          },
      ];
    });
