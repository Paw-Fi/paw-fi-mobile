import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import/data/import_preparation.dart';

// The server skips a row as a stored duplicate per occurrence within one
// request. Rows it could count as the same transaction must therefore be sent
// in the same request, never split across two.
Map<String, dynamic> _tx(
  String description, {
  String date = '2026-12-16',
  double amount = 1400,
  String category = 'uncategorized',
}) => {
  'type': 'expense',
  'amount': amount,
  'category': category,
  'currency': 'KRW',
  'date': date,
  'accountId': null,
  'description': description,
};

void main() {
  test('identical rows are kept together, in first-appearance order', () {
    final grouped = groupImportTransactions([
      _tx('지하철'),
      _tx('버스'),
      _tx('지하철', category: 'transport'),
      _tx('편의점'),
      _tx('버스'),
    ]);
    expect(grouped.map((tx) => tx['description']).toList(), [
      '지하철',
      '지하철',
      '버스',
      '버스',
      '편의점',
    ]);
  });

  test('a batch ends before identical rows that would straddle it', () {
    final rows = [
      for (var i = 0; i < 48; i++) _tx('shop $i', amount: 100.0 + i),
      _tx('지하철'),
      _tx('지하철'),
      _tx('지하철'),
      _tx('편의점'),
    ];
    expect(importBatchEnd(rows, 0, 50), 48);
    expect(importBatchEnd(rows, 48, 50), 52);
    expect(importBatchEnd(rows, 0, 60), 52);
    // A group larger than a batch cannot be kept whole.
    final crowd = [for (var i = 0; i < 60; i++) _tx('지하철')];
    expect(importBatchEnd(crowd, 0, 50), 50);
  });

  // The server compares descriptions lowercased, with only the letters and
  // digits of every script (shared/import-dedupe.ts).
  test('rows the server reads as the same description share a request', () {
    final rows = [
      _tx('Uber *Trip', amount: 12.5),
      for (var i = 0; i < 58; i++) _tx('shop $i', amount: 100.0 + i),
      _tx('UBER TRIP', amount: 12.5),
      _tx('편의점'),
    ];
    final grouped = groupImportTransactions(rows);
    expect(grouped.take(2).map((tx) => tx['description']), [
      'Uber *Trip',
      'UBER TRIP',
    ]);
    expect(importBatchEnd(grouped, 0, 50), 50);
    expect(
      groupImportTransactions([
        _tx('ÉCOLE'),
        _tx('x'),
        _tx('école'),
      ]).map((tx) => tx['description']),
      ['ÉCOLE', 'école', 'x'],
    );
  });
}
