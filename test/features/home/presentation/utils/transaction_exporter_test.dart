import 'dart:io';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter/material.dart' show DateTimeRange, Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/utils/transaction_exporter.dart';
import 'package:moneko/features/import/data/import_excel_parser.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_parser.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  group('Excel financial report', () {
    test('serializes useful financial fields on every transaction sheet',
        () async {
      final workbook = await _workbook([
        _entry(
          id: 'internal-expense-id',
          householdId: 'household-1',
          amountCents: 123456,
          currency: 'VND',
          userName: 'Nguyễn An',
          accountName: 'Ví tiền mặt',
          rawText: 'Mua thực phẩm — ghi chú',
          merchant: 'original merchant evidence',
          merchantStructuredName: 'Cửa hàng Hà Nội',
          breakdown: ['Rau: 200', '米: 1,034.56'],
          receiptImageUrl: 'https://example.test/receipt.jpg',
          bankAccountId: 'private-bank-id',
          providerPending: false,
          analyticsClass: 'consumer_spend',
          parentRecurringId: 'private-recurring-id',
          scheduledOccurrenceDate: DateTime(2026, 7, 10),
        ),
      ]);

      for (final name in ['All Transactions', 'Family']) {
        final row = _transactionRows(workbook[name]).single;
        expect(row['Date'], '2026-07-13');
        expect(row['Time'], '17:30:15');
        expect(row['Space'], 'Family');
        expect(row['Added by'], 'Nguyễn An');
        expect(row['Wallet'], 'Ví tiền mặt');
        expect(row['Description'], 'Mua thực phẩm — ghi chú');
        expect(row['Merchant'], 'Cửa hàng Hà Nội');
        expect(row['Category'], 'Groceries');
        expect(row['Amount'], '1234.56');
        expect(row['Currency'], 'VND');
        expect(row['Type'], 'Expense');
        expect(row['Financial activity'], 'Spending');
        expect(row['Bank status'], 'Posted');
        expect(row['Items'], 'Rau: 200\n米: 1,034.56');
        expect(row['Recurring'], 'Recorded payment');
        expect(row['Scheduled date'], '2026-07-10');
        expect(row['Receipt'], 'https://example.test/receipt.jpg');
      }
      final cells = workbook.tables.values
          .expand((sheet) => sheet.rows)
          .expand((row) => row)
          .map((cell) => cell?.value.toString())
          .toSet();
      expect(cells, isNot(contains('internal-expense-id')));
      expect(cells, isNot(contains('private-bank-id')));
      expect(cells, isNot(contains('private-recurring-id')));
    });

    test('keeps legacy evidence and leaves unknown optional fields blank',
        () async {
      final workbook = await _workbook([
        _entry(
          merchant: 'متجر البقالة',
          createdAt: DateTime.fromMillisecondsSinceEpoch(0),
          receiptImageUrl: 'file:///private/local-receipt.png',
        ),
      ]);
      final row = _transactionRows(workbook['All Transactions']).single;
      expect(row['Merchant'], 'متجر البقالة');
      for (final column in [
        'Time',
        'Wallet',
        'Added by',
        'Bank status',
        'Recurring',
        'Scheduled date',
        'Receipt',
      ]) {
        expect(row[column], '', reason: column);
      }
    });

    test('keeps native currencies in the smaller export and its totals',
        () async {
      final workbook = await _workbook([
        _entry(id: 'eur', amountCents: 10000, currency: 'EUR'),
        _entry(id: 'usd', amountCents: 20000, currency: 'USD'),
      ], includeSpaceSheets: false);
      expect(workbook.tables.keys, ['Overview', 'Transactions']);
      final rows = _transactionRows(workbook['Transactions']);
      expect(rows.map((row) => row['Currency']), ['USD', 'EUR']);
      expect(rows.map((row) => num.parse(row['Amount']!)), [200, 100]);
      final summary = workbook['Overview'].rows.skip(4).toList();
      expect(summary.length, 2);
      expect(summary[0][1]?.value.toString(), 'EUR');
      expect(num.parse(summary[0][4]!.value.toString()), 100);
      expect(summary[1][1]?.value.toString(), 'USD');
      expect(num.parse(summary[1][4]!.value.toString()), 200);
    });

    test('uses signed spending and eligible income in the Overview', () async {
      final workbook = await _workbook([
        _entry(id: 'salary', type: 'Income', amountCents: 50000),
        _entry(id: 'purchase', amountCents: 10001, category: 'groceries'),
        _entry(
          id: 'refund',
          type: 'income',
          amountCents: 2000,
          analyticsClass: 'refund_or_reversal',
          analyticsSpendingMultiplier: -1,
          analyticsCountsTowardIncome: false,
        ),
        _entry(id: 'meal', amountCents: 9000, category: 'dining'),
        _entry(
          id: 'transfer:example:out',
          category: 'transfers',
          analyticsClass: 'transfer_out',
          analyticsSpendingMultiplier: 0,
        ),
        _entry(
          id: 'pending',
          bankAccountId: 'bank',
          providerPending: true,
          analyticsIsFinal: false,
          category: 'shopping',
        ),
        _entry(id: 'recurring_series_20260713', category: 'housing'),
      ]);

      final summary = workbook['Overview'].rows[4];
      expect(summary[3]?.value, const IntCellValue(500));
      expect(summary[4]?.value, const DoubleCellValue(170.01));
      expect(summary[5]?.value, const DoubleCellValue(329.99));
      expect(summary[9]?.value, TextCellValue('Restaurants'));
      expect(summary[10]?.value, const IntCellValue(90));
      final rows = _transactionRows(workbook['All Transactions']);
      expect(rows, hasLength(7));
      expect(
          rows.singleWhere((row) => row['Bank status'] == 'Pending')['Amount'],
          '100');
    });

    test(
        'keeps a legacy transfer time blank rather than showing insertion time',
        () async {
      final workbook = await _workbook([
        _entry(id: 'transfer:legacy:in', analyticsClass: 'transfer_in'),
      ]);
      expect(_transactionRows(workbook['All Transactions']).single['Time'], '');
    });

    test(
        'writes readable headers and money formatting without turning amounts into text',
        () async {
      final workbook = await _workbook([
        _entry(breakdown: ['茶', 'Café'])
      ]);
      final transactions = workbook['All Transactions'];
      expect(transactions.getColumnWidth(5), greaterThanOrEqualTo(30));
      expect(transactions.rows.first[5]?.cellStyle?.isBold, isTrue);
      expect(transactions.rows[1][8]?.value, const IntCellValue(100));
      expect(transactions.rows[1][8]?.cellStyle?.numberFormat,
          NumFormat.standard_4);
      expect(transactions.rows[1][13]?.cellStyle?.wrap, TextWrapping.WrapText);
      expect(workbook['Overview'].getColumnWidth(8), greaterThanOrEqualTo(20));
    });

    test('uses selected dates without shifting calendar dates by timezone',
        () async {
      final workbook = await _workbook([
        _entry(createdAt: DateTime.parse('2026-07-13T23:30:00Z')),
      ],
          selectedDateRange: DateTimeRange(
            start: DateTime(2026, 7, 1),
            end: DateTime(2026, 7, 31),
          ));
      expect(workbook['Overview'].rows[1][1]?.value.toString(),
          '2026-07-01 – 2026-07-31');
      final row = _transactionRows(workbook['All Transactions']).single;
      expect(row['Date'], '2026-07-13');
      expect(row['Time'], '06:30:00');
      final summary = workbook['Overview'].rows[4];
      expect(summary[6]?.value.toString(), '31');
      expect(num.parse(summary[8]!.value.toString()), closeTo(100 / 31, 0.001));
      expect(summary[9]?.value.toString(), 'Groceries');
      expect(num.parse(summary[10]!.value.toString()), 100);
    });

    test('writes everything but the user\'s own words in the app language',
        () async {
      for (final locale in AppLocalizations.supportedLocales) {
        final l10n = lookupAppLocalizations(locale);
        final workbook = await _workbook([
          _entry(
            id: 'transfer:example:out',
            category: 'transfers',
            rawText: 'Transfer out',
            analyticsClass: 'transfer_out',
          ),
          _entry(rawText: 'Groceries', bankAccountId: 'bank'),
          _entry(id: 'space', householdId: 'gone', type: 'income'),
        ], locale: locale);

        expect(workbook.tables.keys, [
          l10n.overview,
          l10n.allTransactions,
          l10n.personal,
          l10n.sharedSpace,
        ]);
        final overview = workbook[l10n.overview];
        expect(overview.rows[0][0]?.value.toString(), l10n.exportedAt);
        expect(overview.rows[1][0]?.value.toString(), l10n.dateRange);
        expect(overview.rows[3][4]?.value.toString(), l10n.totalSpent);
        final rows = _transactionRows(workbook[l10n.allTransactions]);
        final transfer = rows.singleWhere(
            (row) => row[l10n.description] == l10n.plaidTransferOut);
        expect(transfer[l10n.exportFinancialActivity], l10n.plaidTransferOut);
        final purchase =
            rows.singleWhere((row) => row[l10n.description] == 'Groceries');
        expect(purchase[l10n.category],
            localizedCategoryName(l10n, 'groceries'));
        expect(purchase[l10n.type], l10n.expense);
        expect(purchase[l10n.exportFinancialActivity], l10n.spending);
        expect(purchase[l10n.exportBankStatus], l10n.exportPosted);
        expect(purchase[l10n.space], l10n.personal);
      }
    });

    test('labels scheduled and bank-detected recurrence separately', () async {
      final workbook = await _workbook([
        _entry(id: 'recurring_series_20260713', parentRecurringId: 'series'),
        _entry(id: 'bank-recurring', providerRecurring: true),
      ]);
      final rows = _transactionRows(workbook['All Transactions']);
      expect(rows[0]['Recurring'], 'scheduled');
      expect(rows[0]['Time'], '');
      expect(rows[1]['Recurring'], 'Detected by the bank');
    });

    test('preserves a transfer wall time instead of its insertion timestamp',
        () async {
      final workbook = await _workbook([
        _TimedTransferEntry(),
      ]);
      final row = _transactionRows(workbook['All Transactions']).single;
      expect(row['Time'], '09:15:30');
      expect(row['Financial activity'], 'Transfer out');
    });

    test('writes formula-like user input as text and disambiguates sheet names',
        () async {
      final workbook = await _workbook([
        _entry(id: 'first', householdId: 'household-1', rawText: '=1+1'),
        _entry(id: 'second', householdId: 'household-2'),
        _entry(id: 'third', householdId: 'household-3'),
      ], householdNames: {
        'household-1': 'overview',
        'household-2': 'Overview',
        'household-3': "'${'家' * 30}🧾/Travel'",
      });
      expect(workbook.tables.keys, [
        'Overview',
        'All Transactions',
        'overview (2)',
        'Overview (3)',
        '家' * 30
      ]);
      expect(workbook['Overview'].rows.skip(4).length, 3);
      final sheet = workbook['overview (2)'];
      final descriptionIndex = sheet.rows.first.indexWhere(
          (cell) => cell?.value.toString() == 'Description');
      expect(sheet.rows[1][descriptionIndex]?.value, isA<TextCellValue>());
      expect(sheet.rows[1][descriptionIndex]?.value.toString(), '=1+1');
    });
  });

  test('reads a supported receipt from the allowed directory', () async {
    final directory = await Directory.systemTemp.createTemp('moneko-export-');
    addTearDown(() => directory.delete(recursive: true));
    final receipt = File('${directory.path}/receipt.png');
    await receipt.writeAsBytes(_pngHeader);

    final bytes = await readLocalReceiptBytesForExport(
      receipt.path,
      allowedDirectories: [directory],
    );

    expect(bytes, _pngHeader);
  });

  test('rejects receipt paths outside the allowed directory', () async {
    final directory = await Directory.systemTemp.createTemp('moneko-export-');
    final outsideDirectory =
        await Directory.systemTemp.createTemp('moneko-export-outside-');
    addTearDown(() => directory.delete(recursive: true));
    addTearDown(() => outsideDirectory.delete(recursive: true));
    final receipt = File('${outsideDirectory.path}/receipt.png');
    await receipt.writeAsBytes(_pngHeader);

    final bytes = await readLocalReceiptBytesForExport(
      receipt.path,
      allowedDirectories: [directory],
    );

    expect(bytes, isNull);
  });

  test('rejects a non-image file with an image extension', () async {
    final directory = await Directory.systemTemp.createTemp('moneko-export-');
    addTearDown(() => directory.delete(recursive: true));
    final receipt = File('${directory.path}/receipt.png');
    await receipt.writeAsBytes([1, 2, 3]);

    final bytes = await readLocalReceiptBytesForExport(
      receipt.path,
      allowedDirectories: [directory],
    );

    expect(bytes, isNull);
  });

  test('an exported file can be imported again in every language', () async {
    for (final locale in AppLocalizations.supportedLocales) {
      final bytes = await buildTransactionExportWorkbook(
        [
          _entry(
            category: 'groceries',
            merchant: 'Lidl',
            rawText: 'Weekly shop',
          ),
          _entry(
            id: 'income',
            type: 'income',
            category: 'salary',
            amountCents: 420050,
            currency: 'USD',
            merchant: 'Acme',
          ),
          _entry(id: 'dinner', category: 'transportation', merchant: 'Metro'),
        ],
        l10n: lookupAppLocalizations(locale),
        includeSpaceSheets: false,
      );
      final table = parseImportExcelTable(Uint8List.fromList(bytes!));
      final mapping = autoMapFieldsWithConfidence(table.headers,
              sampleRows: table.rows)
          .mapping;
      final read = [
        for (final (index, row) in table.rows.indexed)
          parseRow(row, mapping, index: index),
      ];
      expect(
        [
          for (final row in read)
            (
              row.type,
              row.amountCents,
              row.currency,
              row.category,
              row.merchant,
            )
        ],
        unorderedEquals([
          ('expense', 10000, 'EUR', 'groceries', 'Lidl'),
          ('income', 420050, 'USD', 'salary', 'Acme'),
          ('expense', 10000, 'EUR', 'transportation', 'Metro'),
        ]),
        reason: '$locale',
      );
      expect(read.map((row) => row.description), contains('Weekly shop'),
          reason: '$locale');
      expect(read.map((row) => row.date).toSet(), {DateTime(2026, 7, 13)},
          reason: '$locale');
    }
  });
}

const _pngHeader = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];

Future<Excel> _workbook(
  List<ExpenseEntry> expenses, {
  bool includeSpaceSheets = true,
  DateTimeRange? selectedDateRange,
  Map<String, String> householdNames = const {'household-1': 'Family'},
  Locale locale = const Locale('en'),
}) async =>
    Excel.decodeBytes((await buildTransactionExportWorkbook(
      expenses,
      l10n: lookupAppLocalizations(locale),
      householdNames: householdNames,
      preferredTimezone: 'UTC+07:00',
      includeSpaceSheets: includeSpaceSheets,
      selectedDateRange: selectedDateRange,
    ))!);

List<Map<String, String>> _transactionRows(Sheet sheet) {
  final headers =
      sheet.rows.first.map((cell) => cell!.value.toString()).toList();
  return sheet.rows
      .skip(1)
      .map((row) => {
            for (var index = 0; index < headers.length; index++)
              headers[index]: row[index]?.value?.toString() ?? '',
          })
      .toList();
}

ExpenseEntry _entry({
  String id = 'expense',
  String? householdId,
  int amountCents = 10000,
  String currency = 'EUR',
  String category = 'groceries',
  String? userName,
  String? accountName,
  String? rawText,
  String? merchant,
  String? merchantStructuredName,
  List<String>? breakdown,
  String? receiptImageUrl,
  String? bankAccountId,
  bool? providerPending,
  bool providerRecurring = false,
  String? analyticsClass,
  bool analyticsIsFinal = true,
  int? analyticsSpendingMultiplier,
  bool? analyticsCountsTowardIncome,
  String? type,
  String? parentRecurringId,
  DateTime? scheduledOccurrenceDate,
  DateTime? createdAt,
}) =>
    ExpenseEntry(
      id: id,
      householdId: householdId,
      date: DateTime(2026, 7, 13),
      amountCents: amountCents,
      currency: currency,
      category: category,
      createdAt: createdAt ?? DateTime.parse('2026-07-13T10:30:15Z'),
      userName: userName,
      accountName: accountName,
      rawText: rawText,
      merchant: merchant,
      merchantStructuredName: merchantStructuredName,
      breakdown: breakdown,
      receiptImageUrl: receiptImageUrl,
      bankAccountId: bankAccountId,
      providerPending: providerPending,
      providerRecurring: providerRecurring,
      analyticsClass: analyticsClass,
      analyticsIsFinal: analyticsIsFinal,
      analyticsSpendingMultiplier: analyticsSpendingMultiplier,
      analyticsCountsTowardIncome: analyticsCountsTowardIncome,
      type: type,
      parentRecurringId: parentRecurringId,
      scheduledOccurrenceDate: scheduledOccurrenceDate,
    );

// A transfer producer may supply the optional serialized wall-time contract
// even when the base transaction model predates that field.
class _TimedTransferEntry extends ExpenseEntry {
  _TimedTransferEntry()
      : super(
          id: 'transfer:example:out',
          date: DateTime(2026, 7, 13),
          amountCents: 10000,
          createdAt: DateTime.parse('2026-07-13T10:30:15Z'),
          analyticsClass: 'transfer_out',
        );

  @override
  Map<String, dynamic> toJson() => {
        ...super.toJson(),
        'transfer_time': '09:15:30',
      };
}
