import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/mobile_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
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

/// Device network: offline, or a reply lost after the server committed it.
/// Records every Edge Function reply it delivers or loses.
class _Network extends http.BaseClient {
  _Network(this.inner, this.origin);

  final http.Client inner;
  final String origin;
  bool offline = false;
  final loseNextReply = <String>{};
  final replies = <(String, int, Map<String, dynamic>?)>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.url.origin, origin);
    if (offline) throw const SocketException('Synthetic offline device');
    request.followRedirects = false;
    final response = await inner.send(request);
    const prefix = '/functions/v1/';
    final path = request.url.path;
    if (!path.startsWith(prefix)) return response;
    final function = path.substring(prefix.length);
    final bytes = await response.stream.toBytes();
    Map<String, dynamic>? body;
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map<String, dynamic>) body = decoded;
    } catch (_) {}
    replies.add((function, response.statusCode, body));
    if (loseNextReply.remove(function)) {
      throw const SocketException('Synthetic connection loss after commit');
    }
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

  List<Map<String, dynamic>?> repliesOf(String function) => [
    for (final reply in replies)
      if (reply.$1 == function) reply.$3,
  ];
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

/// Waits until every queued or failed write may be retried.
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
  final deviceHttp = IOClient(HttpClient());
  final otherDeviceHttp = IOClient(HttpClient());
  TestWidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;
  late Uri api;
  late _Network network;
  late SupabaseClient device;
  late SupabaseClient otherDevice;
  var otherDeviceReady = false;
  late AppUser user;

  setUpAll(() async {
    api = _localApi();
    network = _Network(deviceHttp, api.origin);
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
      email: env['MONEKO_LOCAL_EMAIL']!,
      password: env['MONEKO_LOCAL_PASSWORD']!,
    );
    user = AppUser.fromSession(signedIn.session);
    otherDevice = SupabaseClient(
      api.origin,
      env['MONEKO_LOCAL_ANON_KEY']!,
      httpClient: otherDeviceHttp,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    otherDeviceReady = true;
    await otherDevice.auth.signInWithPassword(
      email: env['MONEKO_LOCAL_EMAIL']!,
      password: env['MONEKO_LOCAL_PASSWORD']!,
    );
  });

  tearDownAll(() async {
    if (otherDeviceReady) await otherDevice.dispose();
    await Supabase.instance.dispose();
    deviceHttp.close();
    otherDeviceHttp.close();
  });

  setUp(() {
    network.offline = false;
    network.loseNextReply.clear();
    network.replies.clear();
  });

  Future<Directory> tempFolder(String name) async {
    final folder = await Directory.systemTemp.createTemp('moneko-$name-');
    addTearDown(() => folder.delete(recursive: true));
    return folder;
  }

  MonekoDatabase open(Directory folder) =>
      MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.open('${folder.path}/device.sqlite'),
      )..bindTransactionSession(user.uid);

  ProviderContainer mount(MonekoDatabase database) => ProviderContainer(
    overrides: [
      localDatabaseProvider.overrideWith((_) async => database),
      authProvider.overrideWith(() => _FixtureAuth(user)),
    ],
  );

  Future<ExpenseEntry> saveOnline(
    SupabaseClient client,
    int cents,
    String day,
  ) async {
    final saved = await client.functions.invoke(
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

  Future<List<Map<String, dynamic>>> serverRows(String id) => otherDevice
      .from('expenses')
      .select('id,amount_cents,category,merchant')
      .eq('id', id);

  LocalTransactionsFeedQuery dayFeed(DateTime day) =>
      LocalTransactionsFeedQuery(
        userId: user.uid,
        householdId: null,
        currency: 'EUR',
        startDate: day,
        endDate: day,
      );

  test('an offline delete survives a restart, a stale delta and a lost reply, '
      'and the server deletes the row once', () async {
    final day = DateTime(2026, 11, 3);
    final original = await saveOnline(device, 3100, '2026-11-03');
    final folder = await tempFolder('delete');

    // The device holds the confirmed row through the real delta sync.
    final disk = open(folder);
    final beforeRestart = mount(disk);
    try {
      final sync = await beforeRestart.read(mobileSyncServiceProvider.future);
      await sync.sync(userId: user.uid);
      expect(
        (await disk.getTransactionsFeedItems(dayFeed(day))).map((e) => e.id),
        contains(original.id),
      );

      network.offline = true;
      final metadata = buildTransactionMutationMetadataForRecord(
        clientRecordId: original.id,
        operation: 'delete_transaction',
      );
      final stored = (await disk.getTransactionByIdOrClientRecordId(
        original.id,
      ))!;
      await disk.writeOptimisticTransactionDelete(
        entries: [stored],
        clientMutationId: metadata.clientMutationId,
        payload: {
          ...metadata.toRequestJson(),
          'userId': user.uid,
          'expenseIds': original.id,
        },
        actingUserId: user.uid,
      );
      final coordinator = await beforeRestart.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      expect(await coordinator.drainOutbox(), 0);
      final queued = (await disk.getOutboxMutations()).single;
      expect(queued.operation, 'delete_transaction');
      expect(queued.status, localMutationStatusFailed);
      expect(
        (await disk.getTransactionsFeedItems(dayFeed(day))).map((e) => e.id),
        isNot(contains(original.id)),
      );
    } finally {
      beforeRestart.dispose();
      await disk.close();
    }

    // While this device is away, another device edits the row. Its delta
    // now carries a newer revision of the row this device deleted.
    final edited = await otherDevice.functions.invoke(
      'update-expense',
      body: {
        'expenseId': original.id,
        'updates': {'category': 'restaurants'},
      },
    );
    expect(edited.data['success'], isTrue);

    final reopened = open(folder);
    addTearDown(reopened.close);
    final mounted = mount(reopened);
    addTearDown(mounted.dispose);
    network.offline = false;
    // The stale delta arrives before the queued delete is sent.
    final sync = await mounted.read(mobileSyncServiceProvider.future);
    await sync.sync(userId: user.uid);
    expect(
      await reopened.getTransactionByIdOrClientRecordId(original.id),
      isNull,
      reason: 'a delta must not resurrect a row with a pending delete',
    );

    // The first delete commits but its reply is lost; the replay is a no-op.
    network.loseNextReply.add('delete-expense');
    await _waitForRetries(reopened);
    final coordinator = await mounted.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    expect(await coordinator.drainOutbox(), 0);
    expect(
      (await reopened.getOutboxMutations()).single.status,
      localMutationStatusFailed,
    );
    await _waitForRetries(reopened);
    // The delete dispatcher confirms its outbox row itself.
    await coordinator.drainOutbox();
    final deletes = network.repliesOf('delete-expense');
    expect(deletes, hasLength(2));
    expect(deletes[0]?['deletedCount'], 1);
    expect(deletes[1]?['success'], isTrue);
    expect(deletes[1]?['deletedCount'], 0);
    expect(deletes[1]?['alreadyDeletedCount'], 1);
    expect(
      (await reopened.getOutboxMutations()).single.status,
      localMutationStatusSynced,
    );
    expect(await serverRows(original.id), isEmpty);

    // The removal reaches this device through the delta; nothing returns.
    await sync.sync(userId: user.uid);
    expect(
      await reopened.getTransactionByIdOrClientRecordId(original.id),
      isNull,
    );
    expect(
      (await reopened.getTransactionsFeedItems(dayFeed(day))).map((e) => e.id),
      isNot(contains(original.id)),
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('an offline create edited before its first sync becomes one server row '
      'with the edited values, also across a restart', () async {
    final day = DateTime(2026, 11, 5);
    final folder = await tempFolder('create-edit');
    final optimisticId = makeOptimisticTransactionId();
    final createMetadata = buildTransactionMutationMetadata(optimisticId);
    final entry = ExpenseEntry(
      id: optimisticId,
      userId: user.uid,
      amountCents: 5000,
      currency: 'EUR',
      date: day,
      createdAt: DateTime.now(),
      category: 'groceries',
    );

    final disk = open(folder);
    final beforeRestart = mount(disk);
    try {
      network.offline = true;
      await disk.writeOptimisticTransaction(
        entry: entry,
        clientMutationId: createMetadata.clientMutationId,
        operation: 'create',
        payload: {
          'functionName': 'save-expense',
          'requestBody': {
            'userId': user.uid,
            'amount': 50.0,
            'category': 'groceries',
            'categoryAlreadyResolved': true,
            'currency': 'EUR',
            'date': '2026-11-05',
            'accountId': null,
            ...createMetadata.toRequestJson(),
          },
        },
      );
      // The edit screen opens the pending row as SQLite stores it.
      final pending = (await disk.getTransactionByIdOrClientRecordId(
        optimisticId,
      ))!;
      const updates = {'amount_cents': 6550, 'category': 'restaurants'};
      final editMetadata = buildTransactionMutationMetadataForRecord(
        clientRecordId: optimisticId,
        operation: 'update_transaction',
      );
      await disk.writeOptimisticTransactionUpdate(
        originalEntry: pending,
        updatedEntry: applyTransactionUpdate(pending, updates),
        clientMutationId: editMetadata.clientMutationId,
        payload: {
          ...editMetadata.toRequestJson(),
          'userId': user.uid,
          'expenseId': optimisticId,
          'updates': updates,
        },
      );
      final coordinator = await beforeRestart.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      expect(await coordinator.drainOutbox(), 0);
      final local = await disk.getTransactionsFeedItems(dayFeed(day));
      expect(local.map((row) => [row.id, row.amountCents, row.category]), [
        [optimisticId, 6550, 'restaurants'],
      ]);
    } finally {
      beforeRestart.dispose();
      await disk.close();
    }

    final reopened = open(folder);
    addTearDown(reopened.close);
    final mounted = mount(reopened);
    addTearDown(mounted.dispose);
    network.offline = false;
    final drainer = mounted.read(mobileOutboxDrainerProvider);
    for (var pass = 0; pass < 4; pass++) {
      final active = (await reopened.getOutboxMutations()).where(
        (row) => row.status != localMutationStatusSynced,
      );
      if (active.isEmpty) break;
      await _waitForRetries(reopened);
      await drainer.drain();
    }
    final outbox = await reopened.getOutboxMutations();
    expect(outbox.map((row) => '${row.operation}:${row.status}'), [
      'create:synced',
      'update_transaction:synced',
    ], reason: outbox.map((row) => '${row.lastError}').join('; '));

    final server = await otherDevice
        .from('expenses')
        .select('id,amount_cents,category')
        .eq('idempotency_key', createMetadata.idempotencyKey);
    expect(server, hasLength(1), reason: 'one create, never two');
    expect(server.single['amount_cents'], 6550);
    expect(server.single['category'], 'restaurants');
    final local = await reopened.getTransactionsFeedItems(dayFeed(day));
    expect(local.map((row) => [row.id, row.amountCents, row.category]), [
      [server.single['id'], 6550, 'restaurants'],
    ]);
    expect(
      await reopened.getActiveManualTransactionMutations(user.uid),
      isEmpty,
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'terminal VALIDATION_ERROR rejections: an edit rolls back exactly, a new '
    'entry is held and saved once after its correction',
    () async {
      final day = DateTime(2026, 11, 7);
      final original = await saveOnline(device, 4200, '2026-11-07');
      final folder = await tempFolder('reject');
      final database = open(folder);
      addTearDown(database.close);
      final container = mount(database);
      addTearDown(container.dispose);
      final errors = <AppMutationErrorEvent>[];
      container.listen(appMutationErrorProvider, (_, next) {
        if (next != null) errors.add(next);
      });
      await database.upsertTransactions([original]);
      final tooLong = 'm' * 300;

      // An edit the server rejects (merchant longer than 255 characters).
      final editMetadata = buildTransactionMutationMetadataForRecord(
        clientRecordId: original.id,
        operation: 'update_transaction',
      );
      final updates = {'merchant': tooLong, 'amount_cents': 9900};
      await database.writeOptimisticTransactionUpdate(
        originalEntry: original,
        updatedEntry: applyTransactionUpdate(original, updates),
        clientMutationId: editMetadata.clientMutationId,
        payload: {
          ...editMetadata.toRequestJson(),
          'userId': user.uid,
          'expenseId': original.id,
          'updates': updates,
        },
      );
      // A create the server rejects for the same reason.
      final optimisticId = makeOptimisticTransactionId();
      final createMetadata = buildTransactionMutationMetadata(optimisticId);
      await database.writeOptimisticTransaction(
        entry: ExpenseEntry(
          id: optimisticId,
          userId: user.uid,
          amountCents: 700,
          currency: 'EUR',
          date: day,
          createdAt: DateTime.now(),
          category: 'groceries',
          merchant: tooLong,
        ),
        clientMutationId: createMetadata.clientMutationId,
        operation: 'create',
        payload: {
          'functionName': 'save-expense',
          'requestBody': {
            'userId': user.uid,
            'amount': 7.0,
            'category': 'groceries',
            'categoryAlreadyResolved': true,
            'currency': 'EUR',
            'date': '2026-11-07',
            'accountId': null,
            'merchant': tooLong,
            ...createMetadata.toRequestJson(),
          },
        },
      );
      expect(
        (await database.getTransactionsFeedItems(
          dayFeed(day),
        )).map((e) => e.id).toSet(),
        {original.id, optimisticId},
      );

      final coordinator = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      network.replies.clear(); // drop the seeding save's reply
      expect(await coordinator.drainOutbox(), 0);

      expect(
        network.repliesOf('update-expense').single?['code'],
        'VALIDATION_ERROR',
      );
      expect(
        network.repliesOf('save-expense').single?['code'],
        'VALIDATION_ERROR',
      );
      final outbox = await database.getOutboxMutations();
      expect(
        {for (final row in outbox) row.operation: row.status},
        {
          'update_transaction': localMutationStatusCancelled,
          'create': localMutationStatusNeedsReview,
        },
      );
      final restored = (await database.getTransactionByIdOrClientRecordId(
        original.id,
      ))!;
      expect(restored.amountCents, 4200);
      expect(restored.merchant, original.merchant);
      // The refused entry keeps what the user entered (owner decision
      // 2026-12-23).
      final kept = (await database.getTransactionByIdOrClientRecordId(
        optimisticId,
        visibleOnly: true,
      ))!;
      expect(kept.amountCents, 700);
      expect(kept.merchant, tooLong);
      expect(
        (await database.getTransactionsFeedItems(
          dayFeed(day),
        )).map((e) => e.id),
        [original.id],
      );
      expect(
        await database.getActiveManualTransactionMutations(user.uid),
        isEmpty,
      );
      expect(errors.map((event) => event.feature).toSet(), {
        transactionEditErrorFeature,
        pocketSaveRejectedFeature,
      });
      expect(errors.map((event) => event.ownerId), everyElement(user.uid));
      expect(await serverRows(original.id), [
        {
          'id': original.id,
          'amount_cents': 4200,
          'category': 'groceries',
          'merchant': original.merchant,
        },
      ]);
      Future<List<Map<String, dynamic>>> savedCreates() => otherDevice
          .from('expenses')
          .select('amount_cents,merchant')
          .eq('idempotency_key', createMetadata.idempotencyKey);
      expect(await savedCreates(), isEmpty);

      // Not sent again by itself.
      await coordinator.drainOutbox();
      expect(network.repliesOf('save-expense'), hasLength(1));

      // Corrected under the same save key: saved once, also when the reply is
      // lost after the server stored it.
      final held = (await container
          .read(pocketSaveReviewProvider)
          .find(transactionId: optimisticId))!;
      final payload = jsonDecode(held.payloadJson) as Map<String, dynamic>;
      expect(
        await database.requeueReviewedTransactionCreate(
          clientMutationId: held.clientMutationId,
          expectedPayloadJson: held.payloadJson,
          payload: {
            ...payload,
            'requestBody': {
              ...payload['requestBody'] as Map<String, dynamic>,
              'merchant': 'Corrected',
            },
          },
          entry: kept.copyWith(merchant: 'Corrected'),
        ),
        isTrue,
      );
      network.loseNextReply.add('save-expense');
      await coordinator.drainOutbox();
      await SyncCoordinator(
        database: database,
        dispatchMutation: coordinator.dispatchMutation,
        onMutationCancelled: coordinator.onMutationCancelled,
        onMutationNeedsReview: coordinator.onMutationNeedsReview,
        now: () => DateTime.now().add(const Duration(hours: 1)),
      ).drainOutbox();
      expect(network.repliesOf('save-expense'), hasLength(3));
      expect(await savedCreates(), [
        {'amount_cents': 700, 'merchant': 'Corrected'},
      ]);
      expect(await database.getReviewedTransactionCreates(user.uid), isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
