import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:moneko/core/utils/calendar_date.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
import 'package:moneko/features/import/domain/import_models.dart';

// With the app language on "System" the phone's locale decides how intl
// writes numbers (locale_provider.dart sets Intl.defaultLocale from it). A
// date built with DateFormat('yyyy-MM-dd') then carries the phone's own
// digits on phones set to Arabic (Egypt), Persian, Bengali, Nepali, Marathi
// or Burmese, and the server refuses it. Dates that are sent, stored or
// exported are written with the digits 0-9 on every phone.
const _phoneLocalesWithOwnDigits = ['ar_EG', 'fa', 'bn', 'ne', 'mr', 'my'];

// Patterns of dates and times that are data, not text for the user.
const _machinePatterns = [
  'yyyy-MM-dd',
  'HH:mm:ss',
  'yyyy-MM-dd HH:mm',
  'yyyyMMdd_HHmmss',
];

String _compact(String text) =>
    text.split('\n').join().split('\r').join().split(' ').join();

void main() {
  setUpAll(initializeDateFormatting);
  tearDown(() => Intl.defaultLocale = null);

  test('the phones this is about do write dates with their own digits', () {
    // Keeps the list above honest: if intl stops doing this for a locale,
    // the tests below would pass without proving anything for it.
    for (final locale in _phoneLocalesWithOwnDigits) {
      Intl.defaultLocale = locale;
      expect(
        DateFormat('yyyy-MM-dd').format(DateTime(2026, 12, 24)),
        isNot('2026-12-24'),
        reason: locale,
      );
    }
  });

  test('an imported row is sent with the digits 0-9 on every phone', () {
    for (final locale in ['en_US', ..._phoneLocalesWithOwnDigits]) {
      Intl.defaultLocale = locale;
      final prepared = prepareImportTransactions(
        [
          ImportParsedRow(
            index: 0,
            date: DateTime(2026, 12, 24),
            amountCents: 500,
            category: 'groceries',
            description: 'خبز',
            currency: 'EGP',
            type: 'expense',
            errors: const [],
          ),
        ],
        skipDuplicates: true,
        defaultCurrency: 'EGP',
      );
      expect(prepared.transactions.single['date'], '2026-12-24',
          reason: locale);
      expect(formatDateOnlyYmd(DateTime(2026, 1, 5)), '2026-01-05',
          reason: locale);
    }
  });

  test('no date or time that is data is written in the phone\'s locale', () {
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = _compact(entity.readAsStringSync());
      for (final pattern in _machinePatterns) {
        final argument = _compact(pattern);
        // DateFormat('…') with nothing after the pattern takes the phone's
        // locale. A fixed locale ('en') or formatDateOnlyYmd does not.
        for (final quote in ["'", '"']) {
          for (final ending in [')', ',)']) {
            if (source.contains('DateFormat($quote$argument$quote$ending')) {
              offenders.add('${entity.path}: DateFormat($quote$pattern$quote)');
            }
          }
        }
      }
    }
    expect(offenders, isEmpty);
  });
}
