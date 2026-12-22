import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// What the latest real request to the backend showed about the connection.
enum NetworkRequestOutcome { reached, unreachable }

/// Outcomes of the app's real requests. "Offline" is decided from these, not
/// from a reachability probe alone (support ticket: a slow probe on working
/// Wi-Fi paused sync and held AI input).
class NetworkRequestEvidence {
  NetworkRequestEvidence();

  static final NetworkRequestEvidence instance = NetworkRequestEvidence();

  final _outcomes = StreamController<NetworkRequestOutcome>.broadcast();
  NetworkRequestOutcome? _latest;

  NetworkRequestOutcome? get latest => _latest;
  Stream<NetworkRequestOutcome> get outcomes => _outcomes.stream;

  DateTime? _lastReachedAt;

  /// Whether a request reached the server after [time] (UTC wall clock, so
  /// it compares with times kept across restarts).
  bool reachedSince(DateTime time) =>
      _lastReachedAt != null && _lastReachedAt!.isAfter(time);

  void recordReached() {
    _lastReachedAt = DateTime.now().toUtc();
    _record(NetworkRequestOutcome.reached);
  }

  void recordUnreachable() => _record(NetworkRequestOutcome.unreachable);

  /// Records [error] only when it shows the server could not be reached.
  void recordError(Object error) {
    if (isNetworkConnectionFailure(error)) recordUnreachable();
  }

  void _record(NetworkRequestOutcome outcome) {
    _latest = outcome;
    _outcomes.add(outcome);
  }
}

/// True when [error] means the request never got a response because the
/// connection failed, including a TLS failure (a captive portal or
/// intercepted HTTPS). Server errors, slow responses (timeouts) and cancelled
/// requests are not connection failures.
bool isNetworkConnectionFailure(Object? error) {
  if (error is http.RequestAbortedException) return false;
  if (error is SocketException ||
      error is TlsException ||
      error is http.ClientException) {
    return true;
  }
  if (error is FunctionsFetchException) {
    return isNetworkConnectionFailure(error.details);
  }
  return false;
}

/// Records the outcome of every request sent through [inner].
class NetworkEvidenceHttpClient extends http.BaseClient {
  NetworkEvidenceHttpClient(this._inner, {NetworkRequestEvidence? evidence})
    : _evidence = evidence ?? NetworkRequestEvidence.instance;

  final http.Client _inner;
  final NetworkRequestEvidence _evidence;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    try {
      final response = await _inner.send(request);
      // Any HTTP response, even an error status, proves the server is reachable.
      _evidence.recordReached();
      return response;
    } catch (error) {
      _evidence.recordError(error);
      rethrow;
    }
  }

  @override
  void close() => _inner.close();
}
