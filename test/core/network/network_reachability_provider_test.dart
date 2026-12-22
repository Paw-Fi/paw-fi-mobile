import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';

/// Support tickets: the app said "offline" on working Wi-Fi. One slow probe
/// must not be reported as an outage; a real outage and recovery still are.
void main() {
  ({List<bool?> seen, int Function() probes}) watch(
    FakeAsync async,
    List<bool> answers,
  ) {
    var calls = 0;
    final container = ProviderContainer(
      overrides: [
        networkReachabilityProbeProvider.overrideWithValue(() async {
          final answer = answers[calls.clamp(0, answers.length - 1)];
          calls += 1;
          return answer;
        }),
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
    return (seen: seen, probes: () => calls);
  }

  test('one failed probe on a working connection is not reported offline', () {
    fakeAsync((async) {
      final result = watch(async, [false, true, true]);
      async.elapse(networkReachabilityConfirmDelay);
      expect(result.seen.whereType<bool>(), [true]);
      expect(result.probes(), 2);
    });
  });

  test('an outage confirmed by a second probe is reported offline', () {
    fakeAsync((async) {
      final result = watch(async, [false, false, true]);
      async.elapse(networkReachabilityConfirmDelay);
      expect(result.seen.whereType<bool>(), [false]);

      // Recovery is reported on the next check, without a confirmation delay.
      async.elapse(networkReachabilityCheckInterval);
      expect(result.seen.whereType<bool>(), [false, true]);
      expect(result.probes(), 3);
    });
  });

  test('a reachable network is reported at once', () {
    fakeAsync((async) {
      final result = watch(async, [true]);
      expect(result.seen.whereType<bool>(), [true]);
      expect(result.probes(), 1);
    });
  });
}
