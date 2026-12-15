import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/recurring/data/recurring_read_repository.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late MonekoDatabase database;
  late _RecordingRemote remote;
  late RecurringReadRepository repository;

  const personalUsd = RecurringReadScope(
    userId: _userId,
    householdId: null,
    currencies: ['usd'],
  );

  setUp(() {
    database = MonekoDatabase.inMemory();
    remote = _RecordingRemote();
    repository = RecurringReadRepository(database: database, remote: remote);
  });

  tearDown(() async {
    await database.close();
  });

  group('request contract', () {
    test('household page requests send normalized scope and cursor', () async {
      remote.respond('recurring-read', {
        'success': true,
        'data': _page([_series(_seriesA)]),
      });
      const scope = RecurringReadScope(
        userId: _userId,
        householdId: _householdId,
        currencies: [' eur', 'USD', 'usd', ''],
      );

      await repository.fetchSeriesPage(
        scope: scope,
        cursor: RecurringSeriesCursor(
          nextOccurrenceDate: DateTime(2026, 9, 5, 18, 30),
          id: _seriesA,
        ),
        limit: 10,
      );

      final body = remote.bodies.single;
      expect(body['operation'], 'listSeries');
      expect(body['userId'], _userId);
      expect(body['householdId'], _householdId);
      expect(body['currencies'], ['EUR', 'USD']);
      expect(body['afterNextOccurrenceDate'], '2026-09-05');
      expect(body['afterId'], _seriesA);
      expect(body['limit'], 10);
      expect(body['reminderHistoryVersion'], 1);
    });

    test('personal first page omits household and cursor fields', () async {
      remote.respond('recurring-read', {
        'success': true,
        'data': _page(const []),
      });

      await repository.fetchSeriesPage(scope: personalUsd);

      final body = remote.bodies.single;
      expect(body.containsKey('householdId'), isFalse);
      expect(body.containsKey('afterNextOccurrenceDate'), isFalse);
      expect(body.containsKey('afterId'), isFalse);
      expect(body['limit'], 50);
    });

    test('series pages are cached per cursor and limit', () async {
      remote.respond('recurring-read', {
        'success': true,
        'data': _page([_series(_seriesA)]),
      });
      final cursor = RecurringSeriesCursor(
        nextOccurrenceDate: DateTime(2026, 9, 5),
        id: _seriesA,
      );

      await repository.fetchSeriesPage(
        scope: personalUsd,
        cursor: cursor,
        limit: 20,
      );

      expect(
        await repository.readCachedSeriesPage(
          scope: personalUsd,
          cursor: cursor,
          limit: 20,
        ),
        isNotNull,
      );
      expect(
        await repository.readCachedSeriesPage(scope: personalUsd, limit: 20),
        isNull,
      );
      expect(
        await repository.readCachedSeriesPage(
          scope: personalUsd,
          cursor: cursor,
          limit: 50,
        ),
        isNull,
      );
    });

    test('older occurrence pages send and cache the before date', () async {
      remote.respond('list-recurring-occurrences', {
        'success': true,
        'data': {'items': const [], 'has_more': false, 'next_cursor': null},
      });

      await repository.fetchOccurrencePage(
        userId: _userId,
        recurringId: _seriesA,
        beforeScheduledDate: DateTime(2026, 3, 1, 23, 59),
        limit: 5,
      );

      expect(remote.bodies.single['beforeScheduledDate'], '2026-03-01');
      expect(
        await repository.readCachedOccurrencePage(
          userId: _userId,
          recurringId: _seriesA,
          beforeScheduledDate: DateTime(2026, 3, 1),
          limit: 5,
        ),
        isNotNull,
      );
      expect(
        await repository.readCachedOccurrencePage(
          userId: _userId,
          recurringId: _seriesA,
          limit: 5,
        ),
        isNull,
      );
    });
  });

  group('response validation', () {
    test('a missing response fails with the generic message', () async {
      await expectLater(
        repository.fetchBadge(personalUsd),
        throwsA(
          isA<RecurringReadException>().having(
            (error) => error.toString(),
            'message',
            'Unable to load recurring transactions',
          ),
        ),
      );
    });

    test('an unsuccessful response surfaces the server error', () async {
      remote.respond('recurring-read', {
        'success': false,
        'error': 'Space access revoked',
      });

      await expectLater(
        repository.fetchSeriesPage(scope: personalUsd),
        throwsA(
          isA<RecurringReadException>().having(
            (error) => error.message,
            'message',
            'Space access revoked',
          ),
        ),
      );
    });

    test('an unsuccessful response without an error uses the fallback', () {
      remote.respond('recurring-read', {'success': 'true'});

      expect(
        repository.fetchSeriesDetail(userId: _userId, recurringId: _seriesA),
        throwsA(
          isA<RecurringReadException>().having(
            (error) => error.message,
            'message',
            'Unable to load recurring transactions',
          ),
        ),
      );
    });

    test('non-map page data is rejected without caching', () async {
      remote.respond('recurring-read', {'success': true, 'data': const []});

      await expectLater(
        repository.fetchSeriesPage(scope: personalUsd),
        throwsA(
          isA<RecurringReadException>().having(
            (error) => error.message,
            'message',
            'Invalid recurring read response',
          ),
        ),
      );
      expect(await repository.readCachedSeriesPage(scope: personalUsd), isNull);
    });

    test(
      'a non-boolean badge is rejected and keeps the cached value',
      () async {
        remote.respond('recurring-read', {'success': true, 'data': true});
        expect(await repository.fetchBadge(personalUsd), isTrue);

        remote.respond('recurring-read', {'success': true, 'data': 'yes'});
        await expectLater(
          repository.fetchBadge(personalUsd),
          throwsA(
            isA<RecurringReadException>().having(
              (error) => error.message,
              'message',
              'Invalid recurring badge response',
            ),
          ),
        );
        expect(await repository.readCachedBadge(personalUsd), isTrue);
      },
    );
  });

  group('replacement budget', () {
    Future<({int? remainingCount, DateTime firstStartDate})> fetch(
      Map<String, dynamic> data,
    ) {
      remote.respond('recurring-read', {'success': true, 'data': data});
      return repository.fetchReplacementBudget(
        userId: _userId,
        recurringId: _seriesA,
      );
    }

    test('returns the bounded remaining count and first start date', () async {
      final budget = await fetch({
        'first_start_date': '2026-12-20',
        'remaining_count': 3,
      });

      expect(budget.firstStartDate, DateTime(2026, 12, 20));
      expect(budget.remainingCount, 3);
      expect(remote.bodies.single['operation'], 'getReplacementBudget');
      expect(remote.bodies.single['recurringId'], _seriesA);
    });

    test('an unbounded series has no remaining count', () async {
      final budget = await fetch({'first_start_date': '2027-01-01'});

      expect(budget.remainingCount, isNull);
      expect(budget.firstStartDate, DateTime(2027, 1, 1));
    });

    test('zero remaining occurrences is a valid budget', () async {
      final budget = await fetch({
        'first_start_date': '2027-01-01',
        'remaining_count': 0,
      });

      expect(budget.remainingCount, 0);
    });

    test('rejects a missing or malformed start date', () async {
      for (final data in <Map<String, dynamic>>[
        {'remaining_count': 2},
        {'first_start_date': 'tomorrow', 'remaining_count': 2},
      ]) {
        await expectLater(
          fetch(data),
          throwsA(isA<RecurringReadException>()),
          reason: '$data',
        );
      }
    });

    test('rejects a negative or non-integer remaining count', () async {
      for (final count in <Object>[-1, '3', 2.5]) {
        await expectLater(
          fetch({'first_start_date': '2027-01-01', 'remaining_count': count}),
          throwsA(
            isA<RecurringReadException>().having(
              (error) => error.message,
              'message',
              'Invalid recurring replacement budget',
            ),
          ),
          reason: '$count',
        );
      }
    });
  });

  test('invalidating a scope clears its badge and pages only', () async {
    const householdEur = RecurringReadScope(
      userId: _userId,
      householdId: _householdId,
      currencies: ['EUR'],
    );
    remote.respond('recurring-read', {'success': true, 'data': true});
    await repository.fetchBadge(personalUsd);
    await repository.fetchBadge(householdEur);
    remote.respond('recurring-read', {
      'success': true,
      'data': _page([_series(_seriesA)]),
    });
    await repository.fetchSeriesPage(scope: personalUsd);
    await repository.fetchSeriesPage(scope: personalUsd, limit: 10);
    await repository.fetchSeriesPage(scope: householdEur);
    remote.respond('recurring-read', {
      'success': true,
      'data': _series(_seriesA),
    });
    await repository.fetchSeriesDetail(userId: _userId, recurringId: _seriesA);

    await repository.invalidateScope(personalUsd);

    expect(await repository.readCachedBadge(personalUsd), isNull);
    expect(await repository.readCachedSeriesPage(scope: personalUsd), isNull);
    expect(
      await repository.readCachedSeriesPage(scope: personalUsd, limit: 10),
      isNull,
    );
    expect(await repository.readCachedBadge(householdEur), isTrue);
    expect(
      await repository.readCachedSeriesPage(scope: householdEur),
      isNotNull,
    );
    // Series details are keyed by id and survive a list invalidation.
    expect(
      await repository.readCachedSeriesDetail(
        userId: _userId,
        recurringId: _seriesA,
      ),
      isNotNull,
    );
  });

  group('pending mutation overlay', () {
    test(
      'orders series by next date, then id, after a pending change',
      () async {
        remote.respond('recurring-read', {
          'success': true,
          'data': _page([
            _series(_seriesC, next: '2026-09-01'),
            _series(_seriesB, next: '2026-08-01'),
            _series(_seriesA, next: '2026-09-01'),
          ]),
        });
        await repository.fetchSeriesPage(scope: personalUsd);
        // A pending EUR series is outside the USD scope but makes the overlay
        // non-empty, so the merged page must still be ordered.
        await database.writeOptimisticTransaction(
          entry: _entry(_seriesD, currency: 'EUR'),
          clientMutationId: 'create-eur',
          operation: 'create',
          payload: const {'functionName': 'save-expense'},
        );

        final cached = await repository.readCachedSeriesPage(
          scope: personalUsd,
        );

        expect(cached?.items.map((item) => item.transaction.id), [
          _seriesB,
          _seriesA,
          _seriesC,
        ]);
      },
    );

    test(
      'a pending new series in scope appears with a projected date',
      () async {
        remote.respond('recurring-read', {
          'success': true,
          'data': _page([_series(_seriesA, next: '2026-08-15')]),
        });
        await repository.fetchSeriesPage(scope: personalUsd);
        await database.writeOptimisticTransaction(
          entry: _entry(_seriesD, currency: 'usd'),
          clientMutationId: 'create-usd',
          operation: 'create',
          payload: const {'functionName': 'save-expense'},
        );

        final cached = await repository.readCachedSeriesPage(
          scope: personalUsd,
        );
        final today = DateTime.now();

        expect(cached?.items.map((item) => item.transaction.id), [
          _seriesA,
          _seriesD,
        ]);
        final pending = cached!.items.last;
        expect(pending.transaction.currency, 'USD');
        expect(pending.transaction.ownerType, 'me');
        expect(pending.actionableCount, 0);
        expect(pending.latestActionableOccurrenceDate, isNull);
        expect(
          pending.nextOccurrenceDate!.isBefore(
            DateTime(today.year, today.month, today.day),
          ),
          isFalse,
        );
      },
    );

    test('a pending schedule change drops stale server progress', () async {
      remote.respond('recurring-read', {
        'success': true,
        'data': _page([_series(_seriesA, next: '2026-08-15')]),
      });
      await repository.fetchSeriesPage(scope: personalUsd);
      await database.writeOptimisticTransactionUpdate(
        originalEntry: _entry(_seriesA, currency: 'USD'),
        updatedEntry: _entry(_seriesA, currency: 'USD', frequency: 'weekly'),
        clientMutationId: 'reschedule',
        payload: const {'functionName': 'update-expense'},
      );

      final item = (await repository.readCachedSeriesPage(
        scope: personalUsd,
      ))!.items.single;

      expect(item.transaction.recurrenceRule?.toJson()['frequency'], 'weekly');
      expect(item.nextOccurrenceDate, isNot(DateTime(2026, 8, 15)));
      expect(item.latestActionableOccurrenceDate, isNull);
      expect(item.actionableCount, 0);
    });
  });

  group('SupabaseRecurringReadRemoteDataSource', () {
    late SupabaseClient client;

    setUp(() {
      client = SupabaseClient(
        'http://localhost',
        'anon',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
    });

    tearDown(() async {
      await client.dispose();
    });

    test('refuses to read without a matching signed-in actor', () async {
      final source = SupabaseRecurringReadRemoteDataSource(client);

      for (final body in <Map<String, dynamic>>[
        const {'operation': 'badge'},
        const {'operation': 'badge', 'userId': _userId},
      ]) {
        await expectLater(
          source.invoke('recurring-read', body: body),
          throwsA(
            isA<RecurringReadException>().having(
              (error) => error.message,
              'message',
              'The active account changed',
            ),
          ),
        );
      }
    });
  });
}

class _RecordingRemote implements RecurringReadRemoteDataSource {
  final Map<String, dynamic> _responses = {};
  final List<Map<String, dynamic>> bodies = [];

  void respond(String functionName, dynamic response) {
    _responses[functionName] = response;
  }

  @override
  Future<dynamic> invoke(
    String functionName, {
    required Map<String, dynamic> body,
  }) async {
    bodies.add(body);
    return _responses[functionName];
  }
}

Map<String, dynamic> _page(List<Map<String, dynamic>> items) => {
  'items': items,
  'has_more': false,
  'next_cursor': null,
};

Map<String, dynamic> _series(String id, {String next = '2026-08-15'}) => {
  'id': id,
  'user_id': _userId,
  'date': '2026-01-15',
  'category': 'Subscriptions',
  'raw_text': 'Music',
  'amount_cents': 2500,
  'currency': 'USD',
  'owner_type': 'me',
  'privacy_scope': 'full',
  'household_id': null,
  'is_recurring': true,
  'recurrence_rule': {
    'frequency': 'monthly',
    'anchor_date': '2026-01-15',
    'interval': 1,
    'projection_enabled': true,
  },
  'type': 'expense',
  'created_at': '2026-01-01T10:00:00Z',
  'updated_at': '2026-07-01T10:00:00Z',
  'next_occurrence_date': next,
  'latest_actionable_occurrence_date': '2026-07-15',
  'actionable_count': 2,
};

ExpenseEntry _entry(
  String id, {
  required String currency,
  String frequency = 'monthly',
}) => ExpenseEntry(
  id: id,
  userId: _userId,
  date: DateTime(2026, 1, 15),
  amountCents: 2500,
  currency: currency,
  category: 'Subscriptions',
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 7, 1),
  rawText: 'Music',
  type: 'expense',
  isRecurring: true,
  recurrenceRuleJson: {
    'frequency': frequency,
    'anchor_date': '2026-01-15',
    'interval': 1,
    'projection_enabled': true,
  },
);

const _userId = '11111111-1111-4111-8111-111111111111';
const _householdId = '55555555-5555-4555-8555-555555555555';
const _seriesA = '22222222-2222-4222-8222-22222222222a';
const _seriesB = '22222222-2222-4222-8222-22222222222b';
const _seriesC = '22222222-2222-4222-8222-22222222222c';
const _seriesD = '22222222-2222-4222-8222-22222222222d';
