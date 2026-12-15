import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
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

class _LoopbackClient extends http.BaseClient {
  _LoopbackClient(this.network, this.origin, this.isOffline);

  final http.Client network;
  final String origin;
  final bool Function() isOffline;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.url.origin, origin);
    if (isOffline()) throw const SocketException('Synthetic offline device');
    request.followRedirects = false;
    return network.send(request);
  }
}

void main() {
  final network = IOClient(HttpClient());
  TestWidgetsFlutterBinding.ensureInitialized();
  test('a restarted outbox preserves a newer edit from a second device', () async {
    final env = Platform.environment;
    final api = Uri.parse(env['MONEKO_LOCAL_API'] ?? '');
    if (api.scheme != 'http' ||
        api.host != '127.0.0.1' ||
        !api.hasPort ||
        api.toString() != api.origin && api.toString() != '${api.origin}/') {
      throw StateError('Run against the disposable Local Supabase fixture');
    }
    final key = env['MONEKO_LOCAL_ANON_KEY']!;
    final email = env['MONEKO_LOCAL_EMAIL']!;
    final password = env['MONEKO_LOCAL_PASSWORD']!;
    addTearDown(network.close);
    var offline = false;

    // This opt-in Flutter test lives outside test/ because it needs the local stack.
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: api.origin,
      anonKey: key,
      httpClient: _LoopbackClient(network, api.origin, () => offline),
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
    );
    final first = Supabase.instance.client;
    addTearDown(Supabase.instance.dispose);
    final second = SupabaseClient(
      api.origin,
      key,
      httpClient: _LoopbackClient(network, api.origin, () => false),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    addTearDown(second.dispose);
    final signedIn = await first.auth.signInWithPassword(
      email: email,
      password: password,
    );
    final user = AppUser.fromSession(signedIn.session);
    expect(user.uid, isNotEmpty);
    final secondSignIn = await second.auth.signInWithPassword(
      email: email,
      password: password,
    );
    expect(
      secondSignIn.session!.accessToken,
      isNot(signedIn.session!.accessToken),
    );

    final saveKey = const Uuid().v4();
    final saved = await first.functions.invoke(
      'save-expense',
      body: {
        'amount': 12.34,
        'category': 'groceries',
        'categoryAlreadyResolved': true,
        'currency': 'EUR',
        'date': '2026-10-05',
        'accountId': null,
        'idempotencyKey': saveKey,
      },
    );
    expect(saved.data['success'], isTrue);
    final original = ExpenseEntry.fromJson(
      saved.data['data'] as Map<String, dynamic>,
    );
    expect(original.amountCents, 1234);

    final folder = await Directory.systemTemp.createTemp('moneko-outbox-');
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
    Future<int> localAmount(MonekoDatabase db) async =>
        (await db.getTransactionByIdOrClientRecordId(original.id))!.amountCents;

    const mutationId = 'local-contract-offline-expense';
    late DateTime retryAfter;
    final disk = openDatabase();
    final beforeRestart = mount(disk);
    try {
      await disk.upsertTransactions([original]);
      await disk.writeOptimisticTransactionUpdate(
        originalEntry: original,
        updatedEntry: original.copyWith(amountCents: 1700),
        clientMutationId: mutationId,
        payload: {
          'userId': user.uid,
          'expenseId': original.id,
          'updates': {'amount_cents': 1700},
        },
      );
      offline = true;
      final coordinator = await beforeRestart.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      expect(await coordinator.drainOutbox(), 0);
      final pending = (await disk.getActiveManualTransactionMutations(
        user.uid,
      )).single;
      expect(pending.clientMutationId, mutationId);
      expect(pending.attemptCount, 1);
      retryAfter = pending.retryAfter!;
      expect(await localAmount(disk), 1700);
    } finally {
      beforeRestart.dispose();
      await disk.close();
    }

    final competingEdit = await second.functions.invoke(
      'update-expense',
      body: {
        'expenseId': original.id,
        'updates': {'amount_cents': 2800},
        'baseline': {'amount_cents': 1234, 'currency': 'EUR'},
      },
    );
    expect(competingEdit.data['data']['amount_cents'], 2800);

    final reopened = openDatabase();
    addTearDown(reopened.close);
    final mounted = mount(reopened);
    addTearDown(mounted.dispose);
    final pendingStates = mounted.listen(
      transactionSyncStatesProvider,
      (_, _) {},
    );
    addTearDown(pendingStates.close);
    expect(await mounted.read(transactionSyncStatesProvider.future), {
      original.id: TransactionSyncState.pending,
    });
    expect(await localAmount(reopened), 1700);

    offline = false;
    final wait = retryAfter
        .add(const Duration(milliseconds: 25))
        .difference(DateTime.now());
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    // The update dispatcher confirms the SQLite row and outbox entry together.
    // The coordinator's completion count only includes entries it marks itself.
    await mounted.read(mobileOutboxDrainerProvider).drain();
    expect(
      await reopened.getActiveManualTransactionMutations(user.uid),
      isEmpty,
    );
    expect(await localAmount(reopened), 2800);
    expect(
      mounted.read(appMutationErrorProvider)?.feature,
      transactionEditKeptNewerFeature,
    );
    final rows = await second
        .from('expenses')
        .select('id,amount_cents')
        .eq('idempotency_key', saveKey);
    expect(rows, [
      {'id': original.id, 'amount_cents': 2800},
    ]);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
