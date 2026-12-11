import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

/// A verified Space is read from the device instead of the server, so the two
/// must agree. The fixture was produced by the production SQL running in real
/// PostgreSQL (moneko-web: tests/support/write-mobile-feed-parity-fixture.mjs):
/// `rows` is what get_mobile_delta_v7 delivers to a device, and each case holds
/// what get_user_transactions_summary_v2 and get_user_transactions_page_v6
/// return for one query. This test stores the rows in SQLite and must
/// reproduce every case from them.
void main() {
  final fixture =
      jsonDecode(
            File('test/fixtures/feed_server_parity.json').readAsStringSync(),
          )
          as Map<String, dynamic>;
  final userId = fixture['userId'] as String;
  final sharedSpaceId = fixture['sharedSpaceId'] as String;
  final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();

  late MonekoDatabase database;
  late LocalFirstTransactionsFeedService service;
  final server = SupabaseTransactionsFeedService(
    SupabaseClient('http://localhost', 'unused'),
  );

  setUpAll(() async {
    database = MonekoDatabase.inMemory();
    await database.upsertTransactions([
      for (final row in (fixture['rows'] as List).cast<Map<String, dynamic>>())
        ExpenseEntry.fromJson(row),
    ]);
    for (final householdId in [null, sharedSpaceId]) {
      for (final kind in LocalSyncScopeKind.values) {
        database.markSyncScope(
          userId: userId,
          scopeKey: localScopeKey(userId: userId, householdId: householdId),
          kind: kind,
          isComplete: true,
        );
      }
    }
    service = LocalFirstTransactionsFeedService(
      database: database,
      // Any request to the server fails the test.
      remote: _NoServer(),
    );
  });

  tearDownAll(() => database.close());

  DateTime? date(Object? value) =>
      value == null ? null : DateTime.parse(value as String);

  TransactionsFeedQuery queryOf(Map<String, dynamic> q) =>
      TransactionsFeedQuery(
        userId: userId,
        householdId: q['householdId'] as String?,
        selectedCurrency: q['currency'] as String?,
        selectedCurrencies: (q['currencies'] as List?)?.cast<String>(),
        selectedCategory: q['category'] as String?,
        selectedAccountId: q['accountId'] as String?,
        selectedCategories: (q['categories'] as List?)?.cast<String>(),
        includeUnassignedAccount: q['includeUnassignedAccount'] == true,
        selectedType: q['type'] as String? ?? 'all',
        searchQuery: q['search'] as String? ?? '',
        startDate: date(q['startDate']),
        endDate: date(q['endDate']),
        pageSize: 200,
        summaryIntervalGranularity: q['granularity'] as String?,
      );

  Map<String, Object?> comparable(TransactionsFeedSummary summary) {
    int cents(double amount) => (amount * 100).round();
    String day(DateTime value) => value.toIso8601String().substring(0, 10);
    List<List<Object?>> sorted(Iterable<List<Object?>> rows) =>
        rows.toList()..sort((a, b) => a.join('|').compareTo(b.join('|')));
    return {
      'transactionCount': summary.transactionCount,
      'expenseTotal': cents(summary.expenseTotal),
      'incomeTotal': cents(summary.incomeTotal),
      'hasMultipleCurrencies': summary.hasMultipleCurrencies,
      'categories': sorted([
        for (final row in summary.categorySummaries)
          [row.category, cents(row.amount), row.transactionCount],
      ]),
      'yearly': {
        for (final entry in summary.yearlyPeriodTotals.entries)
          day(entry.key): cents(entry.value),
      },
      'periods': {
        for (final entry in summary.periodTotals.entries)
          day(entry.key): cents(entry.value),
      },
      'currencyCategories': sorted([
        for (final row in summary.currencyCategorySummaries)
          [row.category, row.currency, cents(row.amount), row.transactionCount],
      ]),
      'currencyYearly': sorted([
        for (final row in summary.currencyYearlyPeriodTotals)
          [day(row.bucketStart), row.currency, cents(row.amount)],
      ]),
      'currencyPeriods': sorted([
        for (final row in summary.currencyPeriodTotals)
          [day(row.bucketStart), row.currency, cents(row.amount)],
      ]),
      'currencyTypes': sorted([
        for (final row in summary.currencyTypeTotals)
          [
            row.currency,
            cents(row.expenseTotal),
            cents(row.incomeTotal),
            row.transactionCount,
          ],
      ]),
    };
  }

  for (final recorded in cases) {
    final name = recorded['name'] as String;
    final query = queryOf(recorded['query'] as Map<String, dynamic>);

    test('$name: the device lists the transactions the server lists', () async {
      final local = await service.fetchAllPages(query);
      // The device also lists a Space's transfers, which reach it through
      // their own change stream; the server page lists them for a wallet only.
      final showsTransfers = query.selectedAccountId != null;
      expect([
        for (final entry in local)
          if (showsTransfers || !entry.id.startsWith('transfer:')) entry.id,
      ], (recorded['ids'] as List).cast<String>());
    });

    test('$name: the device summary equals the server summary', () async {
      final local = await service.fetchSummary(query);
      final expected = server.summaryFromPayload(
        recorded['summary'] as Map<String, dynamic>,
      );
      expect(comparable(local), comparable(expected));
    });
  }
}

class _NoServer extends TransactionsFeedService {
  @override
  Future<TransactionsFeedPageResult> fetchPage(
    TransactionsFeedQuery query, {
    TransactionsFeedCursor? cursor,
  }) => throw StateError('a verified Space must not ask the server');

  @override
  Future<TransactionsFeedSummary> fetchSummary(TransactionsFeedQuery query) =>
      throw StateError('a verified Space must not ask the server');
}
