import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import/data/import_local_parser.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_parser.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
import 'package:moneko/features/import/domain/import_models.dart';

// The same bytes are read by Desktop (moneko-desktop src/features/import/api/
// import-text-encoding.test.ts): both apps read a file alike or refuse it.
Future<ImportTable> _read(List<int> bytes) => parseLocalImportTable(
  LocalImportParseRequest(bytes: Uint8List.fromList(bytes), extension: 'csv'),
);

/// "Datum;Beschreibung;Betrag" with "Café Müller – „Frühstück“" for -12,50 €
/// and "L’œuvre Šimek & Žižka…" for -3,00 €, saved by Excel on Windows
/// (Windows-1252).
const _western =
    'RGF0dW07QmVzY2hyZWlidW5nO0JldHJhZwowNS4wMS4yMDI2O0NhZukgTfxsbGVyIJYghEZy'
    '/GhzdPxja5M7LTEyLDUwIIAKMTMuMDEuMjAyNjtMkpx1dnJlIIppbWVrICYgjmmea2GFOy0z'
    'LDAwIIAK';

/// Date, description and amount with one row, in code pages of other alphabets.
const _otherAlphabets = {
  'Cyrillic (Windows-1251)':
      'xODy4DvO7+jx4O3o5TvR8+zs4AowNS4wMS4yMDI2O8ru9OU7LTEyLDUwCg==',
  'Greek (Windows-1253)':
      'x+zl8e/s5+3f4TvQ5fHp4/Hh9t470O/z/AowNS4wMS4yMDI2O8rh9t3yOy0xMiw1MAo=',
  'Thai (Windows-874)':
      'x9G5t9XoO8PSwsXQ4M3VwrQ7qNO5x7ngp9S5CjA1LjAxLjIwMjY7odLhvzstMTIsNTAK',
  'Simplified Chinese (GBK)':
      'yNXG2jvLtcP3O73wtu4KMDUuMDEuMjAyNju/p7fIOy0xMiw1MAo=',
  'Traditional Chinese (Big5)':
      'pOm0wTu7oan6O6r3w0IKMDUuMDEuMjAyNjupQLDYOy0xMiw1MAo=',
  'Japanese (Shift_JIS)':
      'k/qVdDuT4JdlO4vginoKMDUuMDEuMjAyNjuDUoFbg3GBWzstMTIsNTAK',
  'Korean (EUC-KR)': 's6/CpTuzu7/rO7HdvtcKMDUuMDEuMjAyNjvEv8fHOy0xMiw1MAo=',
};

void main() {
  test(
    'a file saved by Excel on Windows keeps its letters and euros',
    () async {
      final table = await _read(base64Decode(_western));
      expect(table.headers, ['Datum', 'Beschreibung', 'Betrag']);
      final rows = parseImportTableRows(
        table,
        autoMapFields(table.headers),
        defaultCurrency: 'USD',
        answers: (dateOrder: ImportDateOrderHint.dayMonthYear, type: null),
      );
      expect(
        [
          for (final row in rows)
            (row.description, row.amountCents, row.currency, row.type),
        ],
        [
          ('Café Müller – „Frühstück“', 1250, 'EUR', 'expense'),
          ('L’œuvre Šimek & Žižka…', 300, 'EUR', 'expense'),
        ],
      );
    },
  );

  test('every character Windows-1252 has is read as itself', () {
    const unused = {0x81, 0x8D, 0x8F, 0x90, 0x9D};
    expect(
      decodeImportTextFromBytes(
        Uint8List.fromList([
          for (var byte = 0x80; byte < 0xA0; byte++)
            if (!unused.contains(byte)) byte,
        ]),
      ),
      '€‚ƒ„…†‡ˆ‰Š‹ŒŽ‘’“”•–—˜™š›œžŸ',
    );
    for (final byte in unused) {
      expect(
        () => decodeImportTextFromBytes(Uint8List.fromList([0x41, byte, 0x41])),
        throwsFormatException,
        reason: '$byte',
      );
    }
  });

  group('a file that would show wrong letters is refused', () {
    for (final MapEntry(key: name, value: bytes) in _otherAlphabets.entries) {
      test(name, () {
        expect(_read(base64Decode(bytes)), throwsFormatException);
      });
    }

    // A UTF-8 file with one description cut inside its "ü".
    const lines = 'Datum;Beschreibung;Betrag\n05.01.2026;Café Müller;-12,50\n';
    final damaged = [
      ...utf8.encode('${lines}06.01.2026;Fr'),
      0xC3,
      ...utf8.encode(';-3,00\n'),
    ];

    test('damaged UTF-8', () {
      expect(_read(damaged), throwsFormatException);
    });

    test('damaged UTF-8 with its mark', () {
      expect(_read([0xEF, 0xBB, 0xBF, ...damaged]), throwsFormatException);
    });
  });
}
