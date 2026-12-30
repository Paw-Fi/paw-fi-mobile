import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// A server for tests, under the real [SupabaseClient]: it remembers every
/// request that leaves the app and answers with [reply] (JSON), `[]` when that
/// gives nothing. A [reply] that throws is a connection that failed.
class CountingBackend extends http.BaseClient {
  CountingBackend([this.reply]);

  FutureOr<Object?> Function(http.Request request)? reply;

  final requests = <http.Request>[];

  late final client = SupabaseClient(
    'https://example.test',
    'test-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: this,
  );

  /// The requests for [target]: a table, a database function or an Edge
  /// Function.
  List<http.Request> to(String target) => [
    for (final request in requests)
      if (request.url.pathSegments.last == target) request,
  ];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest base) async {
    final request = http.Request(base.method, base.url)
      ..headers.addAll(base.headers)
      ..bodyBytes = await base.finalize().toBytes();
    requests.add(request);
    final body = await reply?.call(request) ?? const <Object?>[];
    final bytes = utf8.encode(jsonEncode(body));
    return http.StreamedResponse(
      Stream.value(bytes),
      200,
      request: base,
      contentLength: bytes.length,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}
