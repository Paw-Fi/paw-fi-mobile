import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_delta_sync_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

const _user = 'user_1';
const _id1 = '00000000-0000-4000-8000-000000000001';
const _id2 = '00000000-0000-4000-8000-000000000002';

Map<String, dynamic> _row(
  String id, {
  String? userId = _user,
  String? contactId,
  String? householdId,
  int amountCents = 1250,
}) => {
  'id': id,
  'user_id': userId,
  'contact_id': contactId,
  'household_id': householdId,
  'date': '2026-04-10',
  'amount_cents': amountCents,
  'currency': 'EUR',
  'created_at': '2026-04-10T09:00:00.000Z',
  'updated_at': '2026-04-10T09:00:00.000Z',
  'type': 'expense',
};

typedef _Call = ({DateTime? since, String? sinceId});

void main() {
  late MonekoDatabase database;
  setUp(() => database = MonekoDatabase.inMemory());
  tearDown(() => database.close());

  test('each pull re-reads a short window before the stored cursor', () async {
    final calls = <_Call>[];
    var response = <String, dynamic>{
      'transactions': [_row('expense_1')],
      'nextCursor': '2026-04-10T09:01:00.000Z',
      'nextCursorId': _id2,
      'hasMore': false,
    };
    final service = MobileDeltaSyncService(
      database: database,
      overlap: const Duration(minutes: 2),
      fetchDelta:
          ({
            required userId,
            required since,
            required sinceId,
            required limit,
          }) async {
            calls.add((since: since, sinceId: sinceId));
            return MobileDelta.fromJson(response);
          },
    );

    await service.pullAndApply(userId: _user);
    expect(calls.single, (since: null, sinceId: null));

    // The second pull starts two minutes earlier and receives a row that was
    // committed late, ordered before the stored cursor.
    response = {
      'transactions': [_row('late_commit')],
      'nextCursor': '2026-04-10T09:00:30.000Z',
      'nextCursorId': _id1,
      'hasMore': false,
    };
    final second = await service.pullAndApply(userId: _user);
    expect(calls.last, (
      since: DateTime.parse('2026-04-10T08:59:00.000Z'),
      sinceId: null,
    ));
    expect(second.changedLocally, isTrue);
    expect(
      await database.getTransactionByIdOrClientRecordId('late_commit'),
      isNotNull,
    );

    // The stored cursor did not move backwards.
    response = {'transactions': <Object>[], 'hasMore': false};
    await service.pullAndApply(userId: _user);
    expect(calls.last.since, DateTime.parse('2026-04-10T08:59:00.000Z'));
  });

  test('re-reading rows the device already holds is not a change', () async {
    final service = MobileDeltaSyncService(
      database: database,
      overlap: const Duration(minutes: 2),
      fetchDelta:
          ({
            required userId,
            required since,
            required sinceId,
            required limit,
          }) async => MobileDelta.fromJson({
            'transactions': [_row('expense_1')],
            'nextCursor': '2026-04-10T09:01:00.000Z',
            'nextCursorId': _id1,
            'hasMore': false,
          }),
    );

    expect((await service.pullAndApply(userId: _user)).changedLocally, isTrue);
    final revision = database.transactionRevision;
    expect((await service.pullAndApply(userId: _user)).changedLocally, isFalse);
    expect(database.transactionRevision, revision);
  });

  test('a row without an owner never aborts the pull', () async {
    final service = MobileDeltaSyncService(
      database: database,
      fetchDelta:
          ({
            required userId,
            required since,
            required sinceId,
            required limit,
          }) async => MobileDelta.fromJson({
            'transactions': [
              _row('contact_personal', userId: null, contactId: 'contact_1'),
              _row(
                'unowned_shared',
                userId: null,
                contactId: 'contact_2',
                householdId: 'space_1',
              ),
              _row('expense_1'),
            ],
            'nextCursor': '2026-04-10T09:01:00.000Z',
            'nextCursorId': _id1,
            'hasMore': false,
          }),
    );

    final result = await service.pullAndApply(userId: _user);

    expect(result.transactions.map((entry) => entry.id), [
      'contact_personal',
      'expense_1',
    ]);
    final personal = await database.getRecentTransactions(
      userId: _user,
      householdId: null,
      limit: 10,
    );
    expect(personal.map((entry) => entry.id).toSet(), {
      'contact_personal',
      'expense_1',
    });
    expect(
      await database.getTransactionByIdOrClientRecordId('unowned_shared'),
      isNull,
    );
    expect(
      await database.getSyncCursorValue(
        entityName: mobileDeltaEntityName,
        scopeKey: '$_user:all',
      ),
      isNotNull,
    );
  });

  test(
    'a backend without the newer delta is read through the older one',
    () async {
      var preferredCalls = 0;
      var fallbackCalls = 0;
      final fetch = mobileDeltaFetcherWithFallback(
        preferred:
            ({
              required userId,
              required since,
              required sinceId,
              required limit,
            }) async {
              preferredCalls++;
              throw const PostgrestException(
                message: 'missing',
                code: 'PGRST202',
              );
            },
        fallback:
            ({
              required userId,
              required since,
              required sinceId,
              required limit,
            }) async {
              fallbackCalls++;
              return const MobileDelta();
            },
      );

      for (var pull = 0; pull < 3; pull++) {
        await fetch(userId: _user, since: null, sinceId: null, limit: 500);
      }
      expect(preferredCalls, 1);
      expect(fallbackCalls, 3);
    },
  );

  test('any other delta failure is not hidden by the fallback', () async {
    final fetch = mobileDeltaFetcherWithFallback(
      preferred:
          ({
            required userId,
            required since,
            required sinceId,
            required limit,
          }) async =>
              throw const PostgrestException(message: 'denied', code: '42501'),
      fallback:
          ({
            required userId,
            required since,
            required sinceId,
            required limit,
          }) async => const MobileDelta(),
    );

    await expectLater(
      fetch(userId: _user, since: null, sinceId: null, limit: 500),
      throwsA(isA<PostgrestException>()),
    );
  });

  test('a full transfer read lists what the server still holds', () async {
    const transferA = '0000000a-0000-4000-8000-000000000000';
    const transferB = '0000000b-0000-4000-8000-000000000000';
    final service = MobileDeltaSyncService(
      database: database,
      fetchDelta:
          ({
            required userId,
            required since,
            required sinceId,
            required limit,
          }) async => const MobileDelta(),
      fetchTransferDelta:
          ({
            required userId,
            required since,
            required sinceId,
            required limit,
          }) async => MobileDelta.fromJson({
            'transactions': [
              _row('transfer:$transferA:in'),
              _row('transfer:$transferA:out'),
            ],
            'deletedTransactionIds': [
              'transfer:$transferB:in',
              'transfer:$transferB:out',
            ],
            'hasMore': false,
          }),
    );

    expect(await service.pullAllTransfers(userId: _user), {transferA});
  });
}
