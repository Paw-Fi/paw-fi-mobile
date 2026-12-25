import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/queued_request_limit.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _settlementSnapshotToken(String character) =>
    'v1:${List<String>.filled(64, character).join()}';

void main() {
  test(
    'reminder completion keeps the sent payload until resolved, then permits a new intent',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      Future<LocalMutationOutboxData> enqueue(String key, String notes) =>
          database.enqueueReminderCompletion(
            actorId: 'owner',
            seriesId: 'series',
            scheduledDate: '2026-12-01',
            completionDate: '2026-12-02',
            notes: notes,
            requestId: key,
          );

      final first = await enqueue('first', 'Originally sent');
      await database.markMutationSyncing(first.clientMutationId);
      final retried = await enqueue('second', 'Changed note');
      expect(retried.clientMutationId, first.clientMutationId);
      expect(retried.payloadJson, first.payloadJson);
      expect(retried.status, localMutationStatusSyncing);
      await database.markMutationSynced(first.clientMutationId);
      final later = await enqueue('third', 'Completed again');
      expect(later.clientMutationId, 'third');
      expect(later.payloadJson, contains('Completed again'));
    },
  );
  late MonekoDatabase database;

  setUp(() {
    database = MonekoDatabase.inMemory();
  });

  tearDown(() async {
    await database.close();
  });

  test(
    'a retrying edit blocks later edits to the same transaction only',
    () async {
      Future<void> queue(String mutationId, String expenseId) =>
          database.enqueueMutation(
            clientMutationId: mutationId,
            entityType: 'transaction',
            entityId: expenseId,
            operation: 'update_transaction',
            payload: {'expenseId': expenseId},
          );

      await queue('first', 'expense');
      await queue('second', 'expense');
      await queue('unrelated', 'other');
      var now = DateTime.now().toUtc();
      final attempted = <String>[];
      final coordinator = SyncCoordinator(
        database: database,
        now: () => now,
        dispatchMutation: (mutation) async {
          attempted.add(mutation.clientMutationId);
          if (attempted.length == 1) throw TimeoutException('network timeout');
        },
      );

      await coordinator.drainOutbox();
      expect(attempted, ['first', 'unrelated']);
      final schedulable = await database.getSchedulableOutboxMutations();
      expect(schedulable.single.clientMutationId, 'first');
      now = schedulable.single.retryAfter!.add(const Duration(seconds: 1));

      await coordinator.drainOutbox();
      expect(attempted, ['first', 'unrelated', 'first', 'second']);
    },
  );

  test(
    'recurring replay leaves foreign and ownerless rows untouched',
    () async {
      for (final (id, actor) in [
        ('foreign', 'A'),
        ('ownerless', null),
        ('mine', 'B'),
      ]) {
        await database.enqueueMutation(
          clientMutationId: id,
          entityType: 'recurring_occurrence',
          entityId: 'series',
          operation: 'invoke_function',
          payload: {
            if (actor != null) 'userId': actor,
            'functionName': 'recurring-lifecycle',
          },
        );
      }
      final sent = <String>[];
      final coordinator = SyncCoordinator(
        database: database,
        recurringActorId: () => 'B',
        dispatchMutation: (row) async => sent.add(row.clientMutationId),
      );
      expect(await coordinator.drainOutbox(maxMutations: 1), 1);
      expect(sent, ['mine']);
      expect(
        (await coordinator.getSchedulableMutations()).map(
          (row) => row.clientMutationId,
        ),
        isEmpty,
      );
      final rows = await database.getOutboxMutations();
      expect(
        rows
            .where((row) => row.status == localMutationStatusQueued)
            .map((row) => row.clientMutationId),
        unorderedEquals(['foreign', 'ownerless']),
      );
    },
  );

  test(
    'retryable transaction edit remains queued after the attempt limit',
    () async {
      await database.enqueueMutation(
        clientMutationId: 'edit',
        entityType: 'transaction',
        entityId: 'expense',
        operation: 'update_transaction',
        payload: {'expenseId': 'expense'},
      );
      final coordinator = SyncCoordinator(
        database: database,
        maxAttempts: 1,
        dispatchMutation: (_) async =>
            throw TimeoutException('network timeout'),
      );

      await coordinator.drainOutbox();
      final edit = (await database.getOutboxMutations()).single;
      expect(edit.status, localMutationStatusFailed);
      expect(edit.retryAfter, isNotNull);
    },
  );

  for (final operation in [
    'update_transaction',
    'delete_transaction',
    'batch_update_transaction',
    'delete_recurring_template',
  ]) {
    test('$operation stays queued while the device is offline', () async {
      await database.enqueueMutation(
        clientMutationId: 'edit',
        entityType: 'transaction',
        entityId: 'expense',
        operation: operation,
        payload: {'expenseId': 'expense'},
      );
      var now = DateTime.now().toUtc();
      final coordinator = SyncCoordinator(
        database: database,
        now: () => now,
        dispatchMutation: (_) async => throw const SocketException('offline'),
      );
      for (var attempt = 0; attempt < 12; attempt++) {
        await coordinator.drainOutbox();
        now = now.add(const Duration(minutes: 10));
      }
      final edit = (await database.getOutboxMutations()).single;
      expect(edit.status, localMutationStatusFailed);
      expect(edit.attemptCount, 12);
    });

    for (final status in [400, 401, 409, 429, 500, 503]) {
      test(
        '$operation HTTP $status applies the appropriate retry limit',
        () async {
          await database.enqueueMutation(
            clientMutationId: 'edit',
            entityType: 'transaction',
            entityId: 'expense',
            operation: operation,
            payload: {'expenseId': 'expense'},
          );
          final coordinator = SyncCoordinator(
            database: database,
            maxAttempts: 1,
            dispatchMutation: (_) async =>
                throw FunctionException(status: status),
          );

          await coordinator.drainOutbox();
          final edit = (await database.getOutboxMutations()).single;
          // Only an explicit client rejection may end a durable write.
          expect(
            edit.status,
            status == 400 || status == 409
                ? localMutationStatusCancelled
                : localMutationStatusFailed,
          );
        },
      );
    }
  }

  test(
    'a reminder command survives retry exhaustion and SQLite reopen',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'reminder-outbox-',
      );
      final path = '${directory.path}/queue.sqlite';
      MonekoDatabase open() =>
          MonekoDatabase.fromExistingDatabaseForTesting(sqlite3.open(path));
      var disk = open();
      try {
        await disk.enqueueMutation(
          clientMutationId: 'complete-slot',
          entityType: 'recurring_occurrence',
          entityId: 'series',
          operation: 'invoke_function',
          payload: {
            'userId': 'actor',
            'functionName': 'recurring-lifecycle',
            'requestBody': {
              'operation': 'completeReminder',
              'idempotencyKey': 'complete-slot',
            },
          },
        );
        final original = (await disk.getOutboxMutations()).single;
        expect(
          await SyncCoordinator(
            database: disk,
            maxAttempts: 1,
            dispatchMutation: (_) async =>
                throw const SocketException('offline'),
          ).drainOutbox(),
          0,
        );
        await disk.close();
        disk = open();
        final restored = (await disk.getOutboxMutations()).single;
        expect(restored.payloadJson, original.payloadJson);
        expect(restored.status, isNot(localMutationStatusCancelled));
        final sent = <String>[];
        expect(
          await SyncCoordinator(
            database: disk,
            now: () => DateTime.now().add(const Duration(minutes: 10)),
            dispatchMutation: (row) async => sent.add(row.payloadJson),
          ).drainOutbox(),
          1,
        );
        expect(sent, [original.payloadJson]);
      } finally {
        await disk.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test(
    'reset waits for admitted dispatch and fences queued writes on reopen',
    () async {
      final directory = await Directory.systemTemp.createTemp('reset-outbox-');
      final path = '${directory.path}/queue.sqlite';
      MonekoDatabase open() =>
          MonekoDatabase.fromExistingDatabaseForTesting(sqlite3.open(path));
      var disk = open();
      Future<void> queue(String id) => disk.enqueueMutation(
        clientMutationId: id,
        entityId: id,
        entityType: 'transaction',
        operation: 'create',
        payload: {'userId': 'A'},
      );
      final started = Completer<void>();
      final finish = Completer<void>();
      final sent = <String>[];
      try {
        await queue('in-flight');
        await queue('old-offline-write');
        final drain = SyncCoordinator(
          database: disk,
          dispatchMutation: (m) async {
            sent.add(m.entityId);
            started.complete();
            await finish.future;
          },
        ).drainOutbox();
        await started.future;
        disk.saveResetJob('A', {'id': 'request', 'status': 'prepared'});
        var idle = false;
        final waiting = disk.waitForOutboxIdle().then((_) => idle = true);
        await Future<void>.delayed(Duration.zero);
        expect(idle, false);
        finish.complete();
        await waiting;
        await drain;
        await disk.close();
        disk = open();
        expect(
          await SyncCoordinator(
            database: disk,
            dispatchMutation: (m) async => sent.add(m.entityId),
          ).drainOutbox(),
          0,
        );
        expect(sent, ['in-flight']);
        await expectLater(queue('new-write'), throwsA(anything));
        await disk.clearAllLocalData();
        expect(disk.activeResetOwner, 'A');
        await expectLater(queue('during-cleanup'), throwsA(anything));
        disk.removeResetJob('A');
        await queue('after-cleanup');
        expect(
          (await disk.getOutboxMutations()).single.entityId,
          'after-cleanup',
        );
      } finally {
        await disk.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test(
    'a Pocket review survives SQLite reopen and an explicit discard remains retired',
    () async {
      final directory = await Directory.systemTemp.createTemp('pocket-review-');
      final path = '${directory.path}/outbox.sqlite';
      var disk = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.open(path),
      );
      try {
        await disk.enqueueMutation(
          clientMutationId: 'month',
          entityType: 'pockets_month',
          entityId: 'month',
          operation: 'save_pockets_month',
          payload: {'mutationRevision': '1'},
        );
        final row = (await disk.getOutboxMutations()).single;
        await disk.markMutationNeedsReviewIfPayloadMatches(
          clientMutationId: row.clientMutationId,
          expectedPayloadJson: row.payloadJson,
          error: 'conflict',
        );
        await disk.close();
        disk = MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite3.open(path),
        );
        final restored = (await disk.getOutboxMutations()).single;
        expect(restored.status, localMutationStatusNeedsReview);
        expect(restored.payloadJson, row.payloadJson);
        expect(await disk.nextRetryableMutation(DateTime.now()), isNull);
        await disk.discardMutationReviewIfPayloadMatches(
          clientMutationId: restored.clientMutationId,
          expectedPayloadJson: restored.payloadJson,
        );
        await disk.close();
        disk = MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite3.open(path),
        );
        expect(
          (await disk.getOutboxMutations()).single.status,
          localMutationStatusCancelled,
        );
      } finally {
        await disk.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test(
    'a superseded conflict cannot hold or annotate the newer Pocket intent',
    () async {
      await database.enqueueMutation(
        clientMutationId: 'month',
        entityType: 'pockets_month',
        entityId: 'month',
        operation: 'save_pockets_month',
        payload: {'mutationRevision': '1'},
      );
      var reviews = 0;
      final coordinator = SyncCoordinator(
        database: database,
        onMutationNeedsReview: (_, error) async {
          reviews++;
        },
        dispatchMutation: (_) async {
          await database.enqueueMutation(
            clientMutationId: 'month',
            entityType: 'pockets_month',
            entityId: 'month',
            operation: 'save_pockets_month',
            payload: {'mutationRevision': '2'},
          );
          throw const ManualReviewLocalMutationException('stale request');
        },
      );
      await coordinator.drainOutbox(maxMutations: 1);
      final latest = (await database.getOutboxMutations()).single;
      expect(latest.status, localMutationStatusQueued);
      expect(latest.lastError, isNull);
      expect(reviews, 0);
    },
  );

  for (final operation in ['save_pockets_month', 'assign_pocket_category']) {
    test('$operation survives retry exhaustion and later reconciles', () async {
      var now = DateTime.now().toUtc();
      await database.enqueueMutation(
        clientMutationId: 'durable',
        entityType: 'pockets_month',
        entityId: 'month',
        operation: operation,
        payload: {'mutationRevision': '1'},
      );
      var online = false;
      final coordinator = SyncCoordinator(
        database: database,
        now: () => now,
        dispatchMutation: (_) async {
          if (!online) throw StateError('offline');
        },
      );
      for (var i = 0; i < 10; i++) {
        now = now.add(const Duration(minutes: 10));
        await coordinator.drainOutbox(maxMutations: 1);
      }
      final held = (await database.getOutboxMutations()).single;
      expect(held.status, localMutationStatusFailed);
      expect(held.attemptCount, 10);
      online = true;
      now = now.add(const Duration(minutes: 10));
      expect(await coordinator.drainOutbox(), 1);
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusSynced,
      );
    });
  }

  for (final (conflict, key) in [
    (false, pocketsCopyAcrossCurrenciesKey),
    (true, pocketsCopyAcrossCurrenciesKey),
    // A copy into one currency's plan blocks later changes the same way.
    (false, pocketsCopyKey),
  ]) {
    test('a Pockets copy '
        '${key == pocketsCopyKey ? "into one currency's plan" : 'across currencies'} '
        'is held for review after the limit '
        'of server-answered failures; offline never counts'
        '${conflict ? ' (a conflict stays one)' : ''}', () async {
      var now = DateTime.now().toUtc();
      await database.enqueueMutation(
        clientMutationId: 'copy',
        entityType: 'pockets_month',
        entityId: 'month',
        operation: 'save_pockets_month',
        payload: {'mutationRevision': '1', key: true},
        createdAt: now,
      );
      Object failure = const SocketException('Failed host lookup');
      final reviews = <String>[];
      final coordinator = SyncCoordinator(
        database: database,
        now: () => now,
        dispatchMutation: (_) async => throw failure,
        onMutationNeedsReview: (mutation, _) async =>
            reviews.add(mutation.clientMutationId),
      );
      Future<LocalMutationOutboxData> failWith(Object error) async {
        failure = error;
        now = now.add(const Duration(minutes: 10));
        await coordinator.drainOutbox(maxMutations: 1);
        return (await database.getOutboxMutations()).single;
      }

      const answered = PostgrestException(
        message: 'canceling statement due to statement timeout',
        code: '57014',
      );
      final offline = <Object>[
        const SocketException('Failed host lookup'),
        TimeoutException('No answer'),
        AuthRetryableFetchException(),
        // The session was not accepted, so the save was never considered.
        const PostgrestException(message: 'JWT expired', code: 'PGRST303'),
      ];
      for (var i = 0; i < 12; i++) {
        final row = await failWith(offline[i % offline.length]);
        expect(row.status, localMutationStatusFailed);
        expect(row.attemptCount, 0);
        // Still backs off: from 2 seconds, however long ago the month's row
        // was first created, to 5 minutes.
        expect(
          row.retryAfter!.difference(now),
          i == 0 ? const Duration(seconds: 2) : const Duration(minutes: 5),
        );
      }
      for (var i = 1; i < transactionSyncAttentionAttempts; i++) {
        final row = await failWith(answered);
        expect(row.status, localMutationStatusFailed);
        expect(row.attemptCount, i);
        // Going offline in between neither counts nor resets the count.
        final after = await failWith(const SocketException('offline'));
        expect(after.status, localMutationStatusFailed);
        expect(after.attemptCount, i);
      }
      expect(reviews, isEmpty);

      final held = await failWith(
        conflict
            ? ManualReviewLocalMutationException(
                pocketMonthReviewError(
                  const PocketMonthRevisionConflict(
                    expectedRevision: 1,
                    currentRevision: 2,
                  ),
                ),
              )
            : answered,
      );

      expect(held.status, localMutationStatusNeedsReview);
      // Reapply first asks the server for this same change's outcome, unless
      // it is known to be refused as outdated.
      expect(pocketMonthReviewNeedsAcknowledgement(held.lastError), !conflict);
      expect(pocketMonthReviewAllowsRollback(held.lastError), conflict);
      expect(reviews, ['copy']);
      expect(await database.nextRetryableMutation(now), isNull);
    });
  }

  test(
    'discarding a review checks the payload and cannot cancel a replacement',
    () async {
      await database.enqueueMutation(
        clientMutationId: 'month',
        entityType: 'pockets_month',
        entityId: 'month',
        operation: 'save_pockets_month',
        payload: {'mutationRevision': '1'},
      );
      final original = (await database.getOutboxMutations()).single;
      await database.markMutationNeedsReviewIfPayloadMatches(
        clientMutationId: 'month',
        expectedPayloadJson: original.payloadJson,
        error: 'conflict',
      );
      await database.enqueueMutation(
        clientMutationId: 'month',
        entityType: 'pockets_month',
        entityId: 'month',
        operation: 'save_pockets_month',
        payload: {'mutationRevision': '2'},
      );
      expect(
        await database.discardMutationReviewIfPayloadMatches(
          clientMutationId: 'month',
          expectedPayloadJson: original.payloadJson,
        ),
        isFalse,
      );
      final latest = (await database.getOutboxMutations()).single;
      await database.markMutationNeedsReviewIfPayloadMatches(
        clientMutationId: 'month',
        expectedPayloadJson: latest.payloadJson,
        error: 'conflict',
      );
      expect(
        await database.discardMutationReviewIfPayloadMatches(
          clientMutationId: 'month',
          expectedPayloadJson: latest.payloadJson,
        ),
        isTrue,
      );
      expect(await database.nextRetryableMutation(DateTime.now()), isNull);
    },
  );

  test(
    'drainOutbox dispatches retryable mutations in creation order',
    () async {
      final now = DateTime.utc(2026, 4, 8, 12);
      await database.enqueueMutation(
        clientMutationId: 'first',
        entityType: 'transaction',
        entityId: 'txn_1',
        operation: 'create',
        payload: {'id': 'txn_1'},
        createdAt: now.subtract(const Duration(minutes: 2)),
      );
      await database.enqueueMutation(
        clientMutationId: 'second',
        entityType: 'transaction',
        entityId: 'txn_2',
        operation: 'create',
        payload: {'id': 'txn_2'},
        createdAt: now.subtract(const Duration(minutes: 1)),
      );

      final dispatched = <String>[];
      final coordinator = SyncCoordinator(
        database: database,
        now: () => now,
        dispatchMutation: (mutation) async {
          dispatched.add(mutation.clientMutationId);
        },
      );

      final count = await coordinator.drainOutbox();
      final mutations = await database.getOutboxMutations();

      expect(count, 2);
      expect(dispatched, ['first', 'second']);
      expect(mutations.map((mutation) => mutation.status), [
        localMutationStatusSynced,
        localMutationStatusSynced,
      ]);
    },
  );

  test('an older success cannot mark a replacement payload synced', () async {
    final now = DateTime.utc(2026, 9, 22, 12);
    await database.enqueueMutation(
      clientMutationId: 'pockets-month',
      entityType: 'pockets_month',
      entityId: 'personal:2026-09-01:EUR',
      operation: 'save_pockets_month',
      payload: const {'mutationRevision': '1'},
      createdAt: now,
    );
    final coordinator = SyncCoordinator(
      database: database,
      now: () => now,
      dispatchMutation: (_) async {
        await database.enqueueMutation(
          clientMutationId: 'pockets-month',
          entityType: 'pockets_month',
          entityId: 'personal:2026-09-01:EUR',
          operation: 'save_pockets_month',
          payload: const {'mutationRevision': '2'},
        );
      },
    );

    expect(await coordinator.drainOutbox(maxMutations: 1), 0);
    final mutation = (await database.getOutboxMutations()).single;
    expect(mutation.status, localMutationStatusQueued);
    expect(mutation.payloadJson, contains('"mutationRevision":"2"'));
  });

  test('stale pocket writes remain durable for explicit review', () async {
    final now = DateTime.utc(2026, 9, 22, 12);
    await database.enqueueMutation(
      clientMutationId: 'pockets-month',
      entityType: 'pockets_month',
      entityId: 'personal:2026-09-01:EUR',
      operation: 'save_pockets_month',
      payload: const {'mutationRevision': '1'},
      createdAt: now,
    );
    final reviewRequired = <String>[];
    final coordinator = SyncCoordinator(
      database: database,
      now: () => now,
      onMutationNeedsReview: (mutation, _) async {
        reviewRequired.add(mutation.clientMutationId);
      },
      dispatchMutation: (_) async {
        throw const ManualReviewLocalMutationException(
          'Pocket plan changed on another device.',
        );
      },
    );

    expect(await coordinator.drainOutbox(maxMutations: 1), 0);
    final mutation = (await database.getOutboxMutations()).single;
    expect(mutation.status, localMutationStatusNeedsReview);
    expect(mutation.attemptCount, 0);
    expect(mutation.lastError, contains('changed on another device'));
    expect(reviewRequired, ['pockets-month']);
    expect(await database.nextRetryableMutation(now), isNull);
  });

  test(
    'an older terminal failure cannot cancel a replacement payload',
    () async {
      final now = DateTime.utc(2026, 9, 22, 12);
      await database.enqueueMutation(
        clientMutationId: 'pockets-month',
        entityType: 'pockets_month',
        entityId: 'personal:2026-09-01:EUR',
        operation: 'save_pockets_month',
        payload: const {'mutationRevision': '1'},
        createdAt: now,
      );
      final cancelled = <String>[];
      final coordinator = SyncCoordinator(
        database: database,
        now: () => now,
        maxAttempts: 1,
        dispatchMutation: (_) async {
          await database.enqueueMutation(
            clientMutationId: 'pockets-month',
            entityType: 'pockets_month',
            entityId: 'personal:2026-09-01:EUR',
            operation: 'save_pockets_month',
            payload: const {'mutationRevision': '2'},
          );
          throw StateError('old failure');
        },
        onMutationCancelled: (mutation, _) async {
          cancelled.add(mutation.clientMutationId);
        },
      );

      expect(await coordinator.drainOutbox(maxMutations: 1), 0);
      final mutation = (await database.getOutboxMutations()).single;
      expect(mutation.status, localMutationStatusQueued);
      expect(cancelled, isEmpty);
    },
  );

  test('a late retryable failure cannot overwrite a synced payload', () async {
    final now = DateTime.utc(2026, 9, 22, 12);
    await database.enqueueMutation(
      clientMutationId: 'pockets-month',
      entityType: 'pockets_month',
      entityId: 'personal:2026-09-01:EUR',
      operation: 'save_pockets_month',
      payload: const {'mutationRevision': '1'},
      createdAt: now,
    );
    final coordinator = SyncCoordinator(
      database: database,
      now: () => now,
      dispatchMutation: (mutation) async {
        await database.markMutationSyncedIfPayloadMatches(
          clientMutationId: mutation.clientMutationId,
          expectedPayloadJson: mutation.payloadJson,
        );
        throw StateError('late failure');
      },
    );

    expect(await coordinator.drainOutbox(maxMutations: 1), 0);
    final mutation = (await database.getOutboxMutations()).single;
    expect(mutation.status, localMutationStatusSynced);
    expect(mutation.attemptCount, 0);
  });

  test('a late terminal failure cannot cancel a synced payload', () async {
    final now = DateTime.utc(2026, 9, 22, 12);
    await database.enqueueMutation(
      clientMutationId: 'pockets-month',
      entityType: 'pockets_month',
      entityId: 'personal:2026-09-01:EUR',
      operation: 'save_pockets_month',
      payload: const {'mutationRevision': '1'},
      createdAt: now,
    );
    final cancelled = <String>[];
    final coordinator = SyncCoordinator(
      database: database,
      now: () => now,
      maxAttempts: 1,
      dispatchMutation: (mutation) async {
        await database.markMutationSyncedIfPayloadMatches(
          clientMutationId: mutation.clientMutationId,
          expectedPayloadJson: mutation.payloadJson,
        );
        throw StateError('late failure');
      },
      onMutationCancelled: (mutation, _) async {
        cancelled.add(mutation.clientMutationId);
      },
    );

    expect(await coordinator.drainOutbox(maxMutations: 1), 0);
    expect(
      (await database.getOutboxMutations()).single.status,
      localMutationStatusSynced,
    );
    expect(cancelled, isEmpty);
  });

  test('a replacement payload starts with a fresh retry count', () async {
    final now = DateTime.utc(2026, 9, 22, 12);
    await database.enqueueMutation(
      clientMutationId: 'pockets-month',
      entityType: 'pockets_month',
      entityId: 'personal:2026-09-01:EUR',
      operation: 'save_pockets_month',
      payload: const {'mutationRevision': '1'},
      createdAt: now,
    );
    await database.markMutationFailed(
      clientMutationId: 'pockets-month',
      error: 'offline',
      retryAfter: now,
    );

    await database.enqueueMutation(
      clientMutationId: 'pockets-month',
      entityType: 'pockets_month',
      entityId: 'personal:2026-09-01:EUR',
      operation: 'save_pockets_month',
      payload: const {'mutationRevision': '2'},
    );

    final mutation = (await database.getOutboxMutations()).single;
    expect(mutation.status, localMutationStatusQueued);
    expect(mutation.attemptCount, 0);
    expect(mutation.payloadJson, contains('"mutationRevision":"2"'));
  });

  test(
    'drainOutbox applies retry backoff and continues after failure',
    () async {
      final now = DateTime.utc(2026, 4, 8, 12);
      await database.enqueueMutation(
        clientMutationId: 'failing',
        entityType: 'transaction',
        entityId: 'txn_1',
        operation: 'create',
        payload: {'id': 'txn_1'},
        createdAt: now.subtract(const Duration(minutes: 2)),
      );
      await database.enqueueMutation(
        clientMutationId: 'not-yet',
        entityType: 'transaction',
        entityId: 'txn_2',
        operation: 'create',
        payload: {'id': 'txn_2'},
        createdAt: now.subtract(const Duration(minutes: 1)),
      );

      final coordinator = SyncCoordinator(
        database: database,
        now: () => now,
        dispatchMutation: (_) async {
          throw StateError('offline');
        },
      );

      final count = await coordinator.drainOutbox();
      final mutations = await database.getOutboxMutations();

      expect(count, 0);
      expect(mutations.map((mutation) => mutation.status), [
        localMutationStatusFailed,
        localMutationStatusFailed,
      ]);
      expect(mutations.map((mutation) => mutation.attemptCount), [1, 1]);
      expect(mutations.first.lastError, contains('offline'));
      expect(mutations.first.retryAfter, now.add(const Duration(seconds: 2)));
      expect(mutations.last.retryAfter, now.add(const Duration(seconds: 2)));
    },
  );

  test('defers a dependency without consuming a retry attempt', () async {
    final now = DateTime.utc(2026, 4, 8, 12);
    await database.enqueueMutation(
      clientMutationId: 'dependent-transfer-edit',
      entityType: 'wallet',
      entityId: 'optimistic-transfer-1',
      operation: 'invoke_function',
      payload: const {'functionName': 'update-wallet-transfer'},
      createdAt: now,
    );
    final coordinator = SyncCoordinator(
      database: database,
      now: () => now,
      dispatchMutation: (_) async =>
          throw const DeferredLocalMutationException(),
    );

    expect(await coordinator.drainOutbox(), 0);
    final mutation = (await database.getOutboxMutations()).single;
    expect(mutation.status, localMutationStatusQueued);
    expect(mutation.attemptCount, 0);
    expect(mutation.retryAfter, isNull);
  });

  test('a change that has to wait does not hold up the ones behind it, on any '
      'drain', () async {
    final now = DateTime.utc(2026, 4, 8, 12);
    await database.enqueueMutation(
      clientMutationId: 'waiting-change',
      entityType: 'wallet',
      entityId: 'optimistic-transfer-1',
      operation: 'invoke_function',
      payload: const {'functionName': 'update-wallet-transfer'},
      createdAt: now,
    );
    for (final id in ['wallet-a', 'wallet-b']) {
      await database.enqueueMutation(
        clientMutationId: 'rename-$id',
        entityType: 'wallet',
        entityId: id,
        operation: 'invoke_function',
        payload: {
          'functionName': 'update-wallet',
          'requestBody': {'accountId': id, 'name': 'Travel'},
        },
        createdAt: now.add(const Duration(seconds: 1)),
      );
    }
    final attempts = <String>[];
    final coordinator = SyncCoordinator(
      database: database,
      now: () => now.add(const Duration(minutes: 1)),
      dispatchMutation: (mutation) async {
        attempts.add(mutation.clientMutationId);
        if (mutation.clientMutationId == 'waiting-change') {
          throw const DeferredLocalMutationException();
        }
        await database.markMutationSynced(mutation.clientMutationId);
      },
    );

    expect(await coordinator.drainOutbox(), 0);
    // Tried once, not again and again within one drain.
    expect(attempts, ['waiting-change', 'rename-wallet-a', 'rename-wallet-b']);
    final statuses = {
      for (final mutation in await database.getOutboxMutations())
        mutation.clientMutationId: mutation,
    };
    expect(statuses['rename-wallet-a']!.status, localMutationStatusSynced);
    expect(statuses['rename-wallet-b']!.status, localMutationStatusSynced);
    // Still queued, without a used attempt: nothing was lost.
    expect(statuses['waiting-change']!.status, localMutationStatusQueued);
    expect(statuses['waiting-change']!.attemptCount, 0);

    // The next drain tries it again, and again only once.
    attempts.clear();
    expect(await coordinator.drainOutbox(), 0);
    expect(attempts, ['waiting-change']);
  });

  test('a change whose request got no answer in time is never given up, '
      'whatever its kind and however often', () async {
    var clock = DateTime.utc(2026, 4, 8, 12);
    await database.enqueueMutation(
      clientMutationId: 'budget-1',
      entityType: 'shared_budget',
      entityId: 'budget-1',
      operation: 'save_shared_budget',
      payload: const {'householdId': 'space-1'},
      createdAt: clock,
    );
    var attempts = 0;
    var answers = false;
    final givenUp = <String>[];
    // The connection hangs: requests leave, no answer comes back.
    final server = QueuedRequestLimitClient(
      MockClient((_) => Completer<http.Response>().future),
    );
    final coordinator = SyncCoordinator(
      database: database,
      now: () => clock,
      requestTimeLimit: const Duration(milliseconds: 10),
      dispatchMutation: (mutation) async {
        attempts += 1;
        if (answers) return;
        try {
          await server.get(Uri.parse('http://localhost/x'));
        } on TimeoutException catch (error) {
          // As a table request, an Edge Function request and a request
          // that first had to renew the session report it.
          throw switch (attempts % 3) {
            0 => error,
            1 => FunctionsFetchException(details: error),
            _ => AuthRetryableFetchException(message: error.toString()),
          };
        }
      },
      onMutationCancelled: (mutation, _) async =>
          givenUp.add(mutation.clientMutationId),
    );

    for (var i = 0; i < transactionSyncAttentionAttempts + 3; i++) {
      await coordinator.drainOutbox();
      clock = clock.add(const Duration(hours: 1));
    }

    expect(attempts, transactionSyncAttentionAttempts + 3);
    expect(givenUp, isEmpty);
    final waiting = (await database.getOutboxMutation('budget-1'))!;
    expect(waiting.status, localMutationStatusFailed);
    expect(waiting.lastError, startsWith('TimeoutException'));

    answers = true;
    expect(await coordinator.drainOutbox(), 1);
    expect(
      (await database.getOutboxMutation('budget-1'))!.status,
      localMutationStatusSynced,
    );
  });

  // A queued wallet or transfer write survives offline and unanswered
  // attempts; only the server's explicit rejection of it may end it.
  for (final (label, error, terminal) in [
    ('offline', const SocketException('Network is unreachable'), false),
    ('timed out', TimeoutException('network timeout'), false),
    ('HTTP 401', const FunctionException(status: 401), false),
    ('HTTP 429', const FunctionException(status: 429), false),
    ('HTTP 503', const FunctionException(status: 503), false),
    ('HTTP 400', const FunctionException(status: 400), true),
    ('HTTP 404', const FunctionException(status: 404), true),
  ]) {
    test('a wallet write that failed $label is '
        '${terminal ? 'ended' : 'kept'} at the attempt limit', () async {
      await database.enqueueMutation(
        clientMutationId: 'wallet-write',
        entityType: 'wallet',
        entityId: 'wallet',
        operation: 'invoke_function',
        payload: const {
          'functionName': 'update-wallet',
          'requestBody': {'accountId': 'wallet', 'name': 'Travel'},
        },
      );
      final cancelled = <String>[];
      final coordinator = SyncCoordinator(
        database: database,
        maxAttempts: 1,
        dispatchMutation: (_) async => throw error,
        onMutationCancelled: (mutation, _) async =>
            cancelled.add(mutation.clientMutationId),
      );

      await coordinator.drainOutbox();

      final write = (await database.getOutboxMutations()).single;
      expect(
        write.status,
        terminal ? localMutationStatusCancelled : localMutationStatusFailed,
      );
      expect(cancelled, terminal ? ['wallet-write'] : isEmpty);
      if (!terminal) expect(write.retryAfter, isNotNull);
    });
  }

  // A balance change sets an absolute target that the server turns into an
  // adjustment against the ledger when it lands: replayed hours later it
  // would absorb transactions made since, so its retries stay bounded.
  for (final (label, error) in [
    ('offline', const SocketException('Network is unreachable')),
    ('timed out', TimeoutException('network timeout')),
    ('HTTP 503', const FunctionException(status: 503)),
  ]) {
    test(
      'a balance change that failed $label is ended at the attempt limit',
      () async {
        await database.enqueueMutation(
          clientMutationId: 'balance',
          entityType: 'wallet',
          entityId: 'wallet',
          operation: 'invoke_function',
          payload: const {
            'functionName': 'update-wallet-balance',
            'requestBody': {'accountId': 'wallet', 'targetBalanceCents': 5000},
          },
        );
        final coordinator = SyncCoordinator(
          database: database,
          maxAttempts: 1,
          dispatchMutation: (_) async => throw error,
        );

        await coordinator.drainOutbox();

        expect(
          (await database.getOutboxMutations()).single.status,
          localMutationStatusCancelled,
        );
      },
    );
  }

  test(
    'drainOutbox cancels poison mutation and continues later rows',
    () async {
      final now = DateTime.utc(2026, 4, 8, 12);
      await database.enqueueMutation(
        clientMutationId: 'poison',
        entityType: 'transaction',
        entityId: 'txn_1',
        operation: 'create',
        payload: {'id': 'txn_1'},
        createdAt: now.subtract(const Duration(minutes: 2)),
      );
      await database.enqueueMutation(
        clientMutationId: 'next',
        entityType: 'transaction',
        entityId: 'txn_2',
        operation: 'create',
        payload: {'id': 'txn_2'},
        createdAt: now.subtract(const Duration(minutes: 1)),
      );

      final dispatched = <String>[];
      final coordinator = SyncCoordinator(
        database: database,
        now: () => now,
        maxAttempts: 1,
        dispatchMutation: (mutation) async {
          dispatched.add(mutation.clientMutationId);
          if (mutation.clientMutationId == 'poison') {
            throw StateError('bad payload');
          }
        },
      );

      final count = await coordinator.drainOutbox();
      final mutations = await database.getOutboxMutations();

      expect(count, 1);
      expect(dispatched, ['poison', 'next']);
      expect(mutations.map((mutation) => mutation.status), [
        localMutationStatusCancelled,
        localMutationStatusSynced,
      ]);
    },
  );

  test('drainOutbox notifies when a mutation is exhausted', () async {
    final now = DateTime.utc(2026, 4, 8, 12);
    await database.enqueueMutation(
      clientMutationId: 'poison',
      entityType: 'transaction',
      entityId: 'txn_1',
      operation: 'create',
      payload: {'id': 'txn_1'},
      createdAt: now.subtract(const Duration(minutes: 2)),
    );

    final exhausted = <String>[];
    final coordinator = SyncCoordinator(
      database: database,
      now: () => now,
      maxAttempts: 1,
      dispatchMutation: (_) async {
        throw StateError('bad payload');
      },
      onMutationCancelled: (mutation, _) async {
        exhausted.add(mutation.clientMutationId);
      },
    );

    await coordinator.drainOutbox();

    expect(exhausted, ['poison']);
  });

  group('an unkeyed transaction create', () {
    Future<LocalMutationOutboxData> drainWith(Object error) async {
      await database.enqueueMutation(
        clientMutationId: 'legacy-create',
        entityType: 'transaction',
        entityId: 'optimistic-legacy',
        operation: 'create',
        payload: {
          'functionName': 'save-expense',
          'requestBody': {'userId': 'owner'},
        },
      );
      await SyncCoordinator(
        database: database,
        maxAttempts: 1,
        dispatchMutation: (_) async => throw error,
      ).drainOutbox();
      return (await database.getOutboxMutations()).single;
    }

    test('stays queued after a TLS failure: no answer arrived', () async {
      final row = await drainWith(
        const FunctionsFetchException(
          details: HandshakeException('Handshake error in client'),
        ),
      );
      expect(row.status, localMutationStatusFailed);
      expect(row.retryAfter, isNotNull);
    });

    test(
      'ends at its attempt budget on a refusal, whatever its text',
      () async {
        final row = await drainWith(
          const FunctionsHttpException(
            status: 422,
            details: {'code': 'VALIDATION_ERROR', 'error': 'Request timed out'},
          ),
        );
        expect(row.status, localMutationStatusCancelled);
      },
    );
  });

  test('durable settlement mutations never use generic cancellation', () async {
    final now = DateTime.utc(2026, 4, 8, 12);
    await database.enqueueHouseholdSettlementMutation(
      userId: 'user-1',
      householdId: 'household-1',
      memberUserId: 'member-1',
      mode: 'both',
      amountCents: 6611,
      currency: 'CAD',
      note: null,
      expectedSnapshotToken: _settlementSnapshotToken('a'),
      clientMutationId: 'settlement-1',
    );
    final exhausted = <String>[];
    final coordinator = SyncCoordinator(
      database: database,
      now: () => now,
      maxAttempts: 1,
      dispatchMutation: (_) async {
        throw StateError('unknown remote outcome');
      },
      onMutationCancelled: (mutation, _) async {
        exhausted.add(mutation.clientMutationId);
      },
    );

    expect(await coordinator.drainOutbox(), 0);

    final mutation = (await database.getOutboxMutations()).single;
    expect(mutation.status, localMutationStatusFailed);
    expect(mutation.attemptCount, 1);
    expect(mutation.lastError, contains('unknown remote outcome'));
    expect(exhausted, isEmpty);
  });

  test('retry delay remains bounded for indefinite attempts', () {
    expect(
      SyncCoordinator.retryDelayForAttempt(100000),
      const Duration(minutes: 5),
    );
  });

  for (final operation in [
    localRecurringOccurrenceConfirmationMutationOperation,
    'update_recurring_occurrence',
    'unconfirm_recurring_occurrence',
    'skip_recurring_occurrence',
  ]) {
    test(
      '$operation survives retry exhaustion but cancels terminal rejection',
      () async {
        var now = DateTime.now().toUtc();
        await database.enqueueMutation(
          clientMutationId: 'durable-occurrence',
          entityType: 'transaction',
          entityId: 'occurrence-actual',
          operation: operation,
          payload: const {
            'requestBody': {'recurringId': 'series'},
          },
        );
        var terminal = false;
        var cancellations = 0;
        final coordinator = SyncCoordinator(
          database: database,
          now: () => now,
          dispatchMutation: (_) async {
            if (terminal) {
              throw const NonRetryableLocalMutationException(
                'OCCURRENCE_CONFLICT',
              );
            }
            throw StateError('temporary outage');
          },
          onMutationCancelled: (_, __) async => cancellations += 1,
        );
        for (var attempt = 1; attempt <= 10; attempt++) {
          await coordinator.drainOutbox();
          final mutation = (await database.getOutboxMutations()).single;
          expect(mutation.status, localMutationStatusFailed);
          expect(mutation.attemptCount, attempt);
          expect(cancellations, 0);
          now = now.add(const Duration(minutes: 6));
        }
        terminal = true;
        await coordinator.drainOutbox();
        expect(
          (await database.getOutboxMutations()).single.status,
          localMutationStatusCancelled,
        );
        expect(cancellations, 1);
      },
    );
  }

  test('cancels non-retryable occurrence failures without retrying', () async {
    final now = DateTime.utc(2026, 4, 8, 12);
    final entry = ExpenseEntry(
      id: 'occurrence_1',
      userId: 'user-1',
      date: DateTime(2026, 4, 8),
      amountCents: 1200,
      currency: 'USD',
      category: 'food',
      createdAt: now,
      type: 'expense',
    );
    await database.writeOptimisticTransaction(
      entry: entry,
      clientMutationId: 'recurring-occurrence:v1:user-1:series:2026-04-08',
      operation: localRecurringOccurrenceConfirmationMutationOperation,
      payload: const {'requestBody': {}},
    );

    final coordinator = SyncCoordinator(
      database: database,
      now: () => now,
      dispatchMutation: (_) async {
        throw const NonRetryableLocalMutationException('not due');
      },
      onMutationCancelled: (mutation, _) =>
          database.markTransactionMutationExhausted(mutation: mutation),
    );
    await coordinator.drainOutbox();

    expect(
      (await database.getOutboxMutations()).single.status,
      localMutationStatusCancelled,
    );
    expect(
      await database.getRecentTransactions(userId: 'user-1', householdId: null),
      isEmpty,
    );
  });

  test(
    'a manual expense survives repeated transport failures and syncs after restart',
    () async {
      final dir = await Directory.systemTemp.createTemp('expense-send-retry-');
      MonekoDatabase open() => MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.open('${dir.path}/outbox.sqlite'),
      );
      var disk = open();
      addTearDown(() async {
        await disk.close();
        await dir.delete(recursive: true);
      });
      var now = DateTime.utc(2026, 4, 8, 12);
      const key = 'mobile:optimistic_manual';
      final entry = ExpenseEntry(
        id: 'optimistic_manual',
        userId: 'owner',
        date: now,
        createdAt: now,
        amountCents: 1250,
        currency: 'USD',
        category: 'food',
        type: 'expense',
      );
      await disk.writeOptimisticTransaction(
        entry: entry,
        clientMutationId: key,
        operation: 'create',
        payload: {
          'functionName': 'save-expense',
          'transaction': entry.toJson(),
          'requestBody': {
            'userId': 'owner',
            'amount': 12.5,
            'idempotencyKey': key,
          },
        },
      );
      final original = (await disk.getOutboxMutations()).single;
      final offline = SyncCoordinator(
        database: disk,
        now: () => now,
        dispatchMutation: (_) async =>
            throw const SocketException('Network is unreachable'),
        onMutationCancelled: (mutation, _) =>
            disk.markTransactionMutationExhausted(mutation: mutation),
      );
      for (var attempt = 0; attempt < 9; attempt++) {
        await offline.drainOutbox();
        now = now.add(const Duration(minutes: 6));
      }
      await disk.close();
      disk = open();
      final pending = (await disk.getOutboxMutations()).single;
      expect(pending.status, localMutationStatusFailed);
      expect(pending.attemptCount, 9);
      expect(pending.payloadJson, original.payloadJson);
      const query = LocalTransactionsFeedQuery(
        userId: 'owner',
        householdId: null,
      );
      expect(
        (await disk.getTransactionsFeedSummary(query)).expenseTotalCents,
        1250,
      );
      await SyncCoordinator(
        database: disk,
        now: () => now,
        dispatchMutation: (mutation) async {
          expect(mutation.clientMutationId, key);
          await disk.replaceOptimisticTransaction(
            optimisticId: mutation.entityId,
            savedEntry: entry.copyWith(id: 'confirmed'),
            clientMutationId: key,
          );
        },
      ).drainOutbox();
      expect(
        (await disk.getTransactionsFeedItems(query)).map((row) => row.id),
        ['confirmed'],
      );
      expect(
        (await disk.getTransactionsFeedSummary(query)).expenseTotalCents,
        1250,
      );
      expect(
        (await disk.getOutboxMutations()).single.status,
        localMutationStatusSynced,
      );
    },
  );

  test(
    'exhausted create mutations are excluded from feed and summaries',
    () async {
      final now = DateTime.utc(2026, 4, 8, 12);
      final entry = ExpenseEntry(
        id: 'txn_1',
        userId: 'user-1',
        date: DateTime(2026, 4, 8),
        amountCents: 1200,
        currency: 'USD',
        category: 'food',
        createdAt: now,
        type: 'expense',
      );
      await database.writeOptimisticTransaction(
        entry: entry,
        clientMutationId: 'create-1',
        operation: 'create',
        payload: {'id': entry.id},
      );

      final coordinator = SyncCoordinator(
        database: database,
        now: () => now,
        maxAttempts: 1,
        dispatchMutation: (_) async {
          throw StateError('bad payload');
        },
        onMutationCancelled: (mutation, _) async {
          await database.markTransactionMutationExhausted(mutation: mutation);
        },
      );

      await coordinator.drainOutbox();

      final recent = await database.getRecentTransactions(
        userId: 'user-1',
        householdId: null,
      );
      final summary = await database.getTransactionsFeedSummary(
        const LocalTransactionsFeedQuery(
          userId: 'user-1',
          householdId: null,
          currency: 'USD',
        ),
      );

      expect(recent, isEmpty);
      expect(summary.transactionCount, 0);
      expect(summary.expenseTotalCents, 0);
    },
  );

  test('exhausted update mutations restore the original transaction', () async {
    final now = DateTime.utc(2026, 4, 8, 12);
    final original = ExpenseEntry(
      id: 'txn_1',
      userId: 'user-1',
      date: DateTime(2026, 4, 8),
      amountCents: 1200,
      currency: 'USD',
      category: 'food',
      createdAt: now,
      type: 'expense',
    );
    final updated = original.copyWith(amountCents: 1800);
    await database.upsertTransactions([original]);
    await database.writeOptimisticTransactionUpdate(
      originalEntry: original,
      updatedEntry: updated,
      clientMutationId: 'update-1',
      payload: {'id': original.id},
    );

    final coordinator = SyncCoordinator(
      database: database,
      now: () => now,
      maxAttempts: 1,
      dispatchMutation: (_) async {
        // Only an explicit client rejection may roll back a durable edit.
        throw const FunctionException(
          status: 422,
          details: {'error': 'bad payload'},
        );
      },
      onMutationCancelled: (mutation, _) async {
        await database.markTransactionMutationExhausted(mutation: mutation);
      },
    );

    await coordinator.drainOutbox();

    final recent = await database.getRecentTransactions(
      userId: 'user-1',
      householdId: null,
    );

    expect(recent.single.amountCents, 1200);
  });
}
