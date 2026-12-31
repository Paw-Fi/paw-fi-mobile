import 'package:flutter/foundation.dart';

import 'package:moneko/features/import/data/import_excel_parser.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_parser.dart';
import 'package:moneko/features/import/domain/import_models.dart';

const Duration _defaultLocalImportParseTimeout = Duration(seconds: 12);

class LocalImportParseRequest {
  const LocalImportParseRequest({
    required this.bytes,
    required this.extension,
  });

  final Uint8List bytes;
  final String? extension;
}

Future<ImportTable> parseLocalImportTable(
  LocalImportParseRequest request, {
  Duration timeout = _defaultLocalImportParseTimeout,
}) {
  return compute(_parseLocalImportTableSync, request).timeout(
    timeout,
    onTimeout: () {
      throw Exception(
        'File parsing timed out. Please verify the file format and try again.',
      );
    },
  );
}

/// Whether the import wizard reads the file with nobody mapping its columns.
/// It opens one sheet: a file with payments on several is not for it.
Future<bool> isReadableImportSpreadsheet(ImportSpreadsheet file) async {
  try {
    if (file.extension != 'csv') {
      final sheets = await compute(parseImportExcelSheets, file.bytes)
        ..sort((a, b) => b.table.rows.length.compareTo(a.table.rows.length));
      return countReadableImportSheets(sheets) == 1 &&
          _isReadable(sheets.first.table);
    }
    return _isReadable(
      await parseLocalImportTable(
        LocalImportParseRequest(bytes: file.bytes, extension: file.extension),
      ),
    );
  } catch (_) {
    // What it cannot read, such as an old .xls, is not its file.
    return false;
  }
}

/// How many sheets hold payments, such as one for each month.
int countReadableImportSheets(List<ImportSheetResult> sheets) =>
    sheets.where((sheet) => _isReadable(sheet.table)).length;

bool _isReadable(ImportTable table) => autoMapFieldsWithConfidence(
      table.headers,
      sampleRows: table.rows.take(10).toList(),
    ).isReady;

ImportTable _parseLocalImportTableSync(LocalImportParseRequest request) {
  final extension = request.extension?.toLowerCase();
  if (extension == 'xlsx' || extension == 'xls') {
    return parseImportExcelTable(request.bytes);
  }

  final content = decodeImportTextFromBytes(request.bytes);
  return parseImportTable(content);
}
