import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:sqlite3/sqlite3.dart';

const _owner = 'owner';
const _serverId = '1b4e28ba-2fa1-11d2-883f-0016d3cca427';

ExpenseEntry _entry(String id, {String? idempotencyKey}) => ExpenseEntry(
  id: id,
  userId: _owner,
  date: DateTime.utc(2026, 12, 15),
  amountCents: 45000,
  currency: 'JPY',
  category: 'food',
  createdAt: DateTime.utc(2026, 12, 15, 8),
  merchant: '喫茶店',
  idempotencyKey: idempotencyKey,
);

Map<String, dynamic> _childPayload(String captureId, ExpenseEntry entry) => {
  'aiCaptureId': captureId,
  'requestBody': {'userId': _owner},
  'transaction': entry.toJson(),
};

void main() {
  late Database raw;
  late MonekoDatabase database;

  setUp(() {
    raw = sqlite3.openInMemory();
    database = MonekoDatabase.fromExistingDatabaseForTesting(raw);
  });
  tearDown(() => database.close());

  Future<void> capture(String id, {bool handedOff = true}) async {
    await database.enqueueAiInput(
      clientMutationId: 'mobile:$id',
      entityId: id,
      payload: {
        'captureVersion': 1,
        'userId': _owner,
        'body': {'userId': _owner, 'text': '喫茶店で四百五十円'},
      },
    );
    if (handedOff) await database.markMutationSynced('mobile:$id');
  }

  group('readAiExpenseActivity recent window', () {
    Map<String, dynamic> payloadOf(LocalMutationOutboxData row) =>
        jsonDecode(row.payloadJson) as Map<String, dynamic>;
    Future<LocalMutationOutboxData> outboxRow(String clientMutationId) async =>
        (await database.getOutboxMutations()).singleWhere(
          (row) => row.clientMutationId == clientMutationId,
        );

    /// A capture handed off at [handedOffAt] whose single save is queued.
    Future<void> handedOff(
      String captureId, {
      required DateTime handedOffAt,
      String? confirmedAt,
    }) async {
      await capture(captureId);
      final entry = _entry('optimistic_${captureId}_0');
      await database.upsertTransactions([entry]);
      await database.enqueueMutation(
        clientMutationId: 'child-$captureId',
        entityType: 'transaction',
        entityId: entry.id,
        operation: 'create',
        payload: {..._childPayload(captureId, entry), 'syncedAt': ?confirmedAt},
        createdAt: handedOffAt,
      );
    }

    test('an old settled capture is not re-advertised after outbox bookkeeping '
        'touches its rows', () async {
      final now = DateTime.now().toUtc();
      final since = now.subtract(const Duration(seconds: 45));
      final twoDaysAgo = now.subtract(const Duration(days: 2));
      // Handed off and confirmed two days ago.
      await handedOff(
        'ai_input_old',
        handedOffAt: twoDaysAgo,
        confirmedAt: twoDaysAgo.toIso8601String(),
      );
      await database.markMutationSynced('child-ai_input_old');
      expect(database.readAiExpenseActivity(_owner, since), isEmpty);

      // Status rewrites that change nothing still move updated_at, but
      // neither the hand-off nor the recorded confirmation.
      await database.markMutationSynced('child-ai_input_old');
      await database.markMutationSynced('mobile:ai_input_old');
      final touched = await outboxRow('child-ai_input_old');
      expect(touched.updatedAt.isAfter(since), isTrue);
      expect(payloadOf(touched)['syncedAt'], twoDaysAgo.toIso8601String());

      expect(database.readAiExpenseActivity(_owner, since), isEmpty);
    });

    test(
      'a capture saved offline is added from when the server first confirmed '
      'it, however long after hand-off',
      () async {
        final now = DateTime.now().toUtc();
        final since = now.subtract(const Duration(seconds: 45));
        final handOff = now.subtract(const Duration(minutes: 10));
        await handedOff('ai_input_offline', handedOffAt: handOff);
        // Still queued: listed whatever its age.
        expect(database.readAiExpenseActivity(_owner, since).single.pending, 1);

        await database.markMutationSynced('child-ai_input_offline');
        final confirmed = payloadOf(
          await outboxRow('child-ai_input_offline'),
        )['syncedAt'];
        expect(confirmed, isA<String>());
        final activity = database.readAiExpenseActivity(_owner, since).single;
        expect(activity.saved, 1);
        expect(activity.addedAt, DateTime.parse(confirmed as String));
        expect(activity.addedAt!.isAfter(since), isTrue);

        // A later rewrite keeps the first confirmation.
        await database.markMutationSynced('child-ai_input_offline');
        expect(
          payloadOf(await outboxRow('child-ai_input_offline'))['syncedAt'],
          confirmed,
        );
      },
    );

    test(
      'a confirmation through the payload-checked path is stamped too',
      () async {
        final since = DateTime.now().toUtc().subtract(
          const Duration(seconds: 45),
        );
        await handedOff(
          'ai_input_checked',
          handedOffAt: DateTime.now().toUtc().subtract(
            const Duration(minutes: 5),
          ),
        );
        final child = await outboxRow('child-ai_input_checked');
        expect(
          await database.markMutationSyncedIfPayloadMatches(
            clientMutationId: child.clientMutationId,
            expectedPayloadJson: child.payloadJson,
          ),
          isTrue,
        );
        expect(
          payloadOf(await outboxRow('child-ai_input_checked'))['syncedAt'],
          isA<String>(),
        );
        expect(database.readAiExpenseActivity(_owner, since), hasLength(1));
      },
    );

    test(
      'a row synced by 6.0.0 without the stamp is timed from hand-off',
      () async {
        final now = DateTime.now().toUtc();
        final since = now.subtract(const Duration(seconds: 45));
        await handedOff(
          'ai_input_legacy',
          handedOffAt: now.subtract(const Duration(days: 1)),
        );
        // 6.0.0 set the status without recording the confirmation.
        raw.execute(
          "UPDATE local_mutation_outbox SET status = 'synced' "
          "WHERE client_mutation_id = 'child-ai_input_legacy'",
        );
        expect(database.readAiExpenseActivity(_owner, since), isEmpty);

        await database.markMutationSynced('child-ai_input_legacy');
        expect(
          payloadOf(
            await outboxRow('child-ai_input_legacy'),
          ).containsKey('syncedAt'),
          isFalse,
        );
        expect(database.readAiExpenseActivity(_owner, since), isEmpty);
      },
    );

    test('other outbox rows are never stamped', () async {
      final entry = _entry('optimistic_manual_0');
      await database.writeOptimisticTransaction(
        entry: entry,
        clientMutationId: 'manual-create',
        operation: 'create',
        payload: {
          'requestBody': {'userId': _owner},
          'transaction': entry.toJson(),
        },
      );
      final before = (await outboxRow('manual-create')).payloadJson;
      await database.markMutationSynced('manual-create');
      expect((await outboxRow('manual-create')).payloadJson, before);
    });

    test('a fresh hand-off is timed from its confirmation', () async {
      final since = DateTime.now().toUtc().subtract(
        const Duration(seconds: 45),
      );
      await capture('ai_input_new');
      final entry = _entry('optimistic_ai_input_new_0');
      await database.writeOptimisticTransaction(
        entry: entry,
        clientMutationId: 'new-child',
        operation: 'create',
        payload: _childPayload('ai_input_new', entry),
      );
      await database.markMutationSynced('new-child');
      final child = await outboxRow('new-child');
      final activity = database.readAiExpenseActivity(_owner, since).single;
      expect(activity.saved, 1);
      expect(
        activity.addedAt,
        DateTime.parse(payloadOf(child)['syncedAt'] as String),
      );
      expect(activity.addedAt!.isBefore(child.createdAt), isFalse);
    });
  });

  group('readAiCaptureTransaction', () {
    test('finds the reconciled row from the optimistic id', () async {
      await capture('ai_input_a');
      final optimistic = _entry('optimistic_ai_input_a_0');
      await database.writeOptimisticTransaction(
        entry: optimistic,
        clientMutationId: 'child-a',
        operation: 'create',
        payload: _childPayload('ai_input_a', optimistic),
      );
      await database.replaceOptimisticTransaction(
        optimisticId: optimistic.id,
        savedEntry: optimistic.copyWith(id: _serverId),
        clientMutationId: 'child-a',
      );

      for (final id in [optimistic.id, _serverId]) {
        final local = database.readAiCaptureTransaction(
          userId: _owner,
          captureId: 'ai_input_a',
          transactionId: id,
        );
        expect(local.visible?.id, _serverId);
        expect(local.removed, isFalse);
        expect(local.pending, isFalse);
        expect(local.ids, containsAll([optimistic.id, _serverId]));
      }
      expect(
        database
            .readAiCaptureTransaction(
              userId: 'someone-else',
              captureId: 'ai_input_a',
              transactionId: optimistic.id,
            )
            .visible,
        isNull,
      );
    });

    test('finds a row keyed by neither id through its save key', () async {
      await capture('ai_input_b');
      final queued = _entry('optimistic_ai_input_b_0');
      await database.enqueueMutation(
        clientMutationId: 'child-b',
        entityType: 'transaction',
        entityId: queued.id,
        operation: 'create',
        payload: _childPayload('ai_input_b', queued),
      );
      await database.markMutationSynced('child-b');
      await database.upsertTransactions([
        _entry(_serverId, idempotencyKey: 'child-b'),
      ]);

      final local = database.readAiCaptureTransaction(
        userId: _owner,
        captureId: 'ai_input_b',
        transactionId: queued.id,
      );
      expect(local.visible?.id, _serverId);
      expect(local.ids, contains(_serverId));
      expect(local.saveKeys, {'child-b'});
    });

    test('a deleted transaction is removed, not pending', () async {
      await capture('ai_input_c');
      final entry = _entry('optimistic_ai_input_c_0');
      await database.writeOptimisticTransaction(
        entry: entry,
        clientMutationId: 'child-c',
        operation: 'create',
        payload: _childPayload('ai_input_c', entry),
      );
      await database.replaceOptimisticTransaction(
        optimisticId: entry.id,
        savedEntry: entry.copyWith(id: _serverId),
        clientMutationId: 'child-c',
      );
      final saved = await database.getTransactionByIdOrClientRecordId(
        _serverId,
      );
      await database.writeOptimisticTransactionDelete(
        entries: [saved!],
        clientMutationId: 'delete-c',
        payload: {'expenseId': _serverId, 'userId': _owner},
      );

      final local = database.readAiCaptureTransaction(
        userId: _owner,
        captureId: 'ai_input_c',
        transactionId: entry.id,
      );
      expect(local.visible, isNull);
      expect(local.removed, isTrue);
    });

    test('an analysed capture without its row yet is pending', () async {
      await capture('ai_input_d', handedOff: false);
      final local = database.readAiCaptureTransaction(
        userId: _owner,
        captureId: 'ai_input_d',
        transactionId: 'optimistic_ai_input_d_0',
      );
      expect(local.visible, isNull);
      expect(local.removed, isFalse);
      expect(local.pending, isTrue);
    });
  });
}
