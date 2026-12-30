import 'dart:async';
import 'dart:collection';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/pockets/data/pockets_months_reader.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthException, PostgrestException;

typedef PocketsMonthPayload = Map<String, dynamic>;

/// Transient failures a later read can succeed after: network and timeouts,
/// 5xx, server-side Postgres classes (connection 08, transaction rollback 40,
/// insufficient resources 53, cancelled/timed-out statement 57, internal XX),
/// PostgREST connection errors, and auth/session failures (HTTP 401, JWT
/// errors PGRST30x, GoTrue session errors), which succeed once the session is
/// refreshed. Permission (42501), invalid input (22023) and other client
/// errors are not.
bool isRetryablePocketsMonthReadError(Object error) {
  if (ErrorHandler.isRetryable(error) || error is AuthException) return true;
  if (error is! PostgrestException) return false;
  final code = error.code?.trim().toUpperCase() ?? '';
  final httpStatus = int.tryParse(code);
  if (httpStatus != null &&
      (httpStatus == 401 || (httpStatus >= 500 && httpStatus <= 599))) {
    return true;
  }
  return code.length == 5 &&
          const {'08', '40', '53', '57', 'XX'}.contains(code.substring(0, 2)) ||
      code.startsWith('PGRST00') ||
      code.startsWith('PGRST30');
}

/// Identity of one `get_pockets_month_v4` read: exactly the RPC arguments.
String pocketsMonthRequestKey({
  required String userId,
  required String scope,
  required String? householdId,
  required String budgetMonth,
  required String currency,
  required bool includeProjectedRecurring,
  required bool allowCurrencyFallback,
}) => [
  userId,
  scope,
  householdId ?? '',
  budgetMonth,
  currency.trim().toUpperCase(),
  includeProjectedRecurring,
  allowCurrencyFallback,
].join('|');

/// App-wide gate for Pocket month reads.
///
/// - Overlapping identical reads share one network call, whichever provider
///   instance issued them. A read started before the latest [invalidate]
///   (a refresh signal) is not shared with later callers, so a reload after a
///   change never receives a response computed before it.
/// - At most [maxConcurrent] reads are on the network; queued foreground
///   reads start before queued background reads.
/// - Months that are waiting go out together in one request. A change reloads
///   every month on show at the same moment, so a background read waits
///   [gatherFor] for the others. A month whose last read failed goes alone, so
///   one the server cannot answer in time never keeps the others from loading.
/// - After a retryable failure, automatic reads of that key are refused until
///   a capped exponential backoff expires. A non-retryable failure refuses
///   automatic reads until an explicit (forced) read or [resetBackoff].
class PocketsMonthRequestGate {
  PocketsMonthRequestGate({
    this.maxConcurrent = defaultMaxConcurrent,
    this.backoffSteps = defaultBackoffSteps,
    this.sendTimeout = defaultSendTimeout,
    this.gatherFor = defaultGatherFor,
    this.monthsReader,
    DateTime Function()? clock,
    bool Function(Object error)? isRetryable,
  }) : _clock = clock ?? DateTime.now,
       _isRetryable = isRetryable ?? isRetryablePocketsMonthReadError;

  /// Two reads keep a single device from stacking slow statements on the
  /// database (one user had ~12 in flight), while the visible month, which
  /// jumps the queue, still waits for at most one running read.
  static const defaultMaxConcurrent = 2;

  /// The first step absorbs a burst of refresh signals and short blips; later
  /// steps stay longer than the 8 s statement timeout so a degraded backend
  /// sees at most one automatic read per key and minute.
  static const defaultBackoffSteps = <Duration>[
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 60),
  ];

  /// Neither `supabase.rpc` nor the HTTP client bounds a read, so a half-open
  /// connection (for example after a Wi-Fi to cellular switch) would hold its
  /// slot forever and, with two slots, stop every Pocket month read. 20 s is
  /// more than twice the 8 s server statement timeout, so a slow read that
  /// the server still answers is not cut off, while a dead connection frees
  /// its slot within one user-visible wait. The timeout is retryable: the key
  /// backs off like any other transient failure.
  static const defaultSendTimeout = Duration(seconds: 20);

  /// Personal follows the Spaces by up to 20 ms: it also waits for its pending
  /// rows to be replaced.
  static const defaultGatherFor = Duration(milliseconds: 40);

  final int maxConcurrent;
  final List<Duration> backoffSteps;
  final Duration sendTimeout;
  final Duration gatherFor;

  /// Reads months that say what they [run] for; null reads each by itself.
  final PocketsMonthsReader? monthsReader;
  final DateTime Function() _clock;
  final bool Function(Object error) _isRetryable;

  final _shared = <String, _GateRequest>{};
  final _queue = ListQueue<_GateRequest>();
  final _failures = <String, _GateFailure>{};
  Timer? _gathering;
  int _running = 0;
  int _epoch = 0;

  /// Reads currently on the network.
  int get runningCount => _running;

  /// Starts a new sharing epoch; reads already sent are not joined again.
  void invalidate() => _epoch++;

  /// Lets automatic reads retry every key immediately. Returns whether any
  /// key was backing off.
  bool resetBackoff() {
    final hadFailures = _failures.isNotEmpty;
    _failures.clear();
    return hadFailures;
  }

  /// Error of [key]'s latest failure while automatic reads must not resend it.
  Object? blockingError(String key) {
    final failure = _failures[key];
    if (failure == null) return null;
    final retryAt = failure.retryAt;
    if (retryAt != null && !_clock().isBefore(retryAt)) return null;
    return failure.error;
  }

  /// [isUnchanged]: the server's month is the one read last, so that answer
  /// does while it is kept.
  Future<PocketsMonthPayload> run(
    String key,
    Future<PocketsMonthPayload> Function() send, {
    PocketsMonthAsk? ask,
    bool highPriority = false,
    bool force = false,
    bool isUnchanged = false,
  }) {
    final kept = isUnchanged ? monthsReader?.kept(key) : null;
    if (kept != null) return Future.value(kept);
    final existing = _shared[key];
    if (existing != null &&
        (!existing.isStarted || (!force && existing.epoch == _epoch))) {
      if (highPriority && !existing.highPriority) {
        existing.highPriority = true;
        _startQueued();
      }
      return existing.completer.future;
    }
    if (!force) {
      final blocking = blockingError(key);
      if (blocking != null) return Future.error(blocking);
    }
    final request = _GateRequest(key, send, ask, _epoch, highPriority);
    _shared[key] = request;
    _queue.add(request);
    if (_gathers(request)) {
      _gathering ??= Timer(gatherFor, () {
        _gathering = null;
        _startQueued();
      });
    }
    _startQueued();
    return request.completer.future;
  }

  bool _gathers(_GateRequest request) =>
      _isReadByReader(request) && !request.highPriority;

  void _startQueued() {
    while (_running < maxConcurrent) {
      final batch = _nextBatch();
      if (batch.isEmpty) return;
      for (final request in batch) {
        _queue.remove(request);
        request.isStarted = true;
      }
      _running++;
      unawaited(_send(batch));
    }
  }

  bool _isReadByReader(_GateRequest request) =>
      request.ask != null && (monthsReader?.isAvailable ?? false);

  /// The next read, foreground first, with the waiting ones it can take along.
  /// A month on screen doesn't wait for the ones that are not.
  List<_GateRequest> _nextBatch() {
    final ready = _gathering == null
        ? _queue
        : _queue.where((request) => !_gathers(request));
    if (ready.isEmpty) return const [];
    final first = ready.firstWhere(
      (request) => request.highPriority,
      orElse: () => ready.first,
    );
    bool travels(_GateRequest request) =>
        _isReadByReader(request) &&
        request.ask!.userId == first.ask!.userId &&
        request.highPriority == first.highPriority &&
        !_failures.containsKey(request.key);
    if (!travels(first)) return [first];
    return ready
        .where(travels)
        .take(PocketsMonthsReader.maxMonths)
        .toList(growable: false);
  }

  Future<List<PocketsMonthReply>> _read(List<_GateRequest> batch) async =>
      _isReadByReader(batch.first)
      ? monthsReader!.read([
          for (final request in batch) (request.key, request.ask!),
        ])
      : [(month: await batch.single.send(), error: null)];

  Future<void> _send(List<_GateRequest> batch) async {
    List<PocketsMonthReply> replies;
    StackTrace stackTrace = StackTrace.empty;
    try {
      // The abandoned request may still finish later; its result is ignored.
      replies = await _read(batch).timeout(sendTimeout);
    } catch (error, trace) {
      replies = [for (final _ in batch) (month: null, error: error)];
      stackTrace = trace;
    }
    _running--;
    for (final (index, request) in batch.indexed) {
      final (:month, :error) = replies[index];
      if (error == null && month == null) {
        // The server had no time left for this month: ask again.
        request.isStarted = false;
        _queue.add(request);
        continue;
      }
      if (error == null) {
        _failures.remove(request.key);
      } else {
        _recordFailure(request.key, error);
      }
      if (identical(_shared[request.key], request)) _shared.remove(request.key);
    }
    _startQueued();
    for (final (index, request) in batch.indexed) {
      final (:month, :error) = replies[index];
      if (month != null) {
        request.completer.complete(month);
      } else if (error != null) {
        request.completer.completeError(error, stackTrace);
      }
    }
  }

  void _recordFailure(String key, Object error) {
    if (!_isRetryable(error)) {
      _failures[key] = _GateFailure(error, retryAt: null, count: 1);
      return;
    }
    final count = (_failures[key]?.count ?? 0) + 1;
    final step = backoffSteps[(count - 1).clamp(0, backoffSteps.length - 1)];
    _failures[key] = _GateFailure(
      error,
      retryAt: _clock().add(step),
      count: count,
    );
  }
}

class _GateRequest {
  _GateRequest(this.key, this.send, this.ask, this.epoch, this.highPriority);

  final String key;
  final Future<PocketsMonthPayload> Function() send;
  final PocketsMonthAsk? ask;
  final int epoch;
  bool highPriority;
  bool isStarted = false;
  final completer = Completer<PocketsMonthPayload>();
}

class _GateFailure {
  _GateFailure(this.error, {required this.retryAt, required this.count});

  final Object error;

  /// Null: not retried automatically (non-retryable error).
  final DateTime? retryAt;
  final int count;
}

final pocketsMonthRequestGateProvider = Provider<PocketsMonthRequestGate>(
  (ref) => PocketsMonthRequestGate(
    monthsReader: PocketsMonthsReader(
      (userId, months) => supabase.rpc(
        'read_pocket_months_v1',
        params: {'p_user_id': userId, 'p_months': months},
      ),
    ),
  ),
);

/// The budget month the Pockets page shows; its reads go first.
final pocketsForegroundMonthProvider = StateProvider<DateTime?>((ref) => null);

/// Publishes [month] as the foreground month on the next [schedule]d frame
/// and returns the cleanup that withdraws it when the page hides, disposes or
/// moves on, unless another month has replaced it by then. Writes are
/// deferred because a provider must not change while widgets build.
void Function() publishPocketsForegroundMonth(
  StateController<DateTime?> foreground,
  DateTime month, {
  required void Function(void Function(Duration) callback) schedule,
}) {
  schedule((_) {
    if (foreground.mounted) foreground.state = month;
  });
  return () => schedule((_) {
    if (foreground.mounted && foreground.state == month) {
      foreground.state = null;
    }
  });
}
