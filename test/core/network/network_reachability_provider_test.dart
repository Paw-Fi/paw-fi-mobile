import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/network/network_request_evidence.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Support tickets: the app said "offline" on working Wi-Fi, which also paused
/// sync and held AI input. A slow or failed probe alone must never report an
/// outage; a real request that cannot connect, confirmed by the probe, does.
void main() {
  ({
    List<bool?> seen,
    int Function() probes,
    NetworkRequestEvidence evidence,
    void Function(List<bool>) answer,
  })
  watch(
    FakeAsync async,
    List<bool> answers, {
    NetworkRequestEvidence? evidence,
  }) {
    var calls = 0;
    var current = answers;
    final requests = evidence ?? NetworkRequestEvidence();
    final container = ProviderContainer(
      overrides: [
        networkReachabilityProbeProvider.overrideWithValue(() async {
          final answer = current[calls.clamp(0, current.length - 1)];
          calls += 1;
          return answer;
        }),
        networkRequestEvidenceProvider.overrideWithValue(requests),
      ],
    );
    addTearDown(container.dispose);
    final seen = <bool?>[];
    container.listen(
      networkReachabilityProvider,
      (_, next) => seen.add(next.valueOrNull),
      fireImmediately: true,
    );
    async.flushMicrotasks();
    return (
      seen: seen,
      probes: () => calls,
      evidence: requests,
      answer: (next) {
        current = next;
        calls = 0;
      },
    );
  }

  test('a failing probe alone never reports offline', () {
    fakeAsync((async) {
      final result = watch(async, [false]);
      async.elapse(const Duration(minutes: 5));
      expect(result.seen.whereType<bool>(), [true]);
      // Without a failed request there is nothing to confirm.
      expect(result.probes(), 0);
    });
  });

  test('a failed request the probe does not confirm stays online', () {
    fakeAsync((async) {
      final result = watch(async, [false, true]);
      result.evidence.recordUnreachable();
      async.flushMicrotasks();
      async.elapse(networkReachabilityConfirmDelay);
      expect(result.seen.whereType<bool>(), [true]);
      expect(result.probes(), 2);
    });
  });

  test('a probe that reaches the server after a failed request is recorded '
      'as reaching it, so a held input can tell the server answered', () {
    fakeAsync((async) {
      final result = watch(async, [true]);
      final failedAt = DateTime.now().toUtc().subtract(
        const Duration(milliseconds: 1),
      );
      result.evidence.recordUnreachable();
      async.flushMicrotasks();
      async.elapse(networkReachabilityConfirmDelay);
      expect(result.probes(), 1);
      expect(result.seen.whereType<bool>(), [true]);
      expect(result.evidence.latest, NetworkRequestOutcome.reached);
      expect(result.evidence.reachedSince(failedAt), isTrue);
    });
  });

  test('a failed request confirmed by two probes reports offline, and a '
      'successful probe reports recovery', () {
    fakeAsync((async) {
      final result = watch(async, [false]);
      result.evidence.recordUnreachable();
      async.flushMicrotasks();
      async.elapse(networkReachabilityConfirmDelay);
      expect(result.seen.whereType<bool>(), [true, false]);

      // Further failures while offline do not probe again.
      result.evidence.recordUnreachable();
      async.flushMicrotasks();
      expect(result.probes(), 2);

      async.elapse(networkReachabilityCheckInterval);
      expect(result.seen.whereType<bool>(), [true, false]);
      result.answer([true]);
      async.elapse(networkReachabilityCheckInterval);
      expect(result.seen.whereType<bool>(), [true, false, true]);
      expect(result.evidence.latest, NetworkRequestOutcome.reached);
    });
  });

  test('a request that reaches the server reports recovery at once', () {
    fakeAsync((async) {
      final result = watch(async, [false]);
      result.evidence.recordUnreachable();
      async.flushMicrotasks();
      async.elapse(networkReachabilityConfirmDelay);
      expect(result.seen.whereType<bool>().last, isFalse);

      result.evidence.recordReached();
      async.flushMicrotasks();
      expect(result.seen.whereType<bool>(), [true, false, true]);
    });
  });

  test('a restart after a confirmed outage re-checks instead of assuming '
      'online', () {
    fakeAsync((async) {
      final evidence = NetworkRequestEvidence()..recordUnreachable();
      final result = watch(async, [false], evidence: evidence);
      expect(result.seen.whereType<bool>(), isEmpty);
      async.elapse(networkReachabilityConfirmDelay);
      expect(result.seen.whereType<bool>(), [false]);
    });
  });

  group('connection failures', () {
    test('only failures to connect count as offline evidence', () {
      expect(isNetworkConnectionFailure(const SocketException('down')), isTrue);
      expect(
        isNetworkConnectionFailure(http.ClientException('Failed to connect')),
        isTrue,
      );
      expect(
        isNetworkConnectionFailure(
          FunctionsFetchException(details: http.ClientException('reset')),
        ),
        isTrue,
      );
      expect(
        isNetworkConnectionFailure(
          http.RequestAbortedException(Uri.parse('https://example.test')),
        ),
        isFalse,
      );
      expect(
        isNetworkConnectionFailure(
          const FunctionException(status: 503, details: 'busy'),
        ),
        isFalse,
      );
      expect(isNetworkConnectionFailure(StateError('timeout')), isFalse);
    });

    test('a TLS failure (captive portal, intercepted HTTPS) counts as a '
        'connection failure, raw or wrapped', () {
      const handshake = HandshakeException('Connection terminated');
      expect(isNetworkConnectionFailure(handshake), isTrue);
      expect(
        isNetworkConnectionFailure(const TlsException('bad cert')),
        isTrue,
      );
      expect(
        isNetworkConnectionFailure(http.ClientException(handshake.toString())),
        isTrue,
      );
      expect(
        isNetworkConnectionFailure(
          const FunctionsFetchException(details: handshake),
        ),
        isTrue,
      );
    });

    test(
      'the recording client reports responses and connection failures',
      () async {
        final evidence = NetworkRequestEvidence();
        var fail = false;
        final client = NetworkEvidenceHttpClient(
          MockClient((request) async {
            if (fail) throw http.ClientException('Connection refused');
            return http.Response('', 503);
          }),
          evidence: evidence,
        );
        await client.get(Uri.parse('https://example.test'));
        // A server error is still a response: the server is reachable.
        expect(evidence.latest, NetworkRequestOutcome.reached);
        fail = true;
        await expectLater(
          client.get(Uri.parse('https://example.test')),
          throwsA(isA<http.ClientException>()),
        );
        expect(evidence.latest, NetworkRequestOutcome.unreachable);
      },
    );
  });
}
