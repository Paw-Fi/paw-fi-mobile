import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
import 'package:moneko/features/import/domain/import_models.dart';

// A file import never stores a currency the statement did not state. A stated,
// unambiguous currency wins. An ambiguous marker ("$", "Rs", "kr", "¥", "R",
// "Dhs") takes the user's choice for this import (the wallet's currency, else
// the import currency) only when that currency is written with the marker.
// Anything else is shown for review; the background worker
// (server/file_import/worker.dart) refuses such a file as a whole.
List<ImportParsedRow> _parse(
  List<String> headers,
  List<List<String>> rows, {
  required String defaultCurrency,
  String? accountCurrency,
}) {
  final table = ImportTable(headers: headers, rows: rows);
  return parseImportTableRows(
    table,
    autoMapFields(headers),
    defaultCurrency: defaultCurrency,
    accountCurrency: accountCurrency,
  );
}

List<ImportParsedRow> _column(
  List<String> currencies, {
  required String defaultCurrency,
}) => _parse(
  const ['Date', 'Description', 'Amount', 'Currency'],
  [
    for (final currency in currencies)
      ['2026-12-16', 'Synthetic shop', '-12.00', currency],
  ],
  defaultCurrency: defaultCurrency,
);

List<ImportParsedRow> _amounts(
  List<String> amounts, {
  required String defaultCurrency,
  String? accountCurrency,
}) => _parse(
  const ['Date', 'Description', 'Amount'],
  [
    for (final amount in amounts) ['2026-12-16', 'Synthetic shop', amount],
  ],
  defaultCurrency: defaultCurrency,
  accountCurrency: accountCurrency,
);

List<String?> _currencies(List<ImportParsedRow> rows) =>
    rows.map((row) => row.currency).toList();
List<bool> _valid(List<ImportParsedRow> rows) =>
    rows.map((row) => row.isValid).toList();

void main() {
  test('a stated currency column is never read as a different currency', () {
    final rows = _column([
      'RMB',
      'XYZ',
      'Rs',
      '₩',
      'CNY',
      'RM',
      'ZZ\$',
      '',
    ], defaultCurrency: 'PHP');
    expect(_currencies(rows), [
      'CNY',
      'XYZ',
      'RS',
      'KRW',
      'CNY',
      'MYR',
      'ZZ\$',
      'PHP',
    ]);
    expect(_valid(rows), [true, false, false, true, true, true, false, true]);
    for (final index in [1, 2, 6]) {
      expect(rows[index].errors, contains('invalid_currency'));
      expect(rows[index].issues, contains(RowIssue.missingCurrency));
    }
  });

  test(
    'an ambiguous marker takes the import currency only when written with it',
    () {
      expect(_currencies(_column(['Rs'], defaultCurrency: 'LKR')), ['LKR']);
      expect(_currencies(_column(['kr'], defaultCurrency: 'SEK')), ['SEK']);
      expect(_currencies(_column(['kr'], defaultCurrency: 'EUR')), ['KR']);
      expect(_currencies(_column(['¥'], defaultCurrency: 'JPY')), ['JPY']);
      expect(_currencies(_column(['¥'], defaultCurrency: 'EUR')), ['¥']);
      expect(_currencies(_column(['R'], defaultCurrency: 'ZAR')), ['ZAR']);
      expect(_currencies(_column(['R'], defaultCurrency: 'BRL')), ['R']);
      expect(_currencies(_column(['Dhs'], defaultCurrency: 'MAD')), ['MAD']);
      // "Dhs" is written for the UAE and Moroccan dirham.
      expect(_currencies(_column(['Dhs'], defaultCurrency: 'AED')), ['AED']);
      expect(_currencies(_column(['Dhs'], defaultCurrency: 'EUR')), ['DHS']);
      expect(_currencies(_column(['\$'], defaultCurrency: 'CAD')), ['CAD']);
      // "Rs" is also how the Indian, Pakistani and Nepalese rupees are
      // written (lead decision, 2026-12-16).
      for (final rupee in ['INR', 'PKR', 'NPR', 'MUR', 'LKR']) {
        expect(_currencies(_column(['Rs'], defaultCurrency: rupee)), [rupee]);
      }
      expect(_currencies(_column(['Rs'], defaultCurrency: 'EUR')), ['RS']);
    },
  );

  test(
    'a currency marker in the amount is never replaced by the import currency',
    () {
      final rows = _amounts([
        '-Rs 1,250.00',
        '-128.00 RMB',
        '-RM 12.00',
        '-Rp 50.000',
        '-12.00 XYZ',
        '-ZZ\$ 5.00',
        '-1,250.00 DR',
        '-5.00',
      ], defaultCurrency: 'INR');
      expect(_currencies(rows), [
        'INR',
        'CNY',
        'MYR',
        'IDR',
        'XYZ',
        'ZZ\$',
        // Owner decision 2026-12-22: currency only from explicit evidence; leftover amount-cell text ("DR") can't be told apart without keyword lists, so it needs review.
        'DR',
        'INR',
      ]);
      expect(_valid(rows), [true, true, true, true, false, false, false, true]);
      // Text not read in a money cell gives no amount, as on Desktop: its
      // sign and direction are not guessed.
      expect(rows.map((row) => row.amountCents).toList(), [
        125000,
        12800,
        1200,
        5000000,
        null,
        null,
        null,
        500,
      ]);
    },
  );

  test(
    'a bare dollar sign takes a dollar import currency; prefixes name one',
    () {
      const amounts = [
        '-\$45.20',
        '-US\$ 10.00',
        '-C\$ 7.50',
        '-CA\$ 7.50',
        '-AU\$ 3.00',
        '-A\$ 3.00',
      ];
      const prefixed = ['USD', 'CAD', 'CAD', 'AUD', 'AUD'];
      expect(_currencies(_amounts(amounts, defaultCurrency: 'USD')), [
        'USD',
        ...prefixed,
      ]);
      expect(_currencies(_amounts(amounts, defaultCurrency: 'CAD')), [
        'CAD',
        ...prefixed,
      ]);
      expect(_currencies(_amounts(amounts, defaultCurrency: 'MXN')), [
        'MXN',
        ...prefixed,
      ]);
      final eur = _amounts(amounts, defaultCurrency: 'EUR');
      expect(_currencies(eur), ['\$', ...prefixed]);
      expect(eur.first.errors, contains('invalid_currency'));
      expect(eur.first.amountCents, 4520);
    },
  );

  test('a stated currency beats a marker in the amount', () {
    final rows = _parse(
      ['Date', 'Description', 'Amount', 'Currency'],
      [
        ['2026-12-16', 'Synthetic stated', '-\$45.20', 'AUD'],
      ],
      defaultCurrency: 'CAD',
    );
    expect(_currencies(rows), ['AUD']);
    expect(rows.single.isValid, isTrue);
  });

  test('a marker follows the chosen wallet and its later changes', () {
    final inCad = _amounts(
      ['-\$45.20', '-¥ 1200', '-45.20 EUR'],
      defaultCurrency: 'EUR',
      accountCurrency: 'CAD',
    );
    expect(_currencies(inCad), ['CAD', '¥', 'EUR']);
    expect(inCad.first.isValid, isTrue);
    final prepared = prepareImportTransactions(
      inCad,
      skipDuplicates: false,
      defaultCurrency: 'EUR',
      selectedAccountId: 'wallet-cad',
      selectedAccountCurrency: 'CAD',
    );
    expect(prepared.transactions.map((tx) => tx['accountId']).toList(), [
      'wallet-cad',
      null,
    ]);

    // The user picks a JPY wallet, then none in a USD import.
    List<ImportParsedRow> retarget(
      List<ImportParsedRow> rows,
      String? account,
      String import,
    ) => [
      for (final row in rows)
        retargetCurrencyMarkerRow(
          row,
          accountCurrency: account,
          importCurrency: import,
        ),
    ];
    final inJpy = retarget(inCad, 'JPY', 'USD');
    expect(_currencies(inJpy), ['\$', 'JPY', 'EUR']);
    expect(inJpy.first.errors, contains('invalid_currency'));
    final inUsd = retarget(inJpy, null, 'USD');
    expect(_currencies(inUsd), ['USD', '¥', 'EUR']);

    // A currency the user picked for the row is theirs.
    final picked = inJpy.first.copyWith(currency: 'MXN', currencyMarker: null);
    expect(
      retargetCurrencyMarkerRow(
        picked,
        accountCurrency: null,
        importCurrency: 'USD',
      ).currency,
      'MXN',
    );
  });

  test('values map a currency column only when they name currencies', () {
    final words = autoMapFieldsWithConfidence(
      const ['Date', 'Amount', 'Channel'],
      sampleRows: const [
        ['2026-12-01', '-5.00', 'POS'],
        ['2026-12-02', '-6.00', 'DEB'],
      ],
    );
    expect(words.mapping.fieldToColumnIndex[ImportField.currency], isNull);
    final codes = autoMapFieldsWithConfidence(
      const ['Date', 'Amount', 'Channel'],
      sampleRows: const [
        ['2026-12-01', '-5.00', 'EUR'],
        ['2026-12-02', '-6.00', '\$'],
      ],
    );
    expect(codes.mapping.fieldToColumnIndex[ImportField.currency], 2);
  });

  test('without any currency choice, a row stating none needs review', () {
    final row = _amounts(['-5.00'], defaultCurrency: '').single;
    expect(row.isValid, isFalse);
    expect(row.errors, contains('missing_currency'));
    expect(
      _amounts(['-128.00 RMB'], defaultCurrency: '').single.currency,
      'CNY',
    );
  });

  test('won and yen words name their currency; the yuan sign is ambiguous', () {
    expect(_currencies(_column(['원', '円'], defaultCurrency: 'PHP')), [
      'KRW',
      'JPY',
    ]);
    expect(
      _currencies(_amounts(['-4,500원', '-1,200円'], defaultCurrency: 'PHP')),
      ['KRW', 'JPY'],
    );
    for (final yuan in ['CNY', 'TWD', 'HKD']) {
      expect(_currencies(_column(['元'], defaultCurrency: yuan)), [yuan]);
      expect(_currencies(_amounts(['-35.00元'], defaultCurrency: yuan)), [yuan]);
    }
    final usd = _amounts(['-35.00元'], defaultCurrency: 'USD').single;
    expect(usd.currency, '元');
    expect(usd.errors, contains('invalid_currency'));
    expect(usd.amountCents, 3500);
  });

  test('a Chinese currency name is not read as the bare yuan sign', () {
    expect(
      _currencies(
        _column(['美元', '日元', '港元', '欧元', '人民币', '元'], defaultCurrency: 'CNY'),
      ),
      ['USD', 'JPY', 'HKD', 'EUR', 'CNY', 'CNY'],
    );
    final rows = _amounts([
      '-50.00美元',
      '-35.00元',
      '-80.00人民币',
    ], defaultCurrency: 'CNY');
    expect(_currencies(rows), ['USD', 'CNY', 'CNY']);
    expect(rows.map((row) => row.amountCents).toList(), [5000, 3500, 8000]);
  });

  test('a spaced US dollar prefix names US dollars', () {
    final rows = _amounts([
      '-US \$5.00',
      '-U.S. \$5.00',
    ], defaultCurrency: 'CAD');
    expect(_currencies(rows), ['USD', 'USD']);
    expect(rows.first.amountCents, 500);
  });

  // A money cell of the transaction (amount, money in, money out) holds the
  // amount, its sign and currency notation. Anything else in it is notation
  // not recognized here: the row's currency is left for the user to state,
  // never taken from the import (owner decision 2026-12-22, as on Desktop).
  test(
    'unrecognized notation in a money cell is never the import currency',
    () {
      final rows = _amounts([
        '-250,00 лв',
        '-12.00 ៛',
        '-1.234,00 ₾',
      ], defaultCurrency: 'EUR');
      expect(_currencies(rows), ['ЛВ', '៛', '₾']);
      expect(_valid(rows), [false, false, false]);
      expect(
        rows.map((row) => row.errors.contains('invalid_currency')),
        everyElement(isTrue),
      );
      // Money in / money out columns are read the same way.
      final split = _parse(
        const ['Date', 'Description', 'Debit', 'Credit'],
        [
          ['2026-12-16', 'Synthetic shop', '250,00 лв', ''],
          ['2026-12-16', 'Synthetic shop', '', '1 250,00 лв'],
        ],
        defaultCurrency: 'EUR',
      );
      expect(_currencies(split), ['ЛВ', 'ЛВ']);
      expect(_valid(split), [false, false]);
    },
  );

  test('notation in the balance or another column does not flag the row', () {
    final rows = _parse(
      const ['Date', 'Description', 'Amount', 'Balance'],
      [
        ['2026-12-16', 'Synthetic shop лв', '-12.00', '1.234,56 лв'],
        ['2026-12-16', 'Synthetic shop', '-12.00', '1,234.56 CR'],
      ],
      defaultCurrency: 'EUR',
    );
    expect(_currencies(rows), ['EUR', 'EUR']);
    expect(_valid(rows), [true, true]);
  });

  // Exports from right-to-left locales and spreadsheets add invisible format
  // characters (direction marks, zero-width characters, a byte order mark)
  // and write the minus as a hyphen (U+2010, U+2011).
  test(
    'invisible format characters and hyphens in an amount are not notation',
    () {
      const values = [
        '\u200F-12.00',
        '\u200E-12.00',
        '-12.00\u200F',
        '\u2067-12.00\u2069',
        '\u200B-12.00',
        '\uFEFF-12.00',
        '\u061C-12.00',
        '\u201012.00',
        '\u201112.00',
      ];
      final rows = _amounts(values, defaultCurrency: 'EUR');
      expect(_currencies(rows), [for (final _ in values) 'EUR']);
      expect(rows.map((row) => row.amountCents), everyElement(1200));
      expect(rows.map((row) => row.type), everyElement('expense'));
      expect(_valid(rows), everyElement(isTrue));
      // In Arabic-Indic digits, as the plain form parses.
      final arabic = _amounts(['\u200F-٢٥٠٫٠٠'], defaultCurrency: 'EGP').single;
      expect(arabic.currency, 'EGP');
      expect(arabic.amountCents, 25000);
      expect(arabic.isValid, isTrue);
      // A notation beside them is still reviewed, without the invisible mark.
      expect(
        _currencies(
          _amounts([
            '\u200F-250,00 лв',
            '\u200F-12.00 XYZ',
          ], defaultCurrency: 'EUR'),
        ),
        ['ЛВ', 'XYZ'],
      );
    },
  );
}
