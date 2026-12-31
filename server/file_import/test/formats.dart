import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:excel/excel.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:moneko/features/import/data/worker_localizations.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import '../backend.dart';
import '../worker.dart' as worker;

void check(bool value, String message) {
  if (!value) throw StateError(message);
}

class FixtureBackend extends Backend {
  FixtureBackend(this.source) : super('', '', '');
  final Uint8List source;
  final objects = <String, Uint8List>{};
  var analyses = 0;
  var failFirstAnalysis = false;
  bool needsReview = false;
  var isAiOff = false;

  /// A row of the job was stored by a request nobody acknowledged.
  var savedRow = false;
  final plannings = <Json>[], requests = <Json>[];
  Future<Json> Function(Json body) onPlan =
      (_) async => throw RemoteFailure(503, 'RECURRING_PLAN_UNAVAILABLE');
  Json Function(int attempt, Json body) onSave = (_, body) => saveAnswer(body);
  @override
  Future<Uint8List> read(String path) async =>
      path.endsWith('/source') ? source : objects[path]!;
  @override
  Future<void> write(String path, Uint8List bytes) async {
    objects[path] = bytes;
  }

  @override
  Future<dynamic> json(String method, String path,
      {Map<String, String>? query, Object? body}) async {
    if (method == 'PATCH') {
      return [
        {'id': 'job'}
      ];
    }
    if (path == 'rest/v1/file_import_row_receipts') {
      return [
        if (savedRow) {'row_index': 0}
      ];
    }
    if (path == 'rest/v1/household_members') return [{'id': 'member'}];
    if (path.contains('/object/list/')) {
      return objects.keys.map((s) => {'name': s.split('/').last}).toList();
    }
    throw StateError(path);
  }

  @override
  Future<Json> invoke(String name, Json body) async {
    if (name == 'save-transactions-batch') {
      if (body['planRecurringSeries'] == true) {
        plannings.add(body);
        return onPlan(body);
      }
      // As sent: the request must not change afterwards.
      requests.add(jsonDecode(jsonEncode(body)) as Json);
      return onSave(requests.length, requests.last);
    }
    check(name == 'analyze-expense', 'unexpected function');
    analyses++;
    if (needsReview) throw RemoteFailure(422, 'PDF_REVIEW_REQUIRED');
    if (isAiOff) throw RemoteFailure(403, 'AI_PROCESSING_OFF');
    if (analyses == 1 && failFirstAnalysis) {
      throw RemoteFailure(400, 'PDF_PAGE_LIMIT');
    }
    return {
      'success': true,
      'data': {
        'items': [
          {
            'date': '2025-01-02',
            'amount': analyses,
            'currency': 'EUR',
            'category': 'groceries',
            'description': 'Corner store',
            'type': 'expense',
            'merchant_auto_resolution_blocked': true
          }
        ]
      }
    };
  }
}

/// Every row saved, except the answers [other] gives by row position.
Json saveAnswer(Json body, [Map<int, Json> other = const {}]) => {
      'success': true,
      'results': [
        for (var i = 0; i < (body['transactions'] as List).length; i++)
          {'index': i, 'id': 'saved-$i', 'success': true, ...?other[i]}
      ]
    };

Json refusal(String code) =>
    {'id': '', 'success': false, 'error': 'any text', 'code': code};

Json job(String format, Uint8List bytes) => {
      'id': 'job',
      'lease': 'lease',
      'user_id': 'actor',
      'currency': 'EUR',
      'language': 'de',
      'local_date': '2025-01-02',
      'timezone': 'Europe/Berlin',
      'offset_minutes': 60,
      'format': format,
      'file_name': 'statement.$format',
      'skip_duplicates': true,
      'byte_count': bytes.length,
      'fingerprint': sha256.convert(bytes).toString(),
      'processed': 0,
      'imported': 0,
      'skipped': 0,
      'failures': 0
    };

Uint8List pdf(int pages) {
  final parts = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Count $pages /Kids [${List.generate(pages, (i) => "${i + 3} 0 R").join(" ")}] >>',
    for (var i = 0; i < pages; i++)
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] >>'
  ];
  var content = '%PDF-1.4\n';
  final offsets = <int>[];
  for (var i = 0; i < parts.length; i++) {
    offsets.add(content.length);
    content += '${i + 1} 0 obj\n${parts[i]}\nendobj\n';
  }
  final start = content.length;
  content += 'xref\n0 ${parts.length + 1}\n0000000000 65535 f \n';
  for (final offset in offsets) {
    content += '${offset.toString().padLeft(10, '0')} 00000 n \n';
  }
  return Uint8List.fromList(ascii.encode(
      '${content}trailer\n<< /Size ${parts.length + 1} /Root 1 0 R >>\nstartxref\n$start\n%%EOF\n'));
}

Future<void> main() async {
  AppLocalizations.load(Directory('lib/l10n'));
  await initializeDateFormatting();
  tzdata.initializeTimeZones();
  const headers = [
    'Date',
    'Amount',
    'Description',
    'Category',
    'Currency',
    'Type'
  ];
  const line = [
    '2025-07-01',
    '12.34',
    'Café',
    'Lebensmittel',
    'EUR',
    'expense'
  ];
  final excel = Excel.createExcel();
  excel['Sheet1'].appendRow([TextCellValue('Title')]);
  final sheet = excel['Ledger'];
  for (final row in [headers, line, line]) {
    sheet.appendRow(row.map(TextCellValue.new).toList());
  }
  final textFiles = <String, Uint8List>{
    for (final format in ['csv', 'tsv', 'txt'])
      format: Uint8List.fromList(utf8.encode([headers, line, line]
          .map((r) => r.join(format == 'csv' ? ',' : '\t'))
          .join('\n'))),
    'xls': await File('server/file_import/test/fixtures/legacy_statement.xls')
        .readAsBytes(),
    'xlsx': Uint8List.fromList(excel.encode()!)
  };
  for (final entry in textFiles.entries) {
    final api = FixtureBackend(entry.value),
        settings = job(entry.key, entry.value);
    final (:rows, series: _) =
        await worker.ImportWorker(api, settings).plan();
    // Two identical rows in one file are two transactions.
    check(rows.length == 2 && settings['skipped'] == 0,
        'identical rows or sheet selection: ${entry.key}');
    check(
        rows.every(
            (r) => r['amount'] == 12.34 && r['category'] == 'groceries'),
        'amount/category: ${entry.key}');
    check(rows.every((r) => r['clientCreatedAt'] == '2025-07-01T10:00:00.000Z'),
        'historical DST');
    check(rows.every((r) => r['accountId'] == null), 'unassigned wallet');
    api.close();
  }
  // A number is read from its cell ("1.234" as text is 1,234.00 in EUR); one
  // grouped in no known way is left for review.
  Uint8List workbook(List<CellValue> amounts) {
    final book = Excel.createExcel();
    book['Sheet1'].appendRow(headers.map(TextCellValue.new).toList());
    for (final amount in amounts) {
      book['Sheet1'].appendRow([
        TextCellValue('2025-07-01'),
        amount,
        for (final text in line.skip(2)) TextCellValue(text),
      ]);
    }
    return Uint8List.fromList(book.encode()!);
  }

  const readable = [DoubleCellValue(1.234), IntCellValue(1234)];
  final numbers = workbook([...readable, TextCellValue('1.234.567')]);
  final numbersApi = FixtureBackend(numbers);
  final amounts = [
    for (final row
        in (await worker.ImportWorker(numbersApi, job('xlsx', numbers)).plan())
            .rows)
      row['amount'],
  ];
  check(amounts.join(' ') == '1.23 1234.0 1234567.0', 'numbers: $amounts');
  numbersApi.close();
  final unread = workbook([...readable, TextCellValue('5,6,7')]);
  final unreadApi = FixtureBackend(unread);
  try {
    await worker.ImportWorker(unreadApi, job('xlsx', unread)).plan();
    throw StateError('an amount that cannot be read was accepted');
  } on worker.InvalidImport catch (error) {
    check(error.message.contains('rows need review'), error.message);
  }
  unreadApi.close();
  // Nobody looks at the columns here: payments on a second sheet would be left
  // out, and a column found by its texts alone was never confirmed.
  final months = Excel.createExcel();
  for (final (month, day) in [('July', '2025-07-01'), ('August', '2025-08-01')]) {
    for (final row in [
      ['Date', 'Amount'],
      [day, '-12.34'],
    ]) {
      months[month].appendRow(row.map(TextCellValue.new).toList());
    }
  }
  for (final (format, bytes) in [
    ('xlsx', Uint8List.fromList(months.encode()!)),
    (
      'csv',
      Uint8List.fromList(
        utf8.encode(
          'Date,Amount,Wofür\n2025-07-01,-12.34,Abendessen am See\n'
          '2025-07-02,-5.00,Fahrkarte nach Köln',
        ),
      )
    ),
  ]) {
    final api = FixtureBackend(bytes);
    try {
      await worker.ImportWorker(api, job(format, bytes)).plan();
      throw StateError('imported without the review it needs: $format');
    } on worker.InvalidImport catch (error) {
      check(error.message.contains('columns need review'), error.message);
    }
    api.close();
  }
  // The currency of a cell format counts as written: "$" is not EUR.
  final signs = await File(
          'test/features/import/data/currency_cell_formats.xlsx')
      .readAsBytes();
  final signsApi = FixtureBackend(signs);
  try {
    await worker.ImportWorker(signsApi, job('xlsx', signs)).plan();
    throw StateError('a dollar amount was read as EUR');
  } on worker.InvalidImport catch (error) {
    check(error.message.contains('rows need review'), error.message);
  }
  signsApi.close();
  // Saved by Excel on Windows (Windows-1252): 0x80 is the euro sign.
  final windows = Uint8List.fromList([
    ...latin1.encode('Date,Description,Amount\n2025-07-01,Café Müller,-12.34 '),
    0x80,
  ]);
  final windowsApi = FixtureBackend(windows);
  final windowsRow = (await worker.ImportWorker(
              windowsApi, job('csv', windows)..['currency'] = 'USD')
          .plan())
      .rows
      .single;
  check(
      windowsRow['description'] == 'Café Müller' &&
          windowsRow['currency'] == 'EUR' &&
          windowsRow['amount'] == 12.34,
      'Windows-1252: $windowsRow');
  windowsApi.close();
  // "Дата" in a Cyrillic code page: refused, not saved with wrong letters.
  final cyrillic = Uint8List.fromList([
    ...latin1.encode('Date,Description,Amount\n2025-07-01,'),
    ...[0xC4, 0xE0, 0xF2, 0xE0],
    ...latin1.encode(',-12.34'),
  ]);
  final cyrillicApi = FixtureBackend(cyrillic);
  try {
    await worker.ImportWorker(cyrillicApi, job('csv', cyrillic)).plan();
    throw StateError('a file in another code page was read');
  } on worker.InvalidImport catch (error) {
    check(error.message.contains('could not be read'), error.message);
    check(cyrillicApi.objects.isEmpty, 'an unreadable file was saved');
  }
  cyrillicApi.close();
  // A time that states its UTC offset happened on the user's day, in every kind
  // of zone the app sends: a name, an alias (summer time on that day, although
  // the file was sent in winter) and a fixed offset.
  for (final (zone, offset, time, day) in const [
    ('Asia/Tokyo', 540, '2026-10-31T23:30:00Z', '2026-11-01'),
    ('US/Pacific', -480, '2026-10-31T07:30:00Z', '2026-10-31'),
    ('UTC+05:30', 330, '2026-10-31T23:30:00Z', '2026-11-01'),
  ]) {
    final instant = Uint8List.fromList(
        utf8.encode('Date,Description,Amount\n$time,Tea,-1.00'));
    final instantApi = FixtureBackend(instant);
    final instantRow = (await worker.ImportWorker(
                instantApi,
                job('csv', instant)
                  ..['timezone'] = zone
                  ..['offset_minutes'] = offset)
            .plan())
        .rows
        .single;
    check(instantRow['date'] == day, 'day in $zone: $instantRow');
    instantApi.close();
  }
  // Neither a type nor a minus: only the preview can ask for the type. An
  // empty type column says as little as a missing one.
  for (final text in [
    'Date,Amount,Description,Currency\n2025-07-01,12.34,Café,EUR',
    'Date,Amount,Description,Currency,Type\n2025-07-01,12.34,Café,EUR,',
  ]) {
    final untyped = Uint8List.fromList(utf8.encode(text));
    final untypedApi = FixtureBackend(untyped);
    try {
      await worker.ImportWorker(untypedApi, job('csv', untyped)).plan();
      throw StateError('a file without types was read as income: $text');
    } on worker.InvalidImport catch (error) {
      check(error.message.contains('rows need review'), error.message);
      check(untypedApi.objects.isEmpty && untypedApi.requests.isEmpty,
          'a file without types was saved');
    }
    untypedApi.close();
  }
  final document = pdf(7),
      api = FixtureBackend(document)..failFirstAnalysis = true;
  final settings = job('pdf', document);
  try {
    await worker.ImportWorker(api, settings).plan();
    throw StateError('expected page fallback');
  } on worker.YieldJob {
    check(settings['pdf_chunked'] == true, 'missing PDF checkpoint');
  }
  final (:rows, series: _) =
      await worker.ImportWorker(api, settings).plan();
  check(api.analyses == 3 && rows.length == 2, 'all PDF pages covered');
  check(rows.every((r) => r['merchantAutoResolutionBlocked'] == true),
      'PDF merchant review flag');
  final cached = await worker.ImportWorker(api, settings).plan();
  check(cached.rows.length == 2 && api.analyses == 3,
      'cached plan must not reanalyze PDFs');
  // Replay page checkpoints even when the final plan upload was not acknowledged.
  settings.remove('plan_path');
  await worker.ImportWorker(api, settings).plan();
  check(api.analyses == 3, 'cached page ranges should be reused');
  api.close();
  final flagged = FixtureBackend(document)..needsReview = true;
  try {
    await worker.ImportWorker(flagged, job('pdf', document)).plan();
    throw StateError('accepted a PDF marked for human review');
  } on worker.InvalidImport {
    check(flagged.objects.isEmpty, 'flagged PDF created a save plan');
  } finally {
    flagged.close();
  }
  // AI reads a PDF. While the account has it turned off the job stops at once,
  // says why in the user's language and can be started again afterwards.
  for (final (language, text) in const [
    ('de', 'KI'),
    ('de-AT', 'KI'),
    ('zh_TW', '設定'),
    ('ja', '設定'),
    ('pt', 'AI is turned off'),
  ]) {
    final off = FixtureBackend(document)..isAiOff = true;
    final stopped = job('pdf', document)..['language'] = language;
    await worker.ImportWorker(off, stopped).run();
    check(
        stopped['status'] == 'failed' &&
            stopped['retryable'] == true &&
            off.analyses == 1 &&
            off.objects.isEmpty &&
            (stopped['error_message'] as String).contains(text),
        'AI turned off, $language: $stopped');
    off.isAiOff = false;
    await worker.ImportWorker(off, stopped..['lease'] = 'lease').run();
    check(stopped['status'] == 'completed', 'after AI was allowed: $stopped');
    off.close();
  }
  final broken = Uint8List.fromList(
      utf8.encode('Column A,Column B\nnot a date,unreadable'));
  final invalid = FixtureBackend(broken);
  try {
    await worker.ImportWorker(invalid, job('csv', broken)).plan();
    throw StateError('ambiguous mapping accepted');
  } on worker.InvalidImport {
    check(invalid.objects.isEmpty, 'invalid file produced a save plan');
  }
  invalid.close();
  await recurring();
  stdout.writeln(
      'File formats, locale, sheet selection, duplicates, DST, ambiguous mapping, PDF replay and recurring series passed.');
}

const _seriesId = '5e81e500-0000-4000-8000-000000000001';

/// Three monthly payments (rows 0, 1 and 3) around an ordinary row.
final _file = Uint8List.fromList(utf8.encode([
  'Date,Amount,Description,Category,Currency,Type',
  '2025-01-05,9.99,Müzik,entertainment,EUR,expense',
  '2025-02-05,9.99,Müzik,entertainment,EUR,expense',
  '2025-02-07,4.00,Kahve,groceries,EUR,expense',
  '2025-03-05,9.99,Müzik,entertainment,EUR,expense',
].join('\n')));

Json _plan(List<int> rows) => {
      'success': true,
      'plan': {
        'today': '2025-03-10',
        'series': [
          {
            'seriesId': _seriesId,
            'rowIndexes': rows,
            'frequency': 'monthly',
            'interval': 1,
            'firstDate': '2025-01-05',
            'lastDate': '2025-03-05',
            'existingRecurringId': null,
            'paymentCount': rows.length,
            'ended': false,
            'endDate': null,
            'nextOccurrenceDate': '2025-04-05'
          }
        ]
      }
    };

List<int> _seriesRows(Json request) => [
      for (final (index, row) in (request['transactions'] as List).indexed)
        if ((row as Json)['recurringImport'] != null) index
    ];

String _withoutSeries(Json request) => jsonEncode({
      ...request,
      'recurringSeries': null,
      'transactions': [
        for (final row in request['transactions'] as List)
          {...row as Json}..remove('recurringImport')
      ]
    });

Future<void> recurring() async {
  FixtureBackend planned() =>
      FixtureBackend(_file)..onPlan = (_) async => _plan([0, 1, 3]);
  Json fresh() => job('csv', _file);
  // Each run claims the job with a lease of its own.
  Future<void> run(FixtureBackend api, Json job) =>
      worker.ImportWorker(api, job..['lease'] = 'lease').run();

  // Every row is planned as it is saved, and the plan survives a restart.
  var api = planned()..onSave = (_, __) => throw RemoteFailure(502);
  var settings = fresh();
  await run(api, settings);
  check(settings['failures'] == 1 && settings['processed'] == 0,
      'an unanswered request is tried again');
  api.onPlan = (_) async => throw StateError('planned again for a retry');
  api.onSave = (_, body) => {
        ...saveAnswer(body, {
          0: {
            'id': '',
            'success': false,
            'duplicate': true,
            'duplicateKind': 'request',
            'recurring': {
              'seriesId': _seriesId,
              'recurringId': null,
              'link': 'replayed'
            }
          },
          1: {
            'id': '',
            'success': false,
            'duplicate': true,
            'duplicateKind': 'recurring_occurrence'
          }
        }),
        // A replay can leave the series and its end open.
        'recurringSeries': [
          {
            'seriesId': _seriesId,
            'status': 'replayed',
            'recurringId': null,
            'endDate': null
          }
        ]
      };
  await run(api, settings);
  check(jsonEncode(api.requests[0]) == jsonEncode(api.requests[1]),
      'a retry sends the same request');
  final request = api.requests.last;
  check(
      jsonEncode(api.plannings.single['rows']) ==
          jsonEncode([
            for (final row in request['transactions'] as List)
              {...row as Json}
                ..remove('recurringImport')
                ..remove('idempotencyKey')
          ]),
      'the planned rows are the saved rows');
  check(api.plannings.single['userId'] == 'actor', 'the plan names its user');
  check(
      _seriesRows(request).join() == '013' &&
          (request['transactions'] as List)
              .every((row) => row['isRecurring'] == false) &&
          jsonEncode(request['recurringSeries']) ==
              jsonEncode([
                {
                  'seriesId': _seriesId,
                  'frequency': 'monthly',
                  'interval': 1,
                  'firstDate': '2025-01-05',
                  'lastDate': '2025-03-05',
                  'existingRecurringId': null
                }
              ]),
      'the request names the series: $request');
  check(
      settings['status'] == 'completed' &&
          settings['total'] == 4 &&
          settings['imported'] == 3 &&
          settings['skipped'] == 1,
      'an already recorded payment is skipped: $settings');

  // A row the user deleted since names its transaction, unless it belongs to
  // a series: final either way, and nothing is sent again.
  api = planned()
    ..onSave = (_, body) => saveAnswer(body, {
          for (var i = 0; i < (body['transactions'] as List).length; i++)
            i: {
              'id': _seriesRows(body).contains(i) ? '' : 'deleted-$i',
              'success': false,
              'duplicate': true,
              'duplicateKind': 'request'
            }
        });
  settings = fresh();
  await run(api, settings);
  check(
      settings['status'] == 'completed' &&
          settings['processed'] == 4 &&
          settings['failures'] == 0 &&
          api.requests.length == 1,
      'rows deleted since are final: $settings');

  // Without a plan every row is a normal transaction, without a retry.
  for (final fail in <Future<Json> Function(Json)>[
    (_) async => throw RemoteFailure(503, 'RECURRING_PLAN_UNAVAILABLE'),
    (_) async => throw RemoteFailure(400),
    (_) async => throw const SocketException('offline'),
    (_) async => {'success': true, 'plan': null},
  ]) {
    api = FixtureBackend(_file)..onPlan = fail;
    settings = fresh();
    await run(api, settings);
    check(
        settings['status'] == 'completed' &&
            settings['imported'] == 4 &&
            !api.requests.single.containsKey('recurringSeries') &&
            _seriesRows(api.requests.single).isEmpty,
        'no plan: $settings');
  }

  // Rows final for this plan are saved as normal transactions at once.
  api = planned()
    ..onSave = (attempt, body) => attempt == 1
        ? saveAnswer(body, {
            0: refusal('RECURRING_SERIES_ROW_MISMATCH'),
            1: {
              'success': false,
              'duplicate': true,
              'duplicateKind': 'recurring_occurrence'
            }
          })
        : saveAnswer(body, {
            for (final i in [1, 2, 3])
              i: {
                'success': false,
                'duplicate': true,
                'duplicateKind': 'request'
              }
          });
  settings = fresh();
  await run(api, settings);
  check(
      api.requests.length == 2 &&
          _seriesRows(api.requests.last).join() == '13' &&
          _withoutSeries(api.requests.first) ==
              _withoutSeries(api.requests.last) &&
          settings['status'] == 'completed' &&
          settings['imported'] == 3 &&
          settings['skipped'] == 1,
      'only refused rows leave the series: $settings');

  // A request refused as a whole is sent again without its series.
  api = planned()
    ..onSave = (attempt, body) => attempt == 1
        ? throw RemoteFailure(400, 'RECURRING_SERIES_INVALID')
        : saveAnswer(body);
  settings = fresh();
  await run(api, settings);
  check(
      settings['imported'] == 4 &&
          _seriesRows(api.requests.last).isEmpty &&
          !api.requests.last.containsKey('recurringSeries'),
      'an invalid series: $settings');

  // A series that cannot be saved ends as normal transactions, long before
  // the job stops for good.
  api = planned()
    ..onSave = (_, body) => saveAnswer(body, {
          for (final i in _seriesRows(body))
            i: refusal('RECURRING_SERIES_SAVE_FAILED')
        });
  settings = fresh();
  for (var attempt = 1; attempt <= 2; attempt++) {
    await run(api, settings);
    check(settings['failures'] == attempt && _seriesRows(api.requests.last).length == 3,
        'save failure $attempt: $settings');
  }
  await run(api, settings);
  check(
      settings['status'] == 'completed' &&
          settings['imported'] == 4 &&
          api.requests.length == 4 &&
          _seriesRows(api.requests.last).isEmpty,
      'third save failure: $settings');

  // A lost Space ends the job; it never becomes a normal import.
  for (final lost in [
    planned()
      ..onPlan = ((_) async => throw RemoteFailure(403, 'UNAUTHORIZED')),
    planned()
      ..onSave = (_, body) =>
          saveAnswer(body, {0: refusal('IMPORT_RECURRING_UNAUTHORIZED')}),
  ]) {
    settings = fresh()..['household_id'] = 'space';
    await run(lost, settings);
    check(
        settings['status'] == 'failed' &&
            settings['retryable'] == false &&
            settings['error_message'].contains('access to this Space') &&
            lost.requests.length <= 1,
        'lost Space: $settings');
  }

  // Jobs in progress at release. An older plan left rows out, so it is made
  // again unless one of its rows was saved.
  final oldPlan = Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode([
    {'amount': 9.99, 'isRecurring': true},
    {'amount': 4.0, 'isRecurring': false},
    {'amount': 5.0, 'isRecurring': false}
  ]))));
  for (final (processed, savedRow) in [(0, false), (0, true), (1, false)]) {
    api = planned()
      ..savedRow = savedRow
      ..objects['old'] = oldPlan;
    settings = fresh()
      ..['plan_path'] = 'old'
      ..['total'] = 3
      ..['processed'] = processed;
    await run(api, settings);
    final sent = api.requests.single['transactions'] as List;
    check(
        settings['status'] == 'completed' &&
            (processed == 0 && !savedRow
                ? sent.length == 4 && settings['total'] == 4
                : api.plannings.isEmpty &&
                    sent.length == 3 - processed &&
                    sent.last['amount'] == 5.0 &&
                    sent.last['idempotencyKey'] == 'file-import-v1:job:2'),
        'older plan, $processed processed, saved $savedRow: $settings');
  }
}
