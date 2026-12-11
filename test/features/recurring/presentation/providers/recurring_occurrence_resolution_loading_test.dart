import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';

RecurringTransaction _series(String id) => RecurringTransaction(
  id: id,
  date: DateTime(2026, 1, 1),
  category: 'rent',
  description: 'Series $id',
  source: null,
  amount: 10,
  currency: 'EUR',
  ownerType: 'me',
  privacyScope: 'full',
  householdId: null,
  payerUserId: null,
  recurrenceRule: RecurrenceRule(
    frequency: 'monthly',
    anchorDate: DateTime(2026, 1, 1),
  ),
  type: 'expense',
  attachments: const [],
  createdAt: DateTime(2026, 1, 1),
  updatedAt: null,
);

void main() {
  final query = RecurringOccurrenceProjectionResolutionQuery(
    userId: 'user-1',
    householdId: null,
    startDate: DateTime(2026, 3, 1),
    endDate: DateTime(2026, 3, 31),
  );

  test('series are read a few at a time, each exactly once', () async {
    final series = [
      for (var index = 0; index < 11; index++) _series('s$index'),
    ];
    final requested = <String>[];
    final gates = <String, Completer<void>>{};
    var running = 0;
    var mostAtOnce = 0;

    final resolution = loadRecurringOccurrenceProjectionResolution(
      query: query,
      recurringTransactions: series,
      loadOccurrences: (occurrenceQuery) async {
        requested.add(occurrenceQuery.recurringId);
        expect(occurrenceQuery.startDate, query.startDate);
        expect(occurrenceQuery.endDate, query.endDate);
        running++;
        if (running > mostAtOnce) mostAtOnce = running;
        await (gates[occurrenceQuery.recurringId] = Completer<void>()).future;
        running--;
        return const [];
      },
    );

    while (requested.length < series.length) {
      await pumpEventQueue();
      for (final gate in gates.values) {
        if (!gate.isCompleted) gate.complete();
      }
    }
    await resolution;

    expect(requested.toSet(), {for (final item in series) item.id});
    expect(requested, hasLength(series.length));
    expect(mostAtOnce, 4);
  });

  test('nothing is requested for an empty window or an empty user', () async {
    var calls = 0;
    Future<List<RecurringOccurrenceTimelineItem>> load(
      RecurringOccurrenceTimelineQuery _,
    ) async {
      calls++;
      return const [];
    }

    await loadRecurringOccurrenceProjectionResolution(
      query: RecurringOccurrenceProjectionResolutionQuery(
        userId: '',
        householdId: null,
        startDate: DateTime(2026, 3, 1),
        endDate: DateTime(2026, 3, 31),
      ),
      recurringTransactions: [_series('s1')],
      loadOccurrences: load,
    );
    await loadRecurringOccurrenceProjectionResolution(
      query: RecurringOccurrenceProjectionResolutionQuery(
        userId: 'user-1',
        householdId: null,
        startDate: DateTime(2026, 3, 31),
        endDate: DateTime(2026, 3, 1),
      ),
      recurringTransactions: [_series('s1')],
      loadOccurrences: load,
    );
    expect(calls, 0);
  });

  test('a failed series read fails the resolution, as before', () async {
    await expectLater(
      loadRecurringOccurrenceProjectionResolution(
        query: query,
        recurringTransactions: [_series('s1'), _series('s2')],
        loadOccurrences: (occurrenceQuery) async {
          if (occurrenceQuery.recurringId == 's2') throw StateError('boom');
          return const [];
        },
      ),
      throwsStateError,
    );
  });
}
