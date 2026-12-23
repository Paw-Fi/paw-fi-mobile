import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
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

  test('every item the analysis returned is shown', () {
    final table = analyzedItemsToImportTable([
      for (final (description, date) in [
        ('TOTALENERGIES PARIS', '2026-12-16'),
        ('Total Energies', null),
        ('Synthetic shop', '2026-12-16'),
      ])
        {
          'date': date,
          'amount': 45,
          'currency': 'EUR',
          'category': 'other',
          'description': description,
          'type': 'expense',
        },
    ]);
    final rows = parseImportTableRows(
      table,
      autoMapFields(table.headers),
      defaultCurrency: 'EUR',
    );
    expect(rows.map((row) => row.description), [
      'TOTALENERGIES PARIS',
      'Total Energies',
      'Synthetic shop',
    ]);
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

  // Number cells whose currency is only in their cell format, as Excel stores
  // it. Same file on Desktop and the server.
  test('the currency of a cell format counts as written in the cell', () {
    final table = parseImportExcelTable(
      File(
        'test/features/import/data/currency_cell_formats.xlsx',
      ).readAsBytesSync(),
    );
    Map<String, (String?, int?, bool)> read(String currency) => {
      for (final row in parseImportTableRows(
        table,
        autoMapFields(table.headers),
        defaultCurrency: currency,
      ))
        row.rawValues![1]: (row.currency, row.amountCents, row.isValid),
    };
    expect(read('EUR'), {
      'dollar sign': (r'$', 500, false),
      'dollar tag': (r'$', 525, false),
      'euro tag': ('EUR', 600, true),
      'euro quoted': ('EUR', 650, true),
      'usd code': ('USD', 700, true),
      'usd code tag': ('USD', 750, true),
      'krona': ('KR', 800, false),
      'krona tag': ('KR', 850, false),
      'accounting dollar': (r'$', 900, false),
      'locale tag only': ('EUR', 1000, true),
      'plain': ('EUR', 1100, true),
      'general': ('EUR', 1200, true),
      'scientific': ('EUR', 1300, true),
      'yen': ('¥', 1400, false),
    });
    final usd = read('USD');
    expect(usd['dollar sign'], ('USD', 500, true));
    expect(usd['accounting dollar'], ('USD', 900, true));
    expect(usd['euro tag'], ('EUR', 600, true));
    expect(usd['locale tag only'], ('USD', 1000, true));
  });

  // The same file with the format of its first two amounts changed.
  Map<String, (String?, int?, bool)> readWith(
    String currency, {
    required int id,
    String? format,
    bool isDefined = true,
  }) {
    final archive = ZipDecoder().decodeBytes(
      File(
        'test/features/import/data/currency_cell_formats.xlsx',
      ).readAsBytesSync(),
    );
    final file = archive.findFile('xl/styles.xml')!;
    var styles = utf8.decode(file.content as List<int>);
    const definition = "<numFmt numFmtId=\"164\" formatCode='\"\$\"#,##0.00'/>";
    expect(styles, contains(definition));
    final code = const HtmlEscape().convert(format ?? '"\$"#,##0.00');
    styles = styles
        .replaceFirst(
          definition,
          isDefined ? '<numFmt numFmtId="$id" formatCode="$code"/>' : '',
        )
        .replaceFirst('<xf numFmtId="164"', '<xf numFmtId="$id"')
        // The second amount shares the format.
        .replaceFirst('<xf numFmtId="165"', '<xf numFmtId="$id"');
    final bytes = utf8.encode(styles);
    archive.addFile(ArchiveFile('xl/styles.xml', bytes.length, bytes));
    final table = parseImportExcelTable(
      Uint8List.fromList(ZipEncoder().encode(archive)!),
    );
    return {
      for (final row in parseImportTableRows(
        table,
        autoMapFields(table.headers),
        defaultCurrency: currency,
      ))
        row.rawValues![1]: (row.currency, row.amountCents, row.isValid),
    };
  }

  test('a built-in currency format is never the chosen currency', () {
    for (final id in [5, 6, 7, 8, 42, 44]) {
      for (final isDefined in [true, false]) {
        final euro = readWith('EUR', id: id, isDefined: isDefined);
        expect(euro['dollar sign'], (r'$', 500, false), reason: '$id');
        expect(euro['dollar tag'], (r'$', 525, false), reason: '$id');
        // The other formats keep their own meaning.
        expect(euro['euro tag'], ('EUR', 600, true));
        expect(euro['usd code'], ('USD', 700, true));
        expect(euro['plain'], ('EUR', 1100, true));
      }
    }
    expect(readWith('CAD', id: 44, isDefined: false)['dollar sign'], (
      'CAD',
      500,
      true,
    ));
    // Excel's button for another currency defines the same number.
    final pound = readWith('EUR', id: 44, format: '_-[\$£-809]* #,##0.00_-');
    expect(pound['dollar sign'], ('GBP', 500, true));
    // Without a sign it is a plain number.
    expect(readWith('EUR', id: 43, isDefined: false)['dollar sign'], (
      'EUR',
      500,
      true,
    ));
  });

  test('a letter in brackets does not make an amount a date', () {
    for (final (format, currency, expected) in [
      (r'[$Rs-420]\ #,##0', 'PKR', ('PKR', 500, true)),
      (r'[$Rs-420]\ #,##0', 'EUR', ('RS', 500, false)),
      (r'[$Dhs]\ #,##0.00', 'EUR', ('DHS', 500, false)),
      (r'[Red]"$"0.00', 'EUR', (r'$', 500, false)),
      ('[Red]0.00', 'EUR', ('EUR', 500, true)),
      (r'#,##0.00;[Red]-#,##0.00', 'EUR', ('EUR', 500, true)),
    ]) {
      expect(
        readWith(currency, id: 164, format: format)['dollar sign'],
        expected,
        reason: '$format $currency',
      );
    }
  });

  test('a letter that means a date is never read as the chosen currency', () {
    // Unquoted, D and S are a day and seconds: the amount needs review.
    for (final format in ['#,##0.00 USD', 'AED 0.00', 'DD.MM.YYYY']) {
      final (_, amount, isValid) = readWith(
        'EUR',
        id: 164,
        format: format,
      )['dollar sign']!;
      expect((amount, isValid), (null, false), reason: format);
    }
    expect(readWith('EUR', id: 164, format: '0.0%')['dollar sign'], (
      'EUR',
      500,
      true,
    ));
    // A style naming a format the file lacks is plain, not another's format.
    for (final id in [177, 999]) {
      expect(readWith('EUR', id: id, isDefined: false)['dollar sign'], (
        'EUR',
        500,
        true,
      ), reason: '$id');
    }
  });

  test('a formula is read by its stored result, like any other cell', () {
    // The first amount (5, a "$" format) as a formula.
    (String?, int?, String?, bool) readFormula(
      String formula, {
      String? result = '5',
      String type = '',
      String currency = 'EUR',
    }) {
      final archive = ZipDecoder().decodeBytes(
        File(
          'test/features/import/data/currency_cell_formats.xlsx',
        ).readAsBytesSync(),
      );
      final file = archive.findFile('xl/worksheets/sheet1.xml')!;
      const cell = '<c r="C2" s="1"><v>5</v></c>';
      final sheet = utf8.decode(file.content as List<int>);
      expect(sheet, contains(cell));
      final bytes = utf8.encode(
        sheet.replaceFirst(
          cell,
          '<c r="C2" s="1"$type><f>$formula</f>'
          '${result == null ? '' : '<v>$result</v>'}</c>',
        ),
      );
      archive.addFile(ArchiveFile(file.name, bytes.length, bytes));
      final table = parseImportExcelTable(
        Uint8List.fromList(ZipEncoder().encode(archive)!),
      );
      final row = parseImportTableRows(
        table,
        autoMapFields(table.headers),
        defaultCurrency: currency,
      ).first;
      return (row.currency, row.amountCents, row.type, row.isValid);
    }

    const review = (r'$', 500, 'income', false);
    expect(readFormula('5'), review);
    expect(readFormula('(5)'), review);
    expect(readFormula('SUM(C3:C4)'), review);
    expect(readFormula('5', currency: 'USD'), ('USD', 500, 'income', true));
    expect(readFormula('0.234+1', result: '1.234'), (
      r'$',
      123,
      'income',
      false,
    ));
    expect(readFormula('-5', result: '-5'), (r'$', 500, 'expense', false));
    // A program that stores no result: a plain number is its own.
    expect(readFormula('1.5', result: null), (r'$', 150, 'income', false));
    for (final formula in ['SUM(C3:C4)', '(5)', '5+7']) {
      final (_, amount, _, isValid) = readFormula(formula, result: null);
      expect((amount, isValid), (null, false), reason: formula);
    }
    // A faulty program can store a text as a number.
    expect(readFormula('B3', result: 'abc').$2, isNull);
    // The text a formula gives stays text.
    expect(readFormula('T(C3)', result: '7,50', type: ' t="str"'), (
      'EUR',
      750,
      'income',
      true,
    ));
  });

  test('date cells are read as before', () {
    final excel = Excel.createExcel();
    final sheet = excel['Sheet1'];
    sheet.appendRow([
      for (final header in ['Date', 'Description', 'Amount'])
        TextCellValue(header),
    ]);
    sheet.appendRow([
      DateCellValue(year: 2026, month: 12, day: 16),
      TextCellValue('Synthetic shop'),
      const DoubleCellValue(5),
    ]);
    sheet.updateCell(
      CellIndex.indexByString('A3'),
      DateCellValue(year: 2026, month: 12, day: 17),
      cellStyle: CellStyle(
        numberFormat: NumFormat.custom(formatCode: r'dd\.mm\.yyyy'),
      ),
    );
    final table = parseImportExcelTable(Uint8List.fromList(excel.encode()!));
    expect(
      parseImportTableRows(
        table,
        autoMapFields(table.headers),
        defaultCurrency: 'EUR',
      ).map((row) => row.date),
      [DateTime(2026, 12, 16), DateTime(2026, 12, 17)],
    );
  });

  test('a cell format writes only what Excel shows beside the number', () {
    for (final (format, value, text) in [
      ('£#,##0.00', 5, '£'),
      ('0.00zł', 5, 'zł'),
      (r'[$KWD] 0.000', 5, 'KWD'),
      (r'#,##0.00\ [$лв.-402]', 5, 'лв.'),
      (r'R\$ 0.00', 5, r'R$'),
      ('"USD"0.00;"EUR"0.00;"GBP"0', 5, 'USD'),
      ('"USD"0.00;"EUR"0.00;"GBP"0', -5, 'EUR'),
      ('"USD"0.00;"EUR"0.00;"GBP"0', 0, 'GBP'),
      ('"£"0.00;(0.00)', -5, '£'),
      ('"£"0.00', 0, '£'),
      ('[Red][>100]0.00', 5, ''),
      (r'[$-409]General', 5, ''),
      ('0.00%', 5, ''),
      ('0.00E+00', 5, ''),
      ('"Q";0', 5, 'Q'),
      ('yyyy"年"m"月"', 5, ''),
      ('[h]:mm "std"', 5, ''),
      ('General', 5, ''),
      ('GENERAL', 5, ''),
      ('"unclosed', 5, 'unclosed'),
      ('', 5, ''),
    ]) {
      expect(numberFormatText(format, value), text, reason: '$format $value');
    }
  });
}
