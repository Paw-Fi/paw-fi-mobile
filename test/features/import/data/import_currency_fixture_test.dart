import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/constants/user_custom_category_names.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_parser.dart';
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

  group('shared import category fixture', () {
    tearDown(() => setUserCustomCategoryNames(const []));

    for (final entry
        in (fixture['categories'] as List).cast<Map<String, dynamic>>()) {
      test(entry['note'] as String, () {
        setUserCustomCategoryNames(
          ((entry['own'] ?? const []) as List).cast<String>(),
        );
        final row = parseRow(
          [
            '2026-12-16',
            (entry['type'] ?? 'expense') as String,
            '12.00',
            entry['text'] as String,
          ],
          const ImportMapping(
            fieldToColumnIndex: {
              ImportField.date: 0,
              ImportField.type: 1,
              ImportField.amount: 2,
              ImportField.category: 3,
            },
          ),
        );
        expect(row.category, entry['category']);
      });
    }
  });

  // Description, merchant and reference columns.
  group('shared import text fixture', () {
    for (final entry
        in (fixture['texts'] as List).cast<Map<String, dynamic>>()) {
      test(entry['note'] as String, () {
        final row = parseRow(
          ['2026-12-16', '-12.00', ...(entry['row'] as List).cast<String>()],
          const ImportMapping(
            fieldToColumnIndex: {
              ImportField.date: 0,
              ImportField.amount: 1,
              ImportField.description: 2,
              ImportField.merchant: 3,
              ImportField.reference: 4,
            },
          ),
        );
        expect({
          'description': row.description ?? '',
          'merchant': row.merchant ?? '',
        }, entry['expect']);
      });
    }
  });

  group('shared import header fixture', () {
    for (final entry
        in (fixture['mappings'] as List).cast<Map<String, dynamic>>()) {
      test(entry['note'] as String, () {
        final result = autoMapFieldsWithConfidence(
          (entry['headers'] as List).cast<String>(),
          sampleRows: [
            for (final row in entry['rows'] as List)
              (row as List).cast<String>(),
          ],
        );
        expect({
          for (final field in result.mapping.fieldToColumnIndex.entries)
            field.key.name: field.value,
          if (result.confidence == MappingConfidence.high) 'confident': true,
        }, entry['mapping']);
      });
    }
  });
}
