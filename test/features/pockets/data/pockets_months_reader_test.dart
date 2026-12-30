import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/pockets/data/pockets_month_request_gate.dart';
import 'package:moneko/features/pockets/data/pockets_months_reader.dart';

// Two reads of a month may be on their way at once: one from before a change
// and one from after it. An entry that is not sent yet is counted over the
// month that was kept.

const _ask = PocketsMonthAsk(
  userId: 'user-1',
  scope: 'personal',
  householdId: null,
  budgetMonth: '2026-12-01',
  currency: 'EUR',
  allowCurrencyFallback: false,
);

void main() {
  late List<Completer<Object?>> answers;
  late PocketsMonthRequestGate gate;

  setUp(() {
    answers = [];
    gate = PocketsMonthRequestGate(
      monthsReader: PocketsMonthsReader((_, _) {
        answers.add(Completer());
        return answers.last.future;
      }),
    );
  });

  Future<Object?> read({bool isUnchanged = false}) => gate
      .run(
        'december',
        () => throw UnimplementedError(),
        ask: _ask,
        highPriority: true,
        force: !isUnchanged,
        isUnchanged: isUnchanged,
      )
      .then((month) => month['spent']);

  void answer(int read, {required int spent}) => answers[read].complete([
    {
      'tag': 'tag-$spent',
      'month': {'spent': spent},
    },
  ]);

  test('an answer that was overtaken does not replace the newer one', () async {
    final before = read();
    gate.invalidate();
    final after = read();
    answer(1, spent: 150);
    expect(await after, 150);
    answer(0, spent: 100);
    expect(await before, 100);

    expect(await read(isUnchanged: true), 150);
    expect(answers, hasLength(2));
  });

  test('nor does one that comes after its time limit', () {
    fakeAsync((async) {
      Object? error;
      read().then<void>((_) {}, onError: (Object e) => error = e);
      async.elapse(PocketsMonthRequestGate.defaultSendTimeout);
      expect(error, isA<TimeoutException>());

      final spent = <Object?>[];
      read().then(spent.add);
      async.flushMicrotasks();
      answer(1, spent: 150);
      async.flushMicrotasks();
      answer(0, spent: 100);
      async.flushMicrotasks();
      read(isUnchanged: true).then(spent.add);
      async.flushMicrotasks();
      expect(spent, [150, 150]);
    });
  });
}
