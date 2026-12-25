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

ImportTable _withoutType(List<String> amounts) => ImportTable(
  headers: const ['Date', 'Amount'],
  rows: [
    for (final amount in amounts) ['2026-01-05', amount],
  ],
);

// Same cases as Desktop (import-api.test.ts).
void main() {
  test('a file without a type column and without a minus asks for the type', () {
    // One answer for the whole file; a written plus shows money in.
    final open = _withoutType(['1.00', '€2.00', '٣٫٠٠', '+4.00']);
    expect(_asked(open), '');
    expect(_types(open), ['unknown', 'unknown', 'unknown', 'income']);
    expect([
      for (final row in parseImportTableRows(
        open,
        autoMapFields(open.headers),
        defaultCurrency: 'EUR',
      ).take(3))
        row.issues,
    ], everyElement([RowIssue.unknownType]));
    expect(_types(open, answer: 'expense'), [
      'expense',
      'expense',
      'expense',
      'income',
    ]);
    expect(_types(open, answer: 'income'), everyElement('income'));
    // A spreadsheet writes its numbers without a sign too.
    const numbers = ImportTable(
      headers: ['Date', 'Amount'],
      rows: [
        ['2026-01-05', '1'],
        ['2026-01-05', '2'],
      ],
      numericCells: [
        [null, 1],
        [null, 2],
      ],
    );
    expect(_asked(numbers), '');

    // The file shows the direction itself: read as before, also when answered.
    for (final minus in ['-2.00', '(2.00)', '2.00-', '\u22122.00']) {
      final table = _withoutType(['1.00', minus]);
      expect(_asked(table), isNull, reason: minus);
      expect(_types(table), ['income', 'expense']);
      expect(_types(table, answer: 'expense'), ['income', 'expense']);
    }
    expect(_asked(_withoutType(['+1.00', '+2.00'])), isNull);
    expect(_types(_withoutType(['+1.00', '+2.00'])), ['income', 'income']);
    const split = ImportTable(
      headers: ['Date', 'Debit', 'Credit'],
      rows: [
        ['2026-01-05', '2.00', ''],
        ['2026-01-06', '', '3.00'],
      ],
    );
    expect(_asked(split), isNull);
    expect(_types(split), ['expense', 'income']);
    // No amount to ask about.
    expect(_asked(_withoutType(['', '0.00'])), isNull);
  });

  test('an empty type column asks like a missing one', () {
    final open = _table([('', '1.00'), (' ', '€2.00'), ('', '+3.00')]);
    expect(_asked(open), '');
    expect(_types(open), ['unknown', 'unknown', 'income']);
    expect(_types(open, answer: 'expense'), ['expense', 'expense', 'income']);
    // A row can end before the column.
    const short = ImportTable(
      headers: ['Date', 'Amount', 'Type'],
      rows: [
        ['2026-01-05', '1.00'],
      ],
    );
    expect(_asked(short), '');

    // The file shows the direction itself.
    expect(_asked(_table([('', '1.00'), ('', '-2.00')])), isNull);
    expect(_asked(_table([('', '+1.00')])), isNull);
  });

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
