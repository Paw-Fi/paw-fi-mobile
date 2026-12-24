import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/held_pocket_plan.dart';
import 'package:moneko/features/pockets/domain/pocket_name.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user', email: '');
}

class _QuietAnalytics extends AnalyticsNotifier {
  _QuietAnalytics(super.ref);
  @override
  void refresh(String userId) {}
}

const _foodId = '00000000-0000-4000-8000-000000000001';
const _coffeeId = '00000000-0000-4000-8000-000000000002';
const _partnerId = '00000000-0000-4000-8000-0000000000aa';
const _newId = 'optimistic-pocket-1';

typedef _Pocket = ({
  String name,
  int cents,
  String lineage,
  List<String> categories,
});

/// The month the server holds, with the rules of `save_pockets_month_v1` that
/// matter here: receipts, then the revision, then the names.
class _Server {
  var revision = 1;
  var totalCents = 85000;
  var _created = 0;
  final pockets = <String, _Pocket>{
    _foodId: (name: 'Food', cents: 45000, lineage: 'food', categories: []),
    _coffeeId: (name: 'Coffee', cents: 5000, lineage: 'coffee', categories: []),
  };
  final receipts = <String, Object>{};
  final writes = <Map<String, dynamic>>[];
  var offline = false;
  var losesAnswer = false;

  /// Its comparison finds a name taken that the app's does not.
  var refusesNames = false;

  void partnerAddsTravel() => partnerAdds('Travel');

  void partnerAdds(String name) {
    pockets[_partnerId] = (
      name: name,
      cents: 7000,
      lineage: 'partner',
      categories: ['trains'],
    );
    revision++;
  }

  List<String> get names => [for (final pocket in pockets.values) pocket.name];

  Object save(Map<String, dynamic> params) {
    writes.add(params);
    final receipt = receipts[params['p_mutation_id']];
    if (receipt != null) return receipt;
    if (params['p_expected_revision'] != revision) {
      return {
        'success': false,
        'code': 'REVISION_CONFLICT',
        'currentRevision': revision,
      };
    }
    final snapshot = params['p_snapshot'] as Map<String, dynamic>;
    final rows = (snapshot['pockets'] as List).cast<Map>();
    final ids = {
      for (final row in rows)
        row['id'] as String: pockets.containsKey(row['id'])
            ? row['id'] as String
            : '00000000-0000-4000-8000-00000000100${_created++}',
    };
    final finalNames =
        {
          for (final MapEntry(key: id, value: pocket) in pockets.entries)
            id: pocket.name,
          for (final row in rows) ids[row['id']]!: row['name'] as String,
        }..removeWhere(
          (id, _) => (snapshot['deletedPocketIds'] as List).contains(id),
        );
    for (final id in ids.values) {
      if (refusesNames ||
          isPocketNameTaken(
            finalNames[id]!,
            currentName: pockets[id]?.name,
            otherNames: [
              for (final MapEntry(key: other, value: name)
                  in finalNames.entries)
                if (other != id) name,
            ],
          )) {
        return 'POCKET_NAME_TAKEN';
      }
    }
    totalCents = snapshot['totalBudgetCents'] as int;
    for (final row in rows) {
      final id = ids[row['id']]!;
      pockets[id] = (
        name: row['name'] as String,
        cents: row['budgetAmountCents'] as int,
        lineage:
            row['rolloverGroupId'] as String? ??
            pockets[id]?.lineage ??
            'random-$id',
        categories:
            (row['categories'] as List?)?.cast<String>() ??
            pockets[id]?.categories ??
            const [],
      );
    }
    (snapshot['deletedPocketIds'] as List).forEach(pockets.remove);
    revision++;
    return receipts[params['p_mutation_id'] as String] = {
      'success': true,
      'budgetId': 'budget',
      'revision': revision,
      'canonicalPocketIds': {
        for (final MapEntry(:key, :value) in ids.entries)
          if (key.startsWith('optimistic-')) key: value,
      },
    };
  }

  Map<String, dynamic> month() => {
    'selected_currency': 'EUR',
    'budget': {
      'id': 'budget',
      'currency': 'EUR',
      'total_budget_cents': totalCents,
    },
    'envelopes': [
      for (final MapEntry(key: id, value: pocket) in pockets.entries)
        {
          'id': id,
          'name': pocket.name,
          'currency': 'EUR',
          'budget_amount_cents': pocket.cents,
          'rollover_group_id': pocket.lineage,
          'rollover_enabled': false,
          'rollover_negative': false,
          'opening_rollover_cents': 0,
          'automatic_incoming_cents': 0,
          'rollover_from_previous_cents': 0,
          'available_budget_cents': pocket.cents,
          'spent_cents': 0,
          'remaining_cents': pocket.cents,
          'calculation_mode': 'v2',
          'currency_tracking': 'base',
        },
    ],
    'allocations': [
      for (final MapEntry(key: id, value: pocket) in pockets.entries)
        {'envelope_id': id, 'amount_cents': pocket.cents},
    ],
    'category_links': [
      for (final MapEntry(key: id, value: pocket) in pockets.entries)
        for (final category in pocket.categories)
          {'envelope_id': id, 'category': category},
    ],
    'spent_by_envelope': <Object>[],
    'total_spend_cents': 0,
    'actual_expenses': <Object>[],
    'projected_recurring_expenses': <Object>[],
    'uncategorized_totals': <Object>[],
    'uncategorized_expenses': <Object>[],
    'server_revision': revision,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Server server;
  late MonekoDatabase database;
  late ProviderContainer container;
  final scope = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    currency: 'EUR',
    periodMonth: financialCycleStartForDate(
      effectiveNow(preferredTimezone: 'UTC'),
      startDay: 1,
    ),
    includeUpcomingRecurring: false,
  );

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-key',
      httpClient: MockClient((request) async {
        if (server.offline) {
          throw const SocketException('Network is unreachable');
        }
        final path = request.url.path;
        final Object body = path.endsWith('/rpc/save_pockets_month_v1')
            ? server.save(jsonDecode(request.body) as Map<String, dynamic>)
            : path.endsWith('/rpc/get_pockets_month_v4')
            ? server.month()
            : const <Object>[];
        if (server.losesAnswer) {
          server.losesAnswer = false;
          throw const SocketException('Connection reset by peer');
        }
        return http.Response(
          jsonEncode(
            body is String ? {'code': 'P0001', 'message': body} : body,
          ),
          body is String ? 400 : 200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });

  PocketsNotifier notifier() => container.read(pocketsProvider(scope).notifier);
  PocketsState state() => container.read(pocketsProvider(scope));
  Future<LocalMutationOutboxData> row() async =>
      (await database.getOutboxMutations()).single;

  Future<void> openApp() async {
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedIn.new),
        appPreferredTimezoneProvider.overrideWithValue('UTC'),
        sharedPreferencesProvider.overrideWithValue(prefs),
        localDatabaseProvider.overrideWith((ref) async => database),
        localTransactionRevisionProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
        analyticsProvider.overrideWith(_QuietAnalytics.new),
      ],
    );
    container.listen(pocketsProvider(scope), (_, _) {});
    await notifier().load(bypassCache: true, force: true);
    expect(state().serverRevision, server.revision);
  }

  Future<void> restartApp() async {
    container.dispose();
    await openApp();
  }

  setUp(() async {
    server = _Server();
    database = MonekoDatabase.inMemory();
    await openApp();
  });
  tearDown(() {
    container.dispose();
    database.close();
  });

  PocketEnvelope newPocket(String name, int cents, {String id = _newId}) =>
      PocketEnvelope(
        id: id,
        name: name,
        budgetAmountCents: cents,
        spent: 0,
        currency: 'EUR',
        budgetId: 'budget',
        lastUpdated: DateTime(2026),
      );

  /// Queues, as the editor does, a plan with more for Food, a total of 900 and
  /// [added] or Coffee renamed to [coffee].
  Future<PocketsMutationHandle> queuePlan({
    PocketEnvelope? added,
    String coffee = 'Coffee',
    List<String> deleted = const [],
  }) {
    final before = state();
    notifier().applyOptimisticPockets(
      pockets: [
        for (final pocket in before.saved)
          if (pocket.id == _foodId)
            pocket.copyWith(budgetAmountCents: 46000)
          else if (pocket.id == _coffeeId)
            newPocket(coffee, 5000, id: _coffeeId)
          else if (pocket.id != _newId)
            pocket,
        ?added,
      ],
      totalBudget: 900,
      budgetId: 'budget',
      envelopeCategories: {
        if (added != null) _newId: ['flights'],
      },
    );
    return notifier().queueCurrentPocketsSnapshotForSync(
      rollbackState: before,
      deletedPocketIds: deleted,
    );
  }

  Future<LocalMutationOutboxData> drainUntilHeld() async {
    await container.read(mobileOutboxDrainerProvider).drain();
    final held = await row();
    expect(held.status, localMutationStatusNeedsReview);
    server.writes.clear();
    return held;
  }

  /// Reapplies the plan and returns the names the user is asked about, with
  /// nothing sent and the plan still held.
  Future<List<TakenPocketName>> askedNames(LocalMutationOutboxData held) async {
    server.writes.clear();
    late List<TakenPocketName> asked;
    await expectLater(
      notifier().resolvePocketReview(held, reapply: true),
      throwsA(
        isA<HeldPocketNamesTaken>().having(
          (taken) => asked = taken.pockets,
          'pockets',
          isNotEmpty,
        ),
      ),
    );
    expect(server.writes, isEmpty);
    final kept = await row();
    expect(kept.status, localMutationStatusNeedsReview);
    expect(kept.payloadJson, held.payloadJson);
    return asked;
  }

  Future<void> expectRestSaved() async {
    expect(server.totalCents, 90000);
    expect(server.pockets[_foodId]!.cents, 46000);
    expect((await row()).status, localMutationStatusSynced);
    expect(state().reviewMutations, isEmpty);
  }

  test('a new Pocket whose name was used meanwhile is saved under another '
      'name, with the rest of its plan, also after a restart', () async {
    await queuePlan(added: newPocket('travel', 1000));
    server.partnerAddsTravel();
    final held = await drainUntilHeld();

    expect(await askedNames(held), [
      (id: _newId, name: 'travel', canUpdateExisting: true),
    ]);
    await restartApp();
    expect(state().reviewMutations, hasLength(1));
    await notifier().resolvePocketReview(
      await row(),
      reapply: true,
      nameAnswers: {_newId: 'Trips'},
    );

    expect(server.names, ['Food', 'Coffee', 'Travel', 'Trips']);
    expect(server.pockets[_partnerId]!.cents, 7000);
    expect(server.pockets[_partnerId]!.categories, ['trains']);
    expect(server.pockets.values.last.cents, 1000);
    expect(server.pockets.values.last.categories, ['flights']);
    await expectRestSaved();
  });

  test('a new name that is taken too is asked about again', () async {
    await queuePlan(added: newPocket('Travel', 1000));
    server.partnerAddsTravel();
    final held = await drainUntilHeld();

    await expectLater(
      notifier().resolvePocketReview(
        held,
        reapply: true,
        nameAnswers: {_newId: 'COFFEE'},
      ),
      throwsA(isA<HeldPocketNamesTaken>()),
    );

    expect(server.writes, isEmpty);
    expect((await row()).payloadJson, held.payloadJson);
  });

  test('the user can put a new Pocket into the one with its name', () async {
    await queuePlan(added: newPocket('travel', 1000));
    server.partnerAddsTravel();
    final held = await drainUntilHeld();

    await notifier().resolvePocketReview(
      held,
      reapply: true,
      nameAnswers: {_newId: null},
    );

    expect(server.names, ['Food', 'Coffee', 'Travel']);
    expect(server.pockets[_partnerId]!.cents, 1000);
    expect(server.pockets[_partnerId]!.categories, ['trains', 'flights']);
    expect(server.pockets[_partnerId]!.lineage, 'partner');
    await expectRestSaved();
  });

  test('a rename to a name used meanwhile needs another name', () async {
    await queuePlan(coffee: 'Travel');
    server.partnerAddsTravel();
    final held = await drainUntilHeld();

    expect(await askedNames(held), [
      (id: _coffeeId, name: 'Travel', canUpdateExisting: false),
    ]);
    await notifier().resolvePocketReview(
      held,
      reapply: true,
      nameAnswers: {_coffeeId: 'Cafés'},
    );

    expect(server.names, ['Food', 'Cafés', 'Travel']);
    expect(server.pockets[_partnerId]!.cents, 7000);
    await expectRestSaved();
  });

  test('discarding a plan with a taken name keeps the current plan', () async {
    await queuePlan(added: newPocket('Travel', 1000));
    server.partnerAddsTravel();
    final held = await drainUntilHeld();

    await notifier().resolvePocketReview(held, reapply: false);
    await notifier().load(bypassCache: true, force: true);

    expect(server.writes, isEmpty);
    expect(state().reviewMutations, isEmpty);
    expect(state().saved.map((pocket) => pocket.name), [
      'Food',
      'Coffee',
      'Travel',
    ]);
  });

  for (final sentBy in ['the open page', 'the background sync']) {
    test('a plan the server refuses for a name is held and never refused '
        'twice unchanged ($sentBy)', () async {
      server.refusesNames = true;
      if (sentBy == 'the open page') {
        final change = await queuePlan(added: newPocket('Travel', 1000));
        try {
          await notifier().persistQueuedPocketsSnapshotNow(change);
          fail('The server refuses it');
        } on PocketMonthRevisionConflict catch (error) {
          await notifier().handlePocketRevisionConflict(change, error);
        }
      } else {
        await queuePlan(added: newPocket('Travel', 1000));
        await container.read(mobileOutboxDrainerProvider).drain();
        await notifier().load(bypassCache: true, force: true);
      }
      final held = await row();
      expect(held.status, localMutationStatusNeedsReview);
      expect(state().reviewMutations, hasLength(1));

      expect(await askedNames(held), [
        (id: _newId, name: 'Travel', canUpdateExisting: false),
      ]);
      server.refusesNames = false;
      await notifier().resolvePocketReview(
        held,
        reapply: true,
        nameAnswers: {_newId: 'Trips'},
      );

      expect(server.names, ['Food', 'Coffee', 'Trips']);
      await expectRestSaved();
    });
  }

  /// The first save of Travel arrives, its answer does not.
  Future<void> saveTravelWithoutAnswer() async {
    final change = await queuePlan(added: newPocket('Travel', 1000));
    server.losesAnswer = true;
    await expectLater(
      notifier().persistQueuedPocketsSnapshotNow(change),
      throwsA(anything),
    );
    expect(server.names, ['Food', 'Coffee', 'Travel']);
  }

  test("the user's own Pocket is listed once and keeps the edit made after "
      'a lost answer', () async {
    await saveTravelWithoutAnswer();
    await queuePlan(added: newPocket('Trips', 2000));
    final held = await drainUntilHeld();

    await notifier().resolvePocketReview(held, reapply: true);

    expect(server.names, ['Food', 'Coffee', 'Trips']);
    expect(server.pockets.values.last.cents, 2000);
    expect(server.pockets.values.last.categories, ['flights']);
    await expectRestSaved();
  });

  test("the user's own Pocket, renamed after a lost answer to a name used "
      'meanwhile, takes the name the user then gives', () async {
    await saveTravelWithoutAnswer();
    final ownId = server.pockets.keys.last;
    await queuePlan(added: newPocket('Dining', 2000));
    server.partnerAdds('Dining');
    final held = await drainUntilHeld();

    expect(await askedNames(held), [
      (id: ownId, name: 'Dining', canUpdateExisting: false),
    ]);
    await notifier().resolvePocketReview(
      held,
      reapply: true,
      nameAnswers: {ownId: 'Restaurants'},
    );

    expect(server.names, ['Food', 'Coffee', 'Restaurants', 'Dining']);
    expect(server.pockets[ownId]!.cents, 2000);
    expect(server.pockets[_partnerId]!.cents, 7000);
    await expectRestSaved();
  });

  test('a new Pocket deleted after a lost answer is deleted', () async {
    await saveTravelWithoutAnswer();
    await queuePlan(deleted: [_newId]);
    final held = await drainUntilHeld();

    await notifier().resolvePocketReview(held, reapply: true);

    expect(server.names, ['Food', 'Coffee']);
    await expectRestSaved();
  });

  test('a Pocket an older version saved without an answer is not taken for '
      "the user's own without asking", () async {
    await saveTravelWithoutAnswer();
    final (:name, :cents, lineage: _, :categories) = server.pockets.values.last;
    server.pockets[server.pockets.keys.last] = (
      name: name,
      cents: cents,
      lineage: 'random',
      categories: categories,
    );
    await queuePlan(added: newPocket('Travel', 2000));
    final held = await drainUntilHeld();

    expect(await askedNames(held), [
      (id: _newId, name: 'Travel', canUpdateExisting: true),
    ]);
    await notifier().resolvePocketReview(
      held,
      reapply: true,
      nameAnswers: {_newId: null},
    );

    expect(server.names, ['Food', 'Coffee', 'Travel']);
    expect(server.pockets.values.last.cents, 2000);
    await expectRestSaved();
  });

  test('an older plan of several currencies with a taken name keeps this '
      "currency's total", () async {
    await queuePlan(added: newPocket('Travel', 1000));
    final queued = await row();
    final payload = jsonDecode(queued.payloadJson) as Map<String, dynamic>;
    await database.enqueueMutation(
      clientMutationId: queued.clientMutationId,
      entityType: queued.entityType,
      entityId: queued.entityId,
      operation: queued.operation,
      payload: {
        ...payload,
        'totalBudgetCents': 130000,
        'selectedCurrencies': ['EUR', 'USD'],
        'rollbackState': {
          ...payload['rollbackState'] as Map,
          'native_budget_by_currency': {'EUR': 850, 'USD': 500},
        },
      },
    );
    server.partnerAddsTravel();
    final held = await drainUntilHeld();

    await askedNames(held);
    await notifier().resolvePocketReview(
      held,
      reapply: true,
      nameAnswers: {_newId: 'Trips'},
    );

    expect(server.names, ['Food', 'Coffee', 'Travel', 'Trips']);
    expect(server.pockets[_foodId]!.cents, 46000);
    expect(server.totalCents, 85000);
    expect((await row()).status, localMutationStatusSynced);
  });

  test('two new Pockets with one name are asked about, copies are not', () {
    Map<String, Object?> draft(String id, String name, [String? lineage]) => {
      'id': id,
      'name': name,
      'budgetAmountCents': 100,
      'rolloverGroupId': ?lineage,
    };
    List<String> asked(List<Map<String, Object?>> pockets) =>
        settleHeldPocketNames(
          pockets: pockets,
          deletedIds: const {},
          currency: 'EUR',
          current: const [],
          currentCategories: const {},
        ).taken.map((pocket) => pocket.id).toList();

    expect(asked([draft('a', 'Fun'), draft('b', 'fun')]), ['a', 'b']);
    expect(asked([draft('a', 'Fun', 'x'), draft('b', 'fun', 'y')]), isEmpty);
  });
}
