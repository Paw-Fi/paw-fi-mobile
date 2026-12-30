import 'package:hooks_riverpod/hooks_riverpod.dart';

final shellQuestionsProvider = Provider((ref) => ShellQuestions());

/// What the main shell has already asked the server, so that a round does not
/// ask twice and a quick return to the app does not ask everything again.
///
/// Only for what is not on screen. New entries, the plan and the visible tab
/// are asked for on every return.
class ShellQuestions {
  ShellQuestions({DateTime Function() now = DateTime.now}) : _now = now;

  /// Coming back asks again what was asked longer ago.
  static const keepFor = Duration(minutes: 1);

  final DateTime Function() _now;
  final _asked = <Object, _Question>{};
  DateTime? _roundStartedAt;
  int _round = 0;

  /// The system can report a return right after the start, for example when it
  /// has asked for Face ID. The round that is under way covers it.
  bool get hasJustStarted {
    final startedAt = _roundStartedAt;
    return startedAt != null &&
        _now().difference(startedAt).abs() < const Duration(seconds: 5);
  }

  /// Starts a round, in which no question is asked twice.
  void startRound() {
    _round++;
    _roundStartedAt = _now();
  }

  /// Everything is asked again from here on.
  void forget() => _asked.clear();

  /// Runs [ask], which tells whether the server answered, unless the answer is
  /// known or on its way in this round. [changes] stands for everything that
  /// has changed in the app so far: a later round does not count an answer
  /// from before the latest change.
  Future<void> askOnce(
    Object question, {
    required Object changes,
    required Future<bool> Function() ask,
    bool isShown = false,
  }) async {
    final last = _asked[question];
    if (last != null &&
        (last.round == _round ||
            !isShown &&
                last.isAnswered &&
                last.changes == changes &&
                _now().difference(last.askedAt).abs() < keepFor)) {
      last.changes = changes;
      return;
    }
    final asked = _asked[question] = _Question(_round, _now(), changes);
    asked.isAnswered = await ask();
  }
}

class _Question {
  _Question(this.round, this.askedAt, this.changes);

  final int round;
  final DateTime askedAt;
  Object changes;
  bool isAnswered = false;
}
