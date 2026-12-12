// Synthetic benchmark of the local transaction store.
//
//   flutter test benchmark/local_transactions_benchmark.dart
//   flutter test benchmark/local_transactions_benchmark.dart \
//     --dart-define=BENCH_ROWS=100,1000,10000,50000,100000 \
//     --dart-define=BENCH_ITERATIONS=30
//
// Every operation is run BENCH_ITERATIONS times after one warm-up run and
// reported as p50 / p95 / p99 with the fastest and slowest run. With 30
// samples p99 is the slowest run; raise the iteration count for a finer tail.
//
// It drives the real MonekoDatabase against an on-disk SQLite file, on the
// host machine's Dart VM. A phone is slower and has slower storage, so read
// the numbers as relative: how each operation scales with history, and how a
// change compares with the commit before it. They are not device timings.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:sqlite3/sqlite3.dart';

const _rowsArgument = String.fromEnvironment(
  'BENCH_ROWS',
  defaultValue: '100,1000,10000,50000',
);
const _iterations = int.fromEnvironment('BENCH_ITERATIONS', defaultValue: 30);
const _userId = 'bench-user';

ExpenseEntry _entry(int index, DateTime newest) {
  final created = newest.subtract(Duration(minutes: index * 63));
  final isIncome = index % 15 == 0;
  return ExpenseEntry(
    id:
        '${index.toRadixString(16).padLeft(8, '0')}-0000-4000-8000-'
        '${(index * 7919).toRadixString(16).padLeft(12, '0')}',
    userId: _userId,
    date: DateTime(created.year, created.month, created.day),
    amountCents: 100 + (index * 37) % 50000,
    currency: switch (index % 10) {
      0 => 'USD',
      1 => 'SGD',
      _ => 'EUR',
    },
    category: 'category_${index % 20}',
    createdAt: created,
    updatedAt: created,
    rawText: 'Purchase at merchant number ${index % 900} with a description',
    merchant: 'Merchant ${index % 900}',
    merchantId: 'm-${index % 900}',
    merchantDomain: 'merchant${index % 900}.example',
    breakdown: index % 5 == 0 ? const ['item a 1.00', 'item b 2.00'] : null,
    walletId: 'wallet-${index % 4}',
    accountName: 'Wallet ${index % 4}',
    type: isIncome ? 'income' : 'expense',
    analyticsSpendingMultiplier: isIncome ? 0 : 1,
    analyticsCountsTowardIncome: isIncome,
  );
}

double _milliseconds(Stopwatch watch) => watch.elapsedMicroseconds / 1000;

/// Nearest-rank percentile of sorted [samples].
double _percentile(List<double> samples, double fraction) {
  final rank = (fraction * samples.length).ceil().clamp(1, samples.length);
  return samples[rank - 1];
}

Future<String> _distribution(Future<void> Function() run) async {
  await run();
  final samples = <double>[];
  for (var index = 0; index < _iterations; index++) {
    final watch = Stopwatch()..start();
    await run();
    samples.add(_milliseconds(watch));
  }
  samples.sort();
  String ms(double value) => value.toStringAsFixed(2).padLeft(9);
  return 'p50${ms(_percentile(samples, 0.50))}  '
      'p95${ms(_percentile(samples, 0.95))}  '
      'p99${ms(_percentile(samples, 0.99))}  '
      'min${ms(samples.first)}  max${ms(samples.last)}  ms'
      '  (n=${samples.length})';
}

void main() {
  final sizes = _rowsArgument
      .split(',')
      .map((value) => int.parse(value.trim()))
      .toList(growable: false);

  for (final size in sizes) {
    test('local transaction store with $size rows', () async {
      final directory = Directory.systemTemp.createTempSync('moneko_bench_');
      final database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.open('${directory.path}/bench.sqlite'),
      );
      addTearDown(() async {
        await database.close();
        directory.deleteSync(recursive: true);
      });
      var notifications = 0;
      final subscription = database.transactionChanges.listen((_) {
        notifications++;
      });
      addTearDown(subscription.cancel);

      final newest = DateTime.utc(2026, 12, 10, 12);
      final entries = List.generate(size, (index) => _entry(index, newest));
      final pages = <List<ExpenseEntry>>[
        for (var start = 0; start < size; start += 500)
          entries.sublist(start, start + 500 > size ? size : start + 500),
      ];

      final results = <String, String>{};

      var slowestPage = 0.0;
      final initial = Stopwatch()..start();
      for (final page in pages) {
        final watch = Stopwatch()..start();
        await database.upsertTransactions(page);
        final elapsed = _milliseconds(watch);
        if (elapsed > slowestPage) slowestPage = elapsed;
      }
      // Written once per database, so this one is a single run.
      results['initial sync write, ${pages.length} pages'] =
          '${_milliseconds(initial).toStringAsFixed(2)} ms once '
          '(slowest page ${slowestPage.toStringAsFixed(1)} ms)';

      final firstPage = pages.first;
      await Future<void>.delayed(Duration.zero);
      notifications = 0;
      results['re-write one unchanged page (${firstPage.length} rows)'] =
          await _distribution(() => database.upsertTransactions(firstPage));
      await Future<void>.delayed(Duration.zero);
      results['change notifications for those unchanged writes'] =
          '$notifications';

      results['re-write every row unchanged'] = await _distribution(
        () => database.upsertTransactions(entries),
      );

      const allTime = LocalTransactionsFeedQuery(
        userId: _userId,
        householdId: null,
      );
      final month = LocalTransactionsFeedQuery(
        userId: _userId,
        householdId: null,
        startDate: DateTime(2026, 11),
        endDate: DateTime(2026, 11, 30),
        intervalGranularity: 'daily',
      );
      results['first feed page (60 rows)'] = await _distribution(
        () => database.getTransactionsFeedPage(allTime),
      );
      results['summary, one month'] = await _distribution(
        () => database.getTransactionsFeedSummary(month),
      );
      results['summary, all time'] = await _distribution(
        () => database.getTransactionsFeedSummary(allTime),
      );
      results['search, all time, first page'] = await _distribution(
        () => database.getTransactionsFeedPage(
          const LocalTransactionsFeedQuery(
            userId: _userId,
            householdId: null,
            searchQuery: 'number 42',
          ),
        ),
      );
      results['search with no match, all time'] = await _distribution(
        () => database.getTransactionsFeedPage(
          const LocalTransactionsFeedQuery(
            userId: _userId,
            householdId: null,
            searchQuery: 'zzz-nothing',
          ),
        ),
      );
      results['read every row into memory'] = await _distribution(
        () => database.getTransactionsFeedItems(
          allTime.copyWith(pageSize: 500),
        ),
      );
      // What a wallet page of a locally verified Space reads instead: the
      // same rows, carrying only the ledger fields.
      results['wallet ledger read, every row'] = await _distribution(
        () => database.getTransactionsLedgerItems(allTime),
      );
      results['read newest 5000 rows into memory'] = await _distribution(
        () => database.getRecentTransactions(
          userId: _userId,
          householdId: null,
          limit: 5000,
        ),
      );

      final buffer = StringBuffer('\n== $size rows ==\n');
      results.forEach((label, value) {
        buffer.writeln('${label.padRight(48)} $value');
      });
      // ignore: avoid_print
      print(buffer);
    }, timeout: const Timeout(Duration(minutes: 30)));
  }
}
