import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/import/data/import_recurring_plan.dart';

Map<String, dynamic> _series(String id, List<int> rows) => {
  'seriesId': id,
  'rowIndexes': rows,
  'frequency': 'monthly',
  'interval': 1,
  'firstDate': '2026-01-05',
  'lastDate': '2026-03-05',
  'existingRecurringId': null,
  'paymentCount': rows.length,
  'ended': false,
  'endDate': null,
  'nextOccurrenceDate': '2026-04-05',
};

Map<String, dynamic> _plan(List<Object?> series) => {
  'success': true,
  'plan': {'today': '2026-03-20', 'series': series},
};

ImportChunk _chunk(int count, {int saveFailures = 0}) {
  final plan = readRecurringPlan(
    _plan([_series('a', List.generate(count, (i) => i))]),
    count,
  )!;
  return ImportChunk(
    rows: assignRecurringSeries([
      for (var i = 0; i < count; i++) {'amount': 5, 'idempotencyKey': 'key-$i'},
    ], plan),
    series: [for (final item in plan) item.toRequest()],
    saveFailures: saveFailures,
  );
}

Map<String, dynamic> _saved(int index) => {'index': index, 'success': true};
Map<String, dynamic> _refused(int index, String code) => {
  'index': index,
  'success': false,
  'error': 'any text',
  'code': code,
};
Map<String, dynamic> _duplicate(int index, String kind) => {
  'index': index,
  'id': '',
  'success': false,
  'duplicate': true,
  'duplicateKind': kind,
};

void main() {
  test('a plan that cannot be used is no plan', () {
    expect(readRecurringPlan(_plan([]), 3), isEmpty);
    expect(
      readRecurringPlan(
        _plan([
          _series('a', [0, 2]),
        ]),
        3,
      ),
      hasLength(1),
    );
    for (final answer in [
      null,
      'text',
      {'success': false, 'plan': null},
      // An older server saves nothing and answers for `transactions`.
      {'success': true, 'results': <Object?>[]},
      _plan([
        _series('a', [0, 3]),
      ]),
      _plan([
        _series('a', [0, 1]),
        _series('b', [1, 2]),
      ]),
      _plan([
        _series('a', [0, 1]),
        _series('a', [2]),
      ]),
      _plan([
        {
          ..._series('a', [0, 1]),
          'frequency': 'hourly',
        },
      ]),
      _plan([
        {
          ..._series('a', [0, 1]),
          'interval': 0,
        },
      ]),
      _plan([
        {
          ..._series('a', [0, 1]),
          'firstDate': null,
        },
      ]),
    ]) {
      expect(readRecurringPlan(answer, 3), isNull, reason: '$answer');
    }
  });

  test('a request names only the series of its rows, copied from the plan', () {
    final plan = readRecurringPlan(
      _plan([
        _series('a', [0, 1]),
        _series('b', [2]),
      ]),
      4,
    )!;
    final rows = assignRecurringSeries([
      for (var i = 0; i < 4; i++) {'amount': i},
    ], plan);
    expect(
      [for (final row in rows) row['recurringImport']],
      [
        {'seriesId': 'a'},
        {'seriesId': 'a'},
        {'seriesId': 'b'},
        null,
      ],
    );
    final chunk = ImportChunk(
      rows: rows.sublist(2),
      series: [for (final item in plan) item.toRequest()],
    );
    expect(chunk.requestSeries, [
      {
        'seriesId': 'b',
        'frequency': 'monthly',
        'interval': 1,
        'firstDate': '2026-01-05',
        'lastDate': '2026-03-05',
        'existingRecurringId': null,
      },
    ]);
  });

  test('every answer has one meaning, whatever its text or empty id', () {
    final (chunk, step) = _chunk(5).read({
      'results': [
        _saved(0),
        _duplicate(1, 'request'),
        _duplicate(2, 'semantic'),
        _duplicate(3, 'recurring_occurrence'),
        {'index': 4, 'success': false, 'error': 'Invalid category'},
      ],
    });
    expect(step, ImportChunkStep.done);
    expect(chunk.outcomes, {
      0: ImportRowOutcome.imported,
      1: ImportRowOutcome.imported,
      2: ImportRowOutcome.skipped,
      3: ImportRowOutcome.alreadyRecorded,
      4: ImportRowOutcome.failed,
    });
  });

  test('only refused rows leave their series; the request keeps its keys', () {
    for (final code in [
      'RECURRING_SERIES_UNKNOWN',
      'RECURRING_SERIES_DATE_OUTSIDE_SPAN',
      'RECURRING_SERIES_ROW_MISMATCH',
      'RECURRING_SERIES_SPLIT_INVALID',
      'IMPORT_RECURRING_INVALID_INPUT',
    ]) {
      final first = _chunk(3);
      final (again, step) = first.read({
        'results': [
          _duplicate(0, 'recurring_occurrence'),
          _refused(1, code),
          _saved(2),
        ],
      });
      expect(step, ImportChunkStep.resend, reason: code);
      expect(
        [for (final row in again.rows) row['idempotencyKey']],
        ['key-0', 'key-1', 'key-2'],
      );
      expect(
        [for (final row in again.rows) row['recurringImport'] != null],
        [true, false, true],
      );
      // The saved row now answers as a replay: its first answer counts.
      final (done, last) = again.read({
        'results': [
          _duplicate(0, 'semantic'),
          _saved(1),
          _duplicate(2, 'request'),
        ],
      });
      expect(last, ImportChunkStep.done);
      expect(done.outcomes, {
        0: ImportRowOutcome.alreadyRecorded,
        1: ImportRowOutcome.imported,
        2: ImportRowOutcome.imported,
      });
    }
  });

  test('a series that cannot be saved is retried, then saved as normal', () {
    final failed = {
      'results': [_saved(0), _refused(1, 'RECURRING_SERIES_SAVE_FAILED')],
    };
    var chunk = _chunk(2);
    for (final failures in [1, 2]) {
      final (next, step) = chunk.read(failed);
      expect(step, ImportChunkStep.retry);
      expect(next.saveFailures, failures);
      expect(next.rows, chunk.rows);
      chunk = next;
    }
    final (normal, step) = chunk.read(failed);
    expect(step, ImportChunkStep.resend);
    expect(
      [for (final row in normal.rows) row['recurringImport'] != null],
      [true, false],
    );
  });

  test('an incomplete answer is retried unchanged and never counted', () {
    final chunk = _chunk(2, saveFailures: 2);
    for (final answer in [
      null,
      {'success': true},
      {
        'results': [_saved(0)],
      },
      {
        'results': [_saved(0), _saved(0)],
      },
      {
        'results': [_saved(0), _saved(2)],
      },
    ]) {
      final (next, step) = chunk.read(answer);
      expect(step, ImportChunkStep.retry);
      expect(next, same(chunk));
    }
  });

  test('a lost right to the series holds only the rows without an answer', () {
    final (next, step) = _chunk(3).read({
      'results': [
        _refused(1, 'IMPORT_RECURRING_UNAUTHORIZED'),
        _saved(0),
        _refused(2, 'RECURRING_SERIES_UNKNOWN'),
      ],
    });
    expect(step, ImportChunkStep.noAccess);
    expect(next.outcomes, {0: ImportRowOutcome.imported});
  });

  test('without its series a request can no longer ask for one', () {
    final chunk = _chunk(2).asNormalRows();
    expect(chunk.hasSeries, isFalse);
    expect(chunk.requestSeries, isEmpty);
    // A code that names a series on a plain row cannot loop.
    final (_, step) = chunk.read({
      'results': [_saved(0), _refused(1, 'RECURRING_SERIES_UNKNOWN')],
    });
    expect(step, ImportChunkStep.done);
  });
}
