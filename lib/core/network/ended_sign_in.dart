import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// A sign-in can end elsewhere: a new password, a deleted account. Functions
/// then answer 401 until the token runs out, for up to an hour. The server is
/// asked once who is signed in; only its own word that this sign-in is over
/// ends it here too, so the user can sign in again. What waits to be saved
/// stays, as when a token can't be renewed.
class EndedSignInClient extends http.BaseClient {
  EndedSignInClient(this._inner, {required GoTrueClient Function() auth})
    : _auth = auth;

  final http.Client _inner;
  final GoTrueClient Function() _auth;
  String? _askedAbout;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    if (response.statusCode == 401 &&
        request.url.path.startsWith('/functions/v1/')) {
      unawaited(_endIfOver(request.headers['Authorization']));
    }
    return response;
  }

  Future<void> _endIfOver(String? authorization) async {
    final auth = _auth();
    final token = auth.currentSession?.accessToken;
    if (token == null ||
        token == _askedAbout ||
        authorization != 'Bearer $token') {
      return;
    }
    _askedAbout = token;
    try {
      await auth.getUser(token);
    } on AuthException catch (error) {
      final isOver =
          error.code == 'session_not_found' || error.code == 'user_not_found';
      if (!isOver) {
        _askedAbout = null;
      } else if (auth.currentSession?.accessToken == token) {
        // Signed out here first; the server's answer to it says nothing new.
        await auth.signOut().catchError((_) {});
      }
    } catch (_) {
      // Not answered: the next refusal asks again.
      _askedAbout = null;
    }
  }

  @override
  void close() => _inner.close();
}
