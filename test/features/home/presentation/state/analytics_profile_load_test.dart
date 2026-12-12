import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _user = 'user-1';
const _profileRpc = '/rest/v1/rpc/get_user_profile_snapshot_v1';
const _contactsTable = '/rest/v1/user_contacts';
const _budgetsTable = '/rest/v1/daily_budgets';

const _contact = <String, dynamic>{
  'id': 'contact-1',
  'user_id': _user,
  'phone_e164': null,
  'verified': true,
  'preferred_currency': 'eur',
  'preferred_timezone': 'Europe/Istanbul',
  'financial_month_start_day': 15,
};

const _budgets = <Map<String, dynamic>>[
  {
    'id': 'budget-1',
    'contact_id': 'contact-1',
    'date': '2026-01-01',
    'amount_cents': 5000,
    'currency': 'EUR',
  },
  {
    'id': 'budget-2',
    'contact_id': 'contact-1',
    'date': '2026-01-02',
    'amount_cents': 7000,
    'currency': 'EUR',
  },
];

ExpenseEntry _entry(String id, {int day = 0, int amountCents = 1000}) {
  final date = DateTime(2026, 1, 1).add(Duration(days: day));
  return ExpenseEntry(
    id: id,
    userId: _user,
    date: date,
    amountCents: amountCents,
    currency: 'EUR',
    createdAt: date.toUtc(),
    updatedAt: date.toUtc(),
    type: 'expense',
  );
}

/// PostgREST reads the request back from its response.
http.Response _json(http.Request request, Object? body, [int status = 200]) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
      request: request,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Future<http.Response> Function(http.Request) respond;
  final requestedPaths = <String>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      anonKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) {
        requestedPaths.add(request.url.path);
        return respond(request);
      }),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  late MonekoDatabase database;
  late ProviderContainer container;
  late StreamController<bool> reachability;
  var databaseOpens = 0;

  Future<void> setOnline(bool online) async {
    reachability.add(online);
    await pumpEventQueue();
  }

  setUp(() async {
    requestedPaths.clear();
    databaseOpens = 0;
    database = MonekoDatabase.inMemory();
    reachability = StreamController<bool>();
    container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((ref) async {
          databaseOpens++;
          return database;
        }),
        networkReachabilityProvider.overrideWith((ref) => reachability.stream),
      ],
    );
    // Keep the reachability value alive, as the app shell does.
    container.listen(networkReachabilityProvider, (_, __) {});
    await setOnline(true);
    respond = (request) async => switch (request.url.path) {
      _profileRpc => _json(request, {'contact': _contact, 'budgets': _budgets}),
      _ => _json(request, {'message': 'unexpected ${request.url.path}'}, 500),
    };
  });

  tearDown(() async {
    container.dispose();
    await reachability.close();
    await database.close();
  });

  test('loadData loads the profile and reads no transactions', () async {
    // A long, fully synced Personal Space: the old load copied all of it.
    await database.upsertTransactions([
      for (var index = 0; index < 1300; index++)
        _entry('row-${index.toString().padLeft(4, '0')}', day: index % 400),
    ]);
    database.markSyncScope(
      userId: _user,
      scopeKey: localScopeKey(userId: _user, householdId: null),
      kind: LocalSyncScopeKind.transactions,
      isComplete: true,
    );

    await container.read(analyticsProvider.notifier).loadData(_user);

    final state = container.read(analyticsProvider);
    expect(state.pendingExpenses, isEmpty);
    expect(state.contact?.id, 'contact-1');
    expect(state.contact?.preferredTimezone, 'Europe/Istanbul');
    expect(state.contact?.financialMonthStartDay, 15);
    expect(state.preferredCurrency, 'EUR');
    expect(state.budgets.map((budget) => budget.id), ['budget-1', 'budget-2']);
    expect(state.allBudgets.map((budget) => budget.amountCents), [5000, 7000]);
    expect(state.isLoading, isFalse);
    expect(state.hasLoadedOnce, isTrue);
    expect(state.error, isNull);
    // One profile request: no transaction download from the server, and
    // with nothing pending the local database is not even opened.
    expect(requestedPaths, [_profileRpc]);
    expect(databaseOpens, 0);
  });

  test('the first load shows loading until the profile arrives', () async {
    final reply = Completer<void>();
    respond = (request) async {
      await reply.future;
      return _json(request, {'contact': _contact, 'budgets': _budgets});
    };
    final notifier = container.read(analyticsProvider.notifier);

    final load = notifier.loadData(_user);
    await pumpEventQueue();
    expect(container.read(analyticsProvider).isLoading, isTrue);
    expect(container.read(analyticsProvider).hasLoadedOnce, isNot(true));

    reply.complete();
    await load;
    expect(container.read(analyticsProvider).isLoading, isFalse);
    expect(container.read(analyticsProvider).hasLoadedOnce, isTrue);
  });

  test('the tables are read when the profile RPC is unavailable', () async {
    respond = (request) async => switch (request.url.path) {
      _profileRpc => _json(request, {'message': 'function not found'}, 404),
      _contactsTable => _json(request, [_contact]),
      _budgetsTable => _json(request, _budgets),
      _ => _json(request, {'message': 'unexpected ${request.url.path}'}, 500),
    };

    await container.read(analyticsProvider.notifier).loadData(_user);

    final state = container.read(analyticsProvider);
    expect(state.contact?.id, 'contact-1');
    expect(state.allBudgets, hasLength(2));
    expect(state.isLoading, isFalse);
    expect(state.hasLoadedOnce, isTrue);
    expect(requestedPaths, [_profileRpc, _contactsTable, _budgetsTable]);
  });

  test(
    'a refresh that changes nothing leaves the state object alone',
    () async {
      final notifier = container.read(analyticsProvider.notifier);
      await notifier.loadData(_user);
      final before = container.read(analyticsProvider);

      await notifier.loadData(_user, forceReload: true);

      expect(identical(container.read(analyticsProvider), before), isTrue);
    },
  );

  test('a refresh applies a changed profile without a loading state', () async {
    final notifier = container.read(analyticsProvider.notifier);
    await notifier.loadData(_user);
    final loadingStates = <bool>[];
    container.listen(
      analyticsProvider.select((state) => state.isLoading),
      (_, isLoading) => loadingStates.add(isLoading),
    );
    respond = (request) async => _json(request, {
      'contact': {..._contact, 'preferred_currency': 'try'},
      'budgets': [_budgets.first],
    });

    await notifier.loadData(_user, forceReload: true);

    final state = container.read(analyticsProvider);
    expect(state.preferredCurrency, 'TRY');
    expect(state.allBudgets.map((budget) => budget.id), ['budget-1']);
    expect(loadingStates, isEmpty);
  });

  test('a cold start with no network still finishes loaded', () async {
    await setOnline(false);

    await container.read(analyticsProvider.notifier).loadData(_user);

    final state = container.read(analyticsProvider);
    expect(state.isLoading, isFalse);
    expect(state.hasLoadedOnce, isTrue);
    expect(state.error, isNull);
    expect(state.contact, isNull);
    expect(requestedPaths, isEmpty);
  });

  test('going offline keeps the profile already loaded', () async {
    final notifier = container.read(analyticsProvider.notifier);
    await notifier.loadData(_user);
    requestedPaths.clear();
    await setOnline(false);

    await notifier.loadData(_user, forceReload: true);

    final state = container.read(analyticsProvider);
    expect(state.contact?.id, 'contact-1');
    expect(state.allBudgets, hasLength(2));
    expect(state.isLoading, isFalse);
    expect(state.hasLoadedOnce, isTrue);
    expect(requestedPaths, isEmpty);
  });

  test('an unreachable server keeps the profile already loaded', () async {
    final notifier = container.read(analyticsProvider.notifier);
    await notifier.loadData(_user);
    respond = (request) async =>
        _json(request, {'message': 'unavailable'}, 500);

    await notifier.loadData(_user, forceReload: true);

    final state = container.read(analyticsProvider);
    expect(state.contact?.id, 'contact-1');
    expect(state.allBudgets, hasLength(2));
    expect(state.isLoading, isFalse);
    expect(state.hasLoadedOnce, isTrue);
    expect(state.error, isNull);
  });

  test('loadData keeps rows that are still pending and retires synced '
      'ones', () async {
    final notifier = container.read(analyticsProvider.notifier);
    // Saved by the server and already stored on the device as synced.
    final synced = _entry('server-synced', day: 1);
    await database.upsertTransactions([synced]);
    // Written on this device, still waiting for the server.
    final queued = _entry('optimistic_queued', day: 2);
    await database.writeOptimisticTransaction(
      entry: queued,
      clientMutationId: 'mobile:optimistic_queued',
      operation: 'create',
      payload: {'transaction': queued.toJson()},
    );
    // An edit of a stored row that the server has not confirmed.
    final edited = _entry('server-edited', day: 3);
    await database.upsertTransactions([edited]);
    await database.writeOptimisticTransactionUpdate(
      originalEntry: edited,
      updatedEntry: edited.copyWith(amountCents: 4200),
      clientMutationId: 'mobile:edit',
      payload: {'userId': _user, 'expenseId': edited.id},
    );
    // Not written to the device yet.
    final preparing = _entry('optimistic_preparing', day: 4);
    notifier
      ..addOptimisticTransaction(synced)
      ..addOptimisticTransaction(queued)
      ..addOptimisticTransaction(edited.copyWith(amountCents: 4200))
      ..addOptimisticTransaction(preparing);

    await notifier.loadData(_user);

    final pending = container.read(analyticsProvider).pendingExpenses;
    expect(pending.map((entry) => entry.id).toSet(), {
      queued.id,
      edited.id,
      preparing.id,
    });
    expect(
      pending.firstWhere((entry) => entry.id == edited.id).amountCents,
      4200,
    );
    expect(requestedPaths, [_profileRpc]);
  });

  test('an edited row is retired once SQLite confirms or rejects the '
      'edit', () async {
    final notifier = container.read(analyticsProvider.notifier);
    final confirmed = _entry('server-confirmed', day: 1);
    final rejected = _entry('server-rejected', day: 2);
    await database.upsertTransactions([confirmed, rejected]);
    for (final (row, mutation) in [
      (confirmed, 'mobile:confirmed'),
      (rejected, 'mobile:rejected'),
    ]) {
      final edit = row.copyWith(amountCents: 4200);
      await database.writeOptimisticTransactionUpdate(
        originalEntry: row,
        updatedEntry: edit,
        clientMutationId: mutation,
        payload: {'userId': _user, 'expenseId': row.id},
      );
      notifier.addOptimisticTransaction(edit);
    }
    await notifier.loadData(_user);
    expect(container.read(analyticsProvider).pendingExpenses, hasLength(2));

    await database.markOptimisticTransactionUpdateSynced(
      entry: confirmed.copyWith(amountCents: 4200),
      clientMutationId: 'mobile:confirmed',
    );
    await database.rollbackOptimisticTransactionUpdate(
      originalEntry: rejected,
      clientMutationId: 'mobile:rejected',
      error: 'VALIDATION_ERROR',
    );
    await notifier.loadData(_user, forceReload: true);

    // SQLite is the only copy again: the confirmed edit and the original
    // of the rejected one.
    expect(container.read(analyticsProvider).pendingExpenses, isEmpty);
    final stored = {
      for (final row in await database.getTransactionsFeedItems(
        const LocalTransactionsFeedQuery(userId: _user, householdId: null),
      ))
        row.id: row.amountCents,
    };
    expect(stored, {confirmed.id: 4200, rejected.id: 1000});
  });

  test('pending rows survive a load while the device cannot be read', () async {
    container.dispose();
    container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith(
          (ref) async => throw StateError('database unavailable'),
        ),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
      ],
    );
    final notifier = container.read(analyticsProvider.notifier);
    notifier
      ..addOptimisticTransaction(_entry('optimistic_new'))
      ..addOptimisticTransaction(_entry('server-row'));

    await notifier.loadData(_user);

    final state = container.read(analyticsProvider);
    expect(state.pendingExpenses.map((entry) => entry.id).toSet(), {
      'optimistic_new',
      'server-row',
    });
    expect(state.hasLoadedOnce, isTrue);
    expect(state.contact?.id, 'contact-1');
  });
}
