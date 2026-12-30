import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:sqlite3/sqlite3.dart';

ExpenseEntry _entry(int index) => ExpenseEntry(
  id: 'entry-$index',
  userId: 'user-1',
  date: DateTime(2026, 12, 1 + index % 25),
  createdAt: DateTime.utc(2026, 12, 1 + index % 25, 9),
  amountCents: 1000 + index,
  currency: 'EUR',
  category: 'category-${index % 12}',
  walletId: 'wallet-${index % 4}',
  type: 'expense',
);

void main() {
  test(
    'a save writes the entry, its change in the queue and the sum of its month',
    () async {
      final raw = sqlite3.openInMemory();
      final db = MonekoDatabase.fromExistingDatabaseForTesting(raw);
      addTearDown(db.close);
      int written() =>
          raw.select('SELECT total_changes() AS rows').first['rows'] as int;
      await db.upsertTransactions([for (var i = 0; i < 200; i++) _entry(i)]);

      final before = written();
      await db.writeOptimisticTransaction(
        entry: _entry(200),
        clientMutationId: 'change-1',
        operation: 'create',
        payload: const {'functionName': 'save-expense'},
      );

      expect(written() - before, 3);
    },
  );
}
