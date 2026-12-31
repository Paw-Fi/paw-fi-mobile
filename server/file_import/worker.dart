import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:moneko/features/import/data/import_excel_parser.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_parser.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
import 'package:moneko/features/import/data/import_recurring_plan.dart';
import 'package:moneko/features/import/data/worker_localizations.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'backend.dart';

class InvalidImport implements Exception {
  const InvalidImport(this.message, {this.retryable = false});
  final String message;

  /// The user can start it again once they have changed what stopped it.
  final bool retryable;
}

class LostLease implements Exception {}

const noSpaceAccess = InvalidImport(
    'You no longer have access to this Space. Select another destination.');

const _needsReview = InvalidImport(
    'The columns need review. Choose Review before importing to confirm the sheet and mapping.');

/// The largest sheet of a workbook. With payments on several of them, one of
/// each month perhaps, somebody has to look: the others would be left out.
class _Workbook {
  var table = const ImportTable(headers: [], rows: []);
  var _withPayments = 0;

  void add(ImportTable sheet) {
    if (sheet.rows.length > table.rows.length) table = sheet;
    if (holdsImportPayments(sheet) && ++_withPayments > 1) throw _needsReview;
  }
}

/// What a job saves, decided once and stored before its first request: every
/// row, and the recurring series some of them name.
typedef SavePlan = ({List<Json> rows, List<Json> series});

class YieldJob implements Exception {}

class ImportWorker {
  ImportWorker(this.api, this.job);
  final Backend api;
  final Json job;
  final clock = Stopwatch()..start();
  String get prefix => "${job['user_id']}/${job['id']}";
  String get lease => job['lease'] as String;

  /// In the job's language, as far as Moneko speaks it.
  AppLocalizations get l10n {
    final tag = job['language'].toString().replaceAll('-', '_');
    final language = tag.split('_').first;
    final locales = AppLocalizations.supportedLocales;
    return lookupAppLocalizations(locales.firstWhere(
        (locale) => locale.tag == tag,
        orElse: () => locales.firstWhere((locale) => locale.tag == language,
            orElse: () => WorkerLocale('en'))));
  }

  Future<void> checkpoint(Json changes) async {
    final rows = await api.json('PATCH', 'rest/v1/file_import_jobs',
        query: {
          'id': "eq.${job['id']}",
          'lease': 'eq.$lease',
          'status': 'eq.processing',
          'lease_until': 'gt.now',
          'select': 'id'
        },
        body: changes);
    if (rows is! List || rows.length != 1) throw LostLease();
    job.addAll(changes);
  }

  Future<void> active() async {
    if (clock.elapsed > const Duration(minutes: 3)) throw YieldJob();
    await checkpoint({
      'lease_until': DateTime.now()
          .toUtc()
          .add(const Duration(minutes: 10))
          .toIso8601String()
    });
  }

  Future<void> checkSpaceAccess() async {
    final household = job['household_id'];
    if (household == null) return;
    final membership =
        await api.json('GET', 'rest/v1/household_members', query: {
      'select': 'id',
      'user_id': "eq.${job['user_id']}",
      'household_id': 'eq.$household',
      'limit': '1'
    });
    if ((membership as List).isEmpty) throw noSpaceAccess;
  }

  /// Whether a row of this job was stored already, even when the request that
  /// stored it was never acknowledged.
  Future<bool> hasSavedRows() async {
    if ((job['processed'] as int) > 0) return true;
    final saved =
        await api.json('GET', 'rest/v1/file_import_row_receipts', query: {
      'select': 'row_index',
      'job_id': "eq.${job['id']}",
      'limit': '1'
    });
    return (saved as List).isNotEmpty;
  }

  /// [rows] with the recurring series the server finds in them. Without an
  /// answer every row is a normal transaction.
  Future<SavePlan> planSeries(List<Json> rows) async {
    if (rows.length > maxRecurringPlanRows) return (rows: rows, series: <Json>[]);
    List<ImportRecurringSeries>? series;
    try {
      series = readRecurringPlan(
          await api.invoke('save-transactions-batch', {
            'planRecurringSeries': true,
            'userId': job['user_id'],
            'householdId': job['household_id'],
            'rows': rows,
          }).timeout(const Duration(seconds: 20)),
          rows.length);
    } catch (error) {
      if (error is RemoteFailure) {
        if (error.status == 401) rethrow;
        if (error.status == 403 && job['household_id'] != null) {
          throw noSpaceAccess;
        }
      }
      stderr.writeln('Import ${job['id']} without a recurring plan: '
          '${error.runtimeType} ${error is RemoteFailure ? error.status : ''}');
    }
    if (series == null) return (rows: rows, series: <Json>[]);
    return (
      rows: assignRecurringSeries(rows, series),
      series: [for (final item in series) item.toRequest()],
    );
  }

  Future<List<dynamic>> extractPdfItems(Uint8List bytes) async {
    late Json result;
    try {
      result = await api.invoke('analyze-expense', {
        'userId': job['user_id'],
        'date': job['local_date'],
        'language': job['language'],
        'currency': job['currency'],
        'typeHint': 'mixed',
        'fileImportJobId': job['id'],
        'fileImportLease': lease,
        'attachments': [
          {
            'filename': job['file_name'],
            'contentType': 'application/pdf',
            'data': base64Encode(bytes)
          }
        ]
      });
    } on RemoteFailure catch (error) {
      if (error.code == 'PDF_REVIEW_REQUIRED' ||
          error.code == 'PDF_PARSE_FAILED' ||
          error.code == 'PDF_TEXT_EXTRACTION_EMPTY') {
        throw const InvalidImport(
            'The PDF could not be verified for automatic import. Choose Review before importing to check its extracted transactions.');
      }
      if (error.code == 'AI_PROCESSING_OFF') {
        throw InvalidImport(l10n.aiProcessingOff, retryable: true);
      }
      rethrow;
    }
    if (result['data']?['diagnostics']?['truncated'] == true) {
      throw const InvalidImport(
          'Only part of this PDF was extracted. Choose Review before importing.');
    }
    final rows = result['data']?['items'];
    if (result['success'] != true || rows is! List) throw RemoteFailure(503);
    return rows;
  }

  Future<List<dynamic>> analyzePdf(Uint8List source) async {
    final dir = await Directory.systemTemp.createTemp('statement-');
    try {
      final file = File('${dir.path}/statement.pdf');
      await file.writeAsBytes(source);
      final pages = await Process.run('qpdf', ['--show-npages', file.path]);
      final count = int.tryParse(pages.stdout.toString().trim());
      if (count == null || count < 1) {
        throw const InvalidImport(
            'The PDF could not be opened. Export an unlocked PDF and try again.');
      }
      // Preserve whole-document context whenever the established analyzer can finish.
      if (job['pdf_chunked'] != true) {
        try {
          return await extractPdfItems(source);
        } catch (error) {
          final transient = error is TimeoutException ||
              error is HttpException ||
              error is RemoteFailure &&
                  (error.status >= 500 ||
                      error.status == 413 ||
                      error.code == 'PDF_PAGE_LIMIT' ||
                      error.code == 'IMPORT_OUTPUT_LIMIT');
          if (count <= 5 || !transient) rethrow;
          await checkpoint({'pdf_chunked': true});
          throw YieldJob();
        }
      }
      // Resume at the first unacknowledged range so previously extracted
      // pages do not consume the time budget for the next range.
      for (var first = (job['pdf_next_page'] as int?) ?? 1;
          first <= count;
          first += 5) {
        await active();
        final last = min(first + 4, count);
        final path = '$prefix/pdf-$first-$last.json';
        // The result object is addressed by immutable source + page range. A
        // retry may read a previous lease's completely uploaded result.
        final found = await api.json(
            'POST', 'storage/v1/object/list/file-imports', body: {
          'prefix': prefix,
          'search': 'pdf-$first-$last.json',
          'limit': 1
        });
        if ((found as List).any((o) => o['name'] == 'pdf-$first-$last.json')) {
          await checkpoint({'pdf_next_page': last + 1});
          continue;
        }
        var bytes = source;
        if (count > 5) {
          final part = File('${dir.path}/part.pdf');
          final split = await Process.run('qpdf',
              [file.path, '--pages', '.', '$first-$last', '--', part.path]);
          if (split.exitCode != 0 && split.exitCode != 3) {
            throw const InvalidImport(
                'The PDF pages could not be read. Export a new copy and retry.');
          }
          bytes = await part.readAsBytes();
        }
        final rows = await extractPdfItems(bytes);
        await activeForWrite();
        await api.write(
            path, Uint8List.fromList(utf8.encode(jsonEncode(rows))));
        await checkpoint({'pdf_next_page': last + 1});
      }
      final items = <dynamic>[];
      for (var first = 1; first <= count; first += 5) {
        if ((first - 1) % 100 == 0) await activeForWrite();
        final path = '$prefix/pdf-$first-${min(first + 4, count)}.json';
        items.addAll(jsonDecode(utf8.decode(await api.read(path))) as List);
      }
      return items;
    } finally {
      await dir.delete(recursive: true);
    }
  }

  Future<void> activeForWrite() => checkpoint({
        'lease_until': DateTime.now()
            .toUtc()
            .add(const Duration(minutes: 10))
            .toIso8601String()
      });

  ImportTable readWorkbook(Uint8List source) {
    final workbook = _Workbook();
    for (final sheet in parseImportExcelSheets(source)) {
      workbook.add(sheet.table);
    }
    return workbook.table;
  }

  Future<ImportTable> readLegacyWorkbook(Uint8List source) async {
    final dir = await Directory.systemTemp.createTemp('legacy-workbook-');
    try {
      final old = File('${dir.path}/input.xls'),
          converted = File('${dir.path}/cells.jsonl');
      await old.writeAsBytes(source);
      final process = await Process.run('python3',
          ['server/file_import/legacy_excel.py', old.path, converted.path]);
      if (process.exitCode != 0) {
        throw const InvalidImport(
            'The Excel file could not be opened. Export it as XLSX or CSV and retry.');
      }
      final workbook = _Workbook();
      var cells = <List<Object>>[];
      final lines = converted
          .openRead()
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      await for (final line in lines) {
        final row = jsonDecode(line);
        if (row == null) {
          workbook.add(importExcelRowsToTable(cells));
          cells = [];
        } else {
          cells.add([
            for (final cell in row as List)
              if (cell case [final num value, final String format])
                (value: value, format: format)
              else
                cell as Object
          ]);
        }
      }
      return workbook.table;
    } finally {
      await dir.delete(recursive: true);
    }
  }

  Future<SavePlan> plan() async {
    final stored = job['plan_path'] as String?;
    if (stored != null) {
      final plan = jsonDecode(utf8.decode(gzip.decode(await api.read(stored))));
      if (plan is Map) {
        return (
          rows: (plan['rows'] as List).cast<Json>(),
          series: (plan['series'] as List).cast<Json>(),
        );
      }
      // A bare list is the plan of an older build, which left out the later
      // rows of a series. It is made again unless a row of it was saved: row
      // keys are positions in the plan.
      if (await hasSavedRows()) {
        return (rows: (plan as List).cast<Json>(), series: <Json>[]);
      }
    }
    final source = await api.read('$prefix/source');
    if (source.length != job['byte_count'] ||
        sha256.convert(source).toString() != job['fingerprint']) {
      throw const InvalidImport(
          'The uploaded file did not match the selected file. Select a fresh copy and retry.');
    }
    final format = job['format'];
    final isLegacyWorkbook = (format == 'xlsx' || format == 'xls') &&
        source.length >= 4 &&
        source[0] == 0xd0 &&
        source[1] == 0xcf &&
        source[2] == 0x11 &&
        source[3] == 0xe0;
    if (format == 'xlsx' || format == 'xls') {
      // Inspect the central directory before the Excel decoder expands it.
      if (source.length >= 2 && source[0] == 80 && source[1] == 75) {
        final directory = ZipDirectory.read(InputStream(source));
        final expanded = directory.fileHeaders
            .fold<int>(0, (sum, h) => sum + (h.uncompressedSize ?? 0));
        if (expanded > 256 * 1024 * 1024) {
          throw const InvalidImport(
              'This workbook is too large when unpacked. Export the data sheet as CSV and retry.');
        }
      }
    }
    final ImportTable table;
    try {
      table = format == 'pdf'
          ? analyzedItemsToImportTable(await analyzePdf(source))
          : (format == 'xlsx' || format == 'xls')
              ? (isLegacyWorkbook
                  ? await readLegacyWorkbook(source)
                  : readWorkbook(source))
              : parseImportTable(decodeImportTextFromBytes(source));
    } on FormatException {
      throw const InvalidImport(
          'The file format could not be read. Check the file or choose Review before importing.');
    }
    final mapping = autoMapFieldsWithConfidence(table.headers,
        sampleRows: table.rows.take(10).toList());
    if (table.rows.isEmpty ||
        !mapping.mapping.hasRequiredFields ||
        !mapping.isReady ||
        // Found by its values alone: shown before it is used.
        mapping.hasSuggestedColumns) {
      throw _needsReview;
    }
    await checkSpaceAccess();
    tz.Location? location;
    try {
      location = tz.getLocation(job['timezone']);
    } on tz.LocationNotFoundException {/* Fixed-offset timezone. */}
    final offset = Duration(minutes: job['offset_minutes']);
    final rows = parseImportTableRows(table, mapping.mapping,
        defaultCurrency: job['currency'],
        accountCurrency:
            job['account_id'] == null ? null : job['account_currency'],
        userTime: (instant) => location == null
            ? instant.add(offset)
            : tz.TZDateTime.from(instant, location));
    final prepared = prepareImportTransactions(rows,
        defaultCurrency: job['currency'],
        // Every row is sent; the server skips stored rows per occurrence.
        skipDuplicates: false,
        selectedAccountId: job['account_id'],
        selectedAccountCurrency: job['account_currency'],
        timestampForDate: (d) => location == null
            ? DateTime.utc(d.year, d.month, d.day, 12).subtract(offset)
            : tz.TZDateTime(location, d.year, d.month, d.day, 12).toUtc());
    if (prepared.invalid > 0 || rows.isEmpty) {
      throw const InvalidImport(
          'Some rows need review. Choose Review before importing to check the highlighted rows. No transactions were saved.');
    }
    await activeForWrite();
    final plan =
        await planSeries(groupImportTransactions(prepared.transactions));
    final path = '$prefix/plan-$lease.gz';
    await activeForWrite();
    await api.write(
        path,
        Uint8List.fromList(gzip.encode(utf8
            .encode(jsonEncode({'rows': plan.rows, 'series': plan.series})))));
    await checkpoint({
      'plan_path': path,
      'total': plan.rows.length,
      'skipped': 0,
      'failures': 0
    });
    return plan;
  }

  /// Sends one request until every row has its final answer.
  Future<ImportChunk> save(ImportChunk chunk, int start) async {
    while (true) {
      await active();
      final Json answer;
      try {
        answer = await api.invoke('save-transactions-batch', {
          'userId': job['user_id'],
          'householdId': job['household_id'],
          'isPortfolio': job['is_portfolio'],
          'manualImportMode': true,
          'fileImportLease': lease,
          // The server skips rows stored before this import, per
          // occurrence; a group never splits rows that could be the same.
          'skipSemanticDuplicates': job['skip_duplicates'],
          'debugTraceId': "${job['id']}:$start",
          if (chunk.hasSeries) 'recurringSeries': chunk.requestSeries,
          'transactions': chunk.rows,
        });
      } on RemoteFailure catch (error) {
        if (error.code == importSeriesInvalidCode && chunk.hasSeries) {
          chunk = chunk.asNormalRows();
          continue;
        }
        if (error.code == importSeriesNoAccessCode) throw noSpaceAccess;
        rethrow;
      }
      final (next, step) = chunk.read(answer);
      chunk = next;
      switch (step) {
        case ImportChunkStep.resend:
          continue;
        case ImportChunkStep.noAccess:
          throw noSpaceAccess;
        case ImportChunkStep.retry:
          throw RemoteFailure(503);
        case ImportChunkStep.done:
          if (chunk.count(ImportRowOutcome.failed) > 0) {
            throw RemoteFailure(503);
          }
          return chunk;
      }
    }
  }

  Future<void> run() async {
    try {
      final (rows: transactions, :series) = await plan();
      while (job['processed'] < transactions.length) {
        final start = job['processed'] as int;
        final end =
            importBatchEnd(transactions, start, 50, limit: maxImportRequestSize);
        final saved = await save(
            ImportChunk(rows: [
              for (var i = start; i < end; i++)
                {
                  ...transactions[i],
                  'idempotencyKey': "file-import-v1:${job['id']}:$i"
                }
            ], series: series, saveFailures: job['failures'] as int),
            start);
        final imported = saved.count(ImportRowOutcome.imported);
        await checkpoint({
          'processed': end,
          'imported': job['imported'] + imported,
          'skipped': job['skipped'] + end - start - imported,
          'failures': 0
        });
      }
      await checkpoint({
        'status': 'completed',
        'lease': null,
        'lease_until': null,
        'finished_at': DateTime.now().toUtc().toIso8601String()
      });
    } on LostLease {
      return;
    } on YieldJob {
      await checkpoint({
        'lease': null,
        'lease_until': null,
        'available_at': DateTime.now().toUtc().toIso8601String()
      });
    } catch (e, stack) {
      stderr.writeln(
          'Import ${job['id']} at row ${job['processed']}: ${e.runtimeType} ${e is RemoteFailure ? e.status : ''}\n${stack.toString().split('\n').take(4).join('\n')}');
      final permanent = e is InvalidImport;
      final retryable = e is! InvalidImport || e.retryable;
      final failures = (job['failures'] as int) + 1;
      final now = DateTime.now().toUtc();
      final terminal = permanent || failures >= 5;
      await checkpoint({
        'lease': null,
        'lease_until': null,
        'failures': failures,
        if (terminal) ...{
          'status': 'failed',
          'finished_at': now.toIso8601String(),
          'retryable': retryable,
          'error_message': permanent
              ? e.message
              : 'Processing stopped. Open Import Data and retry this job to resume safely. Previously saved transactions are protected.'
        } else
          'available_at':
              now.add(Duration(seconds: 15 * (1 << failures))).toIso8601String()
      });
    }
  }
}

Future<void> tick(Map<String, String> env) async {
  final api = Backend(env['SUPABASE_URL']!, supabaseSecretKey(env)!,
      env['INTERNAL_SERVICE_SECRET']!);
  try {
    final jobs = await api.rpc('claim_file_import') as List;
    if (jobs.isNotEmpty) {
      final job = jobs.single as Json;
      try {
        await api
            .request('POST', 'functions/v1/file-import-maintenance', body: {});
      } catch (_) {/* Independent delivery queue. */}
      AppLocalizations.load(Directory('lib/l10n'));
      await initializeDateFormatting();
      Intl.defaultLocale = job['language'].toString().replaceAll('-', '_');
      tzdata.initializeTimeZones();
      await ImportWorker(api, job).run();
    }
  } finally {
    try {
      await api
          .request('POST', 'functions/v1/file-import-maintenance', body: {});
    } finally {
      api.close();
    }
  }
}

Future<void> environmentTick() => tick(Platform.environment);

Future<void> main() async {
  final env = Platform.environment;
  for (final key in [
    'SUPABASE_URL',
    'INTERNAL_SERVICE_SECRET',
    'FILE_IMPORT_WORKER_SECRET'
  ]) {
    if ((env[key] ?? '').isEmpty) throw StateError('Missing $key');
  }
  if (supabaseSecretKey(env) == null) {
    throw StateError('Missing SUPABASE_SECRET_KEY');
  }
  final server = await HttpServer.bind(
      InternetAddress.anyIPv4, int.parse(env['PORT'] ?? '8080'));
  var busy = false;
  await for (final req in server) {
    if (req.method != 'POST' ||
        req.uri.path != '/tick' ||
        req.headers.value('Authorization') !=
            'Bearer ${env['FILE_IMPORT_WORKER_SECRET']}') {
      req.response.statusCode = 403;
      await req.response.close();
      continue;
    }
    if (busy) {
      req.response.statusCode = 204;
      await req.response.close();
      continue;
    }
    busy = true;
    unawaited(Isolate.run(environmentTick).then((_) {
      req.response.statusCode = 204;
    }, onError: (Object e) {
      stderr.writeln('Import tick failed: ${e.runtimeType}');
      req.response.statusCode = 503;
    }).whenComplete(() async {
      busy = false;
      await req.response.close();
    }));
  }
}
