import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/mobile_sync_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

// Opt-in live contract (run by moneko-web/supabase/tests/local): the first
// launch of this release on a device that ran Mobile 5.1.0+280 (local schema
// 14) with offline work still queued, Personal and Shared Space rows cached
// and another member changing the Space meanwhile. The database is the
// genuine 5.1.0 file (fixtures/mobile_5_1_0_schema14.sql) with its
// placeholder ids replaced by rows created on the disposable stack. The
// upgrade, outbox drain and pull are the production code; only the network is
// switched off and on.

class _FixtureAuth extends Auth {
  _FixtureAuth(this.user);

  final AppUser user;

  @override
  AppUser build() => user;
}

class _Network extends http.BaseClient {
  _Network(this.inner);

  final http.Client inner;
  bool offline = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (offline) throw const SocketException('Synthetic offline device');
    return inner.send(request);
  }
}

Uri _localApi() {
  final api = Uri.parse(Platform.environment['MONEKO_LOCAL_API'] ?? '');
  if (api.scheme != 'http' || api.host != '127.0.0.1' || !api.hasPort) {
    throw StateError('Run against the disposable Local Supabase fixture');
  }
  return api;
}

// Placeholder ids in the 5.1.0 fixture.
const _userA = 'a0000000-0000-4000-8000-00000000000a';
const _userB = 'b0000000-0000-4000-8000-00000000000b';
const _space = 'c0000000-0000-4000-8000-00000000000c';
const _p1 = 'd0000000-0000-4000-8000-000000000001';
const _p2 = 'd0000000-0000-4000-8000-000000000002';
const _p3 = 'd0000000-0000-4000-8000-000000000003';
const _s1 = 'd0000000-0000-4000-8000-000000000011';
const _s2 = 'd0000000-0000-4000-8000-000000000012';
const _s3 = 'd0000000-0000-4000-8000-000000000013';
const _c1 = 'optimistic_1765000000000001_1';
const _c2 = 'optimistic_1765000000000002_2';

void main() {
  final deviceHttp = IOClient(HttpClient());
  final otherHttp = IOClient(HttpClient());
  TestWidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;
  late Uri api;
  late _Network network;

  setUpAll(() async {
    api = _localApi();
    network = _Network(deviceHttp);
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: api.origin,
      anonKey: env['MONEKO_LOCAL_ANON_KEY']!,
      httpClient: network,
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
    );
  });

  tearDownAll(() async {
    await Supabase.instance.dispose();
    deviceHttp.close();
    otherHttp.close();
  });

  /// A signed-in account on a client of its own: id, email and password.
  Future<(SupabaseClient, String, String, String)> account(String label) async {
    final client = SupabaseClient(
      api.origin,
      env['MONEKO_LOCAL_ANON_KEY']!,
      httpClient: otherHttp,
      authOptions: const AuthClientOptions(
        autoRefreshToken: false,
        authFlowType: AuthFlowType.implicit,
      ),
    );
    addTearDown(client.dispose);
    final email = 'mobile-upgrade-$label-${const Uuid().v4()}@example.test';
    final password = const Uuid().v4();
    await client.auth.signUp(email: email, password: password);
    final session = await client.auth.signInWithPassword(
      email: email,
      password: password,
    );
    return (client, session.user!.id, email, password);
  }

  Future<Map<String, dynamic>> invoke(
    SupabaseClient client,
    String name,
    Map<String, dynamic> body,
  ) async {
    final reply = await client.functions.invoke(name, body: body);
    final data = reply.data as Map<String, dynamic>;
    expect(data['success'], isNot(false), reason: '$name: $data');
    expect(data['error'], isNull, reason: '$name: $data');
    return data;
  }

  Future<String> save(
    SupabaseClient client,
    int cents,
    String currency,
    String day,
    String category, {
    String? household,
    String? merchant,
  }) async {
    final data = await invoke(client, 'save-expense', {
      'amount': cents / 100,
      'category': category,
      'categoryAlreadyResolved': true,
      'currency': currency,
      'date': day,
      'accountId': null,
      if (merchant != null) 'merchant': merchant,
      if (household != null) ...{
        'householdId': household,
        'isPortfolio': false,
      },
      'idempotencyKey': const Uuid().v4(),
    });
    return (data['data'] as Map<String, dynamic>)['id'] as String;
  }

  /// Every live transaction of a Space as the server holds it:
  /// id -> [amount, currency, category, merchant, revision].
  Future<Map<String, List<Object?>>> serverCopy(
    SupabaseClient client,
    String userId,
    String? household,
  ) async {
    var query = client
        .from('expenses')
        .select(
          'id,amount_cents,currency,category,merchant,sync_revision,'
          'idempotency_key',
        )
        .isFilter('deleted_at', null);
    query = household == null
        ? query.eq('user_id', userId).isFilter('household_id', null)
        : query.eq('household_id', household);
    return {
      for (final row in await query)
        row['id'] as String: [
          row['amount_cents'],
          row['currency'],
          row['category'],
          row['merchant'],
          row['sync_revision'],
        ],
    };
  }

  /// The device's copy of a Space in the same shape, every row it shows.
  Future<Map<String, List<Object?>>> localCopy(
    MonekoDatabase database,
    String userId,
    String? household,
  ) async {
    final records = database.localSyncScopeRecords(
      scopeKey: localScopeKey(userId: userId, householdId: household),
      kind: LocalSyncScopeKind.transactions,
    );
    final shown = await database.getTransactionsFeedItems(
      LocalTransactionsFeedQuery(
        userId: userId,
        householdId: household,
        pageSize: 200,
      ),
    );
    expect(
      shown.map((row) => row.id).toSet(),
      records.keys.toSet(),
      reason: 'every row shown is a confirmed server row and vice versa',
    );
    return {
      for (final row in shown)
        row.id: [
          row.amountCents,
          row.currency,
          row.category,
          row.merchant,
          records[row.id],
        ],
    };
  }

  test('a 5.1.0 database with queued offline work in Personal and a Shared '
      'Space upgrades, sends every write once and converges with the server, '
      'including another member\'s changes made meanwhile', () async {
    // Server state the 5.1.0 device had cached before going offline.
    final (alice, aliceId, aliceEmail, alicePassword) = await account('alice');
    final (bob, bobId, _, _) = await account('bob');
    // The phone's restored session.
    final signedIn = await Supabase.instance.client.auth.signInWithPassword(
      email: aliceEmail,
      password: alicePassword,
    );
    final user = AppUser.fromSession(signedIn.session);
    expect(user.uid, aliceId);
    final household = await alice
        .from('households')
        .insert({
          'name': 'Synthetic upgrade Space',
          'owner_id': aliceId,
          'currency': 'EUR',
        })
        .select('id')
        .single();
    final spaceId = household['id'] as String;
    final invite = await invoke(alice, 'households-create-invite', {
      'household_id': spaceId,
      'invited_role': 'member',
    });
    await invoke(bob, 'households-accept-invite', {'token': invite['token']});

    final p1 = await save(alice, 1234, 'EUR', '2026-12-01', 'groceries');
    final p2 = await save(alice, 5000, 'EUR', '2026-12-02', 'dining');
    final p3 = await save(alice, 900, 'USD', '2026-12-03', 'transport');
    final s1 = await save(
      alice,
      2500,
      'EUR',
      '2026-12-01',
      'dining',
      household: spaceId,
      merchant: '午饭',
    );
    final s2 = await save(
      bob,
      4100,
      'EUR',
      '2026-12-02',
      'groceries',
      household: spaceId,
    );
    final s3 = await save(
      bob,
      7000,
      'USD',
      '2026-12-03',
      'groceries',
      household: spaceId,
    );

    // While the 5.1.0 device is offline with its queue: Bob edits and adds
    // Space rows; Alice's Desktop renames P2's merchant.
    await invoke(bob, 'update-expense', {
      'expenseId': s2,
      'updates': {'amount_cents': 4200},
    });
    await invoke(bob, 'update-expense', {
      'expenseId': s3,
      'updates': {'amount_cents': 7100},
    });
    final s4 = await save(
      bob,
      880,
      'EUR',
      '2026-12-05',
      'groceries',
      household: spaceId,
    );
    await invoke(alice, 'update-expense', {
      'expenseId': p2,
      'updates': {'merchant': '서울 마트'},
    });

    // The 5.1.0 file, with this run's ids.
    final run = DateTime.now().microsecondsSinceEpoch;
    final c1 = 'optimistic_${run}_1';
    final c2 = 'optimistic_${run}_2';
    var sql = File(
      'tool/local_backend/fixtures/mobile_5_1_0_schema14.sql',
    ).readAsStringSync();
    for (final MapEntry(:key, :value) in {
      _userA: aliceId,
      _userB: bobId,
      _space: spaceId,
      _p1: p1,
      _p2: p2,
      _p3: p3,
      _s1: s1,
      _s2: s2,
      _s3: s3,
      _c1: c1,
      _c2: c2,
    }.entries) {
      sql = sql.replaceAll(key, value);
    }
    final folder = await Directory.systemTemp.createTemp('moneko-v14-');
    addTearDown(() => folder.delete(recursive: true));
    final path = '${folder.path}/moneko_local.sqlite';
    sqlite3.open(path)
      ..execute(sql)
      ..dispose();
    final legacy = sqlite3.open(path);
    expect(legacy.select('PRAGMA user_version').single['user_version'], 14);
    legacy.dispose();

    // First launch of this release, still offline: the upgrade runs when the
    // database opens, then the restored session binds its owner.
    network.offline = true;
    final database = MonekoDatabase.fromExistingDatabaseForTesting(
      sqlite3.open(path),
    );
    addTearDown(database.close);
    database.bindTransactionSession(aliceId);
    expect(
      database.hasUnsettledTransactionWrites(),
      isTrue,
      reason: 'the upgraded database still holds the queued work',
    );

    // Every queued write survives with its original key.
    final queued = await database.getOutboxMutations();
    expect(
      queued.map((m) => m.status),
      everyElement(localMutationStatusQueued),
    );
    expect(queued.map((m) => m.clientMutationId).toSet(), {
      'mobile:$c1',
      'mobile:$c2',
      'mobile:update_transaction_${p2}_176500000000011_1',
      'mobile:update_transaction_${s3}_176500000000012_2',
      'mobile:delete_transaction_${p3}_176500000000013_3',
    });
    // Offline, the Personal copy is still readable with the pending work
    // applied; the Space copy keeps the pending rows.
    Future<Map<String, int>> shown(String? scope) async => {
      for (final row in await database.getTransactionsFeedItems(
        LocalTransactionsFeedQuery(
          userId: aliceId,
          householdId: scope,
          pageSize: 200,
        ),
      ))
        row.id: row.amountCents,
    };
    expect(await shown(null), {p1: 1234, p2: 5678, c1: 25000});
    final offlineSpace = await shown(spaceId);
    expect(offlineSpace[c2], 1200000);
    expect(offlineSpace[s3], 7000);
    expect(
      offlineSpace.containsKey(s2),
      isFalse,
      reason: 'the upgrade drops confirmed copies of other members\' rows',
    );
    expect(
      offlineSpace[s1],
      2500,
      reason: 'the owner\'s own confirmed Space row stays readable offline',
    );

    // Back online.
    network.offline = false;
    final container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((_) async => database),
        authProvider.overrideWith(() => _FixtureAuth(user)),
      ],
    );
    addTearDown(container.dispose);
    await container.read(mobileOutboxDrainerProvider).drain();
    expect(
      (await database.getOutboxMutations()).map(
        (m) => '${m.operation}:${m.status}',
      ),
      everyElement(endsWith(':$localMutationStatusSynced')),
    );
    final sync = await container.read(mobileSyncServiceProvider.future);
    final result = await sync.sync(userId: aliceId);
    expect(result.finished, isTrue);

    // Server: every queued write landed exactly once in its own Space.
    for (final (key, scope) in [
      ('mobile:$c1', null),
      ('mobile:$c2', spaceId),
    ]) {
      final rows = await alice
          .from('expenses')
          .select('household_id,user_id')
          .eq('idempotency_key', key);
      expect(rows, [
        {'household_id': scope, 'user_id': aliceId},
      ], reason: key);
    }
    final personal = await serverCopy(alice, aliceId, null);
    final shared = await serverCopy(alice, aliceId, spaceId);
    expect(personal.containsKey(p3), isFalse, reason: 'the queued delete');
    expect(personal[p2]![0], 5678, reason: 'the queued amount edit');
    expect(
      personal[p2]![3],
      '서울 마트',
      reason: 'the queued amount edit must not revert the Desktop rename',
    );
    expect(shared[s3]!.sublist(0, 3), [7100, 'USD', 'transport']);
    expect(shared[s2]![0], 4200);
    expect(shared.containsKey(s4), isTrue);
    expect(shared.containsKey(s1), isTrue);

    // Device: exactly the server's rows, values and revisions in both Spaces.
    expect(database.hasUnsettledTransactionWrites(), isFalse);
    expect(await localCopy(database, aliceId, null), personal);
    expect(await localCopy(database, aliceId, spaceId), shared);
    expect(
      database.isSyncScopeComplete(userId: aliceId, householdId: spaceId) &&
          database.isSyncScopeComplete(userId: aliceId, householdId: null),
      isTrue,
      reason: 'both Spaces verified complete against the server digest',
    );
  }, timeout: const Timeout(Duration(minutes: 3)));
}
