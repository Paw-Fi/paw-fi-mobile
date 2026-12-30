import 'dart:async';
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
import 'package:moneko/core/sync/mobile_sync_service.dart';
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
// disposable stack, for an account of its own so the whole local copy can be
// compared with the server. Only the network is faulted, at the HTTP client.

class _FixtureAuth extends Auth {
  _FixtureAuth(this.user);

  final AppUser user;

  @override
  AppUser build() => user;
}

/// A reply the server has already produced, held back from the device.
class _HeldReply {
  final reached = Completer<void>();
  final release = Completer<void>();
}

/// Device network: offline, a reply lost after the server committed it, or a
/// reply held back until released. Edge Functions and RPCs are named by their
/// last path segment.
class _Network extends http.BaseClient {
  _Network(this.inner, this.origin);

  final http.Client inner;
  final String origin;
  bool offline = false;
  final loseNextReply = <String>{};
  final held = <String, List<_HeldReply>>{};
  final replies = <(String, int, Map<String, dynamic>?)>[];

  _HeldReply hold(String name) {
    final reply = _HeldReply();
    held.putIfAbsent(name, () => []).add(reply);
    return reply;
  }

  static String? _nameOf(Uri url) {
    for (final prefix in const ['/functions/v1/', '/rest/v1/rpc/']) {
      if (url.path.startsWith(prefix)) return url.path.substring(prefix.length);
    }
    return null;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.url.origin, origin);
    if (offline) throw const SocketException('Synthetic offline device');
    request.followRedirects = false;
    final response = await inner.send(request);
    final name = _nameOf(request.url);
    if (name == null) return response;
    final bytes = await response.stream.toBytes();
    Map<String, dynamic>? body;
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map<String, dynamic>) body = decoded;
    } catch (_) {}
    replies.add((name, response.statusCode, body));
    if (loseNextReply.remove(name)) {
      throw const SocketException('Synthetic connection loss after commit');
    }
    final queue = held[name];
    if (queue != null && queue.isNotEmpty) {
      final reply = queue.removeAt(0);
      reply.reached.complete();
      await reply.release.future;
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

  List<(int, Map<String, dynamic>?)> repliesOf(String name) => [
    for (final reply in replies)
      if (reply.$1 == name) (reply.$2, reply.$3),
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
    // An account of its own: other contract files write to the shared
    // fixture account concurrently, and this file compares whole copies.
    final email = 'mobile-converge-${const Uuid().v4()}@example.test';
    final password = const Uuid().v4();
    await device.auth.signUp(email: email, password: password);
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
    deviceHttp.close();
    otherDeviceHttp.close();
  });

  setUp(() {
    network.offline = false;
    network.loseNextReply.clear();
    network.held.clear();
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
    int cents,
    String day, {
    String currency = 'EUR',
  }) async {
    final saved = await otherDevice.functions.invoke(
      'save-expense',
      body: {
        'amount': cents / 100,
        'category': 'groceries',
        'categoryAlreadyResolved': true,
        'currency': currency,
        'date': day,
        'accountId': null,
        'idempotencyKey': const Uuid().v4(),
      },
    );
    expect(saved.data['success'], isTrue);
    return ExpenseEntry.fromJson(saved.data['data'] as Map<String, dynamic>);
  }

  Future<void> editOnline(String id, Map<String, dynamic> updates) async {
    final reply = await otherDevice.functions.invoke(
      'update-expense',
      body: {'expenseId': id, 'updates': updates},
    );
    expect(reply.data['success'], isTrue);
  }

  Future<void> deleteOnline(String id) async {
    final reply = await otherDevice.functions.invoke(
      'delete-expense',
      body: {'expenseIds': id},
    );
    expect(reply.data['success'], isTrue);
    expect(reply.data['deletedCount'], 1);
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

  /// Every Personal transaction the server holds for the account:
  /// id -> [amount, currency, wallet, revision].
  Future<Map<String, List<Object?>>> serverCopy() async {
    final rows = await otherDevice
        .from('expenses')
        .select('id,amount_cents,currency,account_id,sync_revision')
        .eq('user_id', user.uid)
        .isFilter('household_id', null)
        .isFilter('deleted_at', null);
    return {
      for (final row in rows)
        row['id'] as String: [
          row['amount_cents'],
          row['currency'],
          row['account_id'],
          row['sync_revision'],
        ],
    };
  }

  /// The device's confirmed Personal copy in the same shape.
  Future<Map<String, List<Object?>>> localCopy(MonekoDatabase database) async {
    final records = database.localSyncScopeRecords(
      scopeKey: localScopeKey(userId: user.uid, householdId: null),
      kind: LocalSyncScopeKind.transactions,
    );
    return {
      for (final MapEntry(key: id, value: revision) in records.entries)
        id: await () async {
          final row = (await database.getTransactionByIdOrClientRecordId(id))!;
          return [row.amountCents, row.currency, row.walletId, revision];
        }(),
    };
  }

  /// After every queued write settled and a pull, the device holds exactly
  /// what the server holds: no lost confirmed row, no ghost, no stale value.
  Future<void> expectConverged(
    MonekoDatabase database,
    ProviderContainer container,
  ) async {
    expect(
      await database.getActiveManualTransactionMutations(user.uid),
      isEmpty,
    );
    expect(database.hasUnsettledTransactionWrites(), isFalse);
    final sync = await container.read(mobileSyncServiceProvider.future);
    final result = await sync.sync(userId: user.uid);
    expect(result.finished, isTrue);
    expect(await localCopy(database), await serverCopy());
  }

  LocalTransactionsFeedQuery feedOn(DateTime day, {String currency = 'EUR'}) =>
      LocalTransactionsFeedQuery(
        userId: user.uid,
        householdId: null,
        currency: currency,
        startDate: day,
        endDate: day,
      );

  test('a queued edit of a row another device deleted does not bring the row '
      'back after the delta has already removed it', () async {
    final day = DateTime(2026, 10, 12);
    final removed = await saveOnline(3300, '2026-10-12');
    final kept = await saveOnline(3400, '2026-10-12');
    final folder = await tempFolder('ghost');
    final database = open(folder);
    addTearDown(database.close);
    final container = mount(database);
    addTearDown(container.dispose);
    final errors = <AppMutationErrorEvent>[];
    container.listen(appMutationErrorProvider, (_, next) {
      if (next != null) errors.add(next);
    });
    final sync = await container.read(mobileSyncServiceProvider.future);
    await sync.sync(userId: user.uid);
    expect(
      (await database.getTransactionsFeedItems(feedOn(day))).map((e) => e.id),
      unorderedEquals([removed.id, kept.id]),
    );

    // The edit is queued while the device is offline: it waits for a retry.
    network.offline = true;
    await editLocally(database, removed.id, {'amount_cents': 3500});
    final coordinator = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    expect(await coordinator.drainOutbox(), 0);
    expect(
      (await database.getOutboxMutations()).single.status,
      localMutationStatusFailed,
    );

    // Another device deletes the row meanwhile.
    await deleteOnline(removed.id);

    // Back online, the resync pulls before the edit's retry is due: the
    // removal reaches a row that still has the pending edit.
    network.offline = false;
    await sync.sync(userId: user.uid);
    await _waitForRetries(database);
    await coordinator.drainOutbox();
    final rejected = network.repliesOf('update-expense').single;
    expect(rejected.$1, 404);
    expect(rejected.$2?['code'], 'NOT_FOUND');
    expect(
      (await database.getOutboxMutations()).single.status,
      localMutationStatusCancelled,
      reason: 'the rejection is final, never retried',
    );

    expect(
      await database.getTransactionByIdOrClientRecordId(
        removed.id,
        visibleOnly: true,
      ),
      isNull,
      reason: 'a row the server deleted must not be restored as confirmed',
    );
    expect(
      (await database.getTransactionsFeedItems(feedOn(day))).map((e) => e.id),
      [kept.id],
    );
    expect(errors.map((event) => event.ownerId), everyElement(user.uid));
    await expectConverged(database, container);
    expect(
      (await database.getTransactionsFeedItems(feedOn(day))).map((e) => e.id),
      [kept.id],
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a rejected queued edit restores the newest confirmed row, not the '
      'stale copy it was made from', () async {
    final day = DateTime(2026, 10, 13);
    final original = await saveOnline(3600, '2026-10-13');
    final folder = await tempFolder('stale-rollback');
    final database = open(folder);
    addTearDown(database.close);
    final container = mount(database);
    addTearDown(container.dispose);
    final errors = <AppMutationErrorEvent>[];
    container.listen(appMutationErrorProvider, (_, next) {
      if (next != null) errors.add(next);
    });
    final sync = await container.read(mobileSyncServiceProvider.future);
    await sync.sync(userId: user.uid);

    // An offline edit the server will refuse (merchant over 255 characters).
    network.offline = true;
    await editLocally(database, original.id, {'merchant': 'm' * 300});
    final coordinator = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    expect(await coordinator.drainOutbox(), 0);

    // Another device changes the amount; this device's pull carries that
    // change while the edit is still pending, so the row is left alone.
    await editOnline(original.id, {'amount_cents': 3700});
    network.offline = false;
    await sync.sync(userId: user.uid);
    await _waitForRetries(database);
    await coordinator.drainOutbox();
    expect(
      network.repliesOf('update-expense').single.$2?['code'],
      'VALIDATION_ERROR',
    );
    expect(
      errors.map((event) => event.feature),
      contains(transactionEditErrorFeature),
      reason: 'the refused edit is reported',
    );

    final restored = (await database.getTransactionByIdOrClientRecordId(
      original.id,
    ))!;
    expect(
      restored.amountCents,
      3700,
      reason: 'the rollback must not bring back the pre-edit amount',
    );
    expect(restored.merchant, original.merchant);
    expect(
      (await database.getTransactionsFeedItems(
        feedOn(day),
      )).map((row) => [row.id, row.amountCents]),
      [
        [original.id, 3700],
      ],
    );
    await expectConverged(database, container);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a paged pull cut off mid-way resumes after a restart and converges '
      'with the writes made between its pages', () async {
    final day = DateTime(2026, 10, 14);
    final seeded = [
      await saveOnline(1001, '2026-10-14'),
      await saveOnline(1002, '2026-10-14'),
      await saveOnline(1003, '2026-10-14', currency: 'USD'),
      await saveOnline(1004, '2026-10-14'),
      await saveOnline(1005, '2026-10-14'),
    ];
    final folder = await tempFolder('paged');
    late ExpenseEntry createdBetweenPages;
    late String editedBetweenPages;
    late String deletedBetweenPages;
    var pages = 0;

    final disk = open(folder);
    try {
      final interrupted = MobileSyncService(
        database: disk,
        pageSize: 2,
        fetchIndex: supabaseMobileSyncIndexFetcher,
        fetchRows: supabaseMobileSyncRowsFetcher,
        dropStoredViews: (_) async {},
        fetchPage:
            ({
              required userId,
              required cursor,
              required afterRevision,
              required afterId,
              required limit,
              required verify,
            }) async {
              final page = await supabaseMobileSyncPullFetcher(
                userId: userId,
                cursor: cursor,
                afterRevision: afterRevision,
                afterId: afterId,
                limit: limit,
                verify: verify,
              );
              if (++pages == 1) {
                expect(page.hasMore, isTrue);
                // Between this page and the next, another device edits a row
                // this page delivered, deletes one it has not delivered yet
                // and adds one; then this device loses the network.
                final delivered = page.transactions.first;
                final notYet = seeded.lastWhere(
                  (row) => !page.transactions.any((e) => e.id == row.id),
                );
                editedBetweenPages = delivered.id;
                deletedBetweenPages = notYet.id;
                await editOnline(delivered.id, {'amount_cents': 2222});
                await deleteOnline(notYet.id);
                createdBetweenPages = await saveOnline(1006, '2026-10-14');
                network.offline = true;
              }
              return page;
            },
      );
      await expectLater(
        interrupted.sync(userId: user.uid),
        throwsA(anything),
        reason: 'the second page never arrives',
      );
      expect(
        disk.mobileSyncState(user.uid).resume,
        isNotNull,
        reason: 'the pull records where it stopped',
      );
    } finally {
      await disk.close();
    }

    // The app restarts online and continues the pull.
    network.offline = false;
    final reopened = open(folder);
    addTearDown(reopened.close);
    final mounted = mount(reopened);
    addTearDown(mounted.dispose);
    final sync = await mounted.read(mobileSyncServiceProvider.future);
    final result = await sync.sync(userId: user.uid);
    expect(result.finished, isTrue);
    expect(
      result.verified,
      isTrue,
      reason: 'the digest of every Space matches the server',
    );
    expect(reopened.mobileSyncState(user.uid).resume, isNull);

    // Earlier tests of this file use the same account on other days.
    final expected = {
      for (final row in seeded)
        if (row.id != deletedBetweenPages)
          row.id: row.id == editedBetweenPages ? 2222 : row.amountCents,
      createdBetweenPages.id: 1006,
    };
    expect(
      expected,
      hasLength(5),
      reason: 'five seeded, one deleted, one added',
    );
    final server = await serverCopy();
    expect(server.containsKey(deletedBetweenPages), isFalse);
    expect({for (final id in expected.keys) id: server[id]?.first}, expected);
    expect(await localCopy(reopened), server);
    final eur = await reopened.getTransactionsFeedItems(feedOn(day));
    final usd = await reopened.getTransactionsFeedItems(
      feedOn(day, currency: 'USD'),
    );
    expect({
      for (final row in [...eur, ...usd]) row.id: row.amountCents,
    }, expected);
    expect(usd.map((row) => row.currency).toSet(), {'USD'});
    await expectConverged(reopened, mounted);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a pull reply older than a confirmed local edit does not revert the '
      'edit', () async {
    final day = DateTime(2026, 10, 16);
    final original = await saveOnline(4000, '2026-10-16');
    final folder = await tempFolder('stale-pull');
    final database = open(folder);
    addTearDown(database.close);
    final container = mount(database);
    addTearDown(container.dispose);
    final sync = await container.read(mobileSyncServiceProvider.future);
    await sync.sync(userId: user.uid);

    // Another device's edit (another field, so both edits stand) is what the
    // next pull will carry.
    await editOnline(original.id, {'category': 'restaurants'});
    final stale = network.hold('mobile_sync_pull_v1');
    final pull = sync.sync(userId: user.uid);
    await stale.reached.future;

    // While that reply is in flight the user edits the row on this device
    // and the edit is confirmed.
    await editLocally(database, original.id, {'amount_cents': 4200});
    final coordinator = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    await coordinator.drainOutbox();
    expect(
      await database.getActiveManualTransactionMutations(user.uid),
      isEmpty,
    );
    final confirmed = network.repliesOf('update-expense').single.$2?['data'];
    expect(
      (confirmed as Map)['sync_revision'],
      isA<int>(),
      reason: 'the reply names the revision it confirmed',
    );
    final stored = (await database.getTransactionByIdOrClientRecordId(
      original.id,
    ))!;
    expect(
      network.repliesOf('update-expense').single.$2?['conflicts'] ??
          const <Object?>[],
      isEmpty,
    );
    expect([stored.amountCents, stored.category], [4200, 'restaurants']);
    expect(stored.syncRevision, confirmed['sync_revision']);

    stale.release.complete();
    await pull;
    expect(
      (await database.getTransactionByIdOrClientRecordId(
        original.id,
      ))!.amountCents,
      4200,
      reason: 'the older server revision must not replace the newer one',
    );
    expect(
      (await database.getTransactionsFeedItems(
        feedOn(day),
      )).map((row) => [row.id, row.amountCents]),
      [
        [original.id, 4200],
      ],
    );
    await expectConverged(database, container);
    expect((await serverCopy())[original.id]?.first, 4200);
    expect(
      (await database.getTransactionByIdOrClientRecordId(
        original.id,
      ))!.category,
      'restaurants',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('an edit whose reply was lost after commit is replayed without a false '
      'conflict notice and without a revert', () async {
    final day = DateTime(2026, 10, 18);
    final original = await saveOnline(5000, '2026-10-18');
    final folder = await tempFolder('lost-edit');
    final database = open(folder);
    addTearDown(database.close);
    final container = mount(database);
    addTearDown(container.dispose);
    final errors = <AppMutationErrorEvent>[];
    container.listen(appMutationErrorProvider, (_, next) {
      if (next != null) errors.add(next);
    });
    final sync = await container.read(mobileSyncServiceProvider.future);
    await sync.sync(userId: user.uid);

    await editLocally(database, original.id, {
      'amount_cents': 5100,
      'category': 'restaurants',
    });
    network.loseNextReply.add('update-expense');
    final coordinator = await container.read(
      mobileOutboxSyncCoordinatorProvider.future,
    );
    expect(await coordinator.drainOutbox(), 0);
    expect(
      (await database.getOutboxMutations()).single.status,
      localMutationStatusFailed,
    );
    expect((await serverCopy())[original.id]?.first, 5100);
    // The delta of the committed edit arrives before the replay.
    await sync.sync(userId: user.uid);
    expect(
      (await database.getTransactionByIdOrClientRecordId(
        original.id,
      ))!.amountCents,
      5100,
    );

    await _waitForRetries(database);
    await container.read(mobileOutboxDrainerProvider).drain();
    final updates = network.repliesOf('update-expense');
    expect(updates, hasLength(2));
    expect(updates.last.$1, 200);
    expect(
      updates.last.$2?['conflicts'] ?? const <Object?>[],
      isEmpty,
      reason: 'the replay matches what the server already holds',
    );
    expect(errors, isEmpty, reason: 'no kept-newer or error notice');
    final local = await database.getTransactionsFeedItems(feedOn(day));
    expect(local.map((row) => [row.id, row.amountCents, row.category]), [
      [original.id, 5100, 'restaurants'],
    ]);
    await expectConverged(database, container);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
