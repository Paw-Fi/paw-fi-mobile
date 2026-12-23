import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import/data/import_excel_parser.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
import 'package:moneko/features/import/domain/import_models.dart';

// A number a file stores as a number is read as it is, never from its text:
// "1.234" as text is 1,234.00 in EUR, the number 1.234 is 1.23. Same on
// Desktop (import-currency-resolution.test.ts).
List<int?> amounts(ImportTable table, {ImportMapping? mapping}) =>
    parseImportTableRows(
      table,
      mapping ?? autoMapFields(table.headers),
      defaultCurrency: 'EUR',
    ).map((row) => row.amountCents).toList();

void main() {
  test('a workbook amount is the number in its cell', () {
    final excel = Excel.createExcel();
    final sheet = excel['Sheet1'];
    sheet.appendRow([
      for (final header in ['Date', 'Description', 'Amount'])
        TextCellValue(header),
    ]);
    for (final CellValue amount in [
      const DoubleCellValue(1.234),
      const DoubleCellValue(-1.234),
      const DoubleCellValue(12.5),
      const DoubleCellValue(-12.0),
      const IntCellValue(1234),
      const DoubleCellValue(0.1 + 0.2),
      // Text stays text: a lone point before three digits groups thousands.
      TextCellValue('1.234'),
      TextCellValue('-12,50'),
    ]) {
      sheet.appendRow([
        TextCellValue('2026-12-16'),
        TextCellValue('Synthetic shop'),
        amount,
      ]);
    }
    final bytes = Uint8List.fromList(excel.encode()!);
    const expected = [123, 123, 1250, 1200, 123400, 30, 123400, 1250];
    expect(amounts(parseImportExcelTable(bytes)), expected);
    expect(amounts(parseImportExcelSheets(bytes).single.table), expected);
  });

  test('workbook debit and credit numbers are read the same way', () {
    final table = importExcelRowsToTable([
      ['Date', 'Description', 'Money out', 'Money in'],
      ['2026-12-16', 'Synthetic shop', 1.234, ''],
      ['2026-12-16', 'Synthetic pay', '', 2.5],
      ['', '', '', ''],
      ['2026-12-17', 'Synthetic shop', 4, ''],
    ]);
    expect(amounts(table), [123, 250, 400]);
  });

  test('a PDF amount is the number the analysis returned', () {
    final table = analyzedItemsToImportTable([
      for (final amount in [1.234, 1234, '1.234'])
        {
          'date': '2026-12-16',
          'amount': amount,
          'currency': 'EUR',
          'category': 'other',
          'type': 'expense',
        },
    ]);
    expect(amounts(table), [123, 123400, 123400]);
  });

  test('a lone point is not read until a currency decides what it is', () {
    const table = ImportTable(
      headers: ['Date', 'Description', 'Amount'],
      rows: [
        ['2026-12-16', 'Synthetic shop', r'$1.234'],
        ['2026-12-16', 'Synthetic shop', '-1.234'],
        ['2026-12-16', 'Synthetic shop', '-1.23'],
        ['2026-12-16', 'Synthetic shop', '-0.250'],
      ],
    );
    List<ImportParsedRow> read(String currency, {String? wallet}) =>
        parseImportTableRows(
          table,
          autoMapFields(table.headers),
          defaultCurrency: currency,
          accountCurrency: wallet,
        );
    expect(read('').map((row) => row.amountCents), [null, null, 123, 25]);
    // Choosing the currency afterwards does not make "1.23" valid.
    final chosen = retargetCurrencyMarkerRow(
      read('').first,
      accountCurrency: 'USD',
      importCurrency: '',
    );
    expect(chosen.currency, 'USD');
    expect(chosen.isValid, isFalse);
    expect(read('USD').map((row) => row.amountCents), [
      123400,
      123400,
      123,
      25,
    ]);
    expect(read('', wallet: 'USD').first.amountCents, 123400);
  });
}
