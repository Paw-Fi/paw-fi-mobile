import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/pockets/data/pockets_month_request_gate.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthException, PostgrestException;

class _Timeout implements Exception {
  @override
  String toString() => 'canceling statement due to statement timeout';
}

class _PermissionDenied implements Exception {
  @override
  String toString() => 'permission denied (42501)';
}

void main() {
  late DateTime now;
  late PocketsMonthRequestGate gate;
  // Reads the backend received, in the order they were sent.
  late List<String> sent;
  late Map<String, Completer<PocketsMonthPayload>> responses;

  setUp(() {
    now = DateTime(2026, 12, 17, 9);
    sent = [];
    responses = {};
    gate = PocketsMonthRequestGate(clock: () => now);
  });

  Future<PocketsMonthPayload> read(
    String key, {
    bool highPriority = false,
    bool force = false,
  }) => gate.run(
    key,
    () {
      sent.add(key);
      return (responses[key] = Completer<PocketsMonthPayload>()).future;
    },
    highPriority: highPriority,
    force: force,
  );

  Future<PocketsMonthPayload> immediate(String key, {Object? error}) =>
      gate.run(key, () async {
        sent.add(key);
        if (error != null) throw error;
        return {'key': key};
      });

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('request keys are exactly the RPC arguments', () {
    String key({
      String month = '2026-10-01',
      String currency = 'eur',
      bool projected = true,
      bool fallback = false,
    }) => pocketsMonthRequestKey(
      userId: 'u',
      scope: 'personal',
      householdId: null,
      budgetMonth: month,
      currency: currency,
      includeProjectedRecurring: projected,
      allowCurrencyFallback: fallback,
    );

    expect(key(), key(currency: 'EUR'));
    expect(key(), isNot(key(month: '2026-09-01')));
    expect(key(), isNot(key(currency: 'USD')));
    expect(key(), isNot(key(projected: false)));
    expect(key(), isNot(key(fallback: true)));
  });

  test('overlapping identical reads share one network call', () async {
    final first = read('oct|EUR');
    final second = read('oct|EUR');
    final other = read('oct|USD');
    expect(sent, ['oct|EUR', 'oct|USD']);

    responses['oct|EUR']!.complete({'budget': 1});
    responses['oct|USD']!.complete({'budget': 2});
    expect(await first, {'budget': 1});
    expect(await second, {'budget': 1});
    expect(await other, {'budget': 2});

    // Once answered, a later read is a new call.
    unawaited(read('oct|EUR'));
    expect(sent, ['oct|EUR', 'oct|USD', 'oct|EUR']);
  });

  test('a read sent before a change is not shared with reloads after it', () {
    unawaited(read('oct|EUR'));
    gate.invalidate();
    unawaited(read('oct|EUR'));
    expect(sent, ['oct|EUR', 'oct|EUR']);
  });

  test('an explicit read does not reuse a read already sent', () {
    unawaited(read('oct|EUR'));
    unawaited(read('oct|EUR', force: true));
    expect(sent, ['oct|EUR', 'oct|EUR']);
  });

  test('a queued read is still shared after a change', () {
    unawaited(read('a'));
    unawaited(read('b'));
    unawaited(read('oct|EUR'));
    gate.invalidate();
    unawaited(read('oct|EUR'));
    responses['a']!.complete({});
    responses['b']!.complete({});
    return settle().then((_) {
      expect(sent, ['a', 'b', 'oct|EUR']);
    });
  });

  test(
    'at most two reads are on the network; foreground reads go first',
    () async {
      for (final key in ['may', 'jun', 'jul', 'aug']) {
        unawaited(read(key));
      }
      unawaited(read('oct', highPriority: true));
      expect(sent, ['may', 'jun']);
      expect(gate.runningCount, 2);

      responses['may']!.complete({});
      await settle();
      expect(sent, ['may', 'jun', 'oct'], reason: 'the visible month jumps');
      expect(gate.runningCount, 2);

      // A foreground caller joining a queued preload promotes it.
      unawaited(read('aug', highPriority: true));
      responses['jun']!.complete({});
      await settle();
      expect(sent, ['may', 'jun', 'oct', 'aug']);

      responses['oct']!.complete({});
      responses['aug']!.complete({});
      await settle();
      expect(sent, ['may', 'jun', 'oct', 'aug', 'jul']);
      responses['jul']!.complete({});
      await settle();
      expect(gate.runningCount, 0);
    },
  );

  test('after a retryable failure automatic reads back off 5 s, 15 s, then '
      '60 s at most', () async {
    Future<void> failAt(Duration elapsed) async {
      now = DateTime(2026, 12, 17, 9).add(elapsed);
      final before = sent.length;
      await expectLater(
        immediate('oct', error: _Timeout()),
        throwsA(isA<_Timeout>()),
      );
      expect(sent.length, before + 1, reason: 'the backoff had expired');
    }

    Future<bool> isRefused() async {
      final before = sent.length;
      try {
        await immediate('oct');
      } on _Timeout {
        // The refusal reports the failure that caused it.
      }
      return sent.length == before;
    }

    await failAt(Duration.zero);
    expect(gate.blockingError('oct'), isA<_Timeout>());
    now = DateTime(2026, 12, 17, 9, 0, 4);
    expect(await isRefused(), isTrue);

    await failAt(const Duration(seconds: 5));
    expect(sent.length, 2);
    now = DateTime(2026, 12, 17, 9, 0, 19);
    expect(await isRefused(), isTrue);

    await failAt(const Duration(seconds: 20));
    now = DateTime(2026, 12, 17, 9, 1, 19);
    expect(await isRefused(), isTrue);

    await failAt(const Duration(seconds: 80));
    await failAt(const Duration(seconds: 140));
    now = DateTime(2026, 12, 17, 9, 3, 19);
    expect(await isRefused(), isTrue, reason: 'capped at 60 s');
    now = DateTime(2026, 12, 17, 9, 3, 20);
    expect(await isRefused(), isFalse);
    expect(gate.blockingError('oct'), isNull, reason: 'success clears it');
  });

  test('an explicit read bypasses the backoff', () async {
    await expectLater(
      immediate('oct', error: _Timeout()),
      throwsA(isA<_Timeout>()),
    );
    final explicit = gate.run('oct', () async {
      sent.add('oct');
      return {'ok': true};
    }, force: true);
    expect(await explicit, {'ok': true});
    expect(sent, ['oct', 'oct']);
    expect(gate.blockingError('oct'), isNull);
  });

  test('a non-retryable failure is never retried automatically', () async {
    final denied = PocketsMonthRequestGate(
      clock: () => now,
      isRetryable: (error) => error is! _PermissionDenied,
    );
    var calls = 0;
    Future<PocketsMonthPayload> send() async {
      calls++;
      throw _PermissionDenied();
    }

    await expectLater(
      denied.run('oct', send),
      throwsA(isA<_PermissionDenied>()),
    );
    now = now.add(const Duration(days: 1));
    await expectLater(
      denied.run('oct', send),
      throwsA(isA<_PermissionDenied>()),
    );
    expect(calls, 1);

    await expectLater(
      denied.run('oct', send, force: true),
      throwsA(isA<_PermissionDenied>()),
    );
    expect(calls, 2, reason: 'an explicit retry still reaches the server');

    denied.resetBackoff();
    await expectLater(
      denied.run('oct', send),
      throwsA(isA<_PermissionDenied>()),
    );
    expect(calls, 3);
  });

  test('timeouts and server errors are retryable; permission and invalid '
      'input are not', () {
    bool retryable(String code, [String message = 'failed']) =>
        isRetryablePocketsMonthReadError(
          PostgrestException(message: message, code: code),
        );

    expect(
      retryable('57014', 'canceling statement due to statement timeout'),
      isTrue,
    );
    expect(retryable('503'), isTrue);
    expect(retryable('XX000'), isTrue);
    expect(retryable('PGRST003'), isTrue);
    expect(retryable('42501', 'permission denied for function'), isFalse);
    expect(retryable('22023', 'invalid parameter value'), isFalse);
    expect(isRetryablePocketsMonthReadError(_Timeout()), isTrue);
  });

  test('expired or invalid sessions are retryable: they succeed once the '
      'token is refreshed', () {
    bool retryable(String code, [String message = 'failed']) =>
        isRetryablePocketsMonthReadError(
          PostgrestException(message: message, code: code),
        );

    expect(retryable('PGRST303', 'JWT expired'), isTrue);
    expect(retryable('PGRST301', 'JWSError JWSInvalidSignature'), isTrue);
    expect(retryable('401', 'Unauthorized'), isTrue);
    expect(
      isRetryablePocketsMonthReadError(const AuthException('Session expired')),
      isTrue,
    );
    expect(retryable('403', 'Forbidden'), isFalse);
  });

  test('a session failure backs off instead of blocking the key for the '
      'session', () async {
    await expectLater(
      gate.run(
        'oct',
        () async => throw const PostgrestException(
          message: 'JWT expired',
          code: 'PGRST303',
        ),
      ),
      throwsA(isA<PostgrestException>()),
    );
    expect(gate.blockingError('oct'), isA<PostgrestException>());
    now = now.add(const Duration(seconds: 5));
    expect(gate.blockingError('oct'), isNull);
  });

  test('resetBackoff reports whether any key was backing off', () async {
    expect(gate.resetBackoff(), isFalse);
    await expectLater(
      immediate('oct', error: _Timeout()),
      throwsA(isA<_Timeout>()),
    );
    expect(gate.resetBackoff(), isTrue);
    expect(gate.blockingError('oct'), isNull);
    expect(gate.resetBackoff(), isFalse);
  });

  test('a read that never answers frees its slot after the timeout', () {
    fakeAsync((async) {
      final stuck = PocketsMonthRequestGate(
        clock: () => DateTime(2026, 12, 17, 9).add(async.elapsed),
      );
      final started = <String>[];
      Object? firstError;
      Future<PocketsMonthPayload> hang(String key) {
        started.add(key);
        return Completer<PocketsMonthPayload>().future;
      }

      unawaited(
        stuck.run('half-open-1', () => hang('half-open-1')).catchError((
          Object error,
        ) {
          firstError = error;
          return <String, dynamic>{};
        }),
      );
      unawaited(
        stuck
            .run('half-open-2', () => hang('half-open-2'))
            .catchError((Object _) => <String, dynamic>{}),
      );
      PocketsMonthPayload? forced;
      unawaited(
        stuck
            .run('oct', () async {
              started.add('oct');
              return {'ok': true};
            }, force: true)
            .then((payload) => forced = payload),
      );
      async.flushMicrotasks();
      expect(started, ['half-open-1', 'half-open-2']);
      expect(stuck.runningCount, 2);

      async.elapse(
        PocketsMonthRequestGate.defaultSendTimeout -
            const Duration(milliseconds: 1),
      );
      expect(started, hasLength(2));

      async.elapse(const Duration(milliseconds: 1));
      expect(started, ['half-open-1', 'half-open-2', 'oct']);
      expect(forced, {'ok': true});
      expect(firstError, isA<TimeoutException>());
      expect(stuck.runningCount, 0);
      // The timeout is retryable: the key backs off, it is not blocked.
      expect(stuck.blockingError('half-open-1'), isA<TimeoutException>());
      async.elapse(const Duration(seconds: 5));
      expect(stuck.blockingError('half-open-1'), isNull);
    });
  });

  test('the Pockets page withdraws its foreground month when it hides, '
      'unless another month replaced it', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final frames = <void Function(Duration)>[];
    void runFrames() {
      final pending = [...frames];
      frames.clear();
      for (final frame in pending) {
        frame(Duration.zero);
      }
    }

    final foreground = container.read(pocketsForegroundMonthProvider.notifier);
    final october = DateTime(2026, 10);
    final withdrawOctober = publishPocketsForegroundMonth(
      foreground,
      october,
      schedule: frames.add,
    );
    expect(container.read(pocketsForegroundMonthProvider), isNull);
    runFrames();
    expect(container.read(pocketsForegroundMonthProvider), october);

    // Hidden or disposed: cleared.
    withdrawOctober();
    runFrames();
    expect(container.read(pocketsForegroundMonthProvider), isNull);

    // Moving to September: October's withdrawal does not clear September.
    final withdrawAgain = publishPocketsForegroundMonth(
      foreground,
      october,
      schedule: frames.add,
    );
    runFrames();
    withdrawAgain();
    publishPocketsForegroundMonth(
      foreground,
      DateTime(2026, 9),
      schedule: frames.add,
    );
    runFrames();
    expect(container.read(pocketsForegroundMonthProvider), DateTime(2026, 9));
    foreground.state = DateTime(2026, 8);
    withdrawAgain();
    runFrames();
    expect(container.read(pocketsForegroundMonthProvider), DateTime(2026, 8));
  });

  test('other keys are unaffected by one key backing off', () async {
    await expectLater(
      immediate('oct', error: _Timeout()),
      throwsA(isA<_Timeout>()),
    );
    expect(await immediate('sep'), {'key': 'sep'});
  });
}
