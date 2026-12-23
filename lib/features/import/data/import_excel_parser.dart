import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:xml/xml.dart';

import 'package:moneko/features/import/domain/import_models.dart';
import 'package:moneko/features/utils/currency_codes.dart';

/// A number and its cell format, which often holds its only currency.
typedef ImportNumberCell = ({num value, String format});

/// Parses all sheets from an Excel file and returns one [ImportSheetResult]
/// per sheet that contains at least one non-empty row.
List<ImportSheetResult> parseImportExcelSheets(Uint8List bytes) {
  final excel = Excel.decodeBytes(_withReadableCells(bytes));
  final results = <ImportSheetResult>[];

  for (final name in excel.tables.keys) {
    final sheet = excel.tables[name];
    if (sheet == null) continue;

    final table = _sheetToTable(sheet);
    if (table.headers.isEmpty && table.rows.isEmpty) continue;

    results.add(ImportSheetResult(sheetName: name, table: table));
  }

  return results;
}

/// Convenience: parse a single table from the first non-empty sheet.
/// Falls back to an empty table if no sheets are found.
ImportTable parseImportExcelTable(Uint8List bytes) {
  final sheets = parseImportExcelSheets(bytes);
  if (sheets.isEmpty) return const ImportTable(headers: [], rows: []);
  // Prefer a sheet with the most rows (most likely the data sheet).
  sheets.sort((a, b) => b.table.rows.length.compareTo(a.table.rows.length));
  return sheets.first.table;
}

// ---------------------------------------------------------------------------
// Internal helpers
// ---------------------------------------------------------------------------

/// Formats Excel numbers itself and need not define in the file, and which the
/// excel package does not know. The currency ones show the currency of the
/// computer that opens the file; their own sign is "$", which counts only where
/// the import's currency is written with it.
const _builtInFormats = {
  5: r'"$"0',
  6: r'"$"0',
  7: r'"$"0',
  8: r'"$"0',
  41: '0',
  42: r'"$"0',
  43: '0',
  44: r'"$"0',
};

/// The first number a file may give a format of its own.
const _firstCustomFormatId = 164;

/// [bytes] with cells the excel package reads as they are meant.
Uint8List _withReadableCells(Uint8List bytes) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    return bytes; // Not a workbook: the package says so.
  }
  var isChanged = false;
  for (final file in archive.files.toList(growable: false)) {
    if (!file.name.startsWith('xl/') || !file.name.endsWith('.xml')) continue;
    final String? content;
    if (file.name.endsWith('styles.xml')) {
      content = _withReadableFormats(_textOf(file));
    } else if (file.name.startsWith('xl/worksheets/')) {
      content = _withFormulaResults(_textOf(file));
    } else {
      continue;
    }
    if (content == null) continue;
    final encoded = utf8.encode(content);
    archive.addFile(ArchiveFile(file.name, encoded.length, encoded));
    isChanged = true;
  }
  return isChanged ? Uint8List.fromList(ZipEncoder().encode(archive)!) : bytes;
}

String _textOf(ArchiveFile file) => utf8.decode(file.content as List<int>);

/// The [sheet] with each number a formula gives as if it were typed in the
/// cell, or null without formulas. The excel package reads the formula instead
/// of the result Excel stored with it, and drops the cell's format.
String? _withFormulaResults(String sheet) {
  if (!sheet.contains('<f')) return null;
  final document = XmlDocument.parse(sheet);
  for (final cell in document.findAllElements('c')) {
    final formula = cell.getElement('f');
    if (formula == null || (cell.getAttribute('t') ?? 'n') != 'n') continue;
    bool isNumber(String text) => num.tryParse(text)?.isFinite ?? false;
    if (!isNumber(cell.getElement('v')?.innerText ?? '')) {
      // Stored without its result: only a plain number needs no calculation.
      // Another formula is no amount, even if it looks like one: "(5)".
      if (!isNumber(formula.innerText)) {
        formula.innerText = '=${formula.innerText}';
        continue;
      }
      cell.getElement('v')?.remove();
      cell.children.add(
        XmlElement(XmlName('v'), [], [XmlText(formula.innerText)]),
      );
    }
    formula.remove();
  }
  return document.toXmlString();
}

/// The [styles] with number formats the excel package reads as they are meant.
/// It takes a built-in currency format for a plain number, refuses a file that
/// defines one, and takes a letter in brackets ([$Rs-420], [Red]) for a date.
String _withReadableFormats(String styles) {
  final document = XmlDocument.parse(styles);
  final definitions = document.findAllElements('numFmts').firstOrNull;
  final formats = {..._builtInFormats};
  for (final format in definitions?.findElements('numFmt') ??
      const <XmlElement>[]) {
    final id = int.tryParse(format.getAttribute('numFmtId') ?? '');
    final code = format.getAttribute('formatCode');
    if (id != null && code != null) formats[id] = code;
  }
  final ids = formats.keys.toList();
  final readable = XmlElement(XmlName('numFmts'), [], [
    for (final (index, id) in ids.indexed)
      XmlElement(XmlName('numFmt'), [
        XmlAttribute(XmlName('numFmtId'), '${_firstCustomFormatId + index}'),
        XmlAttribute(XmlName('formatCode'), _readableFormat(formats[id]!)),
      ]),
  ]);
  if (definitions == null) {
    document.rootElement.children.insert(0, readable);
  } else {
    definitions.replace(readable);
  }
  for (final styles in document.findAllElements('cellXfs')) {
    for (final style in styles.findElements('xf')) {
      final id = int.tryParse(style.getAttribute('numFmtId') ?? '') ?? 0;
      final index = ids.indexOf(id);
      if (index >= 0) {
        style.setAttribute('numFmtId', '${_firstCustomFormatId + index}');
      } else if (id >= _firstCustomFormatId) {
        style.setAttribute('numFmtId', '0'); // Not in the file: plain.
      }
    }
  }
  return document.toXmlString();
}

/// [format] of a number as only its text, in quotes; of a date in the small
/// letters the package knows.
String _readableFormat(String format) {
  final texts = _formatTexts(format);
  if (texts == null) return format.toLowerCase();
  return [
    for (final text in texts) '"${text.replaceAll('"', '')}"0',
  ].join(';');
}

ImportTable _sheetToTable(Sheet sheet) {
  // Collect all non-completely-empty rows.
  final rawRows = <List<Object>>[];
  for (final row in sheet.rows) {
    final cells = row.map(_cellValue).toList(growable: false);
    if (cells.any((v) => v != '')) {
      rawRows.add(cells);
    }
  }

  return importExcelRowsToTable(rawRows);
}

/// [cells] holds text, numbers and [ImportNumberCell]s; an empty cell is ''.
ImportTable importExcelRowsToTable(List<List<Object>> cells) {
  if (cells.isEmpty) return const ImportTable(headers: [], rows: []);
  final rawRows = [
    for (final row in cells) [for (final cell in row) _cellText(cell)],
  ];

  // Detect the header row — skip leading metadata/title rows that don't look
  // like column headers (e.g. "Account: Checking", "Downloaded: 2024-01-01").
  final headerIndex = _detectHeaderRowIndex(rawRows);

  final headerRow = rawRows[headerIndex];
  final dataRowIndices = [
    for (var i = headerIndex + 1; i < rawRows.length; i++)
      if (rawRows[i].any((v) => v.isNotEmpty)) i,
  ];

  // Trim trailing empty columns using the header as the column count guide.
  final columnCount = _effectiveColumnCount(headerRow);
  final headers =
      headerRow.take(columnCount).map((h) => h.trim()).toList(growable: false);

  final trimmedRows = <List<String>>[];
  final numericCells = <List<num?>>[];
  for (final index in dataRowIndices) {
    final padded = List<String>.filled(columnCount, '');
    final numbers = List<num?>.filled(columnCount, null);
    for (var i = 0; i < columnCount && i < rawRows[index].length; i++) {
      padded[i] = rawRows[index][i];
      final cell = cells[index][i];
      if (cell is num) numbers[i] = cell;
      if (cell is ImportNumberCell) numbers[i] = cell.value;
    }
    trimmedRows.add(padded);
    numericCells.add(numbers);
  }

  return ImportTable(
    headers: headers,
    rows: trimmedRows,
    numericCells: numericCells,
  );
}

/// A cell's number with its format, or its text ('' when empty).
Object _cellValue(Data? cell) {
  if (cell == null) return '';
  final value = cell.value;
  if (value == null) return '';
  final format = cell.cellStyle?.numberFormat.formatCode ?? '';
  if (value is IntCellValue) return (value: value.value, format: format);
  if (value is DoubleCellValue) return (value: value.value, format: format);
  if (value is DateTimeCellValue) {
    // Return ISO date string for date cells so downstream parsers can handle.
    return value.asDateTimeLocal().toIso8601String();
  }
  return value.toString().trim();
}

/// The text of [cell]. A number whose format writes a sign, code or word beside
/// it reads as if that were typed in the cell ("\$ 5"); its amount stays the
/// number.
String _cellText(Object cell) {
  if (cell is! ImportNumberCell) return cell.toString();
  final text = numberFormatText(cell.format, cell.value);
  return text.isEmpty ? '${cell.value}' : '$text ${cell.value}';
}

/// The text a number [format] writes beside [value]. Mirrors Desktop
/// (workbook-parser.ts) and the server (shared/import/xlsx.ts).
String numberFormatText(String format, num value) {
  final texts = _formatTexts(format) ?? const [];
  final section = value < 0
      ? 1
      : value == 0
      ? 2
      : 0;
  // A section without text, such as "(0.00)" for negatives, is still in the
  // currency the format shows for other values.
  if (section < texts.length && texts[section].isNotEmpty) {
    return texts[section];
  }
  return texts.firstWhere((text) => text.isNotEmpty, orElse: () => '');
}

/// The text each section of a number [format] writes: [$€-407], "kr", \$ or a
/// bare £. A locale tag ([$-409]), a colour or a condition writes none. Null
/// for a date or time.
List<String>? _formatTexts(String format) {
  final sections = [StringBuffer()];
  for (var at = 0; at < format.length; at++) {
    final char = format[at];
    final next = at + 1 < format.length ? format[at + 1] : '';
    if (char == '"' || char == '[') {
      final end = format.indexOf(char == '"' ? '"' : ']', at + 1);
      final text = format.substring(at + 1, end < 0 ? format.length : end);
      if (char == '"') {
        sections.last.write(text);
      } else if (text.startsWith(r'$')) {
        sections.last.write(' ${text.substring(1).split('-').first} ');
      } else if (const {'h', 'm', 's'}.contains(
        text.isEmpty ? '' : text[0].toLowerCase(),
      ) && text.toLowerCase().split('').toSet().length == 1) {
        return null; // Elapsed time.
      }
      if (end < 0) break;
      at = end;
    } else if (char == r'\') {
      sections.last.write(next);
      at++;
    } else if (char == '_' || char == '*') {
      at++; // Padding as wide as, or filled with, the next character.
    } else if (char == ';') {
      sections.add(StringBuffer());
    } else if (format.toLowerCase().startsWith(_generalFormat, at)) {
      at += _generalFormat.length - 1;
    } else if ('Ee'.contains(char) && '+-'.contains(next)) {
      at++;
    } else if ('ymdhs'.contains(char.toLowerCase())) {
      return null; // A date or time.
    } else {
      sections.last.write('0123456789#?.,%@+-()'.contains(char) ? ' ' : char);
    }
  }
  return [
    for (final section in sections)
      [
        for (final word
            in section
                .toString()
                .replaceAll('(', ' ')
                .replaceAll(')', ' ')
                .split(' '))
          if (namesSomething(word)) word.trim(),
      ].join(' '),
  ];
}

const _generalFormat = 'general';

/// Detect which row is actually the column-header row.
/// Skips leading rows that look like metadata (≤2 non-empty cells, or
/// contain known metadata keywords like "account", "downloaded", "period").
int _detectHeaderRowIndex(List<List<String>> rows) {
  const metadataKeywords = {
    'account',
    'downloaded',
    'period',
    'from',
    'to',
    'bank',
    'statement',
    'balance',
    'opening',
    'closing',
    'customer',
    'iban',
    'bic',
    'sort code',
    'account number',
  };

  for (var i = 0; i < rows.length && i < 10; i++) {
    final row = rows[i];
    final nonEmpty = row.where((v) => v.isNotEmpty).toList();
    if (nonEmpty.isEmpty) continue;

    // If the row has only 1–2 cells, it's likely a title/metadata row.
    if (nonEmpty.length <= 2) continue;

    // If every non-empty cell contains a metadata keyword → skip.
    final allMetadata = nonEmpty.every((cell) {
      final lower = cell.toLowerCase();
      return metadataKeywords.any((kw) => lower.contains(kw));
    });
    if (allMetadata) continue;

    return i;
  }
  // Default: first row.
  return 0;
}

/// Returns the number of columns we should keep — trailing empty header cells
/// are ignored.
int _effectiveColumnCount(List<String> headerRow) {
  var last = 0;
  for (var i = 0; i < headerRow.length; i++) {
    if (headerRow[i].trim().isNotEmpty) last = i + 1;
  }
  return last == 0 ? headerRow.length : last;
}
