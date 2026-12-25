import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_parser.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'package:intl/intl.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  test('decodeImportTextFromBytes supports UTF-8', () {
    final bytes = Uint8List.fromList(
      utf8.encode('date,description\n2026-02-01,Coffee shop'),
    );

    final decoded = decodeImportTextFromBytes(bytes);

    expect(decoded, contains('Coffee shop'));
  });

  test('decodeImportTextFromBytes falls back to latin1', () {
    final bytes = Uint8List.fromList(
      latin1.encode('date,description\n2026-02-01,Café'),
    );

    final decoded = decodeImportTextFromBytes(bytes);

    expect(decoded, contains('Café'));
  });

  test('decodeImportTextFromBytes handles UTF-16 LE BOM', () {
    const text = 'date,description\n2026-02-01,Salary';
    final codeUnits = text.codeUnits;
    final bytes = <int>[0xFF, 0xFE];
    for (final unit in codeUnits) {
      bytes.add(unit & 0xFF);
      bytes.add((unit >> 8) & 0xFF);
    }

    final decoded = decodeImportTextFromBytes(Uint8List.fromList(bytes));

    expect(decoded, contains('Salary'));
  });

  test('detectDelimiter prefers the most frequent delimiter', () {
    expect(detectDelimiter('date,amount,category'), ',');
    expect(detectDelimiter('date\tamount\tcategory'), '\t');
    expect(detectDelimiter('date;amount;category'), ';');
  });

  test('parseImportTable reads header and rows', () {
    const content = 'date,amount,category\n2026-02-01,12.5,Food';
    final table = parseImportTable(content);

    expect(table.headers, ['date', 'amount', 'category']);
    expect(table.rows.length, 1);
    expect(table.rows.first, ['2026-02-01', '12.5', 'Food']);
  });

  test('localized CSV headers, dates, and transaction types parse correctly',
      () {
    const content = '日期,收支类型,类别,账户,金额,备注\n'
        '2023年01月01日,支出,礼物,未关联,3.99,给宝买的花\n'
        '2023年01月02日,收入,餐饮,未关联,21,退款';
    final table = parseImportTable(content);
    final mappingResult = autoMapFieldsWithConfidence(
      table.headers,
      sampleRows: table.rows,
    );

    expect(table.headers, ['日期', '收支类型', '类别', '账户', '金额', '备注']);
    expect(mappingResult.mapping.fieldToColumnIndex[ImportField.date], 0);
    expect(mappingResult.mapping.fieldToColumnIndex[ImportField.type], 1);
    expect(mappingResult.mapping.fieldToColumnIndex[ImportField.category], 2);
    expect(mappingResult.mapping.fieldToColumnIndex[ImportField.amount], 4);
    expect(
        mappingResult.mapping.fieldToColumnIndex[ImportField.description], 5);

    final expense = parseRow(table.rows.first, mappingResult.mapping);
    expect(expense.isValid, isTrue);
    expect(expense.date, DateTime(2023, 1, 1));
    expect(expense.amountCents, 399);
    expect(expense.type, 'expense');
    expect(expense.category, 'gifts');
    expect(expense.description, '给宝买的花');

    final income = parseRow(table.rows.last, mappingResult.mapping);
    expect(income.date, DateTime(2023, 1, 2));
    expect(income.amountCents, 2100);
    expect(income.type, 'income');
  });

  test('supported app locales map localized headers and type values', () {
    expect(AppLocalizations.supportedLocales, hasLength(15));

    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = lookupAppLocalizations(locale);
      final content =
          '${l10n.date},${l10n.type},${l10n.category},${l10n.amount},${l10n.notes}\n'
          '2025-01-02,${l10n.expense},${l10n.categoryGroceries},12.50,local expense\n'
          '2025-01-03,${l10n.income},${l10n.categoryIncome},1000,local income';
      final table = parseImportTable(content);
      final mappingResult = autoMapFieldsWithConfidence(
        table.headers,
        sampleRows: table.rows,
      );

      expect(
        mappingResult.mapping.fieldToColumnIndex[ImportField.date],
        0,
        reason: locale.toLanguageTag(),
      );
      expect(
        mappingResult.mapping.fieldToColumnIndex[ImportField.type],
        1,
        reason: locale.toLanguageTag(),
      );
      expect(
        mappingResult.mapping.fieldToColumnIndex[ImportField.category],
        2,
        reason: locale.toLanguageTag(),
      );
      expect(
        mappingResult.mapping.fieldToColumnIndex[ImportField.amount],
        3,
        reason: locale.toLanguageTag(),
      );

      final expense = parseRow(table.rows.first, mappingResult.mapping);
      final income = parseRow(table.rows.last, mappingResult.mapping);
      expect(expense.isValid, isTrue, reason: locale.toLanguageTag());
      expect(expense.type, 'expense', reason: locale.toLanguageTag());
      expect(income.isValid, isTrue, reason: locale.toLanguageTag());
      expect(income.type, 'income', reason: locale.toLanguageTag());
    }
  });

  test('absolute amounts use bank transaction code direction columns', () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.type: 1,
        ImportField.amount: 2,
        ImportField.description: 3,
      },
    );

    final debit = parseRow(['2025-01-02', 'DB', '12.50', 'Groceries'], mapping);
    final credit = parseRow(['2025-01-03', 'CR', '1000', 'Salary'], mapping);

    expect(debit.isValid, isTrue);
    expect(debit.amountCents, 1250);
    expect(debit.type, 'expense');
    expect(credit.isValid, isTrue);
    expect(credit.amountCents, 100000);
    expect(credit.type, 'income');
  });

  test('a type cell counts only as a whole, otherwise the sign decides', () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.type: 1,
        ImportField.amount: 2,
      },
    );
    for (final (type, amount, expected) in [
      ('Credit Card', '-25.00', 'expense'),
      ('Credit Card', '25.00', 'income'),
      ('Direct debit refund', '25.00', 'income'),
      ('Kreditkarte', '-25.00', 'expense'),
      ('カード収入', '-25.00', 'expense'),
      ('', '-25.00', 'expense'),
      ('CREDIT', '-25.00', 'income'),
      ('-', '25.00', 'expense'),
      ('+', '25.00', 'income'),
      ('\uff0d', '25.00', 'expense'),
      ('\u2013', '25.00', 'expense'),
      ('\u200e-', '25.00', 'expense'),
      ('(-) Expense', '25.00', 'expense'),
      ('Payment-Received', '25.00', 'income'),
      ('Expenses', '25.00', 'expense'),
      ('Ausgaben', '25.00', 'expense'),
      ('支出', '25.00', 'expense'),
      ('收入', '-25.00', 'income'),
    ]) {
      final row = parseRow(['2025-01-02', type, amount], mapping);
      expect(row.type, expected, reason: '$type $amount');
      expect(row.amountCents, 2500);
    }
  });

  test('parseImportTable handles quoted CSV rows with trailing spaces', () {
    const content = '"TIME","TYPE","AMOUNT","CATEGORY","ACCOUNT","NOTES" \n'
        '"Feb 05, 2025 7:08 AM","(-) Expense","200.00","Food","Cash","chanay aur dahi" \n'
        '"Apr 14, 2025 1:10 PM","(*) Transfer","5000.00","  -  ","Cash->Meezan","mama withdraw" \n'
        '"Apr 14, 2025 6:03 PM","(+) Income","222407.00","Direct","Meezan","Andre" ';

    final table = parseImportTable(content);

    expect(
      table.headers,
      ['TIME', 'TYPE', 'AMOUNT', 'CATEGORY', 'ACCOUNT', 'NOTES'],
    );
    expect(table.rows.length, 3);
    expect(table.rows[0], [
      'Feb 05, 2025 7:08 AM',
      '(-) Expense',
      '200.00',
      'Food',
      'Cash',
      'chanay aur dahi',
    ]);
    expect(table.rows[1][5], 'mama withdraw');
    expect(table.rows[2][4], 'Meezan');
  });

  test('parseImportTable preserves embedded newlines inside quoted fields', () {
    const content = '"date","notes","amount"\n'
        '"2025-02-05","first line  \nsecond line","12.50"\n'
        '"2025-02-06","single line","9.00"';

    final table = parseImportTable(content);

    expect(table.rows.length, 2);
    expect(table.rows.first[1], 'first line  \nsecond line');
    expect(table.rows.last[1], 'single line');
  });

  test('parseImportTable keeps first row when file has no header row', () {
    const content = '2025-02-05,-12.50,Coffee shop\n'
        '2025-02-06,-9.00,Bakery';

    final table = parseImportTable(content);

    expect(table.headers, ['Column 1', 'Column 2', 'Column 3']);
    expect(table.rows.length, 2);
    expect(table.rows.first, ['2025-02-05', '-12.50', 'Coffee shop']);
  });

  test('parseRow maps required fields and validates', () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.amount: 1,
        ImportField.category: 2,
      },
    );
    final row = ['2026-02-01', '12.50', 'Food'];
    final parsed = parseRow(row, mapping);

    expect(parsed.errors, isEmpty);
    expect(parsed.date, DateTime(2026, 2, 1));
    expect(parsed.amountCents, 1250);
    expect(parsed.category, 'food & drinks');
  });

  test('parseRow rejects zero-amount transactions before save', () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.amount: 1,
        ImportField.category: 2,
      },
    );

    final parsed = parseRow(['2026-02-01', '0.00', 'Food'], mapping);

    expect(parsed.isValid, isFalse);
    expect(parsed.errors, contains('invalid_amount'));
  });

  test('parseRow rejects categories the batch endpoint cannot sanitize', () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.amount: 1,
        ImportField.category: 2,
      },
    );
    final overlongCategory = 'a' * 97;

    final parsed = parseRow(['2026-02-01', '12.50', overlongCategory], mapping);

    expect(parsed.isValid, isFalse);
    expect(parsed.errors, contains('invalid_category'));
  });

  test('parseRow preserves merchant separately from description', () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.amount: 1,
        ImportField.merchant: 2,
        ImportField.description: 3,
      },
    );

    final parsed = parseRow(
      ['2026-02-01', '-12.50', 'Blue Bottle', 'coffee beans'],
      mapping,
    );

    expect(parsed.isValid, isTrue);
    expect(parsed.merchant, 'Blue Bottle');
    expect(parsed.description, 'coffee beans');
  });

  test('parseRow does not guess a category from a merchant without description',
      () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.amount: 1,
        ImportField.merchant: 2,
      },
    );

    final parsed = parseRow(
      ['2026-02-01', '-99.00', 'Twilio'],
      mapping,
    );

    expect(parsed.merchant, 'Twilio');
    expect(parsed.category, 'uncategorized');
  });

  test('parseRow canonicalizes localized built-in category labels', () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.amount: 1,
        ImportField.category: 2,
      },
    );
    final ru = lookupAppLocalizations(const Locale('ru'));
    final parsed = parseRow(
      ['2026-02-01', '12.50', ru.categorySoftwareTools],
      mapping,
    );

    expect(parsed.category, 'software tools');
  });

  test('parseRow treats a single mapped debit column as an expense', () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.description: 0,
        ImportField.date: 1,
        ImportField.debit: 2,
      },
    );
    final parsed = parseRow(
      ['Resend', '10/01/2025', r'$20'],
      mapping,
    );

    expect(parsed.isValid, isTrue);
    expect(parsed.amountCents, 2000);
    expect(parsed.type, 'expense');
  });

  test('parseRow respects an inferred day-first date order hint', () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.description: 0,
        ImportField.date: 1,
        ImportField.debit: 2,
      },
    );
    final parsed = parseRow(
      ['Resend', '10/01/2025', r'$20'],
      mapping,
      dateOrderHint: ImportDateOrderHint.dayMonthYear,
    );

    expect(parsed.date, DateTime(2025, 1, 10));
  });

  // Words of one language say nothing for the others, and "subscription" is a
  // gym as well as software. The server knows what the user taught it.
  test('parseRow does not guess a category from the words of a description',
      () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.description: 0,
        ImportField.date: 1,
        ImportField.debit: 2,
      },
    );
    for (final description in [
      'Twilio (WhatsApp)',
      'Gym subscription',
      'Boulangerie Jean-Claude',
      'Driving license',
      'Abonnement GitHub',
    ]) {
      final parsed = parseRow(
        [description, '26/01/2026', r'$99'],
        mapping,
      );

      expect(parsed.type, 'expense');
      expect(parsed.category, 'uncategorized', reason: description);
    }
  });

  test('parseDateValue parses English month with 12-hour time', () {
    final parsed = parseDateValue('Feb 05, 2025 7:08 AM');

    expect(parsed, DateTime(2025, 2, 5));
  });

  test(
      'parseDateValue parses English month with 12-hour time on non-English locale',
      () {
    final previousLocale = Intl.defaultLocale;
    Intl.defaultLocale = 'fr_FR';

    addTearDown(() {
      Intl.defaultLocale = previousLocale;
    });

    final parsed = parseDateValue('  "Apr 14, 2025 1:10 PM"  ');

    expect(parsed, DateTime(2025, 4, 14));
  });

  test(
      'parseDateValue parses English month with 24-hour time on non-English locale',
      () {
    final previousLocale = Intl.defaultLocale;
    Intl.defaultLocale = 'fr_FR';

    addTearDown(() {
      Intl.defaultLocale = previousLocale;
    });

    final parsed = parseDateValue('Apr 14, 2025 13:10');

    expect(parsed, DateTime(2025, 4, 14));
  });

  test('parseDateValue parses year-first dates with localized separators', () {
    expect(parseDateValue('2023年01月01日'), DateTime(2023, 1, 1));
    expect(parseDateValue('2024년 7월 3일'), DateTime(2024, 7, 3));
    expect(parseDateValue('２０２５年１２月０５日 09:15'), DateTime(2025, 12, 5));
  });

  test('parseDateValue parses localized month names used by CSV importers', () {
    expect(parseDateValue('5 May 2021'), DateTime(2021, 5, 5));
    expect(parseDateValue('5 Mai 2021'), DateTime(2021, 5, 5));
    expect(parseDateValue('5 mai 2021'), DateTime(2021, 5, 5));
    expect(parseDateValue('5 maggio 2021'), DateTime(2021, 5, 5));
    expect(parseDateValue('5 mei 2021'), DateTime(2021, 5, 5));
    expect(parseDateValue('5 мая 2021'), DateTime(2021, 5, 5));
    expect(parseDateValue('5 травня 2021'), DateTime(2021, 5, 5));
    expect(parseDateValue('๕ พฤษภาคม ๒๕๖๕'), DateTime(2022, 5, 5));
  });

  test('parseRow validates exported app CSV rows with TIME and AMOUNT columns',
      () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.type: 1,
        ImportField.amount: 2,
        ImportField.category: 3,
        ImportField.description: 5,
      },
    );

    final parsed = parseRow(
      [
        'Feb 05, 2025 7:08 AM',
        '(-) Expense',
        '200.00',
        'Food',
        'Cash',
        'chanay aur dahi',
      ],
      mapping,
    );

    expect(parsed.isValid, isTrue);
    expect(parsed.date, DateTime(2025, 2, 5));
    expect(parsed.amountCents, 20000);
    expect(parsed.type, 'expense');
    expect(parsed.description, 'chanay aur dahi');
  });

  test(
      'parseRow infers currency from amount text when no currency column exists',
      () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.amount: 1,
      },
    );

    final parsed = parseRow(
      ['2025-02-05', 'EUR 12.50'],
      mapping,
    );

    expect(parsed.currency, 'EUR');
    expect(parsed.amountCents, 1250);
  });

  test('parseRow recognizes RUR aliases from amount text in local imports', () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.debit: 1,
      },
    );

    final parsed = parseRow(
      ['04.01.2026', '1 110,00 RUR'],
      mapping,
      dateOrderHint: ImportDateOrderHint.dayMonthYear,
    );

    expect(parsed.currency, 'RUB');
    expect(parsed.type, 'expense');
    expect(parsed.amountCents, 111000);
  });

  test('parseRow does not use opaque reference ids as description fallback',
      () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.amount: 1,
        ImportField.reference: 2,
      },
    );
    final row = ['2026-02-01', '12.50', '9f3b5c2a-4b37-4c0d-9f7a-4f9c5c2b1e88'];
    final parsed = parseRow(row, mapping);

    expect(parsed.description, isNull);
  });

  test('a word of any script is kept; only text with a digit can be an id',
      () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.amount: 1,
        ImportField.description: 2,
        ImportField.merchant: 3,
        ImportField.reference: 4,
      },
    );
    for (final text in [
      'Supermarket',
      'Lebensmittelgeschäft',
      'Drogerie-Markt',
      'продуктовый',
      'スーパーマーケット',
      'ร้านสะดวกซื้อ',
      'Покупка 1234567',
      '購入 1234567',
    ]) {
      ImportParsedRow read(List<String> cells) =>
          parseRow(['2026-02-01', '12.50', ...cells], mapping);
      expect(read([text, '', '']).description, text);
      expect(read(['', text, '']).merchant, text);
      expect(read(['', '', text]).description, text);
    }
    for (final id in ['TXN1234567890', 'a1b2c3d4e5f6', '№ 1234567', '1234567']) {
      expect(
        parseRow(['2026-02-01', '12.50', '', '', id], mapping).description,
        isNull,
        reason: id,
      );
    }
  });

  test('parseRow uses meaningful reference text as description fallback', () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.amount: 1,
        ImportField.reference: 2,
      },
    );
    final row = ['2026-02-01', '12.50', 'Blue Bottle coffee beans'];
    final parsed = parseRow(row, mapping);

    expect(parsed.description, 'Blue Bottle coffee beans');
  });

  test('actual website expenses CSV auto-maps and stays expense-only',
      () async {
    const content = '''
Description,Date,Debit,Credit,Currency
Coffee shop,2026-01-02,4.50,,USD
Groceries,2026-01-03,31.25,,USD
Train ticket,2026-01-04,12.00,,USD
Subscription,2026-01-05,9.99,,USD
Lunch,2026-01-06,14.20,,USD
Taxi,2026-01-07,18.40,,USD
Pharmacy,2026-01-08,7.30,,USD
Books,2026-01-09,22.10,,USD
Hardware,2026-01-10,45.00,,USD
Cafe,2026-01-11,6.75,,USD
Parking,2026-01-12,3.00,,USD
''';
    final table = parseImportTable(content);
    final sampleRows =
        table.rows.length > 10 ? table.rows.sublist(0, 10) : table.rows;
    final mappingResult = autoMapFieldsWithConfidence(
      table.headers,
      sampleRows: sampleRows,
    );
    final dateOrderHint = inferDateOrderHint(
      table.rows,
      mappingResult.mapping.fieldToColumnIndex[ImportField.date],
    );

    final parsed = table.rows
        .map(
          (row) => parseRow(
            row,
            mappingResult.mapping,
            dateOrderHint: dateOrderHint,
          ),
        )
        .where((row) => row.amountCents != null)
        .toList(growable: false);

    expect(mappingResult.mapping.fieldToColumnIndex[ImportField.date], 1);
    expect(mappingResult.mapping.fieldToColumnIndex[ImportField.debit], 2);
    expect(
      mappingResult.mapping.fieldToColumnIndex.containsKey(ImportField.amount),
      isFalse,
    );
    expect(parsed, isNotEmpty);
    expect(parsed.every((row) => row.type == 'expense'), isTrue);
  });

  test('headerless exports still auto-map date and amount columns', () {
    const content = '2025-02-05,-12.50,Coffee shop\n'
        '2025-02-06,-9.00,Bakery';
    final table = parseImportTable(content);
    final mappingResult = autoMapFieldsWithConfidence(
      table.headers,
      sampleRows: table.rows,
    );

    expect(mappingResult.mapping.fieldToColumnIndex[ImportField.date], 0);
    expect(mappingResult.mapping.fieldToColumnIndex[ImportField.amount], 1);
  });

  test('parseAmountCents handles spaced, apostrophe, and unicode-minus values',
      () {
    expect(parseAmountCents('1 234,56'), 123456);
    expect(parseAmountCents("1'234.56"), 123456);
    expect(parseAmountCents('−1 234,56'), -123456);
    expect(parseAmountCents('1 234,56'), 123456);
  });

  test('parseAmountCents handles non-Latin digits and currency text', () {
    expect(parseAmountCents('د.إ ١٬٢٣٤٫٥٦'), 123456);
    expect(parseAmountCents('￥１，２３４．５６'), 123456);
  });

  test('parseAmountCents does not treat arbitrary text with digits as money',
      () {
    expect(parseAmountCents('Column 1'), isNull);
    expect(parseAmountCents('Food 12'), isNull);
  });

  group('parseAmountCents reads a lone separator in the row currency', () {
    test(
      'zero-decimal currencies read a dot before three digits as grouping',
      () {
        for (final currency in ['VND', 'IDR', 'CLP', 'ISK', 'JPY']) {
          expect(
            parseAmountCents('100.000', currency: currency),
            10000000,
            reason: currency,
          );
          expect(
            parseAmountCents('1.500', currency: currency),
            150000,
            reason: currency,
          );
        }
        expect(parseAmountCents('₫100.000', currency: 'VND'), 10000000);
        expect(parseAmountCents('(45.000)', currency: 'IDR'), -4500000);
      },
    );

    test('two-decimal currencies read grouping and decimals as before', () {
      expect(parseAmountCents('1.234,56', currency: 'EUR'), 123456);
      expect(parseAmountCents('1.234', currency: 'EUR'), 123400);
      expect(parseAmountCents('1,234.56', currency: 'USD'), 123456);
      expect(parseAmountCents('1,234', currency: 'USD'), 123400);
      expect(parseAmountCents('12.5', currency: 'EUR'), 1250);
      // A group never starts with 0, so this stays a decimal.
      expect(parseAmountCents('0.250', currency: 'EUR'), 25);
    });

    test('three-decimal currencies keep the existing reading', () {
      expect(parseAmountCents('1.234', currency: 'KWD'), 123);
      expect(parseAmountCents('12.345', currency: 'KWD'), 1235);
      expect(parseAmountCents('1,234', currency: 'BHD'), 123400);
      expect(parseAmountCents('1.235', currency: 'OMR'), 124);
      expect(parseAmountCents('2.500', currency: 'JOD'), 250);
      expect(parseAmountCents('0.750', currency: 'TND'), 75);
      // The Arabic thousands separator is explicit.
      expect(parseAmountCents('١٬٢٣٤', currency: 'KWD'), 123400);
    });

    test('an unresolved currency keeps the existing reading', () {
      expect(parseAmountCents('100.000'), 10000);
      expect(parseAmountCents('1.234'), 123);
      expect(parseAmountCents('1,234'), 123400);
      expect(parseAmountCents('12.5'), 1250);
    });
  });

  test('Vietnamese CSV reads dong amounts grouped with a dot in full', () {
    const content =
        'Ngày,Ghi chú,Số tiền,Tiền tệ\n'
        '2026-02-01,Phở bò,100.000,VND\n'
        '2026-02-02,Cà phê sữa đá,45.000,VND\n'
        '2026-02-03,Bánh mì,₫25.000,VND';
    final table = parseImportTable(content);
    final mappingResult = autoMapFieldsWithConfidence(
      table.headers,
      sampleRows: table.rows,
    );

    expect(mappingResult.mapping.fieldToColumnIndex[ImportField.amount], 2);
    expect(mappingResult.mapping.fieldToColumnIndex[ImportField.currency], 3);

    final rows = [
      for (var index = 0; index < table.rows.length; index++)
        parseRow(table.rows[index], mappingResult.mapping, index: index),
    ];
    expect(rows.map((row) => row.amountCents), [10000000, 4500000, 2500000]);
    for (final row in rows) {
      expect(row.isValid, isTrue, reason: '${row.errors}');
      expect(row.currency, 'VND');
    }
  });

  test('rows without a currency read amounts in the import default', () {
    const mapping = ImportMapping(
      fieldToColumnIndex: {
        ImportField.date: 0,
        ImportField.amount: 1,
        ImportField.description: 2,
      },
    );
    final row = ['2026-02-01', '100.000', 'Phở bò'];

    final parsed = parseRow(row, mapping, defaultCurrency: 'VND');
    expect(parsed.amountCents, 10000000);
    // The row's own currency stays unresolved until defaults are applied.
    expect(parsed.currency, isNull);
    expect(parseRow(row, mapping).amountCents, 10000);
    // A row's own currency wins over the default.
    expect(
      parseRow(
        ['2026-02-01', '1.234 USD', 'Coffee'],
        mapping,
        defaultCurrency: 'KWD',
      ).amountCents,
      123400,
    );

    final table = parseImportTable(
      'Ngày,Số tiền,Ghi chú\n2026-02-01,100.000,Phở bò',
    );
    final rows = parseImportTableRows(
      table,
      autoMapFieldsWithConfidence(
        table.headers,
        sampleRows: table.rows,
      ).mapping,
      defaultCurrency: 'VND',
    );
    expect(rows.single.amountCents, 10000000);
    expect(rows.single.currency, 'VND');
  });
}
