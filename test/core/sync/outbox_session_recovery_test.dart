import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/sync/outbox_session_recovery.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Session _session(String userId, String token) => Session(
  accessToken: token,
  tokenType: 'bearer',
  refreshToken: 'refresh-$token',
  user: User(
    id: userId,
    appMetadata: const {},
    userMetadata: const {},
    aud: 'authenticated',
    createdAt: '2026-12-10T00:00:00Z',
  ),
);

/// GoTrue with a scripted session and refresh outcome.
class _ScriptedAuth extends GoTrueClient {
  _ScriptedAuth(this.session, this.onRefresh)
    : super(url: 'http://localhost', autoRefreshToken: false);

  Session? session;
  final Future<Session?> Function() onRefresh;
  var refreshCount = 0;

  @override
  Session? get currentSession => session;

  @override
  Future<AuthResponse> refreshSession([String? refreshToken]) async {
    refreshCount++;
    session = await onRefresh();
    return AuthResponse(session: session);
  }
}

void main() {
  late List<String?> sentTokens;

  Future<String> Function(String?) server(List<int> statuses) {
    var call = 0;
    return (token) async {
      sentTokens.add(token);
      final status = statuses[call++];
      if (status != 200) throw FunctionException(status: status);
      return 'saved with $token';
    };
  }

  setUp(() => sentTokens = []);

  test('an expired token is refreshed once and the request retried', () async {
    final auth = _ScriptedAuth(
      _session('owner', 'expired'),
      () async => _session('owner', 'fresh'),
    );

    final result = await invokeWithSessionRecovery(
      auth: auth,
      ownerId: 'owner',
      invoke: server([401, 200]),
    );

    expect(result, 'saved with fresh');
    expect(sentTokens, ['expired', 'fresh']);
    expect(auth.refreshCount, 1);
  });

  test(
    'a token already replaced elsewhere is reused without refresh',
    () async {
      final auth = _ScriptedAuth(
        _session('owner', 'expired'),
        () async => throw StateError('must not refresh'),
      );
      var call = 0;

      final result = await invokeWithSessionRecovery(
        auth: auth,
        ownerId: 'owner',
        invoke: (token) async {
          sentTokens.add(token);
          if (call++ == 0) {
            auth.session = _session('owner', 'fresh');
            throw const FunctionException(status: 401);
          }
          return 'saved with $token';
        },
      );

      expect(result, 'saved with fresh');
      expect(auth.refreshCount, 0);
    },
  );

  test('a rejected refresh token reports an unavailable session', () async {
    final auth = _ScriptedAuth(
      _session('owner', 'expired'),
      () async => throw AuthApiException(
        'Invalid Refresh Token',
        statusCode: '400',
        code: 'refresh_token_not_found',
      ),
    );

    await expectLater(
      invokeWithSessionRecovery(
        auth: auth,
        ownerId: 'owner',
        invoke: server([401]),
      ),
      throwsA(
        isA<SessionUnavailableLocalMutationException>().having(
          (error) => error.rejectedToken,
          'rejectedToken',
          'expired',
        ),
      ),
    );
    expect(sentTokens, ['expired']);
  });

  test('a refresh that cannot reach the server stays retryable', () async {
    final auth = _ScriptedAuth(
      _session('owner', 'expired'),
      () async => throw AuthRetryableFetchException(message: 'offline'),
    );

    await expectLater(
      invokeWithSessionRecovery(
        auth: auth,
        ownerId: 'owner',
        invoke: server([401]),
      ),
      throwsA(isA<AuthRetryableFetchException>()),
    );
  });

  test(
    'a fresh token that is still rejected pauses instead of looping',
    () async {
      final auth = _ScriptedAuth(
        _session('owner', 'expired'),
        () async => _session('owner', 'fresh'),
      );

      await expectLater(
        invokeWithSessionRecovery(
          auth: auth,
          ownerId: 'owner',
          invoke: server([401, 401]),
        ),
        throwsA(
          isA<SessionUnavailableLocalMutationException>().having(
            (error) => error.rejectedToken,
            'rejectedToken',
            'fresh',
          ),
        ),
      );
      expect(sentTokens, ['expired', 'fresh']);
      expect(auth.refreshCount, 1);
    },
  );

  test('a write is never retried under another account', () async {
    final auth = _ScriptedAuth(
      _session('owner', 'expired'),
      () async => _session('someone-else', 'theirs'),
    );

    await expectLater(
      invokeWithSessionRecovery(
        auth: auth,
        ownerId: 'owner',
        invoke: server([401]),
      ),
      throwsA(isA<StateError>()),
    );
    expect(sentTokens, ['expired']);
  });

  test('a write is never sent with another account\'s session', () async {
    final auth = _ScriptedAuth(
      _session('someone-else', 'theirs'),
      () async => throw StateError('must not refresh'),
    );

    await expectLater(
      invokeWithSessionRecovery(
        auth: auth,
        ownerId: 'owner',
        invoke: server([200]),
      ),
      throwsA(isA<StateError>()),
    );
    expect(sentTokens, isEmpty);
    expect(auth.refreshCount, 0);
  });

  test('a legacy row without an owner keeps the current session', () async {
    final auth = _ScriptedAuth(
      _session('owner', 'expired'),
      () async => _session('owner', 'fresh'),
    );

    final result = await invokeWithSessionRecovery(
      auth: auth,
      ownerId: null,
      invoke: server([401, 200]),
    );

    expect(result, 'saved with fresh');
  });

  test('without any session the rejected state is no session', () async {
    final auth = _ScriptedAuth(
      null,
      () async => throw AuthSessionMissingException(),
    );

    await expectLater(
      invokeWithSessionRecovery(
        auth: auth,
        ownerId: 'owner',
        invoke: server([401]),
      ),
      throwsA(
        isA<SessionUnavailableLocalMutationException>().having(
          (error) => error.rejectedToken,
          'rejectedToken',
          isNull,
        ),
      ),
    );
  });

  test('the dispatcher session fence runs before the retry', () async {
    final auth = _ScriptedAuth(
      _session('owner', 'expired'),
      () async => _session('owner', 'fresh'),
    );

    await expectLater(
      invokeWithSessionRecovery(
        auth: auth,
        ownerId: 'owner',
        checkSession: () => throw StateError('Transaction session changed'),
        invoke: server([401]),
      ),
      throwsA(isA<StateError>()),
    );
    expect(sentTokens, ['expired']);
  });

  test('other failures pass through without touching the session', () async {
    final auth = _ScriptedAuth(
      _session('owner', 'current'),
      () async => throw StateError('must not refresh'),
    );

    await expectLater(
      invokeWithSessionRecovery(
        auth: auth,
        ownerId: 'owner',
        invoke: server([500]),
      ),
      throwsA(isA<FunctionException>()),
    );
    expect(auth.refreshCount, 0);
  });

  test('the pause lasts only while the rejected token is current', () {
    String? token = 'rejected';
    final pause = OutboxSessionPause(() => token);
    expect(pause.isPaused, isFalse);

    pause.pause('rejected');
    expect(pause.isPaused, isTrue);

    token = 'refreshed';
    expect(pause.isPaused, isFalse);
    // A lifted pause does not return when the old token reappears.
    token = 'rejected';
    expect(pause.isPaused, isFalse);
  });

  test('a token refreshed before the pause is recorded never pauses', () {
    String? token = 'already-refreshed';
    final pause = OutboxSessionPause(() => token)..pause('rejected');
    expect(pause.isPaused, isFalse);
  });

  test('a missing session stays paused until a new sign-in', () {
    String? token;
    final pause = OutboxSessionPause(() => token)..pause(null);
    expect(pause.isPaused, isTrue);
    token = 'new-sign-in';
    expect(pause.isPaused, isFalse);
  });
}
