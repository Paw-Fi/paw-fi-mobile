/// Recurring series in a file import: the plan the server makes for the file's
/// rows (`planRecurringSeries` of save-transactions-batch) and what its answer
/// to a request with series rows means. Shared by the wizard and the
/// background worker, so it stays free of Flutter.
library;

/// The most rows the server plans at once.
const int maxRecurringPlanRows = 5000;

/// A series the server could not save is retried; from this answer on, its
/// rows are saved as normal transactions.
const int maxRecurringSaveFailures = 3;

const _frequencies = {'daily', 'weekly', 'biweekly', 'monthly', 'yearly'};

/// Final for this plan: the row is saved as a normal transaction instead.
const _refusedCodes = {
  'RECURRING_SERIES_UNKNOWN',
  'RECURRING_SERIES_DATE_OUTSIDE_SPAN',
  'RECURRING_SERIES_ROW_MISMATCH',
  'RECURRING_SERIES_SPLIT_INVALID',
  'IMPORT_RECURRING_INVALID_INPUT',
};

const _saveFailedCode = 'RECURRING_SERIES_SAVE_FAILED';

/// The whole request is refused (HTTP 400): none of its rows was saved.
const importSeriesInvalidCode = 'RECURRING_SERIES_INVALID';

/// The user may no longer add to the series: held like a lost Space.
const importSeriesNoAccessCode = 'IMPORT_RECURRING_UNAUTHORIZED';

class ImportRecurringSeries {
  const ImportRecurringSeries({
    required this.id,
    required this.rowIndexes,
    required this.frequency,
    required this.interval,
    required this.firstDate,
    required this.lastDate,
    this.existingRecurringId,
    this.ended = false,
    this.nextOccurrenceDate,
  });

  final String id;

  /// Positions in the planned rows.
  final List<int> rowIndexes;
  final String frequency;
  final int interval;
  final String firstDate;
  final String lastDate;

  /// Set when the rows belong to a series the user already has.
  final String? existingRecurringId;
  final bool ended;
  final String? nextOccurrenceDate;

  /// The `recurringSeries` entry of a save request.
  Map<String, dynamic> toRequest() => {
    'seriesId': id,
    'frequency': frequency,
    'interval': interval,
    'firstDate': firstDate,
    'lastDate': lastDate,
    'existingRecurringId': existingRecurringId,
  };
}

/// The series of a planning answer for [rowCount] rows, or null when the
/// answer cannot be used: then every row is a normal transaction.
List<ImportRecurringSeries>? readRecurringPlan(dynamic answer, int rowCount) {
  final plan = answer is Map && answer['success'] == true
      ? answer['plan']
      : null;
  final raw = plan is Map ? plan['series'] : null;
  if (raw is! List) return null;
  final series = <ImportRecurringSeries>[];
  final ids = <String>{};
  final planned = <int>{};
  for (final item in raw) {
    if (item is! Map) return null;
    final id = item['seriesId'];
    final indexes = item['rowIndexes'];
    final frequency = item['frequency'];
    final interval = item['interval'];
    final firstDate = item['firstDate'];
    final lastDate = item['lastDate'];
    final existing = item['existingRecurringId'];
    final next = item['nextOccurrenceDate'];
    if (id is! String ||
        id.isEmpty ||
        !ids.add(id) ||
        indexes is! List ||
        indexes.isEmpty ||
        frequency is! String ||
        !_frequencies.contains(frequency) ||
        interval is! int ||
        interval < 1 ||
        firstDate is! String ||
        lastDate is! String ||
        existing is! String? ||
        next is! String?) {
      return null;
    }
    for (final index in indexes) {
      if (index is! int ||
          index < 0 ||
          index >= rowCount ||
          !planned.add(index)) {
        return null;
      }
    }
    series.add(
      ImportRecurringSeries(
        id: id,
        rowIndexes: List.unmodifiable(indexes.cast<int>()),
        frequency: frequency,
        interval: interval,
        firstDate: firstDate,
        lastDate: lastDate,
        existingRecurringId: existing,
        ended: item['ended'] == true,
        nextOccurrenceDate: next,
      ),
    );
  }
  return series;
}

/// [rows] with each planned row naming its series.
List<Map<String, dynamic>> assignRecurringSeries(
  List<Map<String, dynamic>> rows,
  List<ImportRecurringSeries> series,
) {
  final seriesOf = {
    for (final item in series)
      for (final index in item.rowIndexes) index: item.id,
  };
  return [
    for (final (index, row) in rows.indexed)
      if (seriesOf[index] case final id?)
        {
          ...row,
          'recurringImport': {'seriesId': id},
        }
      else
        row,
  ];
}

enum ImportRowOutcome {
  imported,

  /// Stored before this import.
  skipped,

  /// The series already records this payment. Counts as skipped.
  alreadyRecorded,

  /// Refused for a reason of its own, as without a series.
  failed,
}

enum ImportChunkStep {
  /// Every row has its final outcome.
  done,

  /// Send [ImportChunk.rows] again now: refused rows left their series.
  resend,

  /// Send the same request again later.
  retry,

  /// Hold for review: the user may no longer add to a series.
  noAccess,
}

/// One save request of an import. Its rows keep their order and keys for good:
/// the server knows a row it already saved by its key.
class ImportChunk {
  const ImportChunk({
    required this.rows,
    required this.series,
    this.outcomes = const {},
    this.saveFailures = 0,
  });

  final List<Map<String, dynamic>> rows;

  /// `recurringSeries` entries of the whole import; [requestSeries] sends only
  /// those a row of this chunk names.
  final List<Map<String, dynamic>> series;

  /// First final outcome of each row, kept when the chunk is sent again.
  final Map<int, ImportRowOutcome> outcomes;

  /// How often the server answered that a series could not be saved.
  final int saveFailures;

  static String? _seriesId(Map<String, dynamic> row) =>
      (row['recurringImport'] as Map?)?['seriesId'] as String?;

  bool get hasSeries => rows.any((row) => _seriesId(row) != null);

  List<Map<String, dynamic>> get requestSeries {
    final named = rows.map(_seriesId).toSet();
    return [
      for (final item in series)
        if (named.contains(item['seriesId'])) item,
    ];
  }

  /// The same request with the rows at [indexes], or all, saved as normal
  /// transactions.
  ImportChunk asNormalRows([Set<int>? indexes]) => ImportChunk(
    rows: [
      for (final (index, row) in rows.indexed)
        if (indexes == null || indexes.contains(index))
          {...row}..remove('recurringImport')
        else
          row,
    ],
    series: series,
    outcomes: outcomes,
    saveFailures: saveFailures,
  );

  /// This chunk after the server's [answer], and what to do with it.
  (ImportChunk, ImportChunkStep) read(dynamic answer) {
    final results = answer is Map ? answer['results'] : null;
    if (results is! List) return (this, ImportChunkStep.retry);
    final answered = <int>{};
    final next = {...outcomes};
    final refused = <int>{}, unsaved = <int>{};
    var hasAccess = true;
    for (final result in results) {
      final index = result is Map ? result['index'] : null;
      if (index is! int ||
          index < 0 ||
          index >= rows.length ||
          !answered.add(index)) {
        return (this, ImportChunkStep.retry);
      }
      if (isSettled(index)) continue;
      final code = result['code'];
      if (code == importSeriesNoAccessCode) {
        hasAccess = false;
        continue;
      }
      final isSeriesRow = _seriesId(rows[index]) != null;
      if (result['success'] == true ||
          (result['duplicate'] == true &&
              result['duplicateKind'] == 'request')) {
        next[index] = ImportRowOutcome.imported;
      } else if (result['duplicate'] == true) {
        next[index] = result['duplicateKind'] == 'recurring_occurrence'
            ? ImportRowOutcome.alreadyRecorded
            : ImportRowOutcome.skipped;
      } else if (isSeriesRow && _refusedCodes.contains(code)) {
        refused.add(index);
      } else if (isSeriesRow && code == _saveFailedCode) {
        unsaved.add(index);
      } else {
        next[index] = ImportRowOutcome.failed;
      }
    }
    if (answered.length != rows.length) return (this, ImportChunkStep.retry);
    final failures = saveFailures + (unsaved.isEmpty ? 0 : 1);
    if (failures >= maxRecurringSaveFailures) {
      refused.addAll(unsaved);
      unsaved.clear();
    }
    final chunk = ImportChunk(
      rows: rows,
      series: series,
      outcomes: next,
      saveFailures: failures,
    );
    if (!hasAccess) return (chunk, ImportChunkStep.noAccess);
    if (refused.isNotEmpty) {
      return (chunk.asNormalRows(refused), ImportChunkStep.resend);
    }
    return (
      chunk,
      unsaved.isEmpty ? ImportChunkStep.done : ImportChunkStep.retry,
    );
  }

  /// Whether the row at [index] is stored or was skipped for good.
  bool isSettled(int index) =>
      outcomes[index] != null && outcomes[index] != ImportRowOutcome.failed;

  int count(ImportRowOutcome outcome) =>
      outcomes.values.where((value) => value == outcome).length;
}
