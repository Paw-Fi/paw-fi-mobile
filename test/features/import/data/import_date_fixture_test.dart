import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_parser.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
import 'package:moneko/features/import/domain/import_models.dart';

const _dayFirst = ImportDateOrderHint.dayMonthYear;
const _monthFirst = ImportDateOrderHint.monthDayYear;

ImportTable _table(List<String> dates) => ImportTable(
  headers: const ['Date', 'Amount'],
  rows: [
    for (final date in dates) [date, '-12.00'],
  ],
);

String? _day(DateTime? date) => date?.toIso8601String().substring(0, 10);

String? _read(
  List<String> dates, {
  ImportDateOrderHint? dateOrder,
  String zone = 'UTC',
}) => _day(
  // A row of only "TOTAL" is left out as a footer.
  parseImportTableRows(
    _table(dates),
    autoMapFields(const ['Date', 'Amount']),
    defaultCurrency: 'EUR',
    answers: (dateOrder: dateOrder, type: null),
    userTime: (instant) => toEffectiveWallTime(
      utcOrLocalInstant: instant,
      preferredTimezone: zone,
    ),
  ).firstOrNull?.date,
);

// The same table is read by Desktop (moneko-desktop src/features/import/api/
// import-date-fixture.test.ts): both apps read every text alike.
void main() {
  final fixture =
      jsonDecode(
            File(
              'test/features/import/data/import_date_fixture.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  List<(String, Map<String, String?>)> groups(String name) => [
    for (final group in fixture[name]['groups'] as List)
      (group['note'] as String, (group['texts'] as Map).cast()),
  ];

  group('shared import date fixture', () {
    for (final (note, texts) in groups('asks')) {
      test('asks for the order: $note', () {
        for (final MapEntry(key: text, value: shown) in texts.entries) {
          final question = ambiguousImportDate([
            [text],
          ], 0);
          expect(question, shown, reason: text);
          // The two days the question offers.
          expect(
            [
              for (final order in [_dayFirst, _monthFirst])
                _day(parseDateValue(question, orderHint: order)),
            ],
            ['2026-01-05', '2026-05-01'],
            reason: text,
          );
          expect(_read([text]), isNull, reason: text);
          // The preview opens and asks: the column is the right one.
          expect(
            autoMapFieldsWithConfidence(const [
              'Date',
              'Amount',
            ], sampleRows: _table([text]).rows).sampleValidRate,
            1,
            reason: text,
          );
          // The user's answer, then an order the file shows itself.
          expect(
            [
              _read([text], dateOrder: _dayFirst),
              _read([text], dateOrder: _monthFirst),
              _read([text, "'13 / 01 / 2026"]),
              _read([text, 'Tue 01/13/2026']),
            ],
            ['2026-01-05', '2026-05-01', '2026-01-05', '2026-05-01'],
            reason: text,
          );
        }
      });
    }

    for (final (note, texts) in groups('reads')) {
      test('asks nothing: $note', () {
        for (final MapEntry(key: text, value: date) in texts.entries) {
          expect(
            [
              ambiguousImportDate([
                [text],
              ], 0),
              _read([text]),
              _read([text], dateOrder: _dayFirst),
              _read([text], dateOrder: _monthFirst),
            ],
            [null, date, date, date],
            reason: text,
          );
        }
      });
    }

    final instants = fixture['instants'] as Map<String, dynamic>;
    for (final group in instants['groups'] as List) {
      test("the user's time zone decides the day: ${group['note']}", () {
        for (final text in (group['texts'] as List).cast<String>()) {
          expect(
            [
              for (final zone in (instants['zones'] as List).cast<String>())
                _read([text], zone: zone),
            ],
            group['days'],
            reason: text,
          );
        }
      });
    }
  });

  test('a column name can hold a date', () {
    final table = parseImportTable(
      'Date,Shop,Balance 05/01/2026,Amount\n'
      'Mon 05/01/2026,Shop,10.00,-5.00',
    );
    expect(table.headers, ['Date', 'Shop', 'Balance 05/01/2026', 'Amount']);
    expect(table.rows, hasLength(1));
  });
}
