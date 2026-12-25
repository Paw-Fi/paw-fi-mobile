import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_parser.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
import 'package:moneko/features/import/domain/import_models.dart';

ImportTable _table(List<String> dates) => ImportTable(
  headers: const ['Date', 'Description', 'Amount'],
  rows: [
    for (final date in dates) [date, 'Synthetic shop', '-12.00'],
  ],
);

List<String?> _read(List<String> dates, {ImportDateOrderHint? dateOrder}) {
  final table = _table(dates);
  return [
    for (final row in parseImportTableRows(
      table,
      autoMapFields(table.headers),
      defaultCurrency: 'EUR',
      answers: (dateOrder: dateOrder, type: null),
    ))
      row.date?.toIso8601String().substring(0, 10),
  ];
}

String? _question(List<String> dates) => ambiguousImportDate([
  for (final date in dates) [date],
], 0);

const _dayFirst = ImportDateOrderHint.dayMonthYear;
const _monthFirst = ImportDateOrderHint.monthDayYear;

void main() {
  test('a date with a time of day is read in the order the file shows', () {
    expect(_read(['05/01/2026 14:05', '13/01/2026 14:05']), [
      '2026-01-05',
      '2026-01-13',
    ]);
    expect(_read(['01/05/2026 2:05 PM', '01/13/2026 12:05 AM']), [
      '2026-01-05',
      '2026-01-13',
    ]);
    expect(_read(['05.01.2026 14.05', '13.01.2026 14:05:33']), [
      '2026-01-05',
      '2026-01-13',
    ]);
    expect(_read(['05/01/2026, 14:05:33', '13/01/2026, 02:05 pm UTC']), [
      '2026-01-05',
      '2026-01-13',
    ]);
    expect(_read(['13 Jan 2026 2:05 PM', 'Jan 14, 2026 14:05']), [
      '2026-01-13',
      '2026-01-14',
    ]);
  });

  test('a two-digit year is a year of this century, not year 26', () {
    expect(_read(['05/01/26', '13/01/26 08:30']), ['2026-01-05', '2026-01-13']);
    expect(_read(['13.1.26', '14-01-99']), ['2026-01-13', '1999-01-14']);
  });

  test('two-digit years are read first only where nothing else is recent', () {
    final year = DateTime.now().year;
    final short = '${year % 100}'.padLeft(2, '0');
    expect(_read(['$short-01-05', '$short-02-28']), [
      '$year-01-05',
      '$year-02-28',
    ]);
    expect(_question(['$short-01-05', '$short-02-28']), isNull);
  });

  test('dates that read two ways are not read until the user has chosen', () {
    const dates = ['05/01/2026', '07/01/2026 09:15'];
    expect(_question(dates), '05/01/2026');
    expect(_read(dates), [null, null]);
    expect(_read(dates, dateOrder: _dayFirst), ['2026-01-05', '2026-01-07']);
    expect(_read(dates, dateOrder: _monthFirst), ['2026-05-01', '2026-07-01']);
    expect(_question(['05.01.26, 09:15']), '05.01.26');
    expect(_question(['٠٥/٠١/٢٠٢٦']), '٠٥/٠١/٢٠٢٦');
  });

  test('rows that disagree show no order; a day above 12 reads one way', () {
    const dates = ['13/01/2026', '01/14/2026', '05/01/2026'];
    expect(_question(dates), '05/01/2026');
    expect(_read(dates), ['2026-01-13', '2026-01-14', null]);
    expect(_read(dates, dateOrder: _monthFirst), [
      '2026-01-13',
      '2026-01-14',
      '2026-05-01',
    ]);
  });

  test('nothing is asked when each date reads one way', () {
    for (final dates in [
      ['05/05/2026', '06/06/2026'],
      ['05/01/2026', '13/01/2026'],
      ['2026-01-05', '2026/01/07'],
      ['5 Jan 2026'],
      <String>[],
    ]) {
      expect(_question(dates), isNull, reason: '$dates');
      expect(_read(dates), isNot(contains(null)), reason: '$dates');
    }
    // The file's own order wins over an answer given for another column.
    expect(_read(['05/01/2026', '13/01/2026'], dateOrder: _monthFirst), [
      '2026-01-05',
      '2026-01-13',
    ]);
  });

  test('a payment waiting for its date is not taken for a summary footer', () {
    const table = ImportTable(
      headers: ['Date', 'Description', 'Amount'],
      rows: [
        ['05/01/2026', 'Total Access', '-40.00'],
        ['', 'TOTAL:', '-40.00'],
      ],
    );
    final rows = parseImportTableRows(
      table,
      autoMapFields(table.headers),
      defaultCurrency: 'EUR',
    );
    expect(rows.single.description, 'Total Access');
    expect(rows.single.isValid, isFalse);
  });

  test('a payment whose date cannot be read is shown, not left out as a footer',
      () {
    const table = ImportTable(
      headers: ['Date', 'Description', 'Amount'],
      rows: [
        ['Jan 2026', 'Total Wine', '-12.50'],
        ['Total', '', '-52.50'],
        ['', 'Subtotal', '-52.50'],
      ],
    );
    final rows = parseImportTableRows(
      table,
      autoMapFields(table.headers),
      defaultCurrency: 'EUR',
    );
    expect(rows.single.description, 'Total Wine');
    expect(rows.single.errors, ['invalid_date']);
  });
}
