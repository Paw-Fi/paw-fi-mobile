import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

/// The local feed summary must return exactly what it returned before it was
/// rewritten as one grouped read. The expected values were recorded from the
/// previous eight-statement implementation over the same seeded rows:
///
///   flutter test test/core/local_data/local_feed_summary_parity_test.dart \
///     --dart-define=RECORD_SUMMARY_GOLDEN=true
const _record = bool.fromEnvironment('RECORD_SUMMARY_GOLDEN');
const _goldenPath = 'test/fixtures/local_feed_summary_golden.json';
const _user = 'user-1';
const _space = 'space-1';

List<ExpenseEntry> _rows() {
  final random = Random(20261211);
  T pick<T>(List<T> values) => values[random.nextInt(values.length)];
  final rows = <ExpenseEntry>[];
  for (var index = 0; index < 600; index++) {
    final date = DateTime(2024, 11, 1).add(Duration(days: random.nextInt(770)));
    final type = pick<String?>([
      'expense',
      'expense',
      'income',
      'Income',
      null,
    ]);
    final explicit = random.nextInt(4) != 0;
    final isIncome = type?.toLowerCase() == 'income';
    final isFinal = random.nextInt(12) != 0;
    final refund = !isIncome && random.nextInt(15) == 0;
    final transfer = random.nextInt(25) == 0;
    rows.add(
      ExpenseEntry(
        id: transfer
            ? 'transfer:${index.toRadixString(16).padLeft(8, '0')}-0000-4000-8000-000000000000:${pick(['in', 'out'])}'
            : 'row-${index.toString().padLeft(4, '0')}',
        userId: pick([_user, _user, 'member-2']),
        householdId: random.nextInt(4) == 0 ? _space : null,
        date: date,
        createdAt: date.toUtc().add(Duration(minutes: index)),
        updatedAt: date.toUtc().add(Duration(minutes: index)),
        amountCents: pick([0, 99, 1250, 4999, 120000, 7]) + random.nextInt(900),
        currency: pick(['EUR', 'EUR', 'USD', 'usd', 'SGD']),
        category: pick<String?>([
          'food',
          'Food',
          ' travel ',
          'travel',
          'rent',
          '',
          '   ',
          null,
          'salary',
        ]),
        rawText: pick(['Lunch at cafe', 'Train ticket', 'Monthly rent', null]),
        merchant: pick(['Cafe Uno', 'Rail Co', null]),
        walletId: pick<String?>(['wallet-1', 'wallet-2', null, '']),
        bankAccountId: pick<String?>([null, null, 'wallet-1']),
        accountName: pick<String?>(['Cash', 'Bank', null]),
        type: transfer ? pick(['income', 'expense']) : type,
        analyticsIsFinal: isFinal,
        analyticsSpendingMultiplier: transfer
            ? 0
            : explicit
            ? (!isFinal || isIncome ? 0 : (refund ? -1 : 1))
            : null,
        analyticsCountsTowardIncome: transfer
            ? false
            : explicit
            ? (isFinal && isIncome)
            : null,
        isRecurring: !transfer && random.nextInt(30) == 0,
      ),
    );
  }
  return rows;
}

final _queries = <String, LocalTransactionsFeedQuery>{
  'all time, yearly': const LocalTransactionsFeedQuery(
    userId: _user,
    householdId: null,
  ),
  'all time, monthly': const LocalTransactionsFeedQuery(
    userId: _user,
    householdId: null,
    intervalGranularity: 'monthly',
  ),
  'one month, daily': LocalTransactionsFeedQuery(
    userId: _user,
    householdId: null,
    startDate: DateTime(2026, 3),
    endDate: DateTime(2026, 3, 31),
    intervalGranularity: 'daily',
  ),
  'quarter, weekly': LocalTransactionsFeedQuery(
    userId: _user,
    householdId: null,
    startDate: DateTime(2025, 12, 15),
    endDate: DateTime(2026, 3, 14),
    intervalGranularity: 'weekly',
  ),
  'one currency': const LocalTransactionsFeedQuery(
    userId: _user,
    householdId: null,
    currency: 'USD',
    currencies: ['USD'],
  ),
  'two currencies': const LocalTransactionsFeedQuery(
    userId: _user,
    householdId: null,
    currencies: ['EUR', 'SGD'],
    intervalGranularity: 'monthly',
  ),
  'category': const LocalTransactionsFeedQuery(
    userId: _user,
    householdId: null,
    category: 'food',
  ),
  'categories': const LocalTransactionsFeedQuery(
    userId: _user,
    householdId: null,
    categories: ['travel', 'rent'],
    intervalGranularity: 'monthly',
  ),
  'expenses only': const LocalTransactionsFeedQuery(
    userId: _user,
    householdId: null,
    type: 'expense',
  ),
  'income only': const LocalTransactionsFeedQuery(
    userId: _user,
    householdId: null,
    type: 'income',
  ),
  'search': const LocalTransactionsFeedQuery(
    userId: _user,
    householdId: null,
    searchQuery: 'cafe',
  ),
  'wallet': const LocalTransactionsFeedQuery(
    userId: _user,
    householdId: null,
    accountId: 'wallet-1',
  ),
  'wallet with unassigned': const LocalTransactionsFeedQuery(
    userId: _user,
    householdId: null,
    accountId: 'wallet-1',
    includeUnassignedAccount: true,
  ),
  'shared space': const LocalTransactionsFeedQuery(
    userId: _user,
    householdId: _space,
    intervalGranularity: 'monthly',
  ),
  'empty range': LocalTransactionsFeedQuery(
    userId: _user,
    householdId: null,
    startDate: DateTime(2020),
    endDate: DateTime(2020, 1, 31),
  ),
};

String _day(DateTime value) => value.toIso8601String().substring(0, 10);

Map<String, Object?> _json(LocalTransactionsFeedSummary summary) => {
  'transactionCount': summary.transactionCount,
  'expenseTotalCents': summary.expenseTotalCents,
  'incomeTotalCents': summary.incomeTotalCents,
  'hasMultipleCurrencies': summary.hasMultipleCurrencies,
  'categorySummaries': [
    for (final row in summary.categorySummaries)
      [row.category, row.amountCents, row.transactionCount],
  ],
  'yearlyPeriodTotalsCents': {
    for (final entry in summary.yearlyPeriodTotalsCents.entries)
      _day(entry.key): entry.value,
  },
  'periodTotalsCents': {
    for (final entry in summary.periodTotalsCents.entries)
      _day(entry.key): entry.value,
  },
  'currencyCategorySummaries': [
    for (final row in summary.currencyCategorySummaries)
      [row.category, row.currency, row.amountCents, row.transactionCount],
  ],
  'currencyYearlyPeriodTotals': [
    for (final row in summary.currencyYearlyPeriodTotals)
      [_day(row.bucketStart), row.currency, row.amountCents],
  ],
  'currencyPeriodTotals': [
    for (final row in summary.currencyPeriodTotals)
      [_day(row.bucketStart), row.currency, row.amountCents],
  ],
  'currencyTypeTotals': [
    for (final row in summary.currencyTypeTotals)
      [
        row.currency,
        row.expenseTotalCents,
        row.incomeTotalCents,
        row.transactionCount,
      ],
  ],
};

void main() {
  test('the summary matches the recorded results for every query', () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final rows = _rows();
    await database.upsertTransactions(rows);
    // Pending rows are part of what the user sees and are summarised too.
    await database.writeOptimisticTransaction(
      entry: rows.first.copyWith(id: 'optimistic_pending', amountCents: 4242),
      clientMutationId: 'mobile:optimistic_pending',
      operation: 'create',
      payload: const {},
    );
    await database.writeOptimisticTransactionDelete(
      entries: [rows.firstWhere((row) => row.id == 'row-0010')],
      clientMutationId: 'mobile:delete_pending',
      payload: const {},
    );

    final actual = <String, Object?>{
      for (final query in _queries.entries)
        query.key: _json(
          await database.getTransactionsFeedSummary(query.value),
        ),
    };
    final file = File(_goldenPath);
    if (_record) {
      file.writeAsStringSync(
        '${const JsonEncoder.withIndent(' ').convert(actual)}\n',
      );
    }
    final expected =
        jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    for (final name in _queries.keys) {
      expect(
        jsonDecode(jsonEncode(actual[name])),
        expected[name],
        reason: name,
      );
    }
    expect(expected.keys.toSet(), _queries.keys.toSet());
  });
}
