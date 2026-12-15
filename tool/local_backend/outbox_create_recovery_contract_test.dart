import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

class _FixtureAuth extends Auth {
  _FixtureAuth(this.user);

  final AppUser user;

  @override
  AppUser build() => user;
}

enum _Network { online, responseLost }

/// Sends every request to the disposable stack. In [_Network.responseLost]
/// the server receives and commits the request, then the device loses the
/// connection before reading the reply.
class _LossyLoopbackClient extends http.BaseClient {
  _LossyLoopbackClient(this.network, this.origin, this.mode);

  final http.Client network;
  final String origin;
  final _Network Function() mode;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.url.origin, origin);
    request.followRedirects = false;
    final response = await network.send(request);
    if (mode() == _Network.responseLost &&
        request.url.path.endsWith('/functions/v1/save-expense')) {
      await response.stream.drain<void>();
      throw const SocketException('Synthetic connection loss after commit');
    }
    return response;
  }
}

void main() {
  final network = IOClient(HttpClient());
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'a create whose reply was lost survives a restart as exactly one transaction',
    () async {
      final env = Platform.environment;
      final api = Uri.parse(env['MONEKO_LOCAL_API'] ?? '');
      if (api.scheme != 'http' ||
          api.host != '127.0.0.1' ||
          !api.hasPort ||
          api.toString() != api.origin && api.toString() != '${api.origin}/') {
        throw StateError('Run against the disposable Local Supabase fixture');
      }
      final key = env['MONEKO_LOCAL_ANON_KEY']!;
      addTearDown(network.close);
      var mode = _Network.online;

      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({});
      await Supabase.initialize(
        url: api.origin,
        anonKey: key,
        httpClient: _LossyLoopbackClient(network, api.origin, () => mode),
        authOptions: const FlutterAuthClientOptions(
          localStorage: EmptyLocalStorage(),
          autoRefreshToken: false,
          detectSessionInUri: false,
        ),
      );
      final client = Supabase.instance.client;
      addTearDown(Supabase.instance.dispose);
      final signedIn = await client.auth.signInWithPassword(
        email: env['MONEKO_LOCAL_EMAIL']!,
        password: env['MONEKO_LOCAL_PASSWORD']!,
      );
      final user = AppUser.fromSession(signedIn.session);

      final folder = await Directory.systemTemp.createTemp('moneko-create-');
      addTearDown(() => folder.delete(recursive: true));
      MonekoDatabase openDatabase() =>
          MonekoDatabase.fromExistingDatabaseForTesting(
            sqlite3.open('${folder.path}/outbox.sqlite'),
          )..bindTransactionSession(user.uid);
      ProviderContainer mount(MonekoDatabase database) => ProviderContainer(
        overrides: [
          localDatabaseProvider.overrideWith((_) async => database),
          authProvider.overrideWith(() => _FixtureAuth(user)),
        ],
      );

      final optimisticId =
          'optimistic_${DateTime.now().microsecondsSinceEpoch}_contract';
      final mutationId = 'mobile:$optimisticId';
      const date = '2026-10-07';
      final idempotencyKey = 'mobile:${const Uuid().v4()}';
      final entry = ExpenseEntry(
        id: optimisticId,
        userId: user.uid,
        amountCents: 4321,
        currency: 'EUR',
        date: DateTime(2026, 10, 7),
        createdAt: DateTime.now(),
        category: 'groceries',
      );
      final feedQuery = LocalTransactionsFeedQuery(
        userId: user.uid,
        householdId: null,
        currency: 'EUR',
        startDate: DateTime(2026, 10, 7),
        endDate: DateTime(2026, 10, 7),
      );
      Future<List<Map<String, dynamic>>> serverRows() => client
          .from('expenses')
          .select('id,amount_cents,currency')
          .eq('idempotency_key', idempotencyKey)
          .isFilter('deleted_at', null);

      late DateTime retryAfter;
      final disk = openDatabase();
      final beforeRestart = mount(disk);
      try {
        await disk.writeOptimisticTransaction(
          entry: entry,
          clientMutationId: mutationId,
          operation: 'create',
          payload: {
            'functionName': 'save-expense',
            'requestBody': {
              'userId': user.uid,
              'amount': 43.21,
              'category': 'groceries',
              'categoryAlreadyResolved': true,
              'currency': 'EUR',
              'date': date,
              'accountId': null,
              'idempotencyKey': idempotencyKey,
            },
          },
        );
        mode = _Network.responseLost;
        final coordinator = await beforeRestart.read(
          mobileOutboxSyncCoordinatorProvider.future,
        );
        expect(await coordinator.drainOutbox(), 0);
        final pending = (await disk.getOutboxMutations()).single;
        expect(pending.clientMutationId, mutationId);
        retryAfter = pending.retryAfter!;
        expect(
          (await disk.getTransactionsFeedItems(feedQuery)).map((row) => row.id),
          [optimisticId],
          reason: 'the unconfirmed row stays visible while queued',
        );
      } finally {
        beforeRestart.dispose();
        await disk.close();
      }

      mode = _Network.online;
      final committed = await serverRows();
      expect(committed, hasLength(1), reason: 'the lost reply had committed');

      final reopened = openDatabase();
      addTearDown(reopened.close);
      final mounted = mount(reopened);
      addTearDown(mounted.dispose);
      final wait = retryAfter
          .add(const Duration(milliseconds: 25))
          .difference(DateTime.now());
      if (wait > Duration.zero) await Future<void>.delayed(wait);
      await mounted.read(mobileOutboxDrainerProvider).drain();

      final remaining = await reopened.getOutboxMutations();
      expect(
        remaining.map((row) => row.status),
        everyElement(localSyncStatusSynced),
        reason: remaining
            .map((row) => '${row.status} error=${row.lastError}')
            .join('; '),
      );
      expect(
        await reopened.getActiveManualTransactionMutations(user.uid),
        isEmpty,
      );
      expect(await serverRows(), committed, reason: 'the replay is idempotent');
      final local = await reopened.getTransactionsFeedItems(feedQuery);
      expect(local.map((row) => [row.id, row.amountCents]), [
        [committed.single['id'], 4321],
      ], reason: 'one row, reconciled to the server id, never lost or doubled');
      expect(
        (await reopened.getTransactionByIdOrClientRecordId(optimisticId))?.id,
        committed.single['id'],
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
