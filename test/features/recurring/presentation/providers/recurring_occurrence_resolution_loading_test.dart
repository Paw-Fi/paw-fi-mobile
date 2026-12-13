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

  test('every series is asked for at once, each exactly once', () async {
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

    await pumpEventQueue();
    for (final gate in gates.values) {
      gate.complete();
    }
    await resolution;

    expect(requested.toSet(), {for (final item in series) item.id});
    expect(requested, hasLength(series.length));
    // The ledger loader turns requests made together into one request.
    expect(mostAtOnce, series.length);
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

  group('the ledger loader', () {
    const window = Duration(milliseconds: 5);
    // Server series IDs are UUIDs; the server refuses any other ID.
    String seriesId(int index) =>
        '00000000-0000-4000-8000-${'$index'.padLeft(12, '0')}';
    const denied = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
    late List<Map<String, dynamic>> requests;
    late RecurringOccurrenceLedgerLoader loader;

    Map<String, dynamic> ledgerOf(String id) => {
      'items': [
        {'recurring_id': id, 'scheduled_occurrence_date': '2026-03-01'},
      ],
    };

    setUp(() {
      requests = [];
      loader = RecurringOccurrenceLedgerLoader((body) async {
        requests.add(body);
        final ids = body['recurringIds'] as List?;
        if (ids == null) {
          return {'success': true, 'data': ledgerOf(body['recurringId'] as String)};
        }
        return {
          'success': true,
          'data': {
            'series': {
              for (final id in ids.cast<String>())
                id: id == denied
                    ? {'success': false, 'code': 'OCCURRENCE_UNAUTHORIZED'}
                    : {'success': true, 'data': ledgerOf(id)},
            },
          },
        };
      }, window: window);
    });

    test('series asked for together travel in one request', () async {
      final ids = [
        for (var index = 0; index < 11; index++) seriesId(index),
        denied,
      ];
      final ledgers = await Future.wait([
        for (final id in ids) loader.load(userId: 'user-1', recurringId: id),
        // The same series asked for twice is read once.
        loader.load(userId: 'user-1', recurringId: seriesId(0)),
      ]);

      expect(requests, hasLength(1));
      expect(requests.single['recurringIds'], ids);
      expect(requests.single['userId'], 'user-1');
      expect(requests.single['reminderHistoryVersion'], 1);
      expect(requests.single.containsKey('recurringId'), isFalse);
      for (var index = 0; index < 11; index++) {
        expect(
          (ledgers[index]!['items'] as List).single['recurring_id'],
          ids[index],
        );
      }
      // A series the server refused fails alone.
      expect(ledgers[11], isNull);
      expect(ledgers[12], same(ledgers[0]));
    });

    test('one series keeps the single-series request', () async {
      final ledger = await loader.load(
        userId: 'user-1',
        recurringId: seriesId(1),
      );
      expect(requests.single['recurringId'], seriesId(1));
      expect(requests.single.containsKey('recurringIds'), isFalse);
      expect((ledger!['items'] as List).single['recurring_id'], seriesId(1));
    });

    test('more series than one request holds are split', () async {
      final ids = [for (var index = 0; index < 120; index++) seriesId(index)];
      final ledgers = await Future.wait([
        for (final id in ids) loader.load(userId: 'user-1', recurringId: id),
      ]);
      expect(
        [for (final request in requests) (request['recurringIds'] as List).length],
        [50, 50, 20],
      );
      expect(ledgers.whereType<Map<String, dynamic>>(), hasLength(120));
    });

    test('later requests and other accounts get their own request', () async {
      await Future.wait([
        loader.load(userId: 'user-1', recurringId: seriesId(1)),
        loader.load(userId: 'user-2', recurringId: seriesId(2)),
      ]);
      expect({for (final request in requests) request['userId']}, {
        'user-1',
        'user-2',
      });
      await loader.load(userId: 'user-1', recurringId: seriesId(1));
      expect(requests, hasLength(3));
    });

    test('a failed request fails every series that was in it', () async {
      final failing = RecurringOccurrenceLedgerLoader(
        (body) async => throw StateError('offline'),
        window: window,
      );
      final first = failing.load(userId: 'user-1', recurringId: seriesId(1));
      final second = failing.load(userId: 'user-1', recurringId: seriesId(2));
      await expectLater(first, throwsStateError);
      await expectLater(second, throwsStateError);
    });

    test('a series that has not synced yet is read locally only', () async {
      const unsynced = 'optimistic-recurring-1765500000000000';
      expect(
        await loader.load(userId: 'user-1', recurringId: unsynced),
        isNull,
      );
      expect(requests, isEmpty);

      final ledgers = await Future.wait([
        loader.load(userId: 'user-1', recurringId: seriesId(1)),
        loader.load(userId: 'user-1', recurringId: unsynced),
        loader.load(userId: 'user-1', recurringId: seriesId(2)),
      ]);
      // One temporary ID would make the server refuse the whole request.
      expect(requests.single['recurringIds'], [seriesId(1), seriesId(2)]);
      expect(ledgers[0], isNotNull);
      expect(ledgers[1], isNull);
      expect(ledgers[2], isNotNull);
    });
  });
}
