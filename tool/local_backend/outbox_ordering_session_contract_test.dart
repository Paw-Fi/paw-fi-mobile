import 'dart:async';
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
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/models/transaction_update_projection.dart';
import 'package:moneko/features/home/presentation/state/ai_quick_log.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

// Opt-in live contract (run by moneko-web/supabase/tests/local): real
// MonekoDatabase, outbox coordinator/drainer and delta sync against the
// disposable stack. Only the network is faulted, at the HTTP client.

class _FixtureAuth extends Auth {
  _FixtureAuth(this.user);

  final AppUser user;

  @override
  AppUser build() => user;
}

/// A reply the server has already committed, held back from the device.
class _HeldReply {
  final reached = Completer<void>();
  final release = Completer<void>();
}

class _Network extends http.BaseClient {
  _Network(this.inner, this.origin);

  final http.Client inner;
  final String origin;
  bool offline = false;
  final held = <String, List<_HeldReply>>{};
  final requests = <String>[];

  _HeldReply hold(String function) {
    final reply = _HeldReply();
    held.putIfAbsent(function, () => []).add(reply);
    return reply;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.url.origin, origin);
    if (offline) throw const SocketException('Synthetic offline device');
    request.followRedirects = false;
    const prefix = '/functions/v1/';
    final path = request.url.path;
    final function = path.startsWith(prefix)
        ? path.substring(prefix.length)
        : null;
    if (function != null) requests.add(function);
    final response = await inner.send(request);
    final queue = function == null ? null : held[function];
    if (queue == null || queue.isEmpty) return response;
    final reply = queue.removeAt(0);
    final bytes = await response.stream.toBytes();
    reply.reached.complete();
    await reply.release.future;
    return http.StreamedResponse(
      http.ByteStream.fromBytes(bytes),
      response.statusCode,
      contentLength: bytes.length,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }
}

Uri _localApi() {
  final api = Uri.parse(Platform.environment['MONEKO_LOCAL_API'] ?? '');
  if (api.scheme != 'http' ||
      api.host != '127.0.0.1' ||
      !api.hasPort ||
      api.toString() != api.origin && api.toString() != '${api.origin}/') {
    throw StateError('Run against the disposable Local Supabase fixture');
  }
  return api;
}

Future<void> _waitForRetries(MonekoDatabase database) async {
  var latest = DateTime.now();
  for (final mutation in await database.getOutboxMutations()) {
    final retryAfter = mutation.retryAfter;
    if (retryAfter != null && retryAfter.isAfter(latest)) latest = retryAfter;
  }
  final wait = latest
      .add(const Duration(milliseconds: 50))
      .difference(DateTime.now());
  if (wait > Duration.zero) await Future<void>.delayed(wait);
}

void main() {
  // Created before the test binding, which replaces later HttpClients with
  // stubs that answer 400.
  final http.Client rawNetwork = IOClient(HttpClient());
  final otherDeviceHttp = IOClient(HttpClient());
  TestWidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;
  final email = env['MONEKO_LOCAL_EMAIL'] ?? '';
  final password = env['MONEKO_LOCAL_PASSWORD'] ?? '';
  late Uri api;
  late _Network network;
  late SupabaseClient device;
  late SupabaseClient otherDevice;
  var otherDeviceReady = false;
  late AppUser user;

  setUpAll(() async {
    api = _localApi();
    network = _Network(rawNetwork, api.origin);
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
    device = Supabase.instance.client;
    final signedIn = await device.auth.signInWithPassword(
      email: email,
      password: password,
    );
    user = AppUser.fromSession(signedIn.session);
    otherDevice = SupabaseClient(
      api.origin,
      env['MONEKO_LOCAL_ANON_KEY']!,
      httpClient: otherDeviceHttp,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    otherDeviceReady = true;
    await otherDevice.auth.signInWithPassword(email: email, password: password);
  });

  tearDownAll(() async {
    if (otherDeviceReady) await otherDevice.dispose();
    await Supabase.instance.dispose();
    rawNetwork.close();
    otherDeviceHttp.close();
  });

  setUp(() {
    network.offline = false;
    network.held.clear();
    network.requests.clear();
  });

  Future<(MonekoDatabase, ProviderContainer)> mountDevice(
    String name, {
    AppUser? owner,
  }) async {
    final account = owner ?? user;
    final folder = await Directory.systemTemp.createTemp('moneko-$name-');
    addTearDown(() => folder.delete(recursive: true));
    final database = MonekoDatabase.fromExistingDatabaseForTesting(
      sqlite3.open('${folder.path}/device.sqlite'),
    )..bindTransactionSession(account.uid);
    final container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((_) async => database),
        authProvider.overrideWith(() => _FixtureAuth(account)),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    return (database, container);
  }

  Future<ExpenseEntry> saveOnline(int cents, String day) async {
    final saved = await otherDevice.functions.invoke(
      'save-expense',
      body: {
        'amount': cents / 100,
        'category': 'groceries',
        'categoryAlreadyResolved': true,
        'currency': 'EUR',
        'date': day,
        'accountId': null,
        'idempotencyKey': const Uuid().v4(),
      },
    );
    expect(saved.data['success'], isTrue);
    return ExpenseEntry.fromJson(saved.data['data'] as Map<String, dynamic>);
  }

  /// The edit screen's write: the stored row is the edit's original.
  Future<String> editLocally(
    MonekoDatabase database,
    String id,
    Map<String, dynamic> updates,
  ) async {
    final stored = (await database.getTransactionByIdOrClientRecordId(id))!;
    final metadata = buildTransactionMutationMetadataForRecord(
      clientRecordId: id,
      operation: 'update_transaction',
    );
    await database.writeOptimisticTransactionUpdate(
      originalEntry: stored,
      updatedEntry: applyTransactionUpdate(stored, updates),
      clientMutationId: metadata.clientMutationId,
      payload: {
        ...metadata.toRequestJson(),
        'userId': user.uid,
        'expenseId': id,
        'updates': updates,
      },
    );
    return metadata.clientMutationId;
  }

  Future<Map<String, dynamic>> serverRow(String id) async =>
      (await otherDevice
              .from('expenses')
              .select('id,amount_cents,category')
              .eq('id', id))
          .single;

  test('an older edit whose reply arrives after a newer local edit does not '
      'overwrite it, locally or on the server', () async {
    final original = await saveOnline(1000, '2026-11-09');
    final (database, container) = await mountDevice('ordering');
    await database.upsertTransactions([original]);
    await editLocally(database, original.id, {'amount_cents': 1500});

    final first = network.hold('update-expense');
    final second = network.hold('update-expense');
    final coordinator = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    final drain = coordinator.drainOutbox();
    await first.reached.future;
    expect((await serverRow(original.id))['amount_cents'], 1500);

    // The user edits again while the first reply is still in flight.
    await editLocally(database, original.id, {'amount_cents': 1800});
    first.release.complete();
    await second.reached.future;
    final shown = (await database.getTransactionByIdOrClientRecordId(
      original.id,
    ))!;
    expect(
      shown.amountCents,
      1800,
      reason: 'the older reply must not replace the newer local edit',
    );
    second.release.complete();
    await drain;
    expect(
      network.requests.where((name) => name == 'update-expense'),
      hasLength(2),
    );

    expect((await serverRow(original.id))['amount_cents'], 1800);
    final settled = (await database.getTransactionByIdOrClientRecordId(
      original.id,
    ))!;
    expect(settled.amountCents, 1800);
    expect(
      await database.getActiveManualTransactionMutations(user.uid),
      isEmpty,
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'concurrent drains of one queued create send it once and store one row',
    () async {
      final (database, container) = await mountDevice('drains');
      final optimisticId = makeOptimisticTransactionId();
      final metadata = buildTransactionMutationMetadata(optimisticId);
      await database.writeOptimisticTransaction(
        entry: ExpenseEntry(
          id: optimisticId,
          userId: user.uid,
          amountCents: 2600,
          currency: 'EUR',
          date: DateTime(2026, 11, 11),
          createdAt: DateTime.now(),
          category: 'groceries',
        ),
        clientMutationId: metadata.clientMutationId,
        operation: 'create',
        payload: {
          'functionName': 'save-expense',
          'requestBody': {
            'userId': user.uid,
            'amount': 26.0,
            'category': 'groceries',
            'categoryAlreadyResolved': true,
            'currency': 'EUR',
            'date': '2026-11-11',
            'accountId': null,
            ...metadata.toRequestJson(),
          },
        },
      );
      final reply = network.hold('save-expense');
      final coordinator = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      final drainer = container.read(mobileOutboxDrainerProvider);
      // App resume, tab switch and the post-save drain race each other.
      final drains = [
        drainer.drain(),
        coordinator.drainOutbox(),
        drainer.drain(),
        coordinator.drainOutbox(),
      ];
      await reply.reached.future;
      reply.release.complete();
      await Future.wait(drains);

      expect(
        network.requests.where((name) => name == 'save-expense'),
        hasLength(1),
      );
      final server = await otherDevice
          .from('expenses')
          .select('id,amount_cents')
          .eq('idempotency_key', metadata.idempotencyKey);
      expect(server, hasLength(1));
      final local = await database.getTransactionsFeedItems(
        LocalTransactionsFeedQuery(
          userId: user.uid,
          householdId: null,
          currency: 'EUR',
          startDate: DateTime(2026, 11, 11),
          endDate: DateTime(2026, 11, 11),
        ),
      );
      expect(local.map((row) => [row.id, row.amountCents]), [
        [server.single['id'], 2600],
      ]);
      expect((await database.getOutboxMutations()).map((row) => row.status), [
        localMutationStatusSynced,
      ]);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('another device edits and deletes; the delta converges without losing '
      'confirmed rows or this device\'s pending edit', () async {
    final edited = await saveOnline(1100, '2026-11-13');
    final removed = await saveOnline(1200, '2026-11-13');
    final kept = await saveOnline(1300, '2026-11-13');
    final pending = await saveOnline(1400, '2026-11-13');
    final ids = {edited.id, removed.id, kept.id, pending.id};
    final (database, container) = await mountDevice('delta');
    final sync = await container.read(mobileSyncServiceProvider.future);
    final day = DateTime(2026, 11, 13);
    final feed = LocalTransactionsFeedQuery(
      userId: user.uid,
      householdId: null,
      currency: 'EUR',
      startDate: day,
      endDate: day,
    );
    Future<Map<String, (int, String?)>> local() async => {
      for (final row in await database.getTransactionsFeedItems(feed))
        if (ids.contains(row.id)) row.id: (row.amountCents, row.category),
    };

    await sync.sync(userId: user.uid);
    expect((await local()).keys.toSet(), ids);

    // This device edits one row offline: the category only.
    network.offline = true;
    await editLocally(database, pending.id, {'category': 'restaurants'});
    final coordinator = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    expect(await coordinator.drainOutbox(), 0);

    // Another device edits two rows (one of them this device's pending row)
    // and deletes a third.
    for (final (id, cents) in [(edited.id, 2100), (pending.id, 2400)]) {
      final reply = await otherDevice.functions.invoke(
        'update-expense',
        body: {
          'expenseId': id,
          'updates': {'amount_cents': cents},
        },
      );
      expect(reply.data['success'], isTrue);
    }
    final deleted = await otherDevice.functions.invoke(
      'delete-expense',
      body: {'expenseIds': removed.id},
    );
    expect(deleted.data['success'], isTrue);

    network.offline = false;
    await sync.sync(userId: user.uid);
    expect(await local(), {
      edited.id: (2100, 'groceries'),
      kept.id: (1300, 'groceries'),
      pending.id: (1400, 'restaurants'),
    }, reason: 'the delta must not replace a row with a pending edit');

    await _waitForRetries(database);
    await coordinator.drainOutbox();
    expect(
      await database.getActiveManualTransactionMutations(user.uid),
      isEmpty,
    );
    // Different fields: both edits stand.
    expect(await serverRow(pending.id), {
      'id': pending.id,
      'amount_cents': 2400,
      'category': 'restaurants',
    });
    await sync.sync(userId: user.uid);
    expect(await local(), {
      edited.id: (2100, 'groceries'),
      kept.id: (1300, 'groceries'),
      pending.id: (2400, 'restaurants'),
    });
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'queued creates in two Spaces stay in their own Space through the sync',
    () async {
      // A free account owns one shared Space, so this runs as its own new
      // account instead of the shared fixture account.
      final freshEmail = 'mobile-space-${const Uuid().v4()}@example.test';
      final freshPassword = const Uuid().v4();
      await device.auth.signUp(email: freshEmail, password: freshPassword);
      final fresh = await device.auth.signInWithPassword(
        email: freshEmail,
        password: freshPassword,
      );
      addTearDown(
        () => device.auth.signInWithPassword(email: email, password: password),
      );
      final owner = AppUser.fromSession(fresh.session);
      expect(owner.uid, isNot(user.uid));
      final household = await device
          .from('households')
          .insert({
            'name': 'Mobile outbox contract Space',
            'owner_id': owner.uid,
            'currency': 'EUR',
          })
          .select('id')
          .single();
      final householdId = household['id'] as String;
      final (database, container) = await mountDevice('spaces', owner: owner);
      final day = DateTime(2026, 11, 17);
      LocalTransactionsFeedQuery feed(String? scope) =>
          LocalTransactionsFeedQuery(
            userId: owner.uid,
            householdId: scope,
            currency: 'EUR',
            startDate: day,
            endDate: day,
          );
      network.offline = true;
      final keys = <String?, String>{};
      for (final (scope, cents) in [(null, 5100), (householdId, 5200)]) {
        final optimisticId = makeOptimisticTransactionId();
        final metadata = buildTransactionMutationMetadata(optimisticId);
        keys[scope] = metadata.idempotencyKey;
        await database.writeOptimisticTransaction(
          entry: ExpenseEntry(
            id: optimisticId,
            userId: owner.uid,
            householdId: scope,
            amountCents: cents,
            currency: 'EUR',
            date: day,
            createdAt: DateTime.now(),
            category: 'groceries',
          ),
          clientMutationId: metadata.clientMutationId,
          operation: 'create',
          payload: {
            'functionName': 'save-expense',
            'requestBody': {
              'userId': owner.uid,
              'amount': cents / 100,
              'category': 'groceries',
              'categoryAlreadyResolved': true,
              'currency': 'EUR',
              'date': '2026-11-17',
              'accountId': null,
              if (scope != null) ...{
                'householdId': scope,
                'isPortfolio': false,
              },
              ...metadata.toRequestJson(),
            },
          },
        );
      }
      Future<List<int>> amounts(String? scope) async => [
        for (final row in await database.getTransactionsFeedItems(feed(scope)))
          row.amountCents,
      ];
      // Switching Space shows each queued row only in its own Space.
      expect(await amounts(null), [5100]);
      expect(await amounts(householdId), [5200]);
      final coordinator = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      expect(await coordinator.drainOutbox(), 0);

      network.offline = false;
      await _waitForRetries(database);
      await container.read(mobileOutboxDrainerProvider).drain();
      expect(
        (await database.getOutboxMutations()).map((row) => row.status),
        everyElement(localMutationStatusSynced),
      );
      for (final MapEntry(key: scope, value: key) in keys.entries) {
        final rows = await device
            .from('expenses')
            .select('household_id')
            .eq('idempotency_key', key);
        expect(rows, [
          {'household_id': scope},
        ]);
      }
      expect(await amounts(null), [5100]);
      expect(await amounts(householdId), [5200]);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  // Runs last: it revokes this device's session and signs in again.
  test(
    'a revoked session keeps the queued edit without spending an attempt and '
    'sends it after the next sign-in',
    () async {
      final original = await saveOnline(1700, '2026-11-15');
      final (database, container) = await mountDevice('session');
      await database.upsertTransactions([original]);
      final mutationId = await editLocally(database, original.id, {
        'amount_cents': 1750,
      });

      // The user signs this device out elsewhere: the server ends the session
      // while the device still holds its tokens.
      final revoked = await rawNetwork.post(
        Uri.parse('${api.origin}/auth/v1/logout?scope=local'),
        headers: {
          'apikey': env['MONEKO_LOCAL_ANON_KEY']!,
          'Authorization': 'Bearer ${device.auth.currentSession!.accessToken}',
        },
      );
      expect(revoked.statusCode, inInclusiveRange(200, 204));

      final coordinator = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      // The rejected token, then (if the SDK dropped it) the missing session.
      for (var attempt = 0; attempt < 2; attempt++) {
        expect(await coordinator.drainOutbox(), 0);
        final queued = (await database.getOutboxMutations()).single;
        expect(queued.clientMutationId, mutationId);
        expect(
          queued.status,
          localMutationStatusQueued,
          reason: '${queued.lastError}',
        );
        expect(queued.attemptCount, 0, reason: 'authentication is no attempt');
      }
      expect(
        (await database.getTransactionByIdOrClientRecordId(
          original.id,
        ))!.amountCents,
        1750,
      );
      expect((await serverRow(original.id))['amount_cents'], 1700);
      expect(coordinator.isAwaitingSession!(), isTrue);
      // A further drain under the rejected session sends nothing.
      network.requests.clear();
      expect(await coordinator.drainOutbox(), 0);
      expect(network.requests, isEmpty);

      await device.auth.signInWithPassword(email: email, password: password);
      expect(coordinator.isAwaitingSession!(), isFalse);
      await container.read(mobileOutboxDrainerProvider).drain();
      expect(
        await database.getActiveManualTransactionMutations(user.uid),
        isEmpty,
      );
      expect((await serverRow(original.id))['amount_cents'], 1750);
      final settled = (await database.getTransactionByIdOrClientRecordId(
        original.id,
      ))!;
      expect(settled.amountCents, 1750);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
