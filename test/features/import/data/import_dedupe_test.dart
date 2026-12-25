import 'package:flutter_test/flutter_test.dart';

import 'package:moneko/features/import/data/import_dedupe.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

void main() {
  test('marks duplicates against existing expenses', () {
    final existing = [
      ExpenseEntry(
        id: '1',
        date: DateTime(2026, 2, 1),
        amountCents: 1200,
        currency: 'USD',
        category: 'Food',
        createdAt: DateTime(2026, 2, 1),
        type: 'expense',
        rawText: 'Lunch',
      ),
    ];

    final rows = [
      ImportParsedRow(
        index: 0,
        date: DateTime(2026, 2, 1),
        amountCents: 1200,
        currency: 'USD',
        category: 'Food',
        description: 'Lunch',
        type: 'expense',
        errors: const [],
      ),
      ImportParsedRow(
        index: 1,
        date: DateTime(2026, 2, 2),
        amountCents: 1500,
        currency: 'USD',
        category: 'Food',
        description: 'Dinner',
        type: 'expense',
        errors: const [],
      ),
    ];

    final result = markDuplicates(rows, existing);
    expect(result[0].isDuplicate, isTrue);
    expect(result[1].isDuplicate, isFalse);
  });

  test('uses selected account when checking existing duplicates', () {
    final existing = [
      ExpenseEntry(
        id: '1',
        date: DateTime(2026, 2, 1),
        amountCents: 1200,
        currency: 'USD',
        category: 'Food',
        createdAt: DateTime(2026, 2, 1),
        type: 'expense',
        rawText: 'Lunch',
        walletId: 'wallet-a',
      ),
    ];

    final rows = [
      ImportParsedRow(
        index: 0,
        date: DateTime(2026, 2, 1),
        amountCents: 1200,
        currency: 'USD',
        category: 'Food',
        description: 'Lunch',
        type: 'expense',
        errors: const [],
      ),
    ];

    final sameAccount = markDuplicates(
      rows,
      existing,
      targetAccountId: 'wallet-a',
    );
    final differentAccount = markDuplicates(
      rows,
      existing,
      targetAccountId: 'wallet-b',
    );

    expect(sameAccount.single.isDuplicate, isTrue);
    expect(differentAccount.single.isDuplicate, isFalse);
  });

  // Moneko 6.0.3 gave an expense whose file states no category one from English
  // words of its text; the next export of the same bank overlaps that import.
  test(
    'a row without a category matches the category 6.0.3 guessed, once each',
    () {
      final day = DateTime(2026, 11, 3);
      ExpenseEntry stored(String id, String category, String text) =>
          ExpenseEntry(
            id: id,
            date: day,
            amountCents: 2000,
            currency: 'USD',
            category: category,
            createdAt: day,
            type: 'expense',
            rawText: text,
          );
      ImportParsedRow row(
        int index,
        String text, {
        String category = 'uncategorized',
        String type = 'expense',
      }) =>
          ImportParsedRow(
            index: index,
            date: day,
            amountCents: 2000,
            currency: 'USD',
            category: category,
            description: text,
            type: type,
            errors: const [],
          );
      final existing = [
        stored('1', 'software tools', 'OpenAI ChatGPT subscription'),
        stored('2', 'licensing & fees', 'Apple Developer license'),
      ];
      final rows = [
        row(0, 'OpenAI ChatGPT subscription'),
        row(1, 'OpenAI ChatGPT subscription'),
        row(2, 'Apple Developer license', category: 'groceries'),
        row(3, 'Apple Developer license', type: 'income'),
        row(4, 'Apple Developer license'),
      ];

      expect(
        [for (final row in markDuplicates(rows, existing)) row.isDuplicate],
        [true, false, false, false, true],
      );
      expect(
        [
          for (final row in withoutPendingMatches(
            rows,
            pending: existing,
            synced: const [],
          ))
            row.index,
        ],
        [1, 2, 3],
      );
    },
  );
}
