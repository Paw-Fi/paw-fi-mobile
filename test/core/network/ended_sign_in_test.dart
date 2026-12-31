import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/network/ended_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _part(Map<String, Object?> value) =>
    base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

/// Ana is signed in; her function calls are refused.
Future<({List<String> asked, bool isSignedIn})> _afterRefusals(
  http.Response Function() whoIsSignedIn,
) async {
  final asked = <String>[];
  late final SupabaseClient supabase;
  supabase = SupabaseClient(
    'https://x.supabase.co',
    'key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: EndedSignInClient(
      MockClient((request) async {
        final path = request.url.path;
        if (path.startsWith('/functions/v1/')) {
          return http.Response('{}', 401, request: request);
        }
        asked.add(path);
        return path.endsWith('/user')
            ? whoIsSignedIn()
            : http.Response('', 204, request: request);
      }),
      auth: () => supabase.auth,
    ),
  );
  addTearDown(supabase.dispose);
  final expires = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
  final user = {
    'id': 'ana',
    'aud': 'authenticated',
    'created_at': '2026-01-01T00:00:00Z',
    'app_metadata': <String, Object?>{},
    'user_metadata': <String, Object?>{},
  };
  await supabase.auth.recoverSession(
    jsonEncode({
      'access_token':
          '${_part({'alg': 'HS256', 'typ': 'JWT'})}.${_part({'sub': 'ana', 'exp': expires})}.x',
      'refresh_token': 'refresh',
      'token_type': 'bearer',
      'expires_in': 3600,
      'expires_at': expires,
      'user': user,
    }),
  );
  for (var call = 0; call < 2; call++) {
    await expectLater(
      supabase.functions.invoke('dashboard-summary'),
      throwsA(isA<FunctionException>()),
    );
    await pumpEventQueue();
  }
  return (asked: asked, isSignedIn: supabase.auth.currentSession != null);
}

http.Response _reply(int status, Map<String, Object?> body) => http.Response(
  jsonEncode(body),
  status,
  headers: {
    'content-type': 'application/json',
    'x-supabase-api-version': '2024-01-01',
  },
);

void main() {
  for (final code in ['session_not_found', 'user_not_found']) {
    test('a sign-in the server says is over ends here too: $code', () async {
      final after = await _afterRefusals(
        () => _reply(403, {'code': code, 'message': 'Ended'}),
      );

      expect(after.isSignedIn, isFalse);
      expect(after.asked, ['/auth/v1/user', '/auth/v1/logout']);
    });
  }

  test('a function that refuses a good sign-in ends nothing', () async {
    final after = await _afterRefusals(
      () => _reply(200, {
        'id': 'ana',
        'aud': 'authenticated',
        'created_at': '2026-01-01T00:00:00Z',
        'app_metadata': <String, Object?>{},
        'user_metadata': <String, Object?>{},
      }),
    );

    expect(after.isSignedIn, isTrue);
    expect(after.asked, ['/auth/v1/user']);
  });

  test('without an answer nobody is signed out, and the next refusal asks '
      'again', () async {
    final after = await _afterRefusals(
      () => throw http.ClientException('No connection'),
    );

    expect(after.isSignedIn, isTrue);
    expect(after.asked, ['/auth/v1/user', '/auth/v1/user']);
  });
}
