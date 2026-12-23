import 'dart:typed_data';

import 'package:excel/excel.dart';

import 'package:moneko/features/import/domain/import_models.dart';

/// Parses all sheets from an Excel file and returns one [ImportSheetResult]
/// per sheet that contains at least one non-empty row.
List<ImportSheetResult> parseImportExcelSheets(Uint8List bytes) {
  final excel = Excel.decodeBytes(bytes);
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

/// [cells] holds text and numbers; an empty cell is ''.
ImportTable importExcelRowsToTable(List<List<Object>> cells) {
  if (cells.isEmpty) return const ImportTable(headers: [], rows: []);
  final rawRows = [
    for (final row in cells) [for (final cell in row) cell.toString()],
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

/// A cell's number, or its text ('' when empty).
Object _cellValue(Data? cell) {
  if (cell == null) return '';
  final value = cell.value;
  if (value == null) return '';
  if (value is IntCellValue) return value.value;
  if (value is DoubleCellValue) return value.value;
  if (value is DateTimeCellValue) {
    // Return ISO date string for date cells so downstream parsers can handle.
    return value.asDateTimeLocal().toIso8601String();
  }
  return value.toString().trim();
}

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
