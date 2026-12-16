import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
import 'package:moneko/features/import/domain/import_models.dart';

// The live backend suite (transactions-journeys.local.mjs, "a file import
// stores exactly its valid rows") sends this exact payload shape to
// save-transactions-batch. These tests keep the Mobile side of that contract
// from drifting: wallet binding follows the row currency, `accountId` is always
// present (the backend reads a present null as "unassigned" and an absent key as
// "pick the default wallet"), and amounts reach the backend in major units
// without a rounding error.
ImportParsedRow _row(
  int index, {
  int amountCents = 500,
  String currency = 'EUR',
  String type = 'expense',
  String? description,
  DateTime? date,
}) => ImportParsedRow(
  index: index,
  date: date ?? DateTime(2026, 7, 14),
  amountCents: amountCents,
  category: 'uncategorized',
  description: description,
  currency: currency,
  type: type,
  errors: const [],
);

void main() {
  test('every row names its wallet or states that it has none', () {
    final prepared = prepareImportTransactions(
      [
        _row(0, description: 'same currency'),
        _row(1, currency: 'USD', description: 'other currency'),
      ],
      skipDuplicates: true,
      defaultCurrency: 'EUR',
      selectedAccountId: 'wallet-eur',
      selectedAccountCurrency: 'EUR',
    );

    expect(prepared.invalid, 0);
    expect(prepared.transactions[0]['accountId'], 'wallet-eur');
    expect(prepared.transactions[1].containsKey('accountId'), isTrue);
    expect(prepared.transactions[1]['accountId'], isNull);

    final unassigned = prepareImportTransactions(
      [_row(0)],
      skipDuplicates: true,
      defaultCurrency: 'EUR',
    );
    expect(unassigned.transactions.single.containsKey('accountId'), isTrue);
    expect(unassigned.transactions.single['accountId'], isNull);
  });

  test(
    'amounts, dates, types and non-English text reach the backend intact',
    () {
      final prepared = prepareImportTransactions(
        [
          _row(0, amountCents: 1234, description: 'コーヒー  '),
          _row(1, amountCents: 5, type: 'income', description: 'قهوة تجريبية'),
          _row(2, amountCents: 10, currency: 'USD', description: 'Çay'),
          // A row without its own currency uses the import's default.
          ImportParsedRow(
            index: 3,
            date: DateTime(2026, 12, 31, 23, 59),
            amountCents: 100000001,
            category: 'salary',
            description: null,
            currency: null,
            type: 'income',
            errors: const [],
          ),
        ],
        skipDuplicates: true,
        defaultCurrency: 'JPY',
      );

      final transactions = prepared.transactions;
      expect(transactions.map((row) => row['amount']), [
        12.34,
        0.05,
        0.1,
        1000000.01,
      ]);
      expect(transactions.map((row) => row['type']), [
        'expense',
        'income',
        'expense',
        'income',
      ]);
      expect(transactions.map((row) => row['currency']), [
        'EUR',
        'EUR',
        'USD',
        'JPY',
      ]);
      expect(transactions.map((row) => row['date']), [
        '2026-07-14',
        '2026-07-14',
        '2026-07-14',
        '2026-12-31',
      ]);
      expect(transactions[0]['description'], 'コーヒー');
      expect(transactions[1]['description'], 'قهوة تجريبية');
      expect(transactions[2]['description'], 'Çay');
      expect(transactions[3].containsKey('description'), isFalse);
      // The server stamps the row at the date's own day, never the import day.
      expect(transactions[0]['clientCreatedAt'], contains('2026-07-14'));
    },
  );

  test('rows that cannot be saved are counted and never sent', () {
    final prepared = prepareImportTransactions(
      [
        _row(0, description: 'valid'),
        const ImportParsedRow(
          index: 1,
          date: null,
          amountCents: 500,
          category: 'uncategorized',
          description: 'no date',
          currency: 'EUR',
          type: 'expense',
          errors: ['date'],
        ),
        _row(2, amountCents: 0, description: 'zero amount'),
      ],
      skipDuplicates: true,
      defaultCurrency: 'EUR',
    );

    expect(prepared.invalid, 2);
    expect(prepared.transactions.map((row) => row['description']), ['valid']);
  });
}
