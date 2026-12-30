import 'dart:async';

import 'package:http/http.dart' as http;

/// Close to the database. An Edge Function asks the database many times but
/// answers the phone once, so it runs there and not near the phone. The database
/// itself is in us-east-2, which Supabase doesn't offer to calls that name a
/// region (supabase.com/regions); us-east-1 is the nearest one it does.
const String functionRegion = 'us-east-1';

/// Whether function calls name [functionRegion]. Supabase doesn't move a call
/// that names its region when that region fails. So after a sign of trouble
/// calls go without one for a while, and Supabase chooses the region.
class FunctionRegion {
  FunctionRegion({DateTime Function() now = DateTime.now}) : _now = now;

  static final instance = FunctionRegion();

  static const pause = Duration(minutes: 10);

  final DateTime Function() _now;
  DateTime? _pausedUntil;

  bool get isNamed => _pausedUntil?.isAfter(_now()) != true;

  void reportTrouble() => _pausedUntil = _now().add(pause);
}

/// Names the region in every Edge Function call sent through [_inner]; other
/// requests pass through unchanged. A failed call is not sent again here: the
/// queue repeats its change with the same key, pages ask again as before.
class FunctionRegionClient extends http.BaseClient {
  FunctionRegionClient(this._inner, {FunctionRegion? region})
    : _region = region ?? FunctionRegion.instance;

  /// A region that takes a call but never answers shows no error.
  static const _answerLimit = Duration(seconds: 30);

  final http.Client _inner;
  final FunctionRegion _region;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!request.url.path.startsWith('/functions/v1/') || !_region.isNamed) {
      return _inner.send(request);
    }
    request.headers['x-region'] = functionRegion;
    final unanswered = Timer(_answerLimit, _region.reportTrouble);
    try {
      final response = await _inner.send(request);
      if (_isGatewayFailure(response)) _region.reportTrouble();
      return response;
    } finally {
      unanswered.cancel();
    }
  }

  /// True when Supabase answered in place of the function. A rejected sign-in
  /// (401) and too many calls (429) say nothing about the region.
  static bool _isGatewayFailure(http.StreamedResponse response) =>
      response.statusCode >= 400 &&
      response.statusCode != 401 &&
      response.statusCode != 429 &&
      !response.headers.containsKey('x-deno-execution-id');

  @override
  void close() => _inner.close();
}
