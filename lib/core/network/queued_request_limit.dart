import 'dart:async';

import 'package:http/http.dart' as http;

/// How long a request sent for a queued change may stay without an answer.
/// After that the attempt has failed: the change stays queued and is sent
/// again. The server may still store the unanswered request; every queued
/// change is written to be sent twice.
const Duration queuedRequestTimeLimit = Duration(seconds: 60);

final Object _zoneKey = Object();

/// The time limit on the requests of one queued change while it is sent.
class QueuedRequestLimit {
  QueuedRequestLimit(this.limit);

  /// How long each request may stay without an answer.
  final Duration limit;

  static final _running = <QueuedRequestLimit>{};

  QueuedRequestLimit? _outer;
  final _waiting = <Completer<http.StreamedResponse>>{};
  TimeoutException? _unanswered;
  bool _hasEnded = false;

  /// Set once a request got no answer in time. The library that made the
  /// request may report that in its own wrapping, or as something else.
  TimeoutException? get unanswered => _unanswered;

  /// Runs [send] with the limit on every request it makes through a
  /// [QueuedRequestLimitClient]. A limit run inside another one replaces it.
  /// The limit ends with [send]: a request started meanwhile for something
  /// else, which nothing here waits for, goes on without one.
  Future<T> run<T>(Future<T> Function() send) async {
    final outer = Zone.current[_zoneKey];
    _outer = outer is QueuedRequestLimit ? outer : null;
    _running.add(this);
    try {
      return await runZoned(send, zoneValues: {_zoneKey: this});
    } finally {
      _hasEnded = true;
      _running.remove(this);
    }
  }

  /// Ends the wait of every queued change's request that has no answer yet,
  /// as if its time limit had passed: its change stays queued. For sign-out,
  /// which must not wait on a connection that never answers.
  static void stopWaiting() {
    for (final limit in _running.toList()) {
      for (final answer in limit._waiting.toList()) {
        limit._giveUp(answer, 'Queued request stopped');
      }
    }
  }

  Future<http.StreamedResponse> _send(
    http.Client client,
    http.BaseRequest request,
  ) {
    final answer = Completer<http.StreamedResponse>();
    _waiting.add(answer);
    final timer = Timer(
      limit,
      () => _giveUp(answer, 'Queued request not answered'),
    );
    client
        .send(request)
        .then(
          (response) {
            if (answer.isCompleted) {
              // Too late: nobody reads it, so let the connection go.
              unawaited(response.stream.listen(null).cancel());
            } else {
              answer.complete(response);
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!answer.isCompleted) answer.completeError(error, stackTrace);
          },
        );
    return answer.future
        .whenComplete(() {
          timer.cancel();
          _waiting.remove(answer);
        })
        .then(
          (response) => http.StreamedResponse(
            response.stream.timeout(
              limit,
              onTimeout: (sink) {
                if (_hasEnded) return;
                sink.addError(_noAnswer('Queued request answer stopped'));
              },
            ),
            response.statusCode,
            contentLength: response.contentLength,
            request: response.request,
            headers: response.headers,
            isRedirect: response.isRedirect,
            persistentConnection: response.persistentConnection,
            reasonPhrase: response.reasonPhrase,
          ),
        );
  }

  void _giveUp(Completer<http.StreamedResponse> answer, String message) {
    if (answer.isCompleted || _hasEnded) return;
    answer.completeError(_noAnswer(message), StackTrace.current);
  }

  TimeoutException _noAnswer(String message) {
    final error = TimeoutException(message, limit);
    for (QueuedRequestLimit? at = this; at != null; at = at._outer) {
      at._unanswered ??= error;
    }
    return error;
  }
}

/// Gives the requests of queued changes their time limit (see
/// [QueuedRequestLimit.run]); every other request passes through unchanged.
/// A request without an answer in time, or whose answer stops arriving for
/// that long, fails with a [TimeoutException].
class QueuedRequestLimitClient extends http.BaseClient {
  QueuedRequestLimitClient(this._inner);

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final limit = Zone.current[_zoneKey];
    return limit is QueuedRequestLimit && !limit._hasEnded
        ? limit._send(_inner, request)
        : _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
