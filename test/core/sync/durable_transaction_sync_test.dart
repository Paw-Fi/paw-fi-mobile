import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late MonekoDatabase database;
  late DateTime now;

  setUp(() {
    database = MonekoDatabase.inMemory();
    now = DateTime.utc(2026, 12, 10, 12);
  });

  tearDown(() => database.close());

  Future<void> queueEdit(
    String mutationId, {
    String expenseId = 'expense',
    String owner = 'owner',
    String operation = 'update_transaction',
  }) => database.enqueueMutation(
    clientMutationId: mutationId,
    entityType: 'transaction',
    entityId: expenseId,
    operation: operation,
    payload: {
      'userId': owner,
      'expenseId': expenseId,
      'updates': {'category': 'taxes'},
    },
  );

  Future<LocalMutationOutboxData> mutation(String id) async =>
      (await database.getOutboxMutations()).singleWhere(
        (row) => row.clientMutationId == id,
      );

  /// Drains once after the previous retry delay has elapsed.
  Future<void> drainAfterBackoff(SyncCoordinator coordinator) async {
    final pending = await database.getSchedulableOutboxMutations();
    final retryAt = pending
        .map((row) => row.retryAfter)
        .whereType<DateTime>()
        .fold<DateTime?>(
          null,
          (earliest, at) =>
              earliest == null || at.isBefore(earliest) ? at : earliest,
        );
    if (retryAt != null && retryAt.isAfter(now)) {
      now = retryAt.add(const Duration(seconds: 1));
    }
    await coordinator.drainOutbox();
  }

  group('server failures', () {
    test(
      'a persistent server error keeps the edit, flags it once and never rolls back',
      () async {
        await queueEdit('edit');
        final delayed = <String>[];
        final cancelled = <String>[];
        final coordinator = SyncCoordinator(
          database: database,
          now: () => now,
          dispatchMutation: (_) async => throw const FunctionException(
            status: 500,
            details: {'code': 'X'},
          ),
          onMutationSyncDelayed: (row, _) async =>
              delayed.add(row.clientMutationId),
          onMutationCancelled: (row, _) async =>
              cancelled.add(row.clientMutationId),
        );

        for (var attempt = 1; attempt <= 12; attempt++) {
          await drainAfterBackoff(coordinator);
          final row = await mutation('edit');
          expect(row.status, localMutationStatusFailed);
          expect(row.attemptCount, attempt);
          expect(
            row.retryAfter!.difference(now),
            lessThanOrEqualTo(const Duration(minutes: 5)),
          );
          expect(
            transactionSyncStatesFor([row])['expense'],
            attempt < transactionSyncAttentionAttempts
                ? TransactionSyncState.pending
                : TransactionSyncState.notSynced,
          );
        }
        // Reported from the attempt budget on; the app announces it once.
        expect(
          delayed,
          List.filled(12 - transactionSyncAttentionAttempts + 1, 'edit'),
        );
        expect(cancelled, isEmpty);
      },
    );

    test('a series delete the server keeps failing is reported', () async {
      await queueEdit('delete', operation: 'delete_recurring_template');
      final delayed = <String>[];
      final coordinator = SyncCoordinator(
        database: database,
        now: () => now,
        dispatchMutation: (_) async =>
            throw const FunctionException(status: 500, details: {'code': 'X'}),
        onMutationSyncDelayed: (row, _) async =>
            delayed.add(row.clientMutationId),
      );
      for (
        var attempt = 0;
        attempt < transactionSyncAttentionAttempts;
        attempt++
      ) {
        await drainAfterBackoff(coordinator);
      }
      expect(delayed, ['delete']);
    });

    test('an offline device stays pending without an alert', () async {
      await queueEdit('edit');
      final delayed = <String>[];
      final coordinator = SyncCoordinator(
        database: database,
        now: () => now,
        dispatchMutation: (_) async =>
            throw const SocketException('Failed host lookup: example.test'),
        onMutationSyncDelayed: (row, _) async =>
            delayed.add(row.clientMutationId),
      );

      for (var attempt = 0; attempt < 10; attempt++) {
        await drainAfterBackoff(coordinator);
      }
      final row = await mutation('edit');
      expect(row.status, localMutationStatusFailed);
      expect(row.attemptCount, 10);
      expect(
        transactionSyncStatesFor([row])['expense'],
        TransactionSyncState.pending,
      );
      expect(delayed, isEmpty);
    });

    test(
      'a server error after going offline is flagged when it first appears',
      () async {
        await queueEdit('edit');
        var serverReached = false;
        final delayed = <String>[];
        final coordinator = SyncCoordinator(
          database: database,
          now: () => now,
          dispatchMutation: (_) async => throw serverReached
              ? const FunctionException(status: 503)
              : const SocketException('Network is unreachable'),
          onMutationSyncDelayed: (row, _) async =>
              delayed.add(row.clientMutationId),
        );

        for (var attempt = 0; attempt < 9; attempt++) {
          await drainAfterBackoff(coordinator);
        }
        expect(delayed, isEmpty);
        serverReached = true;
        await drainAfterBackoff(coordinator);
        await drainAfterBackoff(coordinator);
        expect(delayed, ['edit', 'edit']);
      },
    );

    test(
      'a server that never answers is flagged like a server error',
      () async {
        await queueEdit('edit');
        final delayed = <String>[];
        final coordinator = SyncCoordinator(
          database: database,
          now: () => now,
          dispatchMutation: (_) async =>
              throw TimeoutException('Future not completed'),
          onMutationSyncDelayed: (row, _) async =>
              delayed.add(row.clientMutationId),
        );

        for (
          var attempt = 0;
          attempt < transactionSyncAttentionAttempts;
          attempt++
        ) {
          await drainAfterBackoff(coordinator);
        }
        expect(delayed, ['edit']);
        expect(
          transactionSyncStatesFor([await mutation('edit')])['expense'],
          TransactionSyncState.notSynced,
        );
      },
    );

    test(
      'a committed edit whose reply was lost replays under the same mutation',
      () async {
        await queueEdit('edit');
        final sent = <String>[];
        final coordinator = SyncCoordinator(
          database: database,
          now: () => now,
          dispatchMutation: (row) async {
            sent.add('${row.clientMutationId}:${row.payloadJson}');
            // The server committed, then failed while building the reply.
            if (sent.length == 1) throw const FunctionException(status: 500);
          },
        );

        await drainAfterBackoff(coordinator);
        await drainAfterBackoff(coordinator);
        expect(sent, hasLength(2));
        expect(sent.toSet(), hasLength(1));
        expect((await mutation('edit')).status, localMutationStatusSynced);
      },
    );

    test(
      'an unusable success reply is retried rather than rolled back',
      () async {
        await queueEdit('edit');
        final cancelled = <String>[];
        final coordinator = SyncCoordinator(
          database: database,
          now: () => now,
          maxAttempts: 1,
          dispatchMutation: (_) async => throw StateError(
            'Transaction update response did not identify the edited transaction',
          ),
          onMutationCancelled: (row, _) async =>
              cancelled.add(row.clientMutationId),
        );

        await drainAfterBackoff(coordinator);
        await drainAfterBackoff(coordinator);
        expect((await mutation('edit')).status, localMutationStatusFailed);
        expect(cancelled, isEmpty);
      },
    );

    test('a failing earlier edit still holds later edits in order', () async {
      await queueEdit('first');
      await queueEdit('second');
      final sent = <String>[];
      var serverHealthy = false;
      final coordinator = SyncCoordinator(
        database: database,
        now: () => now,
        dispatchMutation: (row) async {
          sent.add(row.clientMutationId);
          if (!serverHealthy) throw const FunctionException(status: 500);
        },
      );

      for (var attempt = 0; attempt < 10; attempt++) {
        await drainAfterBackoff(coordinator);
      }
      expect(sent.toSet(), {'first'});
      serverHealthy = true;
      await drainAfterBackoff(coordinator);
      expect(sent.sublist(sent.length - 2), ['first', 'second']);
    });
  });

  group('session loss', () {
    test(
      'an unusable session holds the outbox without consuming attempts',
      () async {
        await queueEdit('edit');
        await queueEdit('other', expenseId: 'other');
        var awaitingSession = false;
        var unavailableCount = 0;
        final sent = <String>[];
        var sessionRestored = false;
        final coordinator = SyncCoordinator(
          database: database,
          now: () => now,
          isAwaitingSession: () => awaitingSession,
          onSessionUnavailable: (error) {
            expect(error.rejectedToken, 'expired');
            unavailableCount++;
            awaitingSession = true;
          },
          dispatchMutation: (row) async {
            sent.add(row.clientMutationId);
            if (!sessionRestored) {
              throw const SessionUnavailableLocalMutationException(
                'expired',
                rejectedToken: 'expired',
              );
            }
          },
        );

        await coordinator.drainOutbox();
        expect(sent, ['edit']);
        expect(unavailableCount, 1);
        final held = await mutation('edit');
        expect(held.status, localMutationStatusQueued);
        expect(held.attemptCount, 0);
        expect(held.retryAfter, isNull);

        // Later triggers do not repeat the rejected request.
        await coordinator.drainOutbox();
        expect(sent, ['edit']);

        sessionRestored = true;
        awaitingSession = false;
        await coordinator.drainOutbox();
        expect(sent, ['edit', 'edit', 'other']);
        expect((await mutation('edit')).status, localMutationStatusSynced);
        expect((await mutation('other')).status, localMutationStatusSynced);
      },
    );
  });

  group('row sync state', () {
    test('rows report the most serious state of their queued writes', () {
      LocalMutationOutboxData row(
        String id,
        String entityId, {
        String operation = 'update_transaction',
        String status = localMutationStatusQueued,
        int attempts = 0,
        String? lastError,
        String payloadJson = '{}',
      }) => LocalMutationOutboxData(
        id: 1,
        clientMutationId: id,
        entityType: 'transaction',
        entityId: entityId,
        operation: operation,
        payloadJson: payloadJson,
        status: status,
        attemptCount: attempts,
        lastError: lastError,
        retryAfter: null,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      final serverError = const FunctionException(status: 500).toString();

      final states = transactionSyncStatesFor([
        row('queued', 'a'),
        row(
          'stuck',
          'b',
          status: localMutationStatusFailed,
          attempts: 8,
          lastError: serverError,
        ),
        row('later', 'b'),
        row(
          'offline',
          'c',
          status: localMutationStatusFailed,
          attempts: 20,
          lastError: 'SocketException: Connection refused',
        ),
        // Batch edits name their rows in the payload, not the entity ID.
        row(
          'batch',
          'batch:mobile:batch',
          operation: 'batch_update_transaction',
          status: localMutationStatusFailed,
          attempts: 8,
          lastError: serverError,
          payloadJson: '{"transactionIds":["d","e"]}',
        ),
        // A retry in flight or a session pause keeps the earned state.
        row(
          'retrying',
          'f',
          status: localMutationStatusSyncing,
          attempts: 9,
          lastError: serverError,
        ),
        row(
          'paused',
          'g',
          status: localMutationStatusQueued,
          attempts: 9,
          lastError: serverError,
        ),
      ]);

      expect(states, {
        'a': TransactionSyncState.pending,
        'b': TransactionSyncState.notSynced,
        'c': TransactionSyncState.pending,
        'd': TransactionSyncState.notSynced,
        'e': TransactionSyncState.notSynced,
        'f': TransactionSyncState.notSynced,
        'g': TransactionSyncState.notSynced,
      });
    });

    test('a stored server answer is never read as an offline device', () {
      bool needsAttention(Object error) => transactionSyncNeedsAttention(
        attemptCount: transactionSyncAttentionAttempts,
        lastError: error.toString(),
      );

      // The server answered; its text mentions a timeout or a connection.
      for (final answer in <Object>[
        const FunctionsHttpException(
          status: 500,
          details: {
            'code': 'SERVER_ERROR',
            'error': 'canceling statement due to statement timeout',
          },
        ),
        const FunctionsRelayException(status: 504, details: 'Gateway Timeout'),
        const PostgrestException(
          message: 'canceling statement due to statement timeout',
          code: '57014',
        ),
      ]) {
        expect(needsAttention(answer), isTrue, reason: '$answer');
      }
      // No answer arrived: the device is offline.
      for (final offline in <Object>[
        const FunctionsFetchException(
          details: SocketException('Failed host lookup: example.test'),
        ),
        const SocketException('Connection refused'),
      ]) {
        expect(needsAttention(offline), isFalse, reason: '$offline');
      }
    });

    test('only the signed-in owner\'s manual writes are reported', () async {
      await queueEdit('mine');
      await queueEdit('theirs', expenseId: 'shared', owner: 'someone else');
      await queueEdit(
        'removed',
        expenseId: 'gone',
        operation: 'delete_transaction',
      );
      await database.enqueueMutation(
        clientMutationId: 'capture',
        entityType: 'transaction',
        entityId: 'captured',
        operation: 'create',
        payload: {
          'aiCaptureId': 'capture-1',
          'functionName': 'save-expense',
          'requestBody': {'userId': 'owner'},
        },
      );
      await database.enqueueMutation(
        clientMutationId: 'manual-create',
        entityType: 'transaction',
        entityId: 'optimistic_1',
        operation: 'create',
        payload: {
          'functionName': 'save-expense',
          'requestBody': {'userId': 'owner', 'idempotencyKey': 'key'},
        },
      );

      final rows = await database.getActiveManualTransactionMutations('owner');
      expect(rows.map((row) => row.clientMutationId), [
        'mine',
        'manual-create',
      ]);
    });
  });
}
