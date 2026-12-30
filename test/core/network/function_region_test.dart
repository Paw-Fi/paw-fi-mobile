import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/network/function_region.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _function = Uri.parse('https://x.supabase.co/functions/v1/save-expense');

/// What a function itself answers carries this header; an answer Supabase
/// gives in its place doesn't.
const _fromFunction = {'x-deno-execution-id': 'run-1'};

void main() {
  late DateTime now;
  late FunctionRegion region;
  // The region every request that left the phone named.
  late List<String?> sent;

  setUp(() {
    now = DateTime(2026, 12, 25, 12);
    region = FunctionRegion(now: () => now);
    sent = [];
  });

  FunctionRegionClient client(
    FutureOr<http.Response> Function(http.Request) answer,
  ) => FunctionRegionClient(
    MockClient((request) async {
      sent.add(request.headers['x-region']);
      return answer(request);
    }),
    region: region,
  );

  test('function calls run close to the database, other requests are not '
      'touched', () async {
    final supabase = SupabaseClient(
      'https://x.supabase.co',
      'key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: client(
        (request) => http.Response(
          '[]',
          200,
          request: request,
          headers: {'content-type': 'application/json', ..._fromFunction},
        ),
      ),
    );
    addTearDown(supabase.dispose);

    await supabase.functions.invoke('save-expense', body: {'amount': 5});
    await supabase.from('accounts').select();

    expect(sent, ['us-east-1', null]);
  });

  test('when Supabase answers in place of the function, the next calls name no '
      'region for a while', () async {
    for (final status in [400, 404, 502, 503, 504, 546]) {
      region = FunctionRegion(now: () => now);
      sent.clear();
      var fails = true;
      final http.Client http_ = client(
        (_) => fails
            ? http.Response('{"code":"LOAD_FUNCTION_ERROR"}', status)
            : http.Response('{}', 200, headers: _fromFunction),
      );

      // The failed call comes back as it is and is not sent a second time.
      expect((await http_.post(_function, body: '{}')).statusCode, status);
      expect(sent, ['us-east-1'], reason: '$status');

      fails = false;
      await http_.post(_function, body: '{}');
      now = now.add(const Duration(minutes: 9));
      await http_.post(_function, body: '{}');
      expect(sent, ['us-east-1', null, null], reason: '$status');

      now = now.add(const Duration(minutes: 2));
      await http_.post(_function, body: '{}');
      expect(sent.last, 'us-east-1', reason: '$status');
    }
  });

  test("a function's own refusal or error keeps the region", () async {
    for (final status in [400, 403, 404, 409, 422, 500, 503]) {
      final http_ = client(
        (_) => http.Response('{}', status, headers: _fromFunction),
      );
      await http_.post(_function, body: '{}');
    }
    expect(sent.toSet(), {'us-east-1'});
    expect(region.isNamed, isTrue);
  });

  test('an expired sign-in, too many calls and a phone without a connection '
      'keep the region', () async {
    await client((_) => http.Response('{}', 401)).post(_function);
    await client((_) => http.Response('{}', 429)).post(_function);
    await expectLater(
      client((_) => throw http.ClientException('offline')).post(_function),
      throwsA(isA<http.ClientException>()),
    );
    expect(region.isNamed, isTrue);
  });

  test('a call without an answer for 30 seconds goes on, and the next ones '
      'name no region', () {
    fakeAsync((async) {
      final answer = Completer<http.Response>();
      http.Response? received;
      final http_ = client(
        (_) => sent.length == 1
            ? answer.future
            : http.Response('{}', 200, headers: _fromFunction),
      );
      http_.post(_function, body: '{}').then((value) => received = value);
      async.elapse(const Duration(seconds: 29));
      expect(region.isNamed, isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(region.isNamed, isFalse);
      http_.post(_function, body: '{}');
      async.flushMicrotasks();
      expect(sent, ['us-east-1', null]);

      answer.complete(http.Response('late', 200, headers: _fromFunction));
      async.flushMicrotasks();
      expect(received?.body, 'late');
      expect(sent, hasLength(2));
      expect(async.pendingTimers, isEmpty);
    });
  });
}
