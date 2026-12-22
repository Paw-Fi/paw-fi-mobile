import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
import 'package:moneko/features/import/domain/import_models.dart';

// The same table is read by Desktop (moneko-desktop src/features/import/api/
// import-currency-fixture.test.ts): both apps read every row alike.
void main() {
  final fixture =
      jsonDecode(
            File(
              'test/features/import/data/import_currency_fixture.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;

  group('shared import currency fixture', () {
    for (final entry
        in (fixture['cases'] as List).cast<Map<String, dynamic>>()) {
      test(entry['note'] as String, () {
        final headers = (entry['headers'] as List).cast<String>();
        final row = parseImportTableRows(
          ImportTable(
            headers: headers,
            rows: [(entry['row'] as List).cast<String>()],
          ),
          autoMapFields(headers),
          defaultCurrency: entry['importCurrency'] as String,
        ).single;
        final hasAmount = !row.errors.contains('invalid_amount');
        expect({
          'currency': row.currency,
          'amountCents': hasAmount ? row.amountCents : null,
          'type': row.type,
          'currencyReview': row.errors.contains('invalid_currency'),
        }, entry['expect']);
      });
    }
  });
}
