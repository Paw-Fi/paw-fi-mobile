import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_parser.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
import 'package:moneko/features/import/domain/import_models.dart';

/// Each row is its type and amount.
ImportTable _table(List<(String, String)> rows) => ImportTable(
  headers: const ['Date', 'Type', 'Amount'],
  rows: [
    for (final (type, amount) in rows) ['2026-01-05', type, amount],
  ],
);

String? _asked(ImportTable table) =>
    unknownImportType(table, autoMapFields(table.headers));

List<String?> _types(ImportTable table, {String? answer}) => [
  for (final row in parseImportTableRows(
    table,
    autoMapFields(table.headers),
    defaultCurrency: 'EUR',
    answers: (dateOrder: null, type: answer),
  ))
    row.type,
];

// Same cases as Desktop (import-api.test.ts).
void main() {
  test('rows without a known type wait for the answer, others keep theirs', () {
    final table = _table([
      ('Expense', '1.00'),
      ('Direct Debit', '2.00'),
      ('收入', '3.00'),
      ('', '4.00'),
      ('Lastschrift', '+5.00'),
    ]);
    expect(_asked(table), 'Direct Debit');
    // A written plus shows money in.
    expect(_types(table), [
      'expense',
      'unknown',
      'income',
      'unknown',
      'income',
    ]);
    expect(_types(table, answer: 'expense'), [
      'expense',
      'expense',
      'income',
      'expense',
      'income',
    ]);
    expect(_types(table, answer: 'income'), [
      'expense',
      'income',
      'income',
      'income',
      'income',
    ]);
  });

  test('a minus anywhere shows that the file writes the direction', () {
    for (final minus in ['-2.00', '(2.00)', '2.00-', '\u22122.00']) {
      final table = _table([('POS', '1.00'), ('Direct Debit', minus)]);
      expect(_asked(table), isNull, reason: minus);
      expect(_types(table, answer: 'expense'), ['income', 'expense']);
    }
  });

  test('nothing is asked when each type is known', () {
    expect(_asked(_table([('Expense', '1.00'), ('Income', '2.00')])), isNull);
    expect(_asked(_table([('Expense', '1.00'), ('', '2.00')])), isNull);
    // A row without an amount is not imported.
    expect(_asked(_table([('Expense', '1.00'), ('Balance', '')])), isNull);
  });

  test('money in and money out columns show the direction', () {
    const table = ImportTable(
      headers: ['Date', 'Type', 'Debit', 'Credit'],
      rows: [
        ['2026-01-05', 'POS', '2.00', ''],
        ['2026-01-06', 'POS', '', '3.00'],
      ],
    );
    expect(_asked(table), isNull);
    expect(_types(table), ['expense', 'income']);
  });

  test('a number of a spreadsheet counts as written', () {
    const table = ImportTable(
      headers: ['Date', 'Type', 'Amount'],
      rows: [
        ['2026-01-05', 'POS', '1'],
        ['2026-01-05', 'POS', '2'],
      ],
      numericCells: [
        [null, null, 1],
        [null, null, -2],
      ],
    );
    expect(_asked(table), isNull);
    expect(_types(table), ['income', 'expense']);
  });
}
