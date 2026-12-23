import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import/data/import_excel_parser.dart';
import 'package:moneko/features/import/data/import_parser.dart';

/// The table of the same [lines] as a CSV file and as a spreadsheet.
List<({List<String> headers, List<List<String>> rows})> _tables(
  List<List<String>> lines,
) => [
  for (final table in [
    parseImportTable([for (final line in lines) line.join(';')].join('\n')),
    importExcelRowsToTable(lines),
  ])
    (headers: table.headers, rows: table.rows),
];

// Same files as Desktop (import-api.test.ts).
void main() {
  test('title lines above the column names are left out', () {
    for (final titles in [
      [
        ['Account statement', '', ''],
        ['Account: DE00 1234', '', ''],
        ['Period', '01/01/2026 - 31/01/2026', ''],
      ],
      [
        ['Kontoauszug', '', ''],
        ['', '', ''],
        ['Saldo', '05.01.2026', '1.234,00'],
      ],
    ]) {
      for (final table in _tables([
        ...titles,
        ['Date', 'Description', 'Amount'],
        ['2026-01-05', 'Shop', '-5.00'],
        ['2026-01-06', 'Income', '3.00'],
      ])) {
        expect(table.headers, ['Date', 'Description', 'Amount']);
        expect(table.rows, [
          ['2026-01-05', 'Shop', '-5.00'],
          ['2026-01-06', 'Income', '3.00'],
        ]);
      }
    }
  });

  test('no transaction is taken for a title or for column names', () {
    const rows = [
      ['2026-01-05', 'Income', '500.00', ''],
      ['2026-01-06', 'Shop', '-3.00', ''],
      ['2026-01-07', 'Shop', '-9.00', 'birthday'],
    ];
    for (final table in _tables(rows)) {
      expect(table.headers, ['Column 1', 'Column 2', 'Column 3', 'Column 4']);
      expect(table.rows, rows);
    }
    for (final table in _tables([
      ['Account statement', '', '', ''],
      ...rows,
    ])) {
      expect(table.rows, rows);
    }
    // One column has no name.
    for (final table in _tables([
      ['Date', 'Shop', 'Amount', ''],
      ...rows,
    ])) {
      expect(table.headers.take(3), ['Date', 'Shop', 'Amount']);
      expect(table.rows, hasLength(3));
    }
  });

  test('column names in a language the app does not have are names', () {
    for (final table in _tables([
      ['Wyciąg', '', ''],
      ['Ημερομηνία', 'Περιγραφή', 'Ποσό'],
      ['2026-01-05', 'Shop', '-5.00'],
    ])) {
      expect(table.headers, ['Ημερομηνία', 'Περιγραφή', 'Ποσό']);
      expect(table.rows, hasLength(1));
    }
  });

  test('a Buddhist year is read in every date form', () {
    for (final (text, date) in [
      ('2569-01-05', DateTime(2026, 1, 5)),
      ('2569-01-05T10:00', DateTime(2026, 1, 5)),
      ('2567-02-29', DateTime(2024, 2, 29)),
      ('2569/01/05', DateTime(2026, 1, 5)),
      ('13/01/2569', DateTime(2026, 1, 13)),
      ('13/01/2569 10:00', DateTime(2026, 1, 13)),
      ('5 Jan 2569', DateTime(2026, 1, 5)),
      ('2026-01-05', DateTime(2026, 1, 5)),
    ]) {
      expect(parseDateValue(text), date, reason: text);
    }
  });
}
