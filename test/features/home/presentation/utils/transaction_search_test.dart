import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/utils/transaction_search.dart';

void main() {
  ExpenseEntry row(
    String id,
    int cents, {
    String? merchant,
    String? rawText,
    String category = 'food',
  }) => ExpenseEntry(
    id: id,
    userId: 'user-1',
    date: DateTime(2026, 12, 10),
    createdAt: DateTime.utc(2026, 12, 10),
    amountCents: cents,
    currency: 'EUR',
    category: category,
    merchant: merchant,
    rawText: rawText,
    type: 'expense',
  );

  final rows = [
    row('coffee', 1250, merchant: 'Starbucks', rawText: 'coffee'),
    row('market', 700, merchant: '東京市場', rawText: 'Déjeuner'),
    row('rent', 125000, rawText: 'غداء', category: 'housing'),
  ];
  const expected = {
    'Starbucks': ['coffee'],
    ' STARBUCKS ': ['coffee'],
    '12.50': ['coffee'],
    '12,50': ['coffee'],
    '12.5': ['coffee'],
    '12,5': ['coffee'],
    '7,00': ['market'],
    '1250': ['rent'],
    '1250,00': ['rent'],
    '東京': ['market'],
    'déjeuner': ['market'],
    'غداء': ['rent'],
    'housing': ['rent'],
    '12,51': <String>[],
    'unrelated': <String>[],
  };

  test('finds merchant, description, category and the two-decimal amount', () {
    expected.forEach((search, ids) {
      expect(
        [
          for (final row in rows)
            if (matchesTransactionSearch(row, search)) row.id,
        ],
        ids,
        reason: search,
      );
    });
    expect(rows.every((row) => matchesTransactionSearch(row, ' ')), isTrue);
  });

  test('the device copy finds the same rows', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await database.upsertTransactions(rows);
    for (final MapEntry(key: search, value: ids) in expected.entries) {
      final found = await database.getTransactionsFeedItems(
        LocalTransactionsFeedQuery(
          userId: 'user-1',
          householdId: null,
          type: 'all',
          searchQuery: transactionSearchText(search),
          pageSize: 50,
        ),
      );
      expect([for (final row in found) row.id], ids, reason: search);
    }
  });

  test('only an amount with a decimal comma is rewritten', () {
    expect(transactionSearchText(' 12,50 '), '12.50');
    expect(transactionSearchText('12,'), '12.');
    expect(transactionSearchText(',50'), '.50');
    for (final text in [
      '12.50',
      '1,250',
      '1,2,3',
      'Rue 12,50',
      'café, bar',
      ',',
    ]) {
      expect(transactionSearchText(text), text);
    }
  });
}
