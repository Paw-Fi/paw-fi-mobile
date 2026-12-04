import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/analytics/daily_app_activity.dart';

void main() {
  test('coalesces, deduplicates by actor, and admits a new UTC day', () async {
    var now = DateTime.utc(2026, 12, 4, 23);
    final pending = Completer<bool>();
    final actors = <String>[];
    final activity = DailyAppActivity((actor) async {
      actors.add(actor);
      return pending.future;
    }, now: () => now);

    final first = activity.observe('a');
    await activity.observe('a');
    expect(actors, ['a']);
    pending.complete(true);
    await first;
    await activity.observe('a');
    await activity.observe('b');
    now = now.add(const Duration(hours: 1));
    await activity.observe('a');
    expect(actors, ['a', 'b', 'a']);
  });

  test('a failure stays silent and retries only after cooldown', () async {
    var now = DateTime.utc(2026, 12, 4);
    var attempts = 0;
    final activity = DailyAppActivity((_) async {
      if (++attempts == 1) throw StateError('offline');
      return true;
    }, now: () => now);

    await activity.observe('a');
    await activity.observe('a');
    expect(attempts, 1);
    now = now.add(const Duration(minutes: 5));
    await activity.observe('a');
    await activity.observe('a');
    expect(attempts, 2);
  });
}
