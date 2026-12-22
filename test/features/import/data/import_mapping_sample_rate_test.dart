import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_parser.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
import 'package:moneko/features/import/domain/import_models.dart';

// Whether the columns of a file are recognised is one question, whether its
// rows need review another: an amount beside text that is not read here is
// still an amount column. The app skips the mapping step and the background
// worker (server/file_import/worker.dart) goes on to the rows on this gate.
({bool columnsRecognised, List<ImportParsedRow> rows}) read(String csv) {
  final table = parseImportTable(csv);
  final result = autoMapFieldsWithConfidence(
    table.headers,
    sampleRows: table.rows,
  );
  return (
    columnsRecognised:
        result.confidence == MappingConfidence.high &&
        (result.sampleValidRate ?? 0) >= 0.7,
    rows: parseImportTableRows(table, result.mapping, defaultCurrency: 'USD'),
  );
}

void main() {
  test('amounts in unsupported currencies are an amount column to review', () {
    final file = read(
      'Date,Description,Amount\n'
      '2026-12-08,Synthetic code,-12.00 XYZ\n'
      r'2026-12-09,Synthetic prefix,-ZZ$ 5.00',
    );
    expect(file.columnsRecognised, isTrue);
    expect(file.rows.map((row) => row.isValid), [false, false]);
  });

  test('DR and CR beside every amount are an amount column to review', () {
    final file = read(
      'Date,Description,Amount\n'
      '2026-12-08,Synthetic one,12.00 DR\n'
      '2026-12-09,Synthetic two,5.00 CR\n'
      '2026-12-10,Synthetic three,12.00 EUR DR',
    );
    expect(file.columnsRecognised, isTrue);
    expect(file.rows.map((row) => row.amountCents), [null, null, null]);
    expect(file.rows.map((row) => row.isValid), [false, false, false]);
  });

  test('a file where only some amounts are unread keeps its other rows', () {
    final file = read(
      'Date,Description,Amount\n'
      '2026-12-08,Synthetic one,-12.00\n'
      '2026-12-09,Synthetic two,5.00 DR\n'
      '2026-12-10,Synthetic three,-7.00 XYZ',
    );
    expect(file.columnsRecognised, isTrue);
    expect(file.rows.map((row) => row.isValid), [true, false, false]);
  });

  test('unread text in debit and credit columns does not hide them', () {
    final file = read(
      'Date,Description,Debit,Credit\n'
      '2026-12-08,Synthetic one,12.00 DR,\n'
      '2026-12-09,Synthetic two,,5.00 CR',
    );
    expect(file.columnsRecognised, isTrue);
    expect(file.rows.map((row) => row.isValid), [false, false]);
  });

  test('columns that hold no amounts are not recognised as amounts', () {
    for (final values in [
      ['Card', 'Cash'],
      ['Card 1234', 'Visa 5678'],
      ['2026-12-08', '2026-12-09'],
      ['08.12.2026', '09.12.2026'],
      ['abc', 'n/a'],
      ['0.00', '0.00'],
    ]) {
      for (final header in ['Amount', 'Payment Method', 'Value Date']) {
        final file = read(
          'Date,Description,$header\n'
          '2026-12-08,Synthetic one,${values.first}\n'
          '2026-12-09,Synthetic two,${values.last}',
        );
        expect(file.columnsRecognised, isFalse, reason: '$header $values');
      }
    }
  });

  test('a payment method or value date beside the amounts is not read', () {
    for (final column in [
      ['Payment Method', 'Card', 'Cash'],
      ['Value Date', '2026-12-08', '2026-12-09'],
    ]) {
      final file = read(
        'Date,Description,${column[0]},Amount\n'
        '2026-12-08,Synthetic one,${column[1]},-12.00 DR\n'
        '2026-12-09,Synthetic two,${column[2]},-5.00',
      );
      expect(file.columnsRecognised, isTrue, reason: column[0]);
      expect(file.rows.map((row) => row.amountCents), [null, 500]);
    }
  });
}
