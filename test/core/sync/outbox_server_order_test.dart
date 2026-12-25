import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/transaction_edit_notifier.dart';
import 'package:moneko/features/import/presentation/widgets/persisted_transaction_editing_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'o@x.test');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final server = <String, Map<String, dynamic>>{};
  final rules = <String, Map<String, dynamic>>{};
  final failOnce = <String>{};
  // Saves the server stores without its reply reaching the phone.
  final lostReplies = <String>{};
  final requests = <String>[];
  Completer<void>? holdUpdate;

  http.Response json(http.Request request, Object body, [int status = 200]) =>
      http.Response(
        jsonEncode(body),
        status,
        request: request,
        headers: {'content-type': 'application/json'},
      );

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/save-expense')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final key = body['idempotencyKey'] as String;
          requests.add('save:$key');
          if (failOnce.remove('save:$key')) {
            return json(request, {'message': 'unavailable'}, 503);
          }
          final row = server.putIfAbsent('canonical-$key', () {
            return {
              'id': 'canonical-$key',
              'user_id': 'owner',
              'type': 'expense',
              'amount_cents': 900,
              'currency': 'INR',
              'category': 'food',
              'date': '2026-11-22',
              'created_at': body['clientCreatedAt'],
              'idempotency_key': key,
            };
          });
          if (lostReplies.remove('save:$key')) {
            throw http.ClientException('Connection closed before full header');
          }
          return json(request, {'success': true, 'data': row});
        }
        if (request.method == 'GET' && path.endsWith('/expenses')) {
          // Which entry the server holds for a save key, in either of the
          // two columns that hold it. One question, logged once.
          final query = request.url.queryParameters;
          final column = query.containsKey('idempotency_key')
              ? 'idempotency_key'
              : 'import_request_key';
          final key = query[column]!.replaceFirst('eq.', '');
          if (column == 'idempotency_key') requests.add('stored?:$key');
          if (failOnce.contains('stored?:$key')) {
            if (column != 'idempotency_key') failOnce.remove('stored?:$key');
            return json(request, {'message': 'unavailable'}, 500);
          }
          return json(request, [
            for (final row in server.values)
              if (row[column] == key && row['user_id'] == 'owner')
                {'id': row['id']},
          ]);
        }
        if (path.endsWith('/update-expense')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final updates = Map<String, dynamic>.from(body['updates'] as Map);
          final tag =
              'update:${body['expenseId']}:'
              '${updates['category'] ?? updates.values.single}';
          requests.add(tag);
          if (failOnce.remove(tag)) {
            return json(request, {'message': 'unavailable'}, 503);
          }
          if (!server.containsKey(body['expenseId'])) {
            return json(request, {'code': 'VALIDATION_ERROR'}, 400);
          }
          final held = holdUpdate;
          if (held != null) await held.future;
          final row = server[body['expenseId']]!..addAll(updates);
          return json(request, {'success': true, 'data': row});
        }
        if (path.endsWith('/update-transactions-batch')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final ids = List<String>.from(body['transactionIds'] as List);
          final updates = Map<String, dynamic>.from(body['updates'] as Map);
          final tag = 'batch:${ids.join(',')}:${updates.values.single}';
          requests.add(tag);
          if (failOnce.remove(tag)) {
            return json(request, {'message': 'unavailable'}, 503);
          }
          return json(request, {
            'success': true,
            'data': [for (final id in ids) server[id]!..addAll(updates)],
          });
        }
        if (path.endsWith('/delete-expense')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final tag = 'delete:${body['expenseIds']}';
          requests.add(tag);
          if (failOnce.remove(tag)) {
            return json(request, {'message': 'unavailable'}, 503);
          }
          server.remove(body['expenseIds']);
          return json(request, {'success': true});
        }
        if (path.endsWith('/delete-recurring-template')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          requests.add('delete-series:${body['recurringId']}');
          server.remove(body['recurringId']);
          return json(request, {'success': true});
        }
        if (path.endsWith('/manage-user-categories')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final tag = 'rule:${body['toCategory']}';
          requests.add(tag);
          if (failOnce.remove(tag)) {
            return json(request, {'message': 'unavailable'}, 503);
          }
          if (body['action'] == 'save_rule') {
            rules['${body['fromCategory']}'] = body;
          }
          return json(request, {'success': true});
        }
        return json(request, {'message': 'unexpected'}, 404);
      }),
    );
  });

  late MonekoDatabase db;
  late SyncCoordinator coordinator;
  late ProviderContainer container;
  late DateTime now;

  Future<void> start({Duration? editTimeout}) async {
    server.clear();
    rules.clear();
    failOnce.clear();
    lostReplies.clear();
    requests.clear();
    holdUpdate = null;
    db = MonekoDatabase.inMemory();
    container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((_) async => db),
        authProvider.overrideWith(_Auth.new),
        if (editTimeout != null)
          manualTransactionRequestTimeoutProvider.overrideWithValue(
            editTimeout,
          ),
      ],
    );
    addTearDown(() async {
      if (holdUpdate?.isCompleted == false) holdUpdate!.complete();
      container.dispose();
      await db.close();
    });
    final live = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    now = DateTime.now().toUtc();
    coordinator = SyncCoordinator(
      database: db,
      dispatchMutation: live.dispatchMutation,
      onMutationCancelled: live.onMutationCancelled,
      now: () => now,
    );
  }

  Future<ExpenseEntry> confirmed(String id) async {
    final entry = ExpenseEntry(
      id: id,
      userId: 'owner',
      amountCents: 14600,
      currency: 'INR',
      category: 'food',
      date: DateTime(2026, 11, 21),
      createdAt: DateTime.utc(2026, 11, 21, 8),
      type: 'expense',
    );
    server[id] = {...entry.toJson(), 'id': id, 'user_id': 'owner'};
    await db.upsertTransactions([entry]);
    return entry;
  }

  Future<ExpenseEntry> local(String id) async =>
      (await db.getRecentTransactions(
        userId: 'owner',
        householdId: null,
      )).singleWhere((row) => row.id == id);

  Future<void> edit(String id, String key, String category) async {
    final current = await local(id);
    await db.writeOptimisticTransactionUpdate(
      originalEntry: current,
      updatedEntry: current.copyWith(category: category),
      clientMutationId: key,
      payload: {
        'userId': 'owner',
        'expenseId': id,
        'updates': {'category': category},
      },
    );
  }

  Future<void> afterBackoff() async {
    for (final row in await db.getOutboxMutations()) {
      final after = row.retryAfter;
      if (after != null && !after.isBefore(now)) {
        now = after.add(const Duration(seconds: 1));
      }
    }
    await coordinator.drainOutbox();
  }

  test('a newer edit waits for a retried older edit to the same row', () async {
    await start();
    await confirmed('canon-1');
    await edit('canon-1', 'edit-1', 'groceries');
    await edit('canon-1', 'edit-2', 'dining');
    failOnce.add('update:canon-1:groceries');

    await coordinator.drainOutbox();
    expect(requests, ['update:canon-1:groceries']);
    expect(
      (await db.getSchedulableOutboxMutations()).map(
        (row) => row.clientMutationId,
      ),
      ['edit-1'],
      reason: 'the blocked edit must not drive the retry timer',
    );
    expect((await local('canon-1')).category, 'dining');

    await afterBackoff();
    expect(requests, [
      'update:canon-1:groceries',
      'update:canon-1:groceries',
      'update:canon-1:dining',
    ]);
    expect(server['canon-1']!['category'], 'dining');
    await db.upsertTransactions([ExpenseEntry.fromJson(server['canon-1']!)]);
    expect((await local('canon-1')).category, 'dining');
    expect((await db.getOutboxMutations()).map((row) => row.status).toSet(), {
      localMutationStatusSynced,
    });
  });

  test('edits stamped in the same millisecond go out in the order they were '
      'made and never block each other', () async {
    await start();
    await confirmed('canon-1');
    // As text, "…00.123Z" sorts after "…00.123456Z" although it is older.
    final stamp = DateTime.utc(2026, 12, 10, 9, 0, 0, 123);
    for (final (key, category, at) in [
      ('edit-1', 'groceries', stamp),
      ('edit-2', 'dining', stamp.add(const Duration(microseconds: 456))),
    ]) {
      await db.enqueueMutation(
        clientMutationId: key,
        entityType: 'transaction',
        entityId: 'canon-1',
        operation: 'update_transaction',
        payload: {
          'userId': 'owner',
          'expenseId': 'canon-1',
          'updates': {'category': category},
        },
        createdAt: at,
      );
    }
    await coordinator.drainOutbox();
    expect(requests, ['update:canon-1:groceries', 'update:canon-1:dining']);
    expect(server['canon-1']!['category'], 'dining');
  });

  test('a newer category rule waits for a retried older rule', () async {
    await start();
    for (final (key, to) in [('rule-1', 'groceries'), ('rule-2', 'dining')]) {
      await db.saveCategoryRemapPreference(
        userId: 'owner',
        fromCategory: 'food',
        toCategory: to,
        transactionType: 'expense',
        clientMutationId: key,
      );
    }
    failOnce.add('rule:groceries');
    await coordinator.drainOutbox();
    expect(requests, ['rule:groceries']);
    await afterBackoff();
    expect(requests, ['rule:groceries', 'rule:groceries', 'rule:dining']);
    expect(rules['food']!['toCategory'], 'dining');
    expect(
      await db.resolveCategoryRemap(
        userId: 'owner',
        category: 'food',
        transactionType: 'expense',
      ),
      'dining',
    );
  });

  test('a delete waits for an older failing edit to the same row', () async {
    await start();
    await confirmed('canon-1');
    await edit('canon-1', 'edit-1', 'groceries');
    await db.writeOptimisticTransactionDelete(
      entries: [await local('canon-1')],
      actingUserId: 'owner',
      clientMutationId: 'delete-1',
      payload: {'userId': 'owner', 'expenseIds': 'canon-1'},
    );
    failOnce.add('update:canon-1:groceries');
    await coordinator.drainOutbox();
    expect(requests, ['update:canon-1:groceries']);
    await afterBackoff();
    expect(requests, [
      'update:canon-1:groceries',
      'update:canon-1:groceries',
      'delete:canon-1',
    ]);
    expect(server.containsKey('canon-1'), isFalse);
  });

  test('an older multi-row update gates a newer edit to one of its rows, '
      'while unrelated rows and new saves keep syncing', () async {
    await start();
    final a = await confirmed('canon-a');
    final b = await confirmed('canon-b');
    await confirmed('canon-c');
    await db.writeOptimisticTransactionBatchUpdate(
      originalEntries: [a, b],
      updatedEntries: [
        a.copyWith(category: 'groceries'),
        b.copyWith(category: 'groceries'),
      ],
      clientMutationId: 'batch-1',
      payload: {
        'userId': 'owner',
        'transactionIds': ['canon-a', 'canon-b'],
        'updates': {'category': 'groceries'},
      },
    );
    await edit('canon-b', 'edit-b', 'dining');
    await edit('canon-c', 'edit-c', 'travel');
    final draft = ExpenseEntry(
      id: 'optimistic-new',
      userId: 'owner',
      amountCents: 900,
      currency: 'INR',
      date: DateTime(2026, 11, 22),
      createdAt: DateTime.utc(2026, 11, 22, 9),
      type: 'expense',
    );
    await db.writeOptimisticTransaction(
      entry: draft,
      clientMutationId: 'new',
      operation: 'create',
      payload: {
        'functionName': 'save-expense',
        'transaction': draft.toJson(),
        'requestBody': {
          'userId': 'owner',
          'idempotencyKey': 'new',
          'amount': 9,
          'currency': 'INR',
          'date': '2026-11-22',
          'clientCreatedAt': draft.createdAt.toIso8601String(),
        },
      },
    );
    failOnce.add('batch:canon-a,canon-b:groceries');

    await coordinator.drainOutbox();
    expect(requests, [
      'batch:canon-a,canon-b:groceries',
      'update:canon-c:travel',
      'save:new',
    ]);
    await afterBackoff();
    expect(requests.skip(3), [
      'batch:canon-a,canon-b:groceries',
      'update:canon-b:dining',
    ]);
    expect(server['canon-a']!['category'], 'groceries');
    expect(server['canon-b']!['category'], 'dining');
    expect(server['canon-c']!['category'], 'travel');
  });

  test('a stalled edit reply times out without holding later work, and its '
      'late reply changes nothing', () async {
    await start(editTimeout: const Duration(milliseconds: 100));
    await confirmed('canon-1');
    await confirmed('canon-2');
    await edit('canon-1', 'edit-1', 'groceries');
    await edit('canon-2', 'edit-2', 'travel');
    final held = holdUpdate = Completer<void>();

    await coordinator.drainOutbox();
    final stalled = (await db.getOutboxMutations()).singleWhere(
      (row) => row.clientMutationId == 'edit-1',
    );
    expect(stalled.status, localMutationStatusFailed);
    expect(stalled.lastError, contains('TimeoutException'));
    // The serialized outbox moved on instead of waiting for the reply.
    expect(requests, ['update:canon-1:groceries', 'update:canon-2:travel']);

    holdUpdate = null;
    held.complete();
    await pumpEventQueue();
    expect(
      (await db.getOutboxMutations())
          .singleWhere((row) => row.clientMutationId == 'edit-1')
          .status,
      localMutationStatusFailed,
      reason: 'a late reply is not an acknowledgement of the queued row',
    );

    await afterBackoff();
    expect(server['canon-1']!['category'], 'groceries');
    expect((await db.getOutboxMutations()).map((row) => row.status).toSet(), {
      localMutationStatusSynced,
    });
    expect((await local('canon-1')).category, 'groceries');
  });

  // An entry keeps its local ID on a screen opened before its save was
  // stored. A delete from that screen afterwards names the local ID.
  group('a delete of an entry under its local ID, after it was stored', () {
    const localId = 'optimistic_1';
    const storedId = '00000000-0000-4000-8000-0000000000c1';
    final shown = ExpenseEntry(
      id: localId,
      userId: 'owner',
      amountCents: 900,
      currency: 'INR',
      category: 'food',
      date: DateTime(2026, 11, 22),
      createdAt: DateTime.utc(2026, 11, 22, 8),
      type: 'expense',
    );

    /// Saved on this device and stored as [storedId].
    Future<void> saveAndStore() async {
      await db.writeOptimisticTransaction(
        entry: shown,
        clientMutationId: 'create-1',
        operation: 'create',
        payload: const {
          'requestBody': {'userId': 'owner', 'idempotencyKey': 'create-1'},
        },
      );
      final stored = shown.copyWith(id: storedId);
      server[storedId] = {...stored.toJson(), 'id': storedId};
      await db.replaceOptimisticTransaction(
        optimisticId: localId,
        savedEntry: stored,
        clientMutationId: 'create-1',
      );
    }

    Future<List<String>> shownIds() async => [
      for (final row in await db.getRecentTransactions(
        userId: 'owner',
        householdId: null,
      ))
        row.id,
    ];

    Future<Map<String, String>> statuses() async => {
      for (final row in await db.getOutboxMutations())
        row.operation: row.status,
    };

    test('from the screen: the stored entry is deleted', () async {
      await start();
      await saveAndStore();

      final deleted = await container
          .read(transactionEditProvider.notifier)
          .deleteExpensesOptimistically([shown]);

      expect(deleted, isTrue);
      expect(requests, ['delete:$storedId']);
      expect(server, isEmpty);
      expect(await shownIds(), isEmpty);
      expect(await statuses(), {
        'create': localMutationStatusSynced,
        'delete_transaction': localMutationStatusSynced,
      });
    });

    test('from the screen, offline: the entry leaves at once and the stored '
        'entry is deleted when the delete is sent', () async {
      await start();
      await saveAndStore();
      failOnce.add('delete:$storedId');

      final deleted = await container
          .read(transactionEditProvider.notifier)
          .deleteExpensesOptimistically([shown]);

      expect(deleted, isTrue);
      expect(await shownIds(), isEmpty);
      expect(server.keys, [storedId]);

      await afterBackoff();

      expect(requests, ['delete:$storedId', 'delete:$storedId']);
      expect(server, isEmpty);
      expect(await shownIds(), isEmpty);
      expect(
        (await statuses())['delete_transaction'],
        localMutationStatusSynced,
      );
    });

    test('already waiting under the local ID: it is sent under the stored ID '
        'and the stored entry leaves this device', () async {
      await start();
      await saveAndStore();
      // As an older version queued it.
      await db.writeOptimisticTransactionDelete(
        entries: [shown],
        actingUserId: 'owner',
        clientMutationId: 'delete-1',
        payload: {'userId': 'owner', 'expenseIds': localId},
      );

      await coordinator.drainOutbox();

      expect(requests, ['delete:$storedId']);
      expect(server, isEmpty);
      expect(await shownIds(), isEmpty);
      expect(await statuses(), {
        'create': localMutationStatusSynced,
        'delete_transaction': localMutationStatusSynced,
      });
      expect(await db.getActiveTransactionTombstoneIds(userId: 'owner'), {
        storedId,
      });
    });

    test('a recurring series already waiting under its local ID is deleted '
        'on the server, not only on this device', () async {
      await start();
      const localSeries = 'optimistic-recurring-1';
      const storedSeries = '00000000-0000-4000-8000-0000000000d1';
      final series = shown.copyWith(id: localSeries, isRecurring: true);
      await db.writeOptimisticTransaction(
        entry: series,
        clientMutationId: 'create-series',
        operation: 'create',
        payload: const {
          'requestBody': {'userId': 'owner', 'idempotencyKey': 'create-series'},
        },
      );
      final stored = series.copyWith(id: storedSeries);
      server[storedSeries] = {...stored.toJson(), 'id': storedSeries};
      await db.replaceOptimisticTransaction(
        optimisticId: localSeries,
        savedEntry: stored,
        clientMutationId: 'create-series',
      );
      // Deleted from a screen that still held the local ID, while offline.
      await db.writeOptimisticTransactionDelete(
        entries: [series],
        actingUserId: 'owner',
        clientMutationId: 'delete-series',
        operation: 'delete_recurring_template',
        payload: {'userId': 'owner', 'recurringId': localSeries},
      );

      await coordinator.drainOutbox();

      expect(requests, ['delete-series:$storedSeries']);
      expect(server, isEmpty);
      expect(
        (await statuses())['delete_recurring_template'],
        localMutationStatusSynced,
      );
      expect(await db.getActiveTransactionTombstoneIds(userId: 'owner'), {
        storedSeries,
      });
    });
  });

  group('a new entry deleted before its save was confirmed', () {
    final shown = ExpenseEntry(
      id: 'optimistic_2',
      userId: 'owner',
      amountCents: 900,
      currency: 'INR',
      category: 'food',
      date: DateTime(2026, 11, 22),
      createdAt: DateTime.utc(2026, 11, 22, 8),
      type: 'expense',
    );

    Future<void> save() => db.writeOptimisticTransaction(
      entry: shown,
      clientMutationId: 'create-2',
      operation: 'create',
      payload: const {
        'functionName': 'save-expense',
        'requestBody': {
          'userId': 'owner',
          'idempotencyKey': 'create-2',
          'clientCreatedAt': '2026-11-22T08:00:00.000Z',
        },
      },
    );

    /// Deleted on its screen; then the queue has sent what that left in it.
    Future<bool> delete() async {
      final deleted = await container
          .read(transactionEditProvider.notifier)
          .deleteExpensesOptimistically([shown]);
      await container.read(mobileOutboxDrainerProvider).drain();
      return deleted;
    }

    Future<void> signIn(String userId) =>
        Supabase.instance.client.auth.recoverSession(
          jsonEncode({
            'access_token': 'fixture',
            'refresh_token': 'fixture',
            'token_type': 'bearer',
            'expires_in': 3600,
            'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
            'user': {
              'id': userId,
              'aud': 'authenticated',
              'app_metadata': <String, dynamic>{},
              'user_metadata': <String, dynamic>{},
              'created_at': '2026-10-01T00:00:00Z',
            },
          }),
        );
    setUp(() => signIn('owner'));
    tearDownAll(() => Supabase.instance.client.auth.signOut());

    Future<List<ExpenseEntry>> onPhone() =>
        db.getRecentTransactions(userId: 'owner', householdId: null);

    /// The server's row of this save, with its key in [column].
    Map<String, dynamic> storedBy(String column) => {
      'user_id': 'owner',
      'type': 'expense',
      'amount_cents': 900,
      'currency': 'INR',
      'category': 'food',
      'date': '2026-11-22',
      column: 'create-2',
    };

    Future<Map<String, String>> statuses() async => {
      for (final row in await db.getOutboxMutations())
        row.operation: row.status,
    };

    test('stored by the server, reply lost: the stored entry is deleted too, '
        'and the save is not sent again', () async {
      await start();
      await save();
      lostReplies.add('save:create-2');
      await coordinator.drainOutbox();
      expect(server.keys, ['canonical-create-2']);
      expect((await statuses())['create'], localMutationStatusFailed);

      expect(await delete(), isTrue);

      expect(requests, [
        'save:create-2',
        'stored?:create-2',
        'delete:canonical-create-2',
      ]);
      expect(server, isEmpty);
      expect(await onPhone(), isEmpty);
      expect(await statuses(), {
        'create': localMutationStatusCancelled,
        localUnconfirmedSaveDeleteOperation: localMutationStatusSynced,
      });
    });

    test('sent from its screen, reply lost before the queue ever sent it: '
        'the stored entry is deleted too', () async {
      await start();
      await save();
      // The screen that made the entry sent it; the queue has not yet.
      server['stored-1'] = {'id': 'stored-1', ...storedBy('idempotency_key')};
      expect((await db.getOutboxMutations()).single.attemptCount, 0);

      expect(await delete(), isTrue);

      expect(requests, ['stored?:create-2', 'delete:stored-1']);
      expect(server, isEmpty);
      expect(await onPhone(), isEmpty);
    });

    test('stored by the endpoint for several entries, which names the save '
        'in its other key column: deleted too', () async {
      await start();
      await save();
      server['stored-1'] = {
        'id': 'stored-1',
        ...storedBy('import_request_key'),
      };

      expect(await delete(), isTrue);

      expect(requests, ['stored?:create-2', 'delete:stored-1']);
      expect(server, isEmpty);
    });

    test('another entry of the same person is never touched', () async {
      await start();
      await confirmed('canon-1');
      await save();
      server['canon-1']!['idempotency_key'] = 'create-1';
      server['other-person'] = {
        'id': 'other-person',
        ...storedBy('idempotency_key'),
        'user_id': 'someone-else',
      };

      expect(await delete(), isTrue);

      expect(requests, ['stored?:create-2']);
      expect(server.keys, ['canon-1', 'other-person']);
    });

    test('sent, but never stored by the server: the server is asked, and '
        'nothing else is sent', () async {
      await start();
      await save();
      failOnce.add('save:create-2');
      await coordinator.drainOutbox();
      expect(server, isEmpty);

      expect(await delete(), isTrue);

      expect(requests, ['save:create-2', 'stored?:create-2']);
      expect(server, isEmpty);
      expect(await onPhone(), isEmpty);
      expect(await statuses(), {
        'create': localMutationStatusCancelled,
        localUnconfirmedSaveDeleteOperation: localMutationStatusSynced,
      });
    });

    test('while the server cannot be asked the delete waits, and a copy this '
        'device fetched meanwhile leaves with it', () async {
      await start();
      await save();
      lostReplies.add('save:create-2');
      await coordinator.drainOutbox();
      failOnce.add('stored?:create-2');

      expect(await delete(), isTrue);
      expect(
        (await statuses())[localUnconfirmedSaveDeleteOperation],
        localMutationStatusFailed,
      );
      // The next sync brings the stored entry to this device.
      await db.upsertTransactions([shown.copyWith(id: 'canonical-create-2')]);
      expect(await onPhone(), hasLength(1));

      await afterBackoff();

      expect(requests, [
        'save:create-2',
        'stored?:create-2',
        'stored?:create-2',
        'delete:canonical-create-2',
      ]);
      expect(server, isEmpty);
      expect(await onPhone(), isEmpty);
    });

    test('without the session of the person who made the entry the server '
        'is not asked, and the delete waits for it', () async {
      await start();
      await save();
      lostReplies.add('save:create-2');
      await coordinator.drainOutbox();
      await signIn('someone-else');

      expect(await delete(), isTrue);

      expect(requests, ['save:create-2']);
      expect(
        (await statuses())[localUnconfirmedSaveDeleteOperation],
        localMutationStatusFailed,
      );

      await signIn('owner');
      await afterBackoff();

      expect(requests, [
        'save:create-2',
        'stored?:create-2',
        'delete:canonical-create-2',
      ]);
      expect(server, isEmpty);
    });

    test('never sent: the server is asked once, and nothing else is '
        'sent', () async {
      await start();
      await save();

      expect(await delete(), isTrue);

      expect(requests, ['stored?:create-2']);
      expect(await onPhone(), isEmpty);
      expect(await statuses(), {
        'create': localMutationStatusCancelled,
        localUnconfirmedSaveDeleteOperation: localMutationStatusSynced,
      });
    });

    test('changed before that: the waiting change goes with it', () async {
      await start();
      await save();
      await edit('optimistic_2', 'edit-2', 'travel');
      final notices = <Object?>[];
      container.listen(
        appMutationErrorProvider,
        (_, notice) => notices.add(notice),
      );

      expect(await delete(), isTrue);
      await afterBackoff();

      expect(requests, ['stored?:create-2']);
      expect(notices, isEmpty);
      expect(await onPhone(), isEmpty);
      expect(await statuses(), {
        'create': localMutationStatusCancelled,
        'update_transaction': localMutationStatusCancelled,
        localUnconfirmedSaveDeleteOperation: localMutationStatusSynced,
      });
    });

    test('refused by the server and held for review: cancelled on the phone '
        'alone, as before', () async {
      await start();
      await save();
      final create = (await db.getOutboxMutations()).single;
      await db.markMutationNeedsReviewIfPayloadMatches(
        clientMutationId: create.clientMutationId,
        expectedPayloadJson: create.payloadJson,
        error: 'UNAUTHORIZED',
      );

      expect(await delete(), isTrue);

      expect(requests, isEmpty);
      expect(await onPhone(), isEmpty);
      expect(await statuses(), {'create': localMutationStatusCancelled});
    });
  });

  // The bank review saves an edit of a stored entry straight to the server.
  group('a bank review edit', () {
    Future<ExpenseEntry> save(ExpenseEntry entry, String category) async =>
        savePersistedExpenseFromImportRow(
          expense: entry,
          row: buildImportParsedRowFromExpense(
            expense: entry,
            index: 0,
          ).copyWith(category: category),
          database: db,
          queue: container.read(transactionEditProvider.notifier),
        );

    test('of an entry whose earlier change still waits is sent after it, '
        'not ahead of it', () async {
      await start();
      final entry = await confirmed('expense-1');
      // A change made elsewhere in the app that the server could not take.
      await edit('expense-1', 'edit-1', 'transport');
      failOnce.add('update:expense-1:transport');
      await coordinator.drainOutbox();

      final saved = await save(entry, 'groceries');
      expect(saved.category, 'groceries');
      await afterBackoff();

      expect(requests, [
        'update:expense-1:transport',
        'update:expense-1:transport',
        'update:expense-1:groceries',
      ]);
      expect(server['expense-1']!['category'], 'groceries');
      expect((await local('expense-1')).category, 'groceries');
      expect(
        (await db.getOutboxMutations()).map((mutation) => mutation.status),
        everyElement(localMutationStatusSynced),
      );
    });

    test('of an entry with nothing waiting is sent at once and answered by '
        'the server', () async {
      await start();
      final entry = await confirmed('expense-1');

      final saved = await save(entry, 'groceries');

      expect(requests, ['update:expense-1:groceries']);
      expect(saved.category, 'groceries');
      expect(server['expense-1']!['category'], 'groceries');
      expect(await db.getOutboxMutations(), isEmpty);
    });
  });
}
