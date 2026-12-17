import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/data/repositories/expense_activity_transaction_repository.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

const _owner = 'owner';
const _serverId = '1b4e28ba-2fa1-11d2-883f-0016d3cca427';

ExpenseEntry _entry(String id, {String userId = _owner, String? householdId}) =>
    ExpenseEntry(
      id: id,
      userId: userId,
      householdId: householdId,
      date: DateTime.utc(2026, 12, 15),
      amountCents: 1290,
      currency: 'EUR',
      category: 'food',
      createdAt: DateTime.utc(2026, 12, 15, 8),
      merchant: 'Bäckerei',
    );

/// The AI save path sends `mobile:<optimistic id>` as the save key.
String _saveKey(String optimisticId) => 'mobile:$optimisticId';

Map<String, dynamic> _childPayload(String captureId, ExpenseEntry entry) => {
  'aiCaptureId': captureId,
  'requestBody': {'userId': _owner, 'idempotencyKey': _saveKey(entry.id)},
  'transaction': entry.toJson(),
};

typedef _FetchCall = ({
  String userId,
  LocalSyncScopeKind kind,
  List<String> ids,
});

void main() {
  late Directory root;
  late MonekoDatabase database;
  late List<_FetchCall> fetches;
  late Future<List<ExpenseEntry>> Function(List<String> ids) server;
  late List<List<String>> saveKeyQueries;
  late Future<List<ExpenseSaveKeyMatch>> Function(List<String> keys)
  saveKeyServer;
  late Future<bool> Function(String householdId) membership;

  MonekoDatabase open() => MonekoDatabase.fromExistingDatabaseForTesting(
    sqlite.sqlite3.open('${root.path}/activity.sqlite'),
  );

  ExpenseActivityTransactionRepository repository({
    Duration writeWait = const Duration(milliseconds: 50),
    Duration networkWait = const Duration(seconds: 15),
  }) => ExpenseActivityTransactionRepository(
    database: database,
    writeWait: writeWait,
    networkWait: networkWait,
    fetchRows: ({required userId, required kind, required ids}) {
      fetches.add((userId: userId, kind: kind, ids: ids));
      return server(ids);
    },
    findBySaveKeys: ({required userId, required saveKeys}) {
      expect(userId, _owner);
      saveKeyQueries.add(saveKeys);
      return saveKeyServer(saveKeys);
    },
    isSpaceMember: ({required userId, required householdId}) {
      expect(userId, _owner);
      return membership(householdId);
    },
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('moneko-activity-open-');
    database = open();
    fetches = [];
    server = (_) async => throw StateError('no server in this test');
    saveKeyQueries = [];
    saveKeyServer = (_) async => throw StateError('no server in this test');
    membership = (_) async => throw StateError('no server in this test');
  });
  tearDown(() async {
    await database.close();
    await root.delete(recursive: true);
  });

  Future<void> capture(String id, {bool handedOff = true}) async {
    await database.enqueueAiInput(
      clientMutationId: 'mobile:$id',
      entityId: id,
      payload: {
        'captureVersion': 1,
        'userId': _owner,
        'body': {'userId': _owner, 'text': 'Bäckerei 12,90 €'},
      },
    );
    if (handedOff) await database.markMutationSynced('mobile:$id');
  }

  /// A capture whose single save the server confirmed, then reconciled to
  /// [_serverId] locally.
  Future<ExpenseEntry> confirmedCapture(String captureId) async {
    await capture(captureId);
    final optimistic = _entry('optimistic_${captureId}_0');
    await database.writeOptimisticTransaction(
      entry: optimistic,
      clientMutationId: _saveKey(optimistic.id),
      operation: 'create',
      payload: _childPayload(captureId, optimistic),
    );
    await database.replaceOptimisticTransaction(
      optimisticId: optimistic.id,
      savedEntry: optimistic.copyWith(id: _serverId),
      clientMutationId: _saveKey(optimistic.id),
    );
    return optimistic;
  }

  /// A confirmed capture whose outbox row already names the server id and
  /// whose row is not on this device.
  Future<void> confirmedCaptureMissingLocally(
    String captureId, {
    String serverId = _serverId,
  }) async {
    await capture(captureId);
    await database.enqueueMutation(
      clientMutationId: 'child-$captureId',
      entityType: 'transaction',
      entityId: serverId,
      operation: 'create',
      payload: _childPayload(captureId, _entry(serverId)),
    );
    await database.markMutationSynced('child-$captureId');
  }

  bool advertised(String captureId) => database
      .readAiExpenseActivity(
        _owner,
        DateTime.now().toUtc().subtract(const Duration(seconds: 45)),
      )
      .any((row) => row.capture.entityId == captureId);

  test('opens the reconciled row from the optimistic id locally', () async {
    final optimistic = await confirmedCapture('ai_input_local');
    final result = await repository().resolve(
      userId: _owner,
      captureId: 'ai_input_local',
      transactionId: optimistic.id,
    );
    expect(result.status, ExpenseActivityTransactionStatus.found);
    expect(result.entry?.id, _serverId);
    expect(fetches, isEmpty);
    expect(saveKeyQueries, isEmpty);
  });

  test(
    'added before written: waits for the local write and opens the pending row',
    () async {
      await capture('ai_input_early', handedOff: false);
      final pending = repository(writeWait: const Duration(seconds: 5)).resolve(
        userId: _owner,
        captureId: 'ai_input_early',
        transactionId: 'optimistic_ai_input_early_0',
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final entry = _entry('optimistic_ai_input_early_0');
      await database.writeOptimisticTransaction(
        entry: entry,
        clientMutationId: _saveKey(entry.id),
        operation: 'create',
        payload: _childPayload('ai_input_early', entry),
      );

      final result = await pending;
      expect(result.status, ExpenseActivityTransactionStatus.found);
      expect(result.entry?.id, entry.id);
      expect(fetches, isEmpty);
    },
  );

  test('added before written: still saving when the write has not arrived, and '
      'pending outbox rows are untouched', () async {
    await capture('ai_input_slow', handedOff: false);
    final queued = _entry('optimistic_ai_input_other_0');
    await database.writeOptimisticTransaction(
      entry: queued,
      clientMutationId: 'unrelated-pending',
      operation: 'create',
      payload: _childPayload('ai_input_other', queued),
    );
    final before = [
      for (final row in await database.getOutboxMutations())
        (row.clientMutationId, row.status, row.payloadJson),
    ];

    final result = await repository().resolve(
      userId: _owner,
      captureId: 'ai_input_slow',
      transactionId: 'optimistic_ai_input_slow_0',
    );

    expect(result.status, ExpenseActivityTransactionStatus.saving);
    expect(fetches, isEmpty);
    expect(saveKeyQueries, isEmpty);
    expect([
      for (final row in await database.getOutboxMutations())
        (row.clientMutationId, row.status, row.payloadJson),
    ], before);
    expect(
      await database.getTransactionByIdOrClientRecordId(queued.id),
      isNotNull,
    );
    expect(advertised('ai_input_slow'), isTrue);
  });

  test('a save still syncing is opened from its pending local row', () async {
    await capture('ai_input_syncing');
    final entry = _entry('optimistic_ai_input_syncing_0');
    await database.writeOptimisticTransaction(
      entry: entry,
      clientMutationId: _saveKey(entry.id),
      operation: 'create',
      payload: _childPayload('ai_input_syncing', entry),
    );
    await database.markMutationSyncing(_saveKey(entry.id));

    final result = await repository().resolve(
      userId: _owner,
      captureId: 'ai_input_syncing',
      transactionId: entry.id,
    );
    expect(result.status, ExpenseActivityTransactionStatus.found);
    expect(result.entry?.id, entry.id);
    final child = (await database.getOutboxMutations()).singleWhere(
      (row) => row.clientMutationId == _saveKey(entry.id),
    );
    expect(child.status, localMutationStatusSyncing);
  });

  group('a confirmed row missing locally with a known server id', () {
    test('is read from the server for its owner', () async {
      await confirmedCaptureMissingLocally('ai_input_remote');
      server = (ids) async => [_entry(_serverId)];

      final result = await repository().resolve(
        userId: _owner,
        captureId: 'ai_input_remote',
        transactionId: _serverId,
      );

      expect(result.status, ExpenseActivityTransactionStatus.found);
      expect(result.entry?.id, _serverId);
      expect(fetches.single.userId, _owner);
      expect(fetches.single.kind, LocalSyncScopeKind.transactions);
      expect(fetches.single.ids, [_serverId]);
      expect(saveKeyQueries, isEmpty);
      expect(
        (await database.getTransactionByIdOrClientRecordId(
          _serverId,
          visibleOnly: true,
        ))?.userId,
        _owner,
      );
    });

    test(
      'not listed by the server: deleted, and no longer advertised',
      () async {
        await confirmedCaptureMissingLocally('ai_input_gone');
        server = (_) async => const [];
        expect(advertised('ai_input_gone'), isTrue);

        final result = await repository().resolve(
          userId: _owner,
          captureId: 'ai_input_gone',
          transactionId: _serverId,
        );

        expect(result.status, ExpenseActivityTransactionStatus.unavailable);
        expect(fetches, hasLength(1));
        expect(advertised('ai_input_gone'), isFalse);
        final outbox = await database.getOutboxMutations();
        expect(outbox.map((row) => row.clientMutationId), [
          'mobile:ai_input_gone',
          'child-ai_input_gone',
        ]);
      },
    );

    test('now recurring or someone else\'s: unavailable', () async {
      const otherServerId = '2c5f39cb-3fb2-42e3-994f-1127e4ddb538';
      for (final (captureId, row) in [
        ('ai_input_recurring', _entry(_serverId).copyWith(isRecurring: true)),
        ('ai_input_foreign', _entry(otherServerId, userId: 'someone-else')),
      ]) {
        await confirmedCaptureMissingLocally(captureId, serverId: row.id);
        server = (_) async => [row];
        final result = await repository().resolve(
          userId: _owner,
          captureId: captureId,
          transactionId: row.id,
        );
        expect(result.status, ExpenseActivityTransactionStatus.unavailable);
        expect(
          await database.getTransactionByIdOrClientRecordId(row.id),
          isNull,
        );
      }
    });

    test('an unreachable server is not reported as a deletion', () async {
      await confirmedCaptureMissingLocally('ai_input_offline');
      server = (_) async => throw const SocketException('offline');

      final result = await repository().resolve(
        userId: _owner,
        captureId: 'ai_input_offline',
        transactionId: _serverId,
      );

      expect(result.status, ExpenseActivityTransactionStatus.unreachable);
      expect(advertised('ai_input_offline'), isTrue);
    });
  });

  group('a confirmed row removed locally while the sync cursor is past it', () {
    /// Reconciled to [_serverId], then dropped by a feed reconciliation
    /// (`reconcileTransactionsFeedPage` deletes confirmed rows a feed page
    /// does not list). No later delta brings it back, and only the
    /// optimistic id and save key remain on the device.
    Future<String> evicted(String captureId) async {
      final optimistic = await confirmedCapture(captureId);
      await database.deleteTransactionsByIds([_serverId]);
      expect(
        await database.getTransactionByIdOrClientRecordId(optimistic.id),
        isNull,
      );
      return optimistic.id;
    }

    test('is resolved by its save key and opened', () async {
      final optimisticId = await evicted('ai_input_evicted');
      saveKeyServer = (_) async => [
        (id: _serverId, userId: _owner, isRecurring: false, isDeleted: false),
      ];
      // mobile_sync_rows_v1 returns the owner's save key with the row.
      server = (_) async => [
        _entry(_serverId).copyWith(idempotencyKey: _saveKey(optimisticId)),
      ];

      final result = await repository().resolve(
        userId: _owner,
        captureId: 'ai_input_evicted',
        transactionId: optimisticId,
      );

      expect(result.status, ExpenseActivityTransactionStatus.found);
      expect(result.entry?.id, _serverId);
      expect(saveKeyQueries.single, contains(_saveKey(optimisticId)));
      expect(fetches.single.ids, [_serverId]);
      expect(advertised('ai_input_evicted'), isTrue);
      // Stored again, so the next tap is answered on the device.
      expect(
        database
            .readAiCaptureTransaction(
              userId: _owner,
              captureId: 'ai_input_evicted',
              transactionId: optimisticId,
            )
            .visible
            ?.id,
        _serverId,
      );
    });

    test('a Space row is opened only while the owner is a member', () async {
      final optimisticId = await evicted('ai_input_space');
      saveKeyServer = (_) async => [
        (id: _serverId, userId: _owner, isRecurring: false, isDeleted: false),
      ];
      server = (_) async => [_entry(_serverId, householdId: 'space-1')];
      membership = (householdId) async {
        expect(householdId, 'space-1');
        return false;
      };

      final result = await repository().resolve(
        userId: _owner,
        captureId: 'ai_input_space',
        transactionId: optimisticId,
      );

      expect(result.status, ExpenseActivityTransactionStatus.unavailable);
      expect(
        await database.getTransactionByIdOrClientRecordId(_serverId),
        isNull,
      );
    });

    test('the save key naming a deleted row means it is unavailable', () async {
      final optimisticId = await evicted('ai_input_save_key_deleted');
      saveKeyServer = (_) async => [
        (id: _serverId, userId: _owner, isRecurring: false, isDeleted: true),
      ];

      final result = await repository().resolve(
        userId: _owner,
        captureId: 'ai_input_save_key_deleted',
        transactionId: optimisticId,
      );

      expect(result.status, ExpenseActivityTransactionStatus.unavailable);
      expect(fetches, isEmpty);
      expect(advertised('ai_input_save_key_deleted'), isFalse);
    });

    test('the save key matching nothing means it is unavailable', () async {
      final optimisticId = await evicted('ai_input_save_key_none');
      saveKeyServer = (_) async => const [];

      final result = await repository().resolve(
        userId: _owner,
        captureId: 'ai_input_save_key_none',
        transactionId: optimisticId,
      );

      expect(result.status, ExpenseActivityTransactionStatus.unavailable);
      expect(fetches, isEmpty);
    });

    test(
      'a failed save-key query is unreachable and keeps the entry',
      () async {
        final optimisticId = await evicted('ai_input_save_key_failed');
        saveKeyServer = (_) async => throw const SocketException('offline');

        final result = await repository().resolve(
          userId: _owner,
          captureId: 'ai_input_save_key_failed',
          transactionId: optimisticId,
        );

        expect(result.status, ExpenseActivityTransactionStatus.unreachable);
        expect(saveKeyQueries, hasLength(1));
        expect(fetches, isEmpty);
        expect(advertised('ai_input_save_key_failed'), isTrue);
      },
    );

    test('a stalled network ends as unreachable within the bound and keeps the '
        'entry', () async {
      final optimisticId = await evicted('ai_input_stalled');
      // Never answers.
      saveKeyServer = (_) => Completer<List<ExpenseSaveKeyMatch>>().future;

      final result =
          await repository(
            networkWait: const Duration(milliseconds: 100),
          ).resolve(
            userId: _owner,
            captureId: 'ai_input_stalled',
            transactionId: optimisticId,
          );

      expect(result.status, ExpenseActivityTransactionStatus.unreachable);
      expect(saveKeyQueries, hasLength(1));
      expect(fetches, isEmpty);
      expect(advertised('ai_input_stalled'), isTrue);
    });

    test('a stalled row read after the save key is bounded too', () async {
      final optimisticId = await evicted('ai_input_stalled_row');
      saveKeyServer = (_) async => [
        (id: _serverId, userId: _owner, isRecurring: false, isDeleted: false),
      ];
      server = (_) => Completer<List<ExpenseEntry>>().future;

      final result =
          await repository(
            networkWait: const Duration(milliseconds: 100),
          ).resolve(
            userId: _owner,
            captureId: 'ai_input_stalled_row',
            transactionId: optimisticId,
          );

      expect(result.status, ExpenseActivityTransactionStatus.unreachable);
      expect(fetches, hasLength(1));
      expect(advertised('ai_input_stalled_row'), isTrue);
    });

    test('a failed membership read is unreachable, not deleted', () async {
      final optimisticId = await evicted('ai_input_membership_failed');
      saveKeyServer = (_) async => [
        (id: _serverId, userId: _owner, isRecurring: false, isDeleted: false),
      ];
      server = (_) async => [_entry(_serverId, householdId: 'space-1')];
      membership = (_) async => throw const SocketException('offline');

      final result = await repository().resolve(
        userId: _owner,
        captureId: 'ai_input_membership_failed',
        transactionId: optimisticId,
      );

      expect(result.status, ExpenseActivityTransactionStatus.unreachable);
      expect(advertised('ai_input_membership_failed'), isTrue);
    });
  });

  test(
    'a locally deleted transaction is unavailable without a request',
    () async {
      final optimistic = await confirmedCapture('ai_input_deleted');
      final saved = await database.getTransactionByIdOrClientRecordId(
        _serverId,
      );
      await database.writeOptimisticTransactionDelete(
        entries: [saved!],
        clientMutationId: 'delete-ai_input_deleted',
        payload: {'expenseId': _serverId, 'userId': _owner},
      );

      final result = await repository().resolve(
        userId: _owner,
        captureId: 'ai_input_deleted',
        transactionId: optimistic.id,
      );

      expect(result.status, ExpenseActivityTransactionStatus.unavailable);
      expect(fetches, isEmpty);
      expect(saveKeyQueries, isEmpty);
      expect(advertised('ai_input_deleted'), isFalse);
      // The queued delete itself is kept for the outbox.
      final delete = (await database.getOutboxMutations()).singleWhere(
        (row) => row.clientMutationId == 'delete-ai_input_deleted',
      );
      expect(delete.status, localMutationStatusQueued);
    },
  );

  test(
    'cold start: a reopened device neither resurfaces an old capture nor loses '
    'a recent one',
    () async {
      final now = DateTime.now().toUtc();
      await capture('ai_input_yesterday');
      final old = _entry('optimistic_ai_input_yesterday_0');
      final yesterday = now.subtract(const Duration(days: 1));
      await database.enqueueMutation(
        clientMutationId: 'child-yesterday',
        entityType: 'transaction',
        entityId: old.id,
        operation: 'create',
        // Handed off and confirmed yesterday.
        payload: {
          ..._childPayload('ai_input_yesterday', old),
          'syncedAt': yesterday.toIso8601String(),
        },
        createdAt: yesterday,
      );
      await database.upsertTransactions([old]);
      await database.markMutationSynced('child-yesterday');
      final recent = await confirmedCapture('ai_input_recent');

      await database.close();
      database = open();
      // Startup reconciliation rewrites statuses again.
      await database.markMutationSynced('child-yesterday');
      await database.markMutationSynced(_saveKey(recent.id));

      expect(advertised('ai_input_yesterday'), isFalse);
      expect(advertised('ai_input_recent'), isTrue);
      final result = await repository().resolve(
        userId: _owner,
        captureId: 'ai_input_recent',
        transactionId: recent.id,
      );
      expect(result.status, ExpenseActivityTransactionStatus.found);
      expect(result.entry?.id, _serverId);
      expect(fetches, isEmpty);
      expect(saveKeyQueries, isEmpty);
    },
  );
}
