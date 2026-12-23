import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/household_settlement_outbox_dispatcher.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sqlite3/sqlite3.dart';

String _token(String character) => 'v1:${List.filled(64, character).join()}';

Map<String, dynamic> _result(String id, {String status = 'applied'}) => {
      'status': status,
      'replayed': false,
      'client_mutation_id': id,
      'settlement_event_id': status == 'applied' ? 'event-$id' : null,
      'requested_amount_cents': 4000,
      'applied_amount_cents': status == 'applied' ? 4000 : 0,
      'pair_balance_before_cents': 10000,
      'pair_balance_after_cents': status == 'applied' ? 6000 : 10000,
      'current_net_cents': status == 'applied' ? 6000 : 10000,
      'cleared_pair_balance': false,
      'result_snapshot_token': _token('b'),
    };

Future<LocalMutationOutboxData> _enqueue(MonekoDatabase database, String id) =>
    database.enqueueHouseholdSettlementMutation(
      userId: 'actor',
      householdId: '00000000-0000-0000-0000-000000000001',
      memberUserId: '00000000-0000-0000-0000-000000000002',
      mode: 'to_member',
      amountCents: 4000,
      currency: 'EUR',
      note: 'Partial payment',
      expectedSnapshotToken: _token('a'),
      clientMutationId: id,
    );

void main() {
  test(
      'server acknowledgement survives SQLite close and reopen without pending resurrection',
      () async {
    final directory =
        await Directory('.dart_tool').createTemp('settlement-restart-');
    var database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.open('${directory.path}/ledger.sqlite'));
    try {
      final mutation = await _enqueue(database, 'restart');
      await persistHouseholdSettlementAcknowledgement(
          database: database,
          actorUserId: 'actor',
          payload: LocalHouseholdSettlementMutationPayload.fromJson(
              jsonDecode(mutation.payloadJson) as Map<String, dynamic>),
          result: parseHouseholdSettlementWriteResult(_result('restart'),
              expectedClientMutationId: 'restart', expectedAmountCents: 4000));
      await database.markMutationSynced('restart');
      await database.close();
      database = MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite3.open('${directory.path}/ledger.sqlite'));
      expect(
          await database.getPendingHouseholdSettlementMutations(
              householdId: mutation.entityId),
          isEmpty);
      final proof = await database.getHouseholdSettlementAcknowledgements(
          actorUserId: 'actor', householdId: mutation.entityId);
      expect(proof.single['amount_cents'], 4000);
      expect(proof.single['client_mutation_id'], 'restart');
      expect(proof.single['id'], 'event-restart');
      expect(
          await database.getHouseholdSettlementAcknowledgements(
              actorUserId: 'another-actor', householdId: mutation.entityId),
          isEmpty);
    } finally {
      await database.close();
      await directory.delete(recursive: true);
    }
  });
  test(
      'lost response retries the exact durable request through the real RPC SDK',
      () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final mutation = await _enqueue(database, 'lost-response');
    final requests = <Map<String, dynamic>>[];
    final client = SupabaseClient(
      'https://settlement.test',
      'test-key',
      httpClient: MockClient((request) async {
        expect(request.url.path,
            '/rest/v1/rpc/households_settle_amount_and_notify_v2');
        requests.add(jsonDecode(request.body) as Map<String, dynamic>);
        // Model an already-committed server result whose first response is lost.
        // Server idempotency itself is not implemented or certified by this stub.
        if (requests.length == 1) throw TimeoutException('response lost');
        return http.Response(
          jsonEncode({..._result('lost-response'), 'replayed': true}),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    addTearDown(client.dispose);
    var now = DateTime.now().toUtc().add(const Duration(seconds: 1));
    SyncCoordinator coordinator() => SyncCoordinator(
          database: database,
          now: () => now,
          dispatchMutation: (queued) async {
            await dispatchHouseholdSettlementMutation(
              client,
              queued,
              jsonDecode(queued.payloadJson) as Map<String, dynamic>,
            );
          },
        );

    expect(await coordinator().drainOutbox(maxMutations: 1), 0);
    final unresolved = await database.getHouseholdSettlementMutation(
      mutation.clientMutationId,
    );
    expect(unresolved!.status, localMutationStatusFailed);
    expect(unresolved.payloadJson, mutation.payloadJson);
    now = now.add(const Duration(minutes: 10));
    // A fresh coordinator models loss of in-process retry state.
    final synced = await coordinator().drainOutbox(maxMutations: 1);
    expect(synced, 1,
        reason: (await database.getHouseholdSettlementMutation(
          mutation.clientMutationId,
        ))
            ?.lastError);
    expect(requests, hasLength(2));
    expect(requests[1], requests[0]);
    expect(requests[1]['p_amount_cents'], 4000);
    expect(requests[1]['p_expected_snapshot_token'], _token('a'));
    expect(requests[1]['p_client_mutation_id'], 'lost-response');
    expect(
        await database.getPendingHouseholdSettlementMutations(
          householdId: mutation.entityId,
        ),
        isEmpty);
    expect(await coordinator().drainOutbox(), 0);
    expect(requests, hasLength(2));
  });

  for (final status in ['snapshot_conflict', 'nothing_to_settle']) {
    test('$status retires the request without an applied payment', () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final mutation = await _enqueue(database, status);
      final client = SupabaseClient(
        'https://settlement.test',
        'test-key',
        httpClient: MockClient((request) async => http.Response(
              jsonEncode(_result(status, status: status)),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            )),
      );
      addTearDown(client.dispose);
      final coordinator = SyncCoordinator(
        database: database,
        dispatchMutation: (queued) async {
          expect(
            await dispatchHouseholdSettlementMutation(
              client,
              queued,
              jsonDecode(queued.payloadJson) as Map<String, dynamic>,
            ),
            status,
          );
        },
      );
      final synced = await coordinator.drainOutbox();
      expect(synced, 1,
          reason: (await database.getHouseholdSettlementMutation(
            mutation.clientMutationId,
          ))
              ?.lastError);
      expect(
          await database.getPendingHouseholdSettlementMutations(
            householdId: mutation.entityId,
          ),
          isEmpty);
    });
  }

  test('malformed successful acknowledgment keeps the immutable attempt queued',
      () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final mutation = await _enqueue(database, 'malformed');
    final client = SupabaseClient(
      'https://settlement.test',
      'test-key',
      httpClient: MockClient((request) async => http.Response(
            jsonEncode({..._result('malformed'), 'applied_amount_cents': 8000}),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          )),
    );
    addTearDown(client.dispose);
    final coordinator = SyncCoordinator(
      database: database,
      dispatchMutation: (queued) async {
        await dispatchHouseholdSettlementMutation(
          client,
          queued,
          jsonDecode(queued.payloadJson) as Map<String, dynamic>,
        );
      },
    );
    expect(await coordinator.drainOutbox(maxMutations: 1), 0);
    final pending = await database.getPendingHouseholdSettlementMutations(
      householdId: mutation.entityId,
    );
    expect(pending.single.status, localMutationStatusFailed);
    expect(pending.single.payloadJson, mutation.payloadJson);
  });

  group('a database error from the settlement RPC', () {
    Future<
      ({
        MonekoDatabase database,
        LocalMutationOutboxData mutation,
        List<Object> cancelled,
        int Function() requests,
        SyncCoordinator Function(DateTime) coordinator,
      })
    >
    setUpRpcError(int status, Object body) async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final mutation = await _enqueue(database, 'refused');
      var requests = 0;
      final client = SupabaseClient(
        'https://settlement.test',
        'test-key',
        httpClient: MockClient((request) async {
          requests++;
          return http.Response(
            body is String ? body : jsonEncode(body),
            status,
            headers: {
              'content-type': body is String ? 'text/html' : 'application/json',
            },
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);
      final cancelled = <Object>[];
      return (
        database: database,
        mutation: mutation,
        cancelled: cancelled,
        requests: () => requests,
        coordinator: (DateTime now) => SyncCoordinator(
          database: database,
          now: () => now,
          dispatchMutation: (queued) => dispatchHouseholdSettlementMutation(
            client,
            queued,
            jsonDecode(queued.payloadJson) as Map<String, dynamic>,
          ),
          onMutationCancelled: (_, error) async => cancelled.add(error),
        ),
      );
    }

    test(
      'that refuses the request is final: cancelled once, never resent',
      () async {
        final setup = await setUpRpcError(400, {
          'code': 'P0001',
          'message':
              'households_settle_amount_and_notify: computed payment must be positive',
          'details': null,
          'hint': null,
        });
        var now = DateTime.now().toUtc();
        expect(await setup.coordinator(now).drainOutbox(), 0);
        final row = await setup.database.getHouseholdSettlementMutation(
          setup.mutation.clientMutationId,
        );
        expect(row!.status, localMutationStatusCancelled);
        expect(setup.cancelled, hasLength(1));
        final error =
            setup.cancelled.single as NonRetryableLocalMutationException;
        expect(error.message, householdSettlementRefusedCode);
        expect((error.originalError as PostgrestException).code, 'P0001');
        // No longer an unresolved attempt: the pending overlay is gone and a
        // new settlement can be queued.
        expect(
          await setup.database.getPendingHouseholdSettlementMutations(
            householdId: setup.mutation.entityId,
          ),
          isEmpty,
        );
        now = now.add(const Duration(hours: 1));
        await setup.coordinator(now).drainOutbox();
        expect(setup.requests(), 1);
      },
    );

    for (final person in ['actor', 'member']) {
      test('that no longer finds the $person in the Space keeps the payment '
          'for the user, and sends it no more', () async {
        final setup = await setUpRpcError(400, {
          'code': 'P0001',
          'message':
              'households_get_settlement_calculation_v3: $person not member of household',
          'details': null,
          'hint': null,
        });
        var now = DateTime.now().toUtc();
        await setup.coordinator(now).drainOutbox();
        final row = await setup.database.getHouseholdSettlementMutation(
          setup.mutation.clientMutationId,
        );
        expect(row!.status, localMutationStatusNeedsReview);
        expect(row.payloadJson, setup.mutation.payloadJson);
        expect(setup.cancelled, isEmpty);
        // Not an open attempt: another payment in the Space can be recorded.
        expect(
          await setup.database.getPendingHouseholdSettlementMutations(
            householdId: setup.mutation.entityId,
          ),
          isEmpty,
        );
        now = now.add(const Duration(days: 1));
        await setup.coordinator(now).drainOutbox();
        expect(setup.requests(), 1);
      });
    }

    for (final (status, body) in <(int, Object)>[
      (
        500,
        {
          'code': '57014',
          'message': 'canceling statement due to statement timeout',
        },
      ),
      (409, {'code': '40001', 'message': 'could not serialize access'}),
      (409, {'code': '40P01', 'message': 'deadlock detected'}),
      (503, {'code': 'PGRST001', 'message': 'Database client error'}),
      (504, {'code': 'PGRST003', 'message': 'Timed out acquiring connection'}),
      (401, {'code': 'PGRST303', 'message': 'JWT expired'}),
      (401, {'code': '42501', 'message': 'permission denied for function'}),
      (502, '<html>Bad gateway</html>'),
      // A split is between its write steps; settles once it is finalized.
      (
        400,
        {'code': 'P0001', 'message': 'settlement_data_incomplete_split_group'},
      ),
      (
        400,
        {
          'code': '25006',
          'message': 'cannot execute in a read-only transaction',
        },
      ),
      (404, {'code': '42883', 'message': 'function does not exist'}),
    ]) {
      test(
        'that is transient or about the session keeps it queued: $body',
        () async {
          final setup = await setUpRpcError(status, body);
          expect(
            await setup.coordinator(DateTime.now().toUtc()).drainOutbox(),
            0,
          );
          final pending = await setup.database
              .getPendingHouseholdSettlementMutations(
                householdId: setup.mutation.entityId,
              );
          expect(pending.single.status, localMutationStatusFailed);
          expect(pending.single.payloadJson, setup.mutation.payloadJson);
          expect(setup.cancelled, isEmpty);
        },
      );
    }
  });

  test('a cancel outside the drain leaves a row being sent to the drain',
      () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final mutation = await _enqueue(database, 'sending');
    await database.markMutationSyncing(mutation.clientMutationId);
    Future<bool> cancel({required bool includeSyncing}) =>
        database.markMutationCancelledIfPayloadMatches(
          clientMutationId: mutation.clientMutationId,
          expectedPayloadJson: mutation.payloadJson,
          error: 'refused',
          includeSyncing: includeSyncing,
        );
    expect(await cancel(includeSyncing: false), isFalse);
    expect(
      (await database.getHouseholdSettlementMutation('sending'))!.status,
      localMutationStatusSyncing,
    );
    expect(await cancel(includeSyncing: true), isTrue);
  });

  test('overlapping drains claim a queued settlement only once locally',
      () async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    await _enqueue(database, 'concurrent');
    final entered = Completer<void>();
    final release = Completer<void>();
    var dispatched = 0;
    final coordinator = SyncCoordinator(
      database: database,
      dispatchMutation: (_) async {
        dispatched++;
        entered.complete();
        await release.future;
      },
    );
    final first = coordinator.drainOutbox();
    await entered.future;
    expect(await coordinator.drainOutbox(), 0);
    release.complete();
    expect(await first, 1);
    expect(dispatched, 1);
  });
}
