// Synthetic benchmark of the local transaction store.
//
//   flutter test benchmark/local_transactions_benchmark.dart
//   flutter test benchmark/local_transactions_benchmark.dart \
//     --dart-define=BENCH_ROWS=100,1000,10000,50000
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

Future<double> _median(Future<void> Function() run, {int repeats = 5}) async {
  await run();
  final samples = <double>[];
  for (var index = 0; index < repeats; index++) {
    final watch = Stopwatch()..start();
    await run();
    samples.add(_milliseconds(watch));
  }
  samples.sort();
  return samples[repeats ~/ 2];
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
      void record(String label, double value, [String note = '']) {
        results[label] = '${value.toStringAsFixed(2)} ms$note';
      }

      var slowestPage = 0.0;
      final initial = Stopwatch()..start();
      for (final page in pages) {
        final watch = Stopwatch()..start();
        await database.upsertTransactions(page);
        final elapsed = _milliseconds(watch);
        if (elapsed > slowestPage) slowestPage = elapsed;
      }
      record(
        'initial sync write, ${pages.length} pages',
        _milliseconds(initial),
        ' (slowest page ${slowestPage.toStringAsFixed(1)} ms)',
      );

      final firstPage = pages.first;
      await Future<void>.delayed(Duration.zero);
      notifications = 0;
      record(
        're-write one unchanged page (${firstPage.length} rows)',
        await _median(() => database.upsertTransactions(firstPage)),
      );
      await Future<void>.delayed(Duration.zero);
      results['change notifications for 6 unchanged writes'] = '$notifications';

      record(
        're-write every row unchanged',
        await _median(() => database.upsertTransactions(entries), repeats: 3),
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
      record(
        'first feed page (60 rows)',
        await _median(() => database.getTransactionsFeedPage(allTime)),
      );
      record(
        'summary, one month',
        await _median(() => database.getTransactionsFeedSummary(month)),
      );
      record(
        'summary, all time',
        await _median(() => database.getTransactionsFeedSummary(allTime)),
      );
      record(
        'read every row into memory',
        await _median(
          () => database.getTransactionsFeedItems(
            allTime.copyWith(pageSize: 500),
          ),
          repeats: 3,
        ),
      );
      record(
        'read newest 5000 rows into memory',
        await _median(
          () => database.getRecentTransactions(
            userId: _userId,
            householdId: null,
            limit: 5000,
          ),
          repeats: 3,
        ),
      );

      final buffer = StringBuffer('\n== $size rows ==\n');
      results.forEach((label, value) {
        buffer.writeln('${label.padRight(50)} $value');
      });
      // ignore: avoid_print
      print(buffer);
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}
