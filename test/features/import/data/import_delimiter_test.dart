import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import/data/import_parser.dart';

// The same files are read by Desktop (moneko-desktop src/features/import/api/
// import-delimiter.test.ts): both apps split every file alike.
const _files = [
  (
    'a tab inside a text',
    'Date,Text,Amount\n2026-01-05,Shop\tBerlin,-12.50',
    ['2026-01-05', 'Shop\tBerlin', '-12.50'],
  ),
  (
    'a tab after the number in every row',
    'Order,Date,Amount\n101\t,2026-01-05,-12.50\n102\t,2026-01-06,-3.00',
    ['102', '2026-01-06', '-3.00'],
  ),
  (
    'more commas than tabs',
    'Date\tText\tAmount\n05.01.2026\tShop, Main St 5, Berlin, DE\t-1.012,50',
    ['05.01.2026', 'Shop, Main St 5, Berlin, DE', '-1.012,50'],
  ),
  (
    'more commas than semicolons',
    'Date;Text;Amount\n05.01.2026;Shop, Main St 5, Berlin, DE;-1.012,50',
    ['05.01.2026', 'Shop, Main St 5, Berlin, DE', '-1.012,50'],
  ),
  (
    'an empty first cell beside a decimal comma',
    'Text\tDate\tAmount\n\t05.01.2026\t-1,50',
    ['', '05.01.2026', '-1,50'],
  ),
  (
    'title lines with commas',
    'Statement, January\nBerlin, Germany\nDate;Text;Amount\n05.01.2026;Shop;-12,50',
    ['05.01.2026', 'Shop', '-12,50'],
  ),
  (
    'a title and empty lines',
    'Statement\n\n\n\nDate;Text;Amount\n05.01.2026;Shop;-12,50',
    ['05.01.2026', 'Shop', '-12,50'],
  ),
];

void main() {
  group('the delimiter of a text file', () {
    for (final (note, text, lastRow) in _files) {
      test(note, () {
        expect([
          for (final cell in parseImportTable(text).rows.last) cell.trim(),
        ], lastRow);
      });
    }
  });
}
