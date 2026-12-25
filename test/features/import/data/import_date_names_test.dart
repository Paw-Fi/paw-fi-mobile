import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/date_symbols.dart';
import 'package:moneko/features/import/data/import_parser.dart';

// Desktop has no list of names of its own: it reads this file (moneko-desktop
// src/features/import/api/import-date-names.json). When a new version of the
// date library changes a name, change both copies.
void main() {
  final names =
      jsonDecode(
            File(
              'test/features/import/data/import_date_names.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  final symbols = dateTimeSymbolMap().values.cast<DateSymbols>();
  // As the file writes a name.
  String written(String name) => normalizeImportTextForMatching(
    name,
  ).replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]', unicode: true), '');

  test('Desktop knows the months this app knows', () {
    final months = [
      for (final month in names['months'] as List) (month as String).split(' '),
    ];
    for (final (index, month) in months.indexed) {
      for (final name in month) {
        expect(
          parseDateValue('5 $name 2026'),
          DateTime(2026, index + 1, 5),
          reason: name,
        );
      }
    }
    final known = months.expand((month) => month).toSet();
    final library = {
      for (final language in symbols)
        for (final list in [
          language.MONTHS,
          language.STANDALONEMONTHS,
          language.SHORTMONTHS,
          language.STANDALONESHORTMONTHS,
        ])
          for (final name in list)
            if (int.tryParse(written(name)) == null) written(name),
    };
    // Two languages each give these to different months.
    expect(library.difference(known), {
      'lip',
      'lis',
      'listopad',
      'listopada',
      'srp',
    });
  });

  test('Desktop knows the weekdays this app knows', () {
    final weekdays = (names['weekdays'] as String).split(' ').toSet();
    for (final name in weekdays) {
      expect(
        parseDateValue('$name 25/01/2026'),
        DateTime(2026, 1, 25),
        reason: name,
      );
    }
    final library = {
      for (final language in symbols)
        for (final list in [
          language.WEEKDAYS,
          language.STANDALONEWEEKDAYS,
          language.SHORTWEEKDAYS,
          language.STANDALONESHORTWEEKDAYS,
        ])
          for (final name in list) written(name),
    };
    expect(library.difference(weekdays), isEmpty);
  });
}
