import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
import 'package:moneko/features/import/domain/import_models.dart';

// The server skips a row as a stored duplicate per occurrence within one
// request: identical rows in one file are all imported, and only rows stored
// before are skipped. Rows it could count as the same transaction must
// therefore be sent in the same request, never split across two: the second
// request would count the first one's rows as stored and skip its copies.
//
// The server's key normalizes the description and category text in the
// database, and how depends on the database locale. So the grouping never
// reads that text: rows of one type, date, amount, currency and wallet are
// kept together whatever their description.
Map<String, dynamic> _tx(
  String description, {
  String date = '2026-12-16',
  double amount = 1400,
  String category = 'uncategorized',
  String currency = 'KRW',
  String type = 'expense',
  String? accountId,
}) => {
  'type': type,
  'amount': amount,
  'category': category,
  'currency': currency,
  'date': date,
  'accountId': accountId,
  'description': description,
};

List<Map<String, dynamic>> _fillers(int count) => [
  for (var i = 0; i < count; i++) _tx('shop $i', amount: 100.0 + i),
];

/// The requests [transactions] are sent in, as the import wizard sends them.
List<List<Map<String, dynamic>>> _requests(
  List<Map<String, dynamic>> transactions, {
  int batchSize = 250,
  int limit = maxImportRequestSize,
}) {
  final requests = <List<Map<String, dynamic>>>[];
  for (var offset = 0, end = 0; offset < transactions.length; offset = end) {
    end = importBatchEnd(transactions, offset, batchSize, limit: limit);
    requests.add(transactions.sublist(offset, end));
  }
  return requests;
}

int _requestOf(List<List<Map<String, dynamic>>> requests, String description) =>
    requests.indexWhere(
      (request) => request.any((tx) => tx['description'] == description),
    );

void main() {
  test('rows that could be the same transaction are kept together, in '
      'first-appearance order', () {
    final grouped = groupImportTransactions([
      _tx('지하철'),
      _tx('버스', amount: 1250),
      _tx('지하철', category: 'transport'),
      _tx('편의점', amount: 3200),
      _tx('버스', amount: 1250),
      _tx('편의점 GS25', amount: 3200),
    ]);
    expect(grouped.map((tx) => tx['description']).toList(), [
      '지하철',
      '지하철',
      '버스',
      '버스',
      '편의점',
      '편의점 GS25',
    ]);
  });

  test(
    'rows differing in type, date, amount, currency or wallet are separate',
    () {
      final rows = [
        _tx('a'),
        _tx('b', type: 'income'),
        _tx('c', date: '2026-12-17'),
        _tx('d', amount: 1401),
        _tx('e', currency: 'JPY'),
        _tx('f', accountId: 'wallet-1'),
        _tx('g'),
      ];
      expect(
        groupImportTransactions(rows).map((tx) => tx['description']).toList(),
        ['a', 'g', 'b', 'c', 'd', 'e', 'f'],
      );
    },
  );

  // The database key keeps the first 80 characters of the description as its
  // locale normalizes it. A database that keeps combining marks (Production
  // keeps spacing vowel signs; the Local database keeps every mark) counts
  // them in those 80, so two statement lines that differ only further on are
  // the same transaction to it, while a letters-only reading of the text
  // still sees the different endings.
  test('rows the database reads as one description share a request, in every '
      'script', () {
    final prefixes = <String, String>{
      // Consonant + spacing vowel sign.
      'Devanagari': '\u0915\u093F' * 40,
      'Bengali': '\u0995\u09BF' * 40,
      // Consonant + tone mark.
      'Thai': '\u0E23\u0E49' * 40,
      // Letter + harakat.
      'Arabic': '\u0628\u064E' * 40,
      // Letter + niqqud.
      'Hebrew': '\u05D1\u05BC' * 40,
      // Vietnamese typed decomposed: letter + combining dot below.
      'Vietnamese (NFD)': 'a\u0323' * 40,
      // No marks: both readings keep 80 characters.
      'Cyrillic':
          'Оплата комунальних послуг за грудень: електроенергія, газопостачання, водопостачання',
    };
    for (final MapEntry(key: script, value: prefix) in prefixes.entries) {
      final first = '$prefix 001';
      final second = '$prefix 002';
      final rows = [
        _tx(first, amount: 90),
        ..._fillers(299),
        _tx(second, amount: 90),
      ];
      final requests = _requests(groupImportTransactions(rows));
      expect(
        _requestOf(requests, first),
        _requestOf(requests, second),
        reason: script,
      );
      expect(requests.expand((request) => request).length, rows.length);
    }
  });

  test('a batch ends before identical rows that would straddle it', () {
    final rows = [
      ..._fillers(48),
      _tx('지하철'),
      _tx('지하철'),
      _tx('지하철'),
      _tx('편의점'),
    ];
    expect(importBatchEnd(rows, 0, 50), 48);
    expect(importBatchEnd(rows, 48, 50), 52);
    expect(importBatchEnd(rows, 0, 60), 52);
  });

  test('a group larger than a batch is sent whole, up to the server limit', () {
    final crowd = [for (var i = 0; i < 300; i++) _tx('지하철 $i')];
    expect(importBatchEnd(crowd, 0, 250, limit: maxImportRequestSize), 300);
    // The background worker's windows (server/file_import/worker.dart).
    expect(importBatchEnd(crowd, 0, 50, limit: maxImportRequestSize), 300);
    expect(
      _requests([
        ..._fillers(10),
        ...crowd,
        ..._fillers(3),
      ]).map((request) => request.length),
      [10, 300, 3],
    );
    // Without a higher limit, the batch size is the limit.
    expect(importBatchEnd(crowd, 0, 250), 250);
    // The server accepts at most 500 rows: a larger group cannot stay whole.
    final huge = [for (var i = 0; i < 620; i++) _tx('지하철 $i')];
    expect(_requests(huge).map((request) => request.length), [500, 120]);
  });

  test('a group that cannot stay whole is split only between rows with '
      'different descriptions', () {
    // 70 rows of one date and amount; two of them are the same purchase.
    final group = [
      for (var i = 0; i < 49; i++) _tx('편의점 $i'),
      _tx('지하철 정기권'),
      for (var i = 49; i < 68; i++) _tx('편의점 $i'),
      _tx('지하철 정기권 '),
    ];
    final grouped = groupImportTransactions(group);
    // Same description, ignoring case and surrounding space: adjacent.
    expect(
      grouped.indexWhere((tx) => tx['description'] == '지하철 정기권 ') -
          grouped.indexWhere((tx) => tx['description'] == '지하철 정기권'),
      1,
    );
    // The import worker's requests hold at most 50 rows.
    final requests = _requests(grouped, batchSize: 50, limit: 50);
    expect(requests.map((request) => request.length), [49, 21]);
    expect(_requestOf(requests, '지하철 정기권'), _requestOf(requests, '지하철 정기권 '));
    expect(
      groupImportTransactions([
        _tx('ÉCOLE'),
        _tx('x'),
        _tx('école'),
      ]).map((tx) => tx['description']),
      ['ÉCOLE', 'école', 'x'],
    );
  });

  test('a merchant longer than the server takes is kept as the note', () {
    final long = '店' * 256;
    Map<String, dynamic> sent(String merchant, {String? description}) =>
        prepareImportTransactions(
          [
            ImportParsedRow(
              index: 0,
              date: DateTime(2026, 12, 16),
              amountCents: 1250,
              type: 'expense',
              currency: 'JPY',
              category: null,
              merchant: merchant,
              description: description,
              errors: const [],
            ),
          ],
          skipDuplicates: false,
          defaultCurrency: 'JPY',
        ).transactions.single;

    expect(sent(long), containsPair('description', long));
    expect(sent(long).keys, isNot(contains('merchant')));
    // The row's own note stays.
    expect(sent(long, description: 'お茶'), containsPair('description', 'お茶'));
    expect(sent('店'), containsPair('merchant', '店'));
    expect(sent('店').keys, isNot(contains('description')));
  });
}
