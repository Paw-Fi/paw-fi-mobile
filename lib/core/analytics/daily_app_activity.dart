class DailyAppActivity {
  DailyAppActivity(this._send, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final Future<bool> Function(String actor) _send;
  final DateTime Function() _now;
  final _pending = <String>{};
  final _acknowledged = <String, DateTime>{};
  final _retryAfter = <String, DateTime>{};

  Future<void> observe(String actor) async {
    final now = _now().toUtc();
    final day = DateTime.utc(now.year, now.month, now.day);
    if (_acknowledged[actor] == day ||
        _retryAfter[actor]?.isAfter(now) == true ||
        !_pending.add(actor)) {
      return;
    }
    try {
      if (await _send(actor)) _acknowledged[actor] = day;
    } catch (_) {
      // Telemetry must not affect the financial shell.
    } finally {
      _retryAfter[actor] = now.add(const Duration(minutes: 5));
      if (_acknowledged[actor] == day) _retryAfter.remove(actor);
      _pending.remove(actor);
    }
  }
}
