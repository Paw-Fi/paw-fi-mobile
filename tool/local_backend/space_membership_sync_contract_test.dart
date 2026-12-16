import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/mobile_sync_provider.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/models/transaction_update_projection.dart';
import 'package:moneko/features/home/presentation/state/ai_quick_log.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

// Opt-in live contract (run by moneko-web/supabase/tests/local): offline
// work in a Shared Space whose membership changes before the device
// reconnects, and gateway errors that arrive after the server committed.
// Production MonekoDatabase, outbox drainer and pull; only the network is
// faulted, at the HTTP client.

class _FixtureAuth extends Auth {
  _FixtureAuth(this.user);

  final AppUser user;

  @override
  AppUser build() => user;
}

/// Device network: offline, or a gateway error in place of the reply of a
/// request the server has already handled.
class _Network extends http.BaseClient {
  _Network(this.inner);

  final http.Client inner;
  bool offline = false;
  final gatewayErrorAfterCommit = <String, int>{};
  final calls = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (offline) throw const SocketException('Synthetic offline device');
    final path = request.url.path;
    final name = path.startsWith('/functions/v1/')
        ? path.substring('/functions/v1/'.length)
        : null;
    final response = await inner.send(request);
    if (name == null) return response;
    calls.add(name);
    final status = gatewayErrorAfterCommit.remove(name);
    if (status == null) return response;
    await response.stream.drain<void>();
    return http.StreamedResponse(
      http.ByteStream.fromBytes('upstream timed out'.codeUnits),
      status,
      request: request,
    );
  }
}

Uri _localApi() {
  final api = Uri.parse(Platform.environment['MONEKO_LOCAL_API'] ?? '');
  if (api.scheme != 'http' || api.host != '127.0.0.1' || !api.hasPort) {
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

  setUp(() {
    network.offline = false;
    network.gatewayErrorAfterCommit.clear();
    network.calls.clear();
  });

  /// A signed-in account on a client of its own; [onDevice] also signs the
  /// device in as it.
  Future<(SupabaseClient, AppUser)> account(
    String label, {
    bool onDevice = false,
  }) async {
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
    final email = 'mobile-space-sync-$label-${const Uuid().v4()}@example.test';
    final password = const Uuid().v4();
    await client.auth.signUp(email: email, password: password);
    final session = await client.auth.signInWithPassword(
      email: email,
      password: password,
    );
    if (onDevice) {
      await Supabase.instance.client.auth.signInWithPassword(
        email: email,
        password: password,
      );
    }
    return (client, AppUser.fromSession(session.session));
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

  Future<String> saveOnline(
    SupabaseClient client,
    int cents,
    String day, {
    String? household,
    String currency = 'EUR',
  }) async {
    final data = await invoke(client, 'save-expense', {
      'amount': cents / 100,
      'category': 'groceries',
      'categoryAlreadyResolved': true,
      'currency': currency,
      'date': day,
      'accountId': null,
      if (household != null) ...{
        'householdId': household,
        'isPortfolio': false,
      },
      'idempotencyKey': const Uuid().v4(),
    });
    return (data['data'] as Map<String, dynamic>)['id'] as String;
  }

  Future<(MonekoDatabase, ProviderContainer, List<AppMutationErrorEvent>)>
  mountDevice(AppUser user) async {
    final folder = await Directory.systemTemp.createTemp('moneko-space-sync-');
    addTearDown(() => folder.delete(recursive: true));
    final database = MonekoDatabase.fromExistingDatabaseForTesting(
      sqlite3.open('${folder.path}/device.sqlite'),
    )..bindTransactionSession(user.uid);
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((_) async => database),
        authProvider.overrideWith(() => _FixtureAuth(user)),
      ],
    );
    addTearDown(container.dispose);
    final errors = <AppMutationErrorEvent>[];
    container.listen(appMutationErrorProvider, (_, next) {
      if (next != null) errors.add(next);
    });
    return (database, container, errors);
  }

  /// The sheet's offline create.
  Future<String> createLocally(
    MonekoDatabase database,
    AppUser user,
    int cents,
    String day, {
    String? household,
    String currency = 'EUR',
  }) async {
    final optimisticId = makeOptimisticTransactionId();
    final metadata = buildTransactionMutationMetadata(optimisticId);
    await database.writeOptimisticTransaction(
      entry: ExpenseEntry(
        id: optimisticId,
        userId: user.uid,
        householdId: household,
        amountCents: cents,
        currency: currency,
        date: DateTime.parse(day),
        createdAt: DateTime.now().toUtc(),
        category: 'groceries',
        clientRecordId: optimisticId,
        clientMutationId: metadata.clientMutationId,
        idempotencyKey: metadata.idempotencyKey,
      ),
      clientMutationId: metadata.clientMutationId,
      operation: 'create',
      payload: {
        ...metadata.toRequestJson(),
        'functionName': 'save-expense',
        'requestBody': {
          ...metadata.toRequestJson(),
          'userId': user.uid,
          'amount': cents / 100,
          'category': 'groceries',
          'categoryAlreadyResolved': true,
          'currency': currency,
          'date': day,
          'accountId': null,
          if (household != null) ...{
            'householdId': household,
            'isPortfolio': false,
          },
        },
      },
    );
    return metadata.idempotencyKey;
  }

  /// The edit screen's offline write.
  Future<void> editLocally(
    MonekoDatabase database,
    AppUser user,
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
  }

  /// The edit screen's offline delete of a confirmed row.
  Future<void> deleteLocally(
    MonekoDatabase database,
    AppUser user,
    String id,
  ) async {
    final stored = (await database.getTransactionByIdOrClientRecordId(id))!;
    final metadata = buildTransactionMutationMetadataForRecord(
      clientRecordId: id,
      operation: 'delete_transaction',
    );
    await database.writeOptimisticTransactionDelete(
      entries: [stored],
      clientMutationId: metadata.clientMutationId,
      payload: {
        ...metadata.toRequestJson(),
        'userId': user.uid,
        'expenseIds': id,
      },
      actingUserId: user.uid,
    );
  }

  Future<Map<String, int>> shown(
    MonekoDatabase database,
    AppUser user,
    String? household,
  ) async => {
    for (final row in await database.getTransactionsFeedItems(
      LocalTransactionsFeedQuery(
        userId: user.uid,
        householdId: household,
        pageSize: 200,
      ),
    ))
      row.id: row.amountCents,
  };

  test('removed from a Space while offline: queued Space writes never land '
      'in Personal or in the Space, the Space copy is dropped and Personal '
      'work still syncs', () async {
    final (owner, ownerUser) = await account('owner');
    final (memberOther, member) = await account('member', onDevice: true);
    final household = await owner
        .from('households')
        .insert({
          'name': 'Synthetic membership Space',
          'owner_id': ownerUser.uid,
          'currency': 'EUR',
        })
        .select('id')
        .single();
    final spaceId = household['id'] as String;
    final invite = await invoke(owner, 'households-create-invite', {
      'household_id': spaceId,
      'invited_role': 'member',
    });
    await invoke(memberOther, 'households-accept-invite', {
      'token': invite['token'],
    });
    final ownerRow = await saveOnline(
      owner,
      3100,
      '2026-12-06',
      household: spaceId,
    );
    final memberRow = await saveOnline(
      memberOther,
      3200,
      '2026-12-06',
      household: spaceId,
    );
    final personalRow = await saveOnline(memberOther, 3300, '2026-12-06');

    final (database, container, errors) = await mountDevice(member);
    final sync = await container.read(mobileSyncServiceProvider.future);
    expect((await sync.sync(userId: member.uid)).finished, isTrue);
    expect(await shown(database, member, spaceId), {
      ownerRow: 3100,
      memberRow: 3200,
    });

    // Offline: a Space create, an edit of the member's own Space row, a
    // Personal create and a Personal edit.
    network.offline = true;
    final spaceKey = await createLocally(
      database,
      member,
      3400,
      '2026-12-07',
      household: spaceId,
    );
    await editLocally(database, member, memberRow, {'amount_cents': 3250});
    final personalKey = await createLocally(
      database,
      member,
      3500,
      '2026-12-07',
    );
    await editLocally(database, member, personalRow, {'amount_cents': 3350});

    // The owner removes the member meanwhile.
    final removed = await owner
        .from('household_members')
        .delete()
        .eq('household_id', spaceId)
        .eq('user_id', member.uid)
        .select('user_id');
    expect(removed, hasLength(1));

    network.offline = false;
    final drainer = container.read(mobileOutboxDrainerProvider);
    await drainer.drain();
    await _waitForRetries(database);
    await drainer.drain();
    expect((await sync.sync(userId: member.uid)).finished, isTrue);

    // The refused Space create is held for the user's choice, intact; the
    // refused edit of the member's own Space row is final.
    final outbox = {
      for (final m in await database.getOutboxMutations())
        m.clientMutationId: (m.operation, m.status, m.lastError),
    };
    expect(outbox[spaceKey], (
      'create',
      localMutationStatusNeedsReview,
      spaceAccessRevokedCode,
    ));
    expect(
      errors.map((e) => (e.feature, e.code)),
      contains((pocketSaveRejectedFeature, spaceAccessRevokedCode)),
    );
    final held = (await database.getReviewedTransactionCreates(
      member.uid,
    )).single;
    final heldRow = await database.getTransactionByIdOrClientRecordId(
      held.entityId,
      visibleOnly: true,
    );
    expect(heldRow?.amountCents, 3400, reason: 'never deleted');
    expect(heldRow?.householdId, spaceId, reason: 'never moved on its own');

    // Personal work synced exactly once.
    final personalRows = await memberOther
        .from('expenses')
        .select('id,household_id,amount_cents')
        .eq('idempotency_key', personalKey);
    expect(personalRows, hasLength(1));
    expect(personalRows.single['household_id'], isNull);
    final editedPersonal = await memberOther
        .from('expenses')
        .select('amount_cents')
        .eq('id', personalRow)
        .single();
    expect(editedPersonal['amount_cents'], 3350);

    // The queued Space create was neither written to the Space nor moved to
    // Personal (checked as the owner, who can still read the Space, and as
    // the member).
    for (final client in [owner, memberOther]) {
      expect(
        await client
            .from('expenses')
            .select('id,household_id')
            .eq('idempotency_key', spaceKey),
        isEmpty,
        reason:
            'a removed member cannot add to the Space, and the write '
            'must not fall back to Personal',
      );
    }
    final ownerView = {
      for (final row
          in await owner
              .from('expenses')
              .select('id,amount_cents')
              .eq('household_id', spaceId)
              .isFilter('deleted_at', null))
        row['id'] as String: row['amount_cents'] as int,
    };
    expect(ownerView[ownerRow], 3100);

    // The device holds nothing of the Space any more as confirmed data, and
    // its Personal copy equals the server.
    final localSpace = await shown(database, member, spaceId);
    expect(
      localSpace.containsKey(ownerRow),
      isFalse,
      reason: 'another member\'s row stays on a device removed from the Space',
    );
    final serverPersonal = {
      for (final row
          in await memberOther
              .from('expenses')
              .select('id,amount_cents')
              .eq('user_id', member.uid)
              .isFilter('household_id', null)
              .isFilter('deleted_at', null))
        row['id'] as String: row['amount_cents'] as int,
    };
    expect(await shown(database, member, null), serverPersonal);

    // The user chooses Personal in the review: saved once, same key, no Space.
    final review = container.read(pocketSaveReviewProvider);
    expect(
      await review.retry(
        held,
        date: DateTime(2026, 12, 7),
        pocket: null,
        toPersonal: true,
      ),
      isTrue,
    );
    await drainer.drain();
    expect((await sync.sync(userId: member.uid)).finished, isTrue);
    final moved = await memberOther
        .from('expenses')
        .select('id,household_id,amount_cents,user_id')
        .eq('idempotency_key', spaceKey);
    expect(moved, hasLength(1));
    expect(moved.single['household_id'], isNull);
    expect(moved.single['amount_cents'], 3400);
    expect(
      await owner
          .from('expenses')
          .select('id')
          .eq('household_id', spaceId)
          .eq('user_id', member.uid)
          .isFilter('deleted_at', null),
      [
        {'id': memberRow},
      ],
      reason: 'nothing new reached the Space',
    );
    final finalPersonal = {
      for (final row
          in await memberOther
              .from('expenses')
              .select('id,amount_cents')
              .eq('user_id', member.uid)
              .isFilter('household_id', null)
              .isFilter('deleted_at', null))
        row['id'] as String: row['amount_cents'] as int,
    };
    expect(finalPersonal, hasLength(serverPersonal.length + 1));
    expect(await shown(database, member, null), finalPersonal);
    expect(database.hasUnsettledTransactionWrites(), isFalse);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('gateway errors after the server committed a create, an edit and a '
      'delete are retried under the same key: one row, the edit applied once, '
      'the delete final', () async {
    final (other, user) = await account('gateway', onDevice: true);
    final edited = await saveOnline(other, 4100, '2026-12-08');
    final deleted = await saveOnline(
      other,
      4200,
      '2026-12-08',
      currency: 'PHP',
    );
    final (database, container, errors) = await mountDevice(user);
    final sync = await container.read(mobileSyncServiceProvider.future);
    await sync.sync(userId: user.uid);

    network.offline = true;
    final key = await createLocally(
      database,
      user,
      4300,
      '2026-12-08',
      currency: 'KRW',
    );
    await editLocally(database, user, edited, {'amount_cents': 4150});
    await deleteLocally(database, user, deleted);
    network.offline = false;
    network.gatewayErrorAfterCommit.addAll({
      'save-expense': 504,
      'update-expense': 502,
      'delete-expense': 503,
    });
    final drainer = container.read(mobileOutboxDrainerProvider);
    for (var round = 0; round < 4; round++) {
      await drainer.drain();
      if (!database.hasUnsettledTransactionWrites()) break;
      await _waitForRetries(database);
    }
    expect(database.hasUnsettledTransactionWrites(), isFalse);
    expect(errors, isEmpty, reason: 'a gateway error is never final');
    expect(
      network.calls.where((name) => name == 'save-expense'),
      hasLength(2),
      reason: 'the create is sent again after the gateway error',
    );

    final created = await other
        .from('expenses')
        .select('id,amount_cents,currency')
        .eq('idempotency_key', key);
    expect(created, hasLength(1));
    expect(created.single['currency'], 'KRW');
    final server = {
      for (final row
          in await other
              .from('expenses')
              .select('id,amount_cents')
              .eq('user_id', user.uid)
              .isFilter('deleted_at', null))
        row['id'] as String: row['amount_cents'] as int,
    };
    expect(server.containsKey(deleted), isFalse);
    expect(server[edited], 4150);
    expect((await sync.sync(userId: user.uid)).finished, isTrue);
    expect(await shown(database, user, null), server);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
