import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Gives the Supabase client of the running test the session of [userId], as
/// after a sign-in, without a request; the session ends with the test.
///
/// A server takes a request as its user's only when it carries that user's
/// session. Without one it answers as it answers a stranger, and the app does
/// not take such an answer as a refusal of a queued change. A test of a
/// refusal therefore signs in first.
Future<void> signInForTest(
  String userId, {
  String accessToken = 'fixture',
}) async {
  final auth = Supabase.instance.client.auth;
  await auth.recoverSession(
    jsonEncode({
      'access_token': accessToken,
      'refresh_token': 'fixture',
      'token_type': 'bearer',
      'expires_in': 3600,
      'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      'user': {
        'id': userId,
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-10-01T00:00:00Z',
      },
    }),
  );
  // The session is dropped first; what the test's server says to it is not
  // part of the test.
  addTearDown(() => auth.signOut().catchError((Object _) {}));
}
