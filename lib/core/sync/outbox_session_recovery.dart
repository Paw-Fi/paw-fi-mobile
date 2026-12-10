import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Sends a transaction request for [ownerId] with the current session.
///
/// A request is never sent with another account's session. An HTTP 401
/// refreshes that same Supabase session once and retries with the new token;
/// [checkSession] fences any owner or session change before the retry. A
/// session that still cannot authenticate raises
/// [SessionUnavailableLocalMutationException] carrying the rejected token; a
/// refresh that could not reach the server stays an ordinary retryable
/// failure. Legacy rows without a recorded owner skip only the owner check.
Future<T> invokeWithSessionRecovery<T>({
  required GoTrueClient auth,
  required String? ownerId,
  required Future<T> Function(String? accessToken) invoke,
  void Function()? checkSession,
}) async {
  void checkOwner(Session? session) {
    if (ownerId != null && session != null && session.user.id != ownerId) {
      // Wait for the owner's own session; the outbox parks or retries it.
      throw StateError('Transaction owner is not signed in');
    }
  }

  final firstSession = auth.currentSession;
  checkOwner(firstSession);
  final rejectedToken = firstSession?.accessToken;
  try {
    return await invoke(rejectedToken);
  } on FunctionException catch (error) {
    if (error.status != 401) rethrow;
  }
  // Another caller may already have replaced the rejected token.
  if (auth.currentSession?.accessToken == rejectedToken) {
    try {
      await auth.refreshSession();
    } on AuthRetryableFetchException {
      rethrow;
    } on AuthException catch (refreshError) {
      throw SessionUnavailableLocalMutationException(
        refreshError.message,
        rejectedToken: rejectedToken,
      );
    }
  }
  checkSession?.call();
  final session = auth.currentSession;
  if (session == null) {
    throw SessionUnavailableLocalMutationException(
      'Transaction session is unavailable',
      rejectedToken: rejectedToken,
    );
  }
  checkOwner(session);
  try {
    return await invoke(session.accessToken);
  } on FunctionException catch (error) {
    if (error.status != 401) rethrow;
    throw SessionUnavailableLocalMutationException(
      'Transaction session was rejected after refresh',
      rejectedToken: session.accessToken,
    );
  }
}

/// Remembers the access token that could not authenticate.
///
/// The outbox stays paused while that token is current. A refresh, sign-in or
/// account change produces another token and lifts the pause, so queued work
/// resumes only under a session that has not already failed.
class OutboxSessionPause {
  OutboxSessionPause(this._currentAccessToken);

  final String? Function() _currentAccessToken;
  String? _pausedToken;

  bool get isPaused {
    final paused = _pausedToken;
    if (paused == null) return false;
    if (paused == (_currentAccessToken() ?? '')) return true;
    _pausedToken = null;
    return false;
  }

  /// Pauses while [rejectedToken] (or no session, when null) is current.
  void pause(String? rejectedToken) => _pausedToken = rejectedToken ?? '';
}
