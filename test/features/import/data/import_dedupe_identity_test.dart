import 'package:flutter_test/flutter_test.dart';

import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/import/data/import_dedupe.dart';
import 'package:moneko/features/import/domain/import_models.dart';

// The duplicate identity decides which rows a file import skips: the
// background worker (server/file_import/worker.dart) always skips them and the
// editable wizard skips them by default. Two different purchases must never
// share an identity, whatever script their text uses or whichever column
// (description or payee) names them.
ImportParsedRow _row(
  int index, {
  String? description,
  String? merchant,
  int cents = 450000,
  String currency = 'KRW',
}) => ImportParsedRow(
  index: index,
  date: DateTime(2026, 12, 16),
  amountCents: cents,
  currency: currency,
  category: 'uncategorized',
  description: description,
  merchant: merchant,
  type: 'expense',
  errors: const [],
);

ExpenseEntry _existing(
  String id, {
  String? rawText,
  String? merchant,
  int cents = 450000,
  String currency = 'KRW',
}) => ExpenseEntry(
  id: id,
  date: DateTime(2026, 12, 16),
  amountCents: cents,
  currency: currency,
  category: 'uncategorized',
  createdAt: DateTime(2026, 12, 16),
  type: 'expense',
  rawText: rawText,
  merchant: merchant,
);

List<bool> _flags(List<ImportParsedRow> rows) =>
    rows.map((row) => row.isDuplicate).toList();

void main() {
  test('rows named in non-Latin scripts keep their own identity', () {
    final rows = markDuplicates([
      _row(0, description: '스타벅스'),
      _row(1, description: '이마트'),
      _row(2, description: '星巴克', currency: 'USD', cents: 3500),
      _row(3, description: '全家便利店', currency: 'USD', cents: 3500),
      _row(4, description: 'Пятёрочка', currency: 'EUR', cents: 990),
      _row(5, description: 'Магнит', currency: 'EUR', cents: 990),
      _row(6, description: 'เซเว่น อีเลฟเว่น', currency: 'USD', cents: 120),
      _row(7, description: 'ท็อปส์', currency: 'USD', cents: 120),
    ], const []);
    expect(_flags(rows), everyElement(isFalse));
  });

  test('rows named only by a payee column keep their own identity', () {
    final rows = markDuplicates([
      _row(0, merchant: 'Starbucks', currency: 'USD', cents: 500),
      _row(1, merchant: 'Subway', currency: 'USD', cents: 500),
    ], const []);
    expect(_flags(rows), [false, false]);
  });

  test(
    'an existing row with another non-Latin or payee name is no duplicate',
    () {
      final rows = markDuplicates(
        [
          _row(0, description: '스타벅스'),
          _row(1, merchant: 'Subway', currency: 'USD', cents: 500),
        ],
        [
          _existing('a', rawText: '편의점'),
          _existing('b', merchant: 'Starbucks', currency: 'USD', cents: 500),
        ],
      );
      expect(_flags(rows), [false, false]);
    },
  );

  test('the same purchase is still recognised across scripts and payees', () {
    final rows = markDuplicates(
      [
        _row(0, description: '스타벅스 강남점'),
        _row(1, description: '  STARBUCKS #12 ', currency: 'USD', cents: 500),
        _row(2, merchant: 'Subway', currency: 'USD', cents: 700),
        _row(3, description: 'Café Müller', currency: 'EUR', cents: 450),
      ],
      [
        _existing('a', rawText: '스타벅스  강남점!'),
        _existing('b', rawText: 'starbucks 12', currency: 'USD', cents: 500),
        _existing('c', merchant: 'SUBWAY', currency: 'USD', cents: 700),
        _existing('d', rawText: 'café müller', currency: 'EUR', cents: 450),
      ],
    );
    expect(_flags(rows), everyElement(isTrue));
    expect(
      rows.map((row) => row.duplicateReason),
      everyElement(DuplicateReason.inDb),
    );
  });

  // Identical rows within one file are separate transactions (two rides on
  // the same day). Only rows already stored are skipped, once per stored row.
  test('identical rows in one file are never duplicates of each other', () {
    final rides = markDuplicates([
      _row(0, description: '지하철', cents: 140000),
      _row(1, description: '지하철', cents: 140000),
      _row(2, merchant: 'Subway', currency: 'USD', cents: 500),
      _row(3, merchant: 'Subway', currency: 'USD', cents: 500),
    ], const []);
    expect(_flags(rides), [false, false, false, false]);
  });

  test('stored rows are skipped per occurrence', () {
    final rows = markDuplicates(
      [
        _row(0, description: '지하철', cents: 140000),
        _row(1, description: '지하철', cents: 140000),
        _row(2, description: '버스', cents: 140000),
        _row(3, description: '버스', cents: 140000),
        _row(4, description: '버스', cents: 140000),
      ],
      [
        _existing('a', rawText: '지하철', cents: 140000),
        _existing('b', rawText: '버스', cents: 140000),
        _existing('c', rawText: '버스', cents: 140000),
      ],
    );
    expect(_flags(rows), [true, false, true, true, false]);
    expect(
      rows.where((row) => row.isDuplicate).map((row) => row.duplicateReason),
      everyElement(DuplicateReason.inDb),
    );
  });

  // A transaction this device wrote can be known twice: as its pending
  // optimistic row and as the synced server row. It is one stored row.
  test('a pending and a synced copy of one transaction count once', () {
    ExpenseEntry copy(String id, {String? mutation, String? key}) =>
        ExpenseEntry(
          id: id,
          date: DateTime(2026, 12, 16),
          amountCents: 140000,
          currency: 'KRW',
          category: 'uncategorized',
          createdAt: DateTime(2026, 12, 16),
          type: 'expense',
          rawText: '지하철',
          clientMutationId: mutation,
          idempotencyKey: key,
        );
    final rows = markDuplicates(
      [
        _row(0, description: '지하철', cents: 140000),
        _row(1, description: '지하철', cents: 140000),
      ],
      [
        copy('local-1', mutation: 'm-1', key: 'k-1'),
        copy('server-1', mutation: 'm-1'),
      ],
    );
    expect(_flags(rows), [true, false]);
    final byKey = markDuplicates(
      [
        _row(0, description: '지하철', cents: 140000),
        _row(1, description: '지하철', cents: 140000),
      ],
      [
        copy('local-2', key: 'k-2'),
        copy('server-2', key: 'k-2'),
        copy('server-2'),
      ],
    );
    expect(_flags(byKey), [true, false]);
  });

  // A transaction only this device holds (not yet on the server) syncs by
  // itself; the matching file row is not sent, once per such transaction.
  test(
    'rows matching transactions only pending on this device are not sent',
    () {
      ExpenseEntry ride(String id, {String? mutation}) => ExpenseEntry(
        id: id,
        date: DateTime(2026, 12, 16),
        amountCents: 140000,
        currency: 'KRW',
        category: 'uncategorized',
        createdAt: DateTime(2026, 12, 16),
        type: 'expense',
        rawText: '지하철',
        clientMutationId: mutation,
      );
      final rows = [
        for (var i = 0; i < 4; i++) _row(i, description: '지하철', cents: 140000),
        _row(4, description: '버스', cents: 140000),
      ];
      final sent = withoutPendingMatches(
        rows,
        pending: [
          ride('local-1', mutation: 'm-1'),
          ride('local-2', mutation: 'm-2'),
          // Pending here, but its synced copy is known: the server has it.
          ride('local-3', mutation: 'm-3'),
        ],
        synced: [
          ride('server-3', mutation: 'm-3'),
          ride('server-9'),
        ],
      );
      expect(sent.map((row) => row.index), [2, 3, 4]);
      expect(
        withoutPendingMatches(rows, pending: const [], synced: const []),
        hasLength(5),
      );
    },
  );
}
