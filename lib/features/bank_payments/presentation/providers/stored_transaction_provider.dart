import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

/// A transaction as this device has stored it. Lists read from the server do
/// not say who decided how it counts, or that the bank has it as well.
final storedTransactionProvider = FutureProvider.autoDispose
    .family<ExpenseEntry?, String>((ref, id) async {
      final database = await ref.watch(localDatabaseProvider.future);
      return database.getTransactionByIdOrClientRecordId(id);
    });
