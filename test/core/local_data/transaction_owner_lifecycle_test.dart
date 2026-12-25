import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/user_financial_cache_cleanup.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/household_settlement_outbox_dispatcher.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:supabase_flutter/supabase_flutter.dart';

const _owner = 'owner-a';
const _createKey = 'mobile:optimistic_legacy';
const _editKey = 'mobile:update:canonical-confirmed';
const _legacyOutbox = {
  _createKey,
  _editKey,
  'pocket-month-1',
  'remap-1',
  'ai-capture-1',
};

String _startUid = _owner;

class _Auth extends Auth {
  @override
  AppUser build() => AppUser(uid: _startUid, email: '$_startUid@example.com');
  void become(String uid) => state = AppUser(uid: uid, email: '$uid@x.test');
}

class _SupportPath extends PathProviderPlatform {
  _SupportPath(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
}

/// Queues a manual expense the way the unified sheet does.
Future<void> _queueCreate(
  MonekoDatabase db,
  String owner,
  String key,
  int amount,
) async {
  final entry = ExpenseEntry(
    id: 'optimistic-$key',
    userId: owner,
    amountCents: amount * 100,
    currency: 'INR',
    date: DateTime(2026, 11, 23),
    createdAt: DateTime.utc(2026, 11, 23, 9),
    type: 'expense',
    category: 'food',
  );
  await db.writeOptimisticTransaction(
    entry: entry,
    clientMutationId: key,
    operation: 'create',
    payload: {
      'clientMutationId': key,
      'idempotencyKey': key,
      'transaction': entry.toJson(),
      'functionName': 'save-expense',
      'requestBody': {
        'clientMutationId': key,
        'idempotencyKey': key,
        'userId': owner,
        'amount': amount,
        'currency': 'INR',
        'date': '2026-11-23',
        'clientCreatedAt': entry.createdAt.toIso8601String(),
      },
    },
  );
}

/// Queues a payment that was sent, but whose reply never came.
Future<void> _queueSettlement(
  MonekoDatabase db,
  String owner,
  String key, {
  required String space,
  required String mode,
  int amountCents = 4000,
}) async {
  await db.enqueueHouseholdSettlementMutation(
    userId: owner,
    householdId: space,
    memberUserId: 'member-c',
    mode: mode,
    amountCents: amountCents,
    currency: 'EUR',
    note: null,
    expectedSnapshotToken: 'v1:${'a' * 64}',
    clientMutationId: key,
  );
  await db.markMutationFailed(
    clientMutationId: key,
    error: 'TimeoutException',
    retryAfter: DateTime.now().toUtc(),
  );
}

/// The same record as an earlier build stored it: it names nobody.
void _dropSettlementOwner(String path, {bool dropMarker = false}) {
  final raw = sqlite.sqlite3.open(path);
  raw.execute(
    "UPDATE local_mutation_outbox "
    "SET payload_json = json_remove(payload_json, '\$.userId') "
    "WHERE entity_type = 'household_settlement'",
  );
  if (dropMarker) raw.execute('DROP TABLE local_transaction_session_owner');
  raw.dispose();
}

/// Writes the same fixture as 5.1.0+280 code would, then removes the three
/// tables that only the durability patch creates. Set MONEKO_LEGACY_510_DB to
/// a file produced by the genuine 5.1.0 build to replay that file instead.
Future<void> _seedLegacyDatabase(String path, {String? foreignOwner}) async {
  final genuine = Platform.environment['MONEKO_LEGACY_510_DB'];
  if (genuine != null && foreignOwner == null) {
    await File(genuine).copy(path);
    return;
  }
  final raw = sqlite.sqlite3.open(path);
  final db = MonekoDatabase.fromExistingDatabaseForTesting(raw);
  if (foreignOwner != null) {
    await _queueCreate(db, foreignOwner, 'foreign-create', 90);
  }
  final cached = ExpenseEntry(
    id: 'canonical-cached',
    userId: _owner,
    amountCents: 5000,
    currency: 'INR',
    date: DateTime(2026, 11, 20),
    createdAt: DateTime.utc(2026, 11, 20, 8),
    type: 'expense',
    category: 'food',
  );
  final confirmed = ExpenseEntry(
    id: 'canonical-confirmed',
    userId: _owner,
    amountCents: 14600,
    currency: 'INR',
    date: DateTime(2026, 11, 21),
    createdAt: DateTime.utc(2026, 11, 21, 8),
    type: 'expense',
    category: 'food',
  );
  await db.upsertTransactions([cached, confirmed]);
  await db.upsertJsonCache(
    namespace: 'dashboard_snapshot',
    cacheKey: '$_owner:personal:2026-11',
    payload: {'spendingCents': 19600},
  );
  final pending = ExpenseEntry(
    id: 'optimistic_legacy',
    userId: _owner,
    amountCents: 20000,
    currency: 'INR',
    date: DateTime(2026, 11, 22),
    createdAt: DateTime.utc(2026, 11, 22, 9),
    type: 'expense',
    category: 'food',
  );
  const metadata = {
    'clientRecordId': 'optimistic_legacy',
    'clientMutationId': _createKey,
    'idempotencyKey': _createKey,
  };
  await db.writeOptimisticTransaction(
    entry: pending,
    clientMutationId: _createKey,
    operation: 'create',
    payload: {
      ...metadata,
      'transaction': pending.toJson(),
      'functionName': 'save-expense',
      'requestBody': {
        ...metadata,
        'userId': _owner,
        'amount': 200,
        'category': 'food',
        'categoryAlreadyResolved': true,
        'currency': 'INR',
        'date': DateTime(2026, 11, 22).toIso8601String(),
        'clientCreatedAt': pending.createdAt.toUtc().toIso8601String(),
        'description': null,
        'merchant': null,
        'accountId': null,
      },
    },
  );
  await db.writeOptimisticTransactionUpdate(
    originalEntry: confirmed,
    updatedEntry: confirmed.copyWith(amountCents: 17500),
    clientMutationId: _editKey,
    payload: {
      'clientRecordId': 'canonical-confirmed',
      'clientMutationId': _editKey,
      'idempotencyKey': _editKey,
      'userId': _owner,
      'expenseId': 'canonical-confirmed',
      'updates': {'amount_cents': 17500},
    },
  );
  await db.enqueueMutation(
    clientMutationId: 'pocket-month-1',
    entityType: 'pockets_month',
    entityId: '$_owner:INR:2026-11',
    operation: 'save_pockets_month',
    payload: {'userId': _owner, 'currency': 'INR', 'month': '2026-11-01'},
  );
  await db.saveCategoryRemapPreference(
    userId: _owner,
    fromCategory: 'food',
    toCategory: 'groceries',
    transactionType: 'expense',
    clientMutationId: 'remap-1',
  );
  await db.enqueueAiInput(
    clientMutationId: 'ai-capture-1',
    entityId: 'ai-capture-1',
    payload: {'userId': _owner, 'text': 'coffee 90'},
  );
  for (final table in const [
    'local_transaction_logout_journal',
    'local_transaction_session_owner',
    'local_transaction_receipt_notices',
  ]) {
    raw.execute('DROP TABLE IF EXISTS $table');
  }
  await db.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final requests = <String>[];
  final ledger = <String, Map<String, dynamic>>{};
  // When set, the server commits the save, signals, then holds its reply.
  Completer<void>? saveCommitted;
  Completer<void>? releaseReply;
  // Keys whose first save commits but answers HTTP 200 without the row.
  final incompleteReplies = <String>{};

  http.Response reply(Object body) => http.Response(
    jsonEncode(body),
    200,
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
          if (key.startsWith('reject')) {
            final held = releaseReply;
            if (held != null && saveCommitted?.isCompleted == false) {
              saveCommitted!.complete();
              await held.future;
            }
            return http.Response(
              jsonEncode({'success': false, 'code': 'VALIDATION_ERROR'}),
              400,
              headers: {'content-type': 'application/json'},
            );
          }
          final row = ledger.putIfAbsent(
            key,
            () => {
              'id': key == _createKey ? 'canonical-legacy' : 'canonical-$key',
              'user_id': body['userId'],
              'type': 'expense',
              'amount_cents': (body['amount'] as num) * 100,
              'currency': 'INR',
              'category': 'food',
              'date': body['date'],
              'created_at': body['clientCreatedAt'],
            },
          );
          final held = releaseReply;
          if (held != null && saveCommitted?.isCompleted == false) {
            saveCommitted!.complete();
            await held.future;
          }
          if (incompleteReplies.remove(key)) return reply({'success': true});
          return reply({'success': true, 'data': row});
        }
        if (path.endsWith('/update-expense')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          requests.add('update:${body['expenseId']}');
          final row = ledger.values.firstWhere(
            (row) => row['id'] == body['expenseId'],
          );
          row.addAll(Map<String, dynamic>.from(body['updates'] as Map));
          return reply({'success': true, 'data': row});
        }
        if (path.endsWith('/update-transactions-batch')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final ids = List<String>.from(body['transactionIds'] as List);
          requests.add('batch:${ids.join(',')}');
          final rows = [
            for (final id in ids)
              ledger.values.firstWhere((row) => row['id'] == id)
                ..addAll(Map<String, dynamic>.from(body['updates'] as Map)),
          ];
          return reply({'success': true, 'data': rows});
        }
        if (path.endsWith('/delete-expense')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final ids = body['expenseIds'].toString().split(',');
          requests.add('delete:${ids.join(',')}');
          ledger.removeWhere((_, row) => ids.contains(row['id']));
          return reply({'success': true});
        }
        if (path.endsWith('/households_settle_amount_and_notify_v2')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final key = body['p_client_mutation_id'] as String;
          requests.add('settle:$key');
          final amount = body['p_amount_cents'] as int;
          // Recorded before the reply was lost: the stored answer.
          return reply({
            'status': 'applied',
            'replayed': true,
            'client_mutation_id': key,
            'settlement_event_id': 'event-$key',
            'requested_amount_cents': amount,
            'applied_amount_cents': amount,
            'pair_balance_before_cents': 10000,
            'pair_balance_after_cents': 10000 - amount,
            'current_net_cents': 10000 - amount,
            'cleared_pair_balance': amount == 10000,
            'result_snapshot_token': 'v1:${'b' * 64}',
          });
        }
        requests.add('other:$path');
        return http.Response('{"message":"held"}', 503);
      }),
    );
  });

  Future<
    ({
      ProviderContainer container,
      MonekoDatabase db,
      _Auth auth,
      Directory directory,
    })
  >
  launch(Directory directory, {required String startUid}) async {
    _startUid = startUid;
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
    );
    final db = await container.read(localDatabaseProvider.future);
    return (
      container: container,
      db: db,
      auth: container.read(authProvider.notifier) as _Auth,
      directory: directory,
    );
  }

  Future<Directory> legacyInstall({String? foreignOwner}) async {
    final directory = await Directory.systemTemp.createTemp('legacy-upgrade-');
    PathProviderPlatform.instance = _SupportPath(directory.path);
    await _seedLegacyDatabase(
      '${directory.path}/moneko_local.sqlite',
      foreignOwner: foreignOwner,
    );
    return directory;
  }

  List<String> ledgerRequests() =>
      requests.where((r) => !r.startsWith('other:')).toList();

  Future<Map<String, int>> rowsOf(MonekoDatabase db, String owner) async => {
    for (final row in await db.getRecentTransactions(
      userId: owner,
      householdId: null,
    ))
      row.id: row.amountCents,
  };

  Future<void> expectOwnerStateIntact(MonekoDatabase db) async {
    final outbox = await db.getOutboxMutations();
    expect(
      outbox.map((row) => row.clientMutationId).toSet(),
      _legacyOutbox,
      reason: 'every pending operation keeps its original key',
    );
    expect({
      for (final row in outbox) row.clientMutationId: row.status,
    }, containsPair('ai-capture-1', 'awaiting_ai'));
    final rows = await db.getRecentTransactions(
      userId: _owner,
      householdId: null,
    );
    expect(
      {for (final row in rows) row.id: row.amountCents},
      {
        'optimistic_legacy': 20000,
        'canonical-confirmed': 17500,
        'canonical-cached': 5000,
      },
    );
    expect(
      await db.getJsonCache(
        namespace: 'dashboard_snapshot',
        cacheKey: '$_owner:personal:2026-11',
      ),
      isNotNull,
      reason: 'trustworthy cached data stays available offline',
    );
    expect(
      await db.resolveCategoryRemap(
        userId: _owner,
        category: 'food',
        transactionType: 'expense',
      ),
      'groceries',
    );
  }

  setUp(() {
    requests.clear();
    saveCommitted = null;
    releaseReply = null;
    ledger
      ..clear()
      ..['canonical-confirmed'] = {
        'id': 'canonical-confirmed',
        'user_id': _owner,
        'type': 'expense',
        'amount_cents': 14600,
        'currency': 'INR',
        'category': 'food',
        'date': '2026-11-21',
        'created_at': '2026-11-21T08:00:00.000Z',
      };
  });

  test(
    'first launch after upgrade keeps all of the signed-in owner\'s work',
    () async {
      final previous = PathProviderPlatform.instance;
      final directory = await legacyInstall();
      final app = await launch(directory, startUid: _owner);
      addTearDown(() async {
        app.container.dispose();
        PathProviderPlatform.instance = previous;
        await directory.delete(recursive: true);
      });

      await expectOwnerStateIntact(app.db);
    },
  );

  test(
    'upgrade launch while auth is briefly empty keeps the owner\'s work',
    () async {
      final previous = PathProviderPlatform.instance;
      final directory = await legacyInstall();
      final app = await launch(directory, startUid: '');
      addTearDown(() async {
        app.container.dispose();
        PathProviderPlatform.instance = previous;
        await directory.delete(recursive: true);
      });
      final live = await app.container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await live.drainOutbox();
      expect(requests, isEmpty, reason: 'nothing dispatches without an owner');

      app.auth.become(_owner);
      await expectOwnerStateIntact(app.db);
    },
  );

  test(
    'cold start with an empty session keeps a bound owner\'s data',
    () async {
      final previous = PathProviderPlatform.instance;
      final directory = await legacyInstall();
      var app = await launch(directory, startUid: _owner);
      app.container.dispose();
      // Reopen the same file: the owner marker now exists.
      app = await launch(directory, startUid: '');
      addTearDown(() async {
        app.container.dispose();
        PathProviderPlatform.instance = previous;
        await directory.delete(recursive: true);
      });
      app.auth.become(_owner);
      await expectOwnerStateIntact(app.db);
    },
  );

  test(
    'automatic expiry then the same owner keeps every feature\'s work',
    () async {
      final previous = PathProviderPlatform.instance;
      final directory = await legacyInstall();
      final app = await launch(directory, startUid: _owner);
      addTearDown(() async {
        app.container.dispose();
        PathProviderPlatform.instance = previous;
        await directory.delete(recursive: true);
      });
      app.auth.become('');
      final live = await app.container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await live.drainOutbox();
      expect(requests, isEmpty, reason: 'nothing dispatches while signed out');
      app.auth.become(_owner);
      await expectOwnerStateIntact(app.db);
    },
  );

  test('another account on an upgraded install never sees or sends owner work, '
      'and the owner replays it once', () async {
    final previous = PathProviderPlatform.instance;
    final directory = await legacyInstall();
    var app = await launch(directory, startUid: 'other-b');
    addTearDown(() async {
      app.container.dispose();
      PathProviderPlatform.instance = previous;
      await directory.delete(recursive: true);
    });
    expect(
      await app.db.getRecentTransactions(userId: _owner, householdId: null),
      isEmpty,
    );
    expect(await app.db.getOutboxMutations(), isEmpty);
    expect(
      await app.db.resolveCategoryRemap(
        userId: _owner,
        category: 'food',
        transactionType: 'expense',
      ),
      isNull,
    );
    final asOther = await app.container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    await asOther.drainOutbox();
    expect(requests, isEmpty);
    await app.container
        .read(userFinancialCacheCleanupProvider)
        .clearForLogout(
          userId: 'other-b',
          signOut: () async => app.auth.become(''),
        );
    app.container.dispose();

    app = await launch(directory, startUid: _owner);
    final rows = await app.db.getRecentTransactions(
      userId: _owner,
      householdId: null,
    );
    expect(
      {for (final row in rows) row.id: row.amountCents},
      {'optimistic_legacy': 20000, 'canonical-confirmed': 17500},
    );
    // Every feature's pending work returns with its owner, not only ledger work.
    expect(
      (await app.db.getOutboxMutations())
          .map((row) => row.clientMutationId)
          .toSet(),
      _legacyOutbox,
    );
    final replayer = await app.container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    await replayer.drainOutbox();
    await replayer.drainOutbox();
    expect(ledgerRequests(), [
      'save:$_createKey',
      'update:canonical-confirmed',
    ]);
    expect(ledger[_createKey]!['amount_cents'], 20000);
    expect(ledger['canonical-confirmed']!['amount_cents'], 17500);
    final synced = await app.db.getRecentTransactions(
      userId: _owner,
      householdId: null,
    );
    expect(
      {for (final row in synced) row.id: row.amountCents},
      {'canonical-legacy': 20000, 'canonical-confirmed': 17500},
    );
  });

  test('upgraded owner replays each original key exactly once', () async {
    final previous = PathProviderPlatform.instance;
    final directory = await legacyInstall();
    final app = await launch(directory, startUid: _owner);
    addTearDown(() async {
      app.container.dispose();
      PathProviderPlatform.instance = previous;
      await directory.delete(recursive: true);
    });
    final live = await app.container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    await live.drainOutbox();
    await live.drainOutbox();
    expect(ledgerRequests(), [
      'save:$_createKey',
      'update:canonical-confirmed',
    ]);
    expect(ledger[_createKey]!['amount_cents'], 20000);
    expect(ledger['canonical-confirmed']!['amount_cents'], 17500);
    expect(await rowsOf(app.db, _owner), {
      'canonical-legacy': 20000,
      'canonical-confirmed': 17500,
      'canonical-cached': 5000,
    });
  });

  test(
    'a legacy database holding two owners\' work is adopted by neither',
    () async {
      final previous = PathProviderPlatform.instance;
      final directory = await legacyInstall(foreignOwner: 'other-c');
      var app = await launch(directory, startUid: _owner);
      addTearDown(() async {
        app.container.dispose();
        PathProviderPlatform.instance = previous;
        await directory.delete(recursive: true);
      });
      expect(await rowsOf(app.db, 'other-c'), isEmpty);
      expect(await rowsOf(app.db, _owner), {
        'optimistic_legacy': 20000,
        'canonical-confirmed': 17500,
      });
      final live = await app.container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await live.drainOutbox();
      expect(ledgerRequests(), [
        'save:$_createKey',
        'update:canonical-confirmed',
      ]);
      app.container.dispose();

      app = await launch(directory, startUid: 'other-c');
      expect(await rowsOf(app.db, _owner), isEmpty);
      final asOther = await app.container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await asOther.drainOutbox();
      expect(ledgerRequests().last, 'save:foreign-create');
      expect(ledger['foreign-create']!['user_id'], 'other-c');
      expect(await rowsOf(app.db, 'other-c'), {
        'canonical-foreign-create': 9000,
      });
    },
  );

  test(
    'a logout journal without an owner marker is restored to its owner',
    () async {
      final previous = PathProviderPlatform.instance;
      final directory = await Directory.systemTemp.createTemp('journal-only-');
      PathProviderPlatform.instance = _SupportPath(directory.path);
      var app = await launch(directory, startUid: _owner);
      addTearDown(() async {
        app.container.dispose();
        PathProviderPlatform.instance = previous;
        await directory.delete(recursive: true);
      });
      await _queueCreate(app.db, _owner, 'journaled', 146);
      await app.container
          .read(userFinancialCacheCleanupProvider)
          .clearForLogout(
            userId: _owner,
            signOut: () async => app.auth.become(''),
          );
      app.container.dispose();
      final raw = sqlite.sqlite3.open('${directory.path}/moneko_local.sqlite');
      raw.execute('DROP TABLE local_transaction_session_owner');
      raw.dispose();

      app = await launch(directory, startUid: 'other-b');
      expect(await rowsOf(app.db, _owner), isEmpty);
      expect(await app.db.getOutboxMutations(), isEmpty);
      app.container.dispose();

      app = await launch(directory, startUid: _owner);
      expect(await rowsOf(app.db, _owner), {'optimistic-journaled': 14600});
      final live = await app.container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await live.drainOutbox();
      expect(ledgerRequests(), ['save:journaled']);
      expect(await rowsOf(app.db, _owner), {'canonical-journaled': 14600});
    },
  );

  test(
    'a canonical row pulled before a lost reply is replayed counts once',
    () async {
      final previous = PathProviderPlatform.instance;
      final directory = await Directory.systemTemp.createTemp('lost-reply-');
      PathProviderPlatform.instance = _SupportPath(directory.path);
      final app = await launch(directory, startUid: _owner);
      addTearDown(() async {
        app.container.dispose();
        PathProviderPlatform.instance = previous;
        await directory.delete(recursive: true);
      });
      await _queueCreate(app.db, _owner, 'lost', 146);
      // The server commits but answers HTTP 200 without the saved row.
      incompleteReplies.add('lost');
      var clock = DateTime.now().toUtc();
      final live = await app.container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      final coordinator = SyncCoordinator(
        database: app.db,
        dispatchMutation: live.dispatchMutation,
        onMutationCancelled: live.onMutationCancelled,
        now: () => clock,
      );
      await coordinator.drainOutbox();
      final pending = (await app.db.getOutboxMutations()).single;
      expect(pending.status, localMutationStatusFailed);
      expect(ledger.keys, contains('lost'));

      Future<void> expectOneEffect(String id) async {
        expect(await rowsOf(app.db, _owner), {id: 14600});
        final summary = app.db.getMonthlySummarySync(
          scopeKey: localScopeKey(userId: _owner, householdId: null),
          month: DateTime(2026, 11, 23),
          currency: 'INR',
        )!;
        expect((summary.expenseCents, summary.transactionCount), (14600, 1));
      }

      // A delta/feed pull lands before the backoff makes replay eligible.
      await app.db.upsertTransactions([
        ExpenseEntry.fromJson({...ledger['lost']!, 'idempotency_key': 'lost'}),
      ]);
      await expectOneEffect('optimistic-lost');

      clock = pending.retryAfter!.add(const Duration(seconds: 1));
      await coordinator.drainOutbox();
      expect(ledgerRequests(), ['save:lost', 'save:lost']);
      expect(ledger.keys.where((key) => key != 'canonical-confirmed'), [
        'lost',
      ]);
      await expectOneEffect('canonical-lost');
    },
  );

  for (final via in ['another account', 'sign-out']) {
    test('a late authoritative rejection after $via is held once, '
        'only for its owner', () async {
      final previous = PathProviderPlatform.instance;
      final directory = await Directory.systemTemp.createTemp('late-reject-');
      PathProviderPlatform.instance = _SupportPath(directory.path);
      var app = await launch(directory, startUid: _owner);
      addTearDown(() async {
        if (releaseReply?.isCompleted == false) releaseReply!.complete();
        app.container.dispose();
        PathProviderPlatform.instance = previous;
        await directory.delete(recursive: true);
      });
      final events = <(String, String)>[];
      void listen() =>
          app.container.listen(appMutationErrorProvider, (_, event) {
            if (event != null) {
              events.add((app.container.read(authProvider).uid, event.feature));
            }
          });
      listen();
      await _queueCreate(app.db, _owner, 'reject-a', 146);
      saveCommitted = Completer<void>();
      releaseReply = Completer<void>();
      final heldDrain = (await app.container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      )).drainOutbox();
      await saveCommitted!.future;

      app.auth.become(via == 'sign-out' ? '' : 'other-b');
      releaseReply!.complete();
      await heldDrain;
      expect(events, isEmpty, reason: 'nothing is said without its owner');
      if (via == 'another account') {
        expect(await rowsOf(app.db, 'other-b'), isEmpty);
        await app.container
            .read(userFinancialCacheCleanupProvider)
            .clearForLogout(
              userId: 'other-b',
              signOut: () async => app.auth.become(''),
            );
        app.container.dispose();
        app = await launch(directory, startUid: _owner);
        listen();
      } else {
        app.auth.become(_owner);
      }
      expect(await rowsOf(app.db, _owner), {'optimistic-reject-a': 14600});

      var clock = DateTime.now().toUtc();
      final pending = (await app.db.getOutboxMutations()).single;
      if (pending.retryAfter != null) {
        clock = pending.retryAfter!.add(const Duration(seconds: 1));
      }
      final live = await app.container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await SyncCoordinator(
        database: app.db,
        dispatchMutation: live.dispatchMutation,
        onMutationCancelled: live.onMutationCancelled,
        onMutationNeedsReview: live.onMutationNeedsReview,
        now: () => clock,
      ).drainOutbox();
      expect(ledgerRequests(), ['save:reject-a', 'save:reject-a']);
      expect(await rowsOf(app.db, _owner), isEmpty);
      expect(
        await app.db.getTransactionByIdOrClientRecordId(
          'optimistic-reject-a',
          visibleOnly: true,
        ),
        isNotNull,
      );
      expect(
        (await app.db.getOutboxMutations()).single.status,
        localMutationStatusNeedsReview,
      );
      expect(events, [(_owner, pocketSaveRejectedFeature)]);
    });
  }

  for (final releaseAfterReturn in [false, true]) {
    test(
      'a reply held across owner -> other -> owner is fenced and replayed once '
      '(released ${releaseAfterReturn ? 'after the owner returns' : 'while the other account is active'})',
      () async {
        final previous = PathProviderPlatform.instance;
        final directory = await Directory.systemTemp.createTemp('held-reply-');
        PathProviderPlatform.instance = _SupportPath(directory.path);
        var app = await launch(directory, startUid: _owner);
        addTearDown(() async {
          if (releaseReply?.isCompleted == false) releaseReply!.complete();
          app.container.dispose();
          PathProviderPlatform.instance = previous;
          await directory.delete(recursive: true);
        });
        await _queueCreate(app.db, _owner, 'held-a', 146);
        saveCommitted = Completer<void>();
        releaseReply = Completer<void>();
        final ownerCoordinator = await app.container.read(
          mobileOutboxSyncCoordinatorProvider.future,
        );
        final heldDrain = ownerCoordinator.drainOutbox();
        await saveCommitted!.future;

        app.auth.become('other-b');
        expect(await rowsOf(app.db, _owner), isEmpty);
        await _queueCreate(app.db, 'other-b', 'b-own', 90);
        await ownerCoordinator.drainOutbox();
        expect(await rowsOf(app.db, 'other-b'), {'canonical-b-own': 9000});

        if (!releaseAfterReturn) {
          releaseReply!.complete();
          await heldDrain;
          expect(await rowsOf(app.db, _owner), isEmpty);
          await app.container
              .read(userFinancialCacheCleanupProvider)
              .clearForLogout(
                userId: 'other-b',
                signOut: () async => app.auth.become(''),
              );
          app.container.dispose();
          app = await launch(directory, startUid: _owner);
        } else {
          app.auth.become('');
          app.auth.become(_owner);
          expect(await rowsOf(app.db, _owner), {'optimistic-held-a': 14600});
          releaseReply!.complete();
          await heldDrain;
          expect(await rowsOf(app.db, _owner), {
            'optimistic-held-a': 14600,
          }, reason: 'a fenced reply must not reconcile restored work');
        }

        expect(await rowsOf(app.db, 'other-b'), isEmpty);
        final replayer = await app.container.read(
          mobileOutboxSyncCoordinatorProvider.future,
        );
        await replayer.drainOutbox();
        expect(ledgerRequests(), ['save:held-a', 'save:b-own', 'save:held-a']);
        expect(
          ledger.keys.where((key) => key != 'canonical-confirmed'),
          unorderedEquals(['held-a', 'b-own']),
        );
        expect(ledger['held-a']!['user_id'], _owner);
        expect(ledger['b-own']!['user_id'], 'other-b');
        expect(await rowsOf(app.db, _owner), {'canonical-held-a': 14600});
      },
    );
  }

  for (final child in ['edit', 'delete']) {
    for (final boundary in ['logout', 'expiry']) {
      test('a $child made while its create is in flight survives $boundary, '
          'restart, stale refresh and replay with one ledger effect', () async {
        final previous = PathProviderPlatform.instance;
        final directory = await Directory.systemTemp.createTemp('in-flight-');
        PathProviderPlatform.instance = _SupportPath(directory.path);
        var app = await launch(directory, startUid: _owner);
        addTearDown(() async {
          if (releaseReply?.isCompleted == false) releaseReply!.complete();
          app.container.dispose();
          PathProviderPlatform.instance = previous;
          await directory.delete(recursive: true);
        });
        await _queueCreate(app.db, _owner, 'flight', 146);
        saveCommitted = Completer<void>();
        releaseReply = Completer<void>();
        final heldDrain = (await app.container.read(
          mobileOutboxSyncCoordinatorProvider.future,
        )).drainOutbox();
        await saveCommitted!.future;
        final optimistic = (await app.db.getRecentTransactions(
          userId: _owner,
          householdId: null,
        )).single;
        if (child == 'edit') {
          await app.db.writeOptimisticTransactionUpdate(
            originalEntry: optimistic,
            updatedEntry: optimistic.copyWith(amountCents: 17500),
            clientMutationId: 'flight-edit',
            payload: {
              'userId': _owner,
              'expenseId': optimistic.id,
              'updates': {'amount_cents': 17500},
            },
          );
        } else {
          await app.db.writeOptimisticTransactionDelete(
            entries: [optimistic],
            actingUserId: _owner,
            clientMutationId: 'flight-delete',
            payload: {'userId': _owner, 'expenseIds': optimistic.id},
          );
        }
        final visibleAfterChild = child == 'edit' ? [17500] : <int>[];
        expect((await rowsOf(app.db, _owner)).values, visibleAfterChild);

        if (boundary == 'logout') {
          // Logout waits for the in-flight dispatch before parking work.
          final logout = app.container
              .read(userFinancialCacheCleanupProvider)
              .clearForLogout(
                userId: _owner,
                signOut: () async => app.auth.become(''),
              );
          releaseReply!.complete();
          await heldDrain;
          await logout;
        } else {
          app.auth.become('');
          releaseReply!.complete();
          await heldDrain;
        }
        app.container.dispose();
        app = await launch(directory, startUid: _owner);
        expect((await rowsOf(app.db, _owner)).values, visibleAfterChild);

        // A feed snapshot read before the child synced must not undo it,
        // whether or not the create's reply was reconciled before the boundary.
        await app.db.upsertTransactions([
          ExpenseEntry.fromJson({
            ...ledger['flight']!,
            'amount_cents': 14600,
            'idempotency_key': 'flight',
          }),
        ]);
        expect((await rowsOf(app.db, _owner)).values, visibleAfterChild);

        var clock = DateTime.now().toUtc();
        final live = await app.container.read(
          mobileOutboxSyncCoordinatorProvider.future,
        );
        final coordinator = SyncCoordinator(
          database: app.db,
          dispatchMutation: live.dispatchMutation,
          onMutationCancelled: live.onMutationCancelled,
          now: () => clock,
        );
        for (var pass = 0; pass < 4; pass++) {
          for (final row in await app.db.getOutboxMutations()) {
            final after = row.retryAfter;
            if (after != null && !after.isBefore(clock)) {
              clock = after.add(const Duration(seconds: 1));
            }
          }
          await coordinator.drainOutbox();
        }
        final childRequest = child == 'edit'
            ? 'update:canonical-flight'
            : 'delete:canonical-flight';
        expect(ledgerRequests(), [
          'save:flight',
          if (boundary == 'expiry') 'save:flight',
          childRequest,
        ]);
        expect(
          (await app.db.getOutboxMutations()).map((row) => row.status).toSet(),
          {localMutationStatusSynced},
        );
        if (child == 'edit') {
          expect(ledger['flight']!['amount_cents'], 17500);
          expect(await rowsOf(app.db, _owner), {'canonical-flight': 17500});
        } else {
          expect(ledger.containsKey('flight'), isFalse);
          expect(await rowsOf(app.db, _owner), isEmpty);
        }
      });
    }
  }

  test('a multi-row update on confirmed rows survives logout and restart and '
      'applies once', () async {
    final previous = PathProviderPlatform.instance;
    final directory = await Directory.systemTemp.createTemp('batch-logout-');
    PathProviderPlatform.instance = _SupportPath(directory.path);
    var app = await launch(directory, startUid: _owner);
    addTearDown(() async {
      app.container.dispose();
      PathProviderPlatform.instance = previous;
      await directory.delete(recursive: true);
    });
    await _queueCreate(app.db, _owner, 'batch-1', 100);
    await _queueCreate(app.db, _owner, 'batch-2', 200);
    await (await app.container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    )).drainOutbox();
    final confirmed = (await app.db.getRecentTransactions(
      userId: _owner,
      householdId: null,
    )).toList()..sort((a, b) => a.id.compareTo(b.id));
    expect(confirmed.map((row) => row.id), [
      'canonical-batch-1',
      'canonical-batch-2',
    ]);
    await app.db.writeOptimisticTransactionBatchUpdate(
      originalEntries: confirmed,
      updatedEntries: [
        for (final row in confirmed) row.copyWith(category: 'groceries'),
      ],
      clientMutationId: 'batch-edit',
      payload: {
        'userId': _owner,
        'transactionIds': [for (final row in confirmed) row.id],
        'updates': {'category': 'groceries'},
      },
    );
    await app.container
        .read(userFinancialCacheCleanupProvider)
        .clearForLogout(
          userId: _owner,
          signOut: () async => app.auth.become(''),
        );
    app.container.dispose();
    app = await launch(directory, startUid: _owner);
    final restored = await app.db.getRecentTransactions(
      userId: _owner,
      householdId: null,
    );
    expect(restored.map((row) => row.category).toSet(), {'groceries'});
    expect(restored, hasLength(2));
    await (await app.container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    )).drainOutbox();
    expect(ledgerRequests().where((r) => r.startsWith('batch:')), [
      'batch:canonical-batch-1,canonical-batch-2',
    ]);
    expect(
      ledger.values
          .where((row) => row['id'].toString().startsWith('canonical-batch'))
          .map((row) => row['category'])
          .toSet(),
      {'groceries'},
    );
    final synced = await app.db.getRecentTransactions(
      userId: _owner,
      householdId: null,
    );
    expect(synced.map((row) => row.category).toSet(), {'groceries'});
    expect(synced, hasLength(2));
  });

  for (final boundary in ['session expiry', 'explicit logout']) {
    test('every kind of pending work survives $boundary and another account, '
        'and returns only to its owner', () async {
      final previous = PathProviderPlatform.instance;
      final directory = await Directory.systemTemp.createTemp('all-work-');
      PathProviderPlatform.instance = _SupportPath(directory.path);
      var app = await launch(directory, startUid: _owner);
      addTearDown(() async {
        app.container.dispose();
        PathProviderPlatform.instance = previous;
        await directory.delete(recursive: true);
      });
      final db = app.db;
      await db.enqueueMutation(
        clientMutationId: 'pocket-month-1',
        entityType: 'pockets_month',
        entityId: '$_owner:INR:2026-11',
        operation: 'save_pockets_month',
        payload: {'userId': _owner, 'currency': 'INR'},
      );
      await db.saveCategoryRemapPreference(
        userId: _owner,
        fromCategory: 'food',
        toCategory: 'groceries',
        transactionType: 'expense',
        clientMutationId: 'remap-1',
      );
      await db.enqueueAiInput(
        clientMutationId: 'mobile:capture-1',
        entityId: 'capture-1',
        payload: {'userId': _owner, 'text': 'coffee 90'},
      );
      final aiChild = ExpenseEntry(
        id: 'optimistic-ai-child',
        userId: _owner,
        amountCents: 9000,
        currency: 'INR',
        date: DateTime(2026, 11, 23),
        createdAt: DateTime.utc(2026, 11, 23, 9),
        type: 'expense',
      );
      await db.writeOptimisticTransaction(
        entry: aiChild,
        clientMutationId: 'ai-child-1',
        operation: 'create',
        payload: {
          'aiCaptureId': 'capture-0',
          'functionName': 'save-expense',
          'transaction': aiChild.toJson(),
          'requestBody': {
            'userId': _owner,
            'idempotencyKey': 'ai-child-1',
            'amount': 90,
            'currency': 'INR',
            'date': '2026-11-23',
            'clientCreatedAt': aiChild.createdAt.toIso8601String(),
          },
        },
      );
      await _queueCreate(db, _owner, 'manual-1', 146);
      // A part, the whole balance of a Space the user left, and a payment
      // the other person made.
      await _queueSettlement(
        db,
        _owner,
        'settle-part',
        space: 'space-1',
        mode: 'to_member',
      );
      await _queueSettlement(
        db,
        _owner,
        'settle-former',
        space: 'space-2',
        mode: 'both',
        amountCents: 10000,
      );
      await _queueSettlement(
        db,
        _owner,
        'settle-received',
        space: 'space-3',
        mode: 'from_member',
      );
      // A change of a transfer someone else in the Space made, as an earlier
      // build stored it.
      await db.enqueueMutation(
        clientMutationId: 'transfer-edit',
        entityType: 'wallet',
        entityId: 'transfer-1',
        operation: 'invoke_function',
        payload: {
          'functionName': 'update-wallet-transfer',
          'requestBody': {'transferId': 'transfer-1'},
          'originalEntries': [
            {'user_id': 'member-c'},
          ],
        },
      );
      Future<Map<String, String>> pending(MonekoDatabase db) async => {
        for (final row in await db.getOutboxMutations())
          row.clientMutationId: row.status,
      };
      final before = await pending(db);
      expect(before.keys, hasLength(9));

      if (boundary == 'session expiry') {
        app.auth.become('');
        app.auth.become('other-b');
      } else {
        await app.container
            .read(userFinancialCacheCleanupProvider)
            .clearForLogout(
              userId: _owner,
              signOut: () async => app.auth.become(''),
            );
        app.auth.become('other-b');
      }
      expect(await app.db.getOutboxMutations(), isEmpty);
      expect(await rowsOf(app.db, _owner), isEmpty);
      await (await app.container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      )).drainOutbox();
      expect(requests, isEmpty, reason: 'nothing sent under another account');
      await app.container
          .read(userFinancialCacheCleanupProvider)
          .clearForLogout(
            userId: 'other-b',
            signOut: () async => app.auth.become(''),
          );
      app.container.dispose();

      app = await launch(directory, startUid: _owner);
      expect(await pending(app.db), before);
      expect((await rowsOf(app.db, _owner)).keys.toSet(), {
        'optimistic-ai-child',
        'optimistic-manual-1',
      });
      final live = await app.container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await live.drainOutbox();
      await live.drainOutbox();
      final sent = requests.where((r) => r.startsWith('settle:')).toList();
      expect(sent..sort(), [
        'settle:settle-former',
        'settle:settle-part',
        'settle:settle-received',
      ], reason: 'each payment is sent once, with its own key');
    });
  }

  for (final (name, marker, twoAccounts, hasEntries) in [
    ('a session marker', true, false, true),
    ('the entries of one account', false, false, true),
    ('the stored lists of one account', false, false, false),
    ('entries of two accounts', false, true, true),
  ]) {
    test(
      'a stored payment that names nobody, beside $name, is '
      '${twoAccounts ? 'kept but never sent' : 'sent once, by its owner'}',
      () async {
        final previous = PathProviderPlatform.instance;
        final directory = await Directory.systemTemp.createTemp('unnamed-');
        PathProviderPlatform.instance = _SupportPath(directory.path);
        var app = await launch(directory, startUid: _owner);
        addTearDown(() async {
          app.container.dispose();
          PathProviderPlatform.instance = previous;
          await directory.delete(recursive: true);
        });
        await _queueSettlement(
          app.db,
          _owner,
          'unnamed',
          space: 'space-1',
          mode: 'to_member',
        );
        // A device used only for a Space has no Personal entries.
        await app.db.markTransactionsFeedCacheComplete(
          const LocalTransactionsFeedQuery(
            userId: _owner,
            householdId: 'space-1',
          ),
          isComplete: true,
        );
        await app.db.upsertTransactions([
          for (final account in [
            if (hasEntries) _owner,
            if (twoAccounts) 'other-c',
          ])
            ExpenseEntry(
              id: 'entry-$account',
              userId: account,
              amountCents: 5000,
              currency: 'EUR',
              date: DateTime(2026, 11, 20),
              createdAt: DateTime.utc(2026, 11, 20, 8),
              type: 'expense',
            ),
        ]);
        app.container.dispose();
        _dropSettlementOwner(
          '${directory.path}/moneko_local.sqlite',
          dropMarker: !marker,
        );

        for (final (account, sent) in [
          ('other-b', <String>[]),
          if (twoAccounts) ('other-c', <String>[]),
          (_owner, twoAccounts ? <String>[] : ['settle:unnamed']),
        ]) {
          app = await launch(directory, startUid: account);
          final live = await app.container.read(
            mobileOutboxSyncCoordinatorProvider.future,
          );
          await live.drainOutbox();
          await live.drainOutbox();
          expect(requests, sent, reason: account);
          if (twoAccounts) {
            // Told once on this device, and listed for each account that may
            // have recorded it, until that account dismisses it.
            final notice = app.container.read(appMutationErrorProvider);
            expect(
              (notice?.feature, notice?.code, notice?.ownerId),
              account == 'other-b'
                  ? (
                      householdSettlementHeldFeature,
                      householdSettlementOwnerUnknownCode,
                      'other-b',
                    )
                  : (null, null, null),
              reason: account,
            );
            List<String> listed(String user) => [
              for (final settlement in app.db.getSettlementsWithoutOwner(user))
                settlement.clientMutationId,
            ];
            expect(listed(account), ['unnamed'], reason: account);
            expect(listed('member-c'), isEmpty, reason: 'the other person');
            app.db.dismissSettlementWithoutOwner(account, 'unnamed');
            expect(listed(account), isEmpty, reason: account);
          }
          if (account == _owner) break;
          app.container.dispose();
        }
        app.container.dispose();
        final raw = sqlite.sqlite3.open(
          '${directory.path}/moneko_local.sqlite',
        );
        final stored = raw.select(
          "SELECT snapshot FROM local_transaction_logout_journal "
          "WHERE snapshot LIKE '%unnamed%'",
        );
        raw.dispose();
        expect(stored, hasLength(twoAccounts ? 1 : 0));
        app = await launch(directory, startUid: _owner);
      },
    );
  }

  test('restoring parked work while another account resets its data waits '
      'for the reset instead of failing to open', () async {
    final previous = PathProviderPlatform.instance;
    final directory = await Directory.systemTemp.createTemp('reset-fence-');
    PathProviderPlatform.instance = _SupportPath(directory.path);
    var app = await launch(directory, startUid: _owner);
    addTearDown(() async {
      app.container.dispose();
      PathProviderPlatform.instance = previous;
      await directory.delete(recursive: true);
    });
    await _queueCreate(app.db, _owner, 'fenced', 146);
    await app.container
        .read(userFinancialCacheCleanupProvider)
        .clearForLogout(
          userId: _owner,
          signOut: () async => app.auth.become(''),
        );
    app.auth.become('other-b');
    app.db.saveResetJob('other-b', {'status': 'pending'});
    app.auth.become('');
    app.auth.become(_owner);
    expect(await rowsOf(app.db, _owner), isEmpty);
    app.db.removeResetJob('other-b');
    expect(await rowsOf(app.db, _owner), {'optimistic-fenced': 14600});
    app.container.dispose();

    app = await launch(directory, startUid: _owner);
    expect(await rowsOf(app.db, _owner), {'optimistic-fenced': 14600});
    expect(
      (await app.db.getOutboxMutations()).single.clientMutationId,
      'fenced',
    );
  });
}
