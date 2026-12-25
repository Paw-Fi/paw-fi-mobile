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
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/signed_in_session.dart';

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user', email: '');
}

class _QuietAnalytics extends AnalyticsNotifier {
  _QuietAnalytics(super.ref);
  @override
  void refresh(String userId) {}
}

const _funId = '00000000-0000-4000-8000-0000000000f1';

/// The month plan the server holds. Every read and write of the production
/// notifier goes through it.
class _Server {
  var revision = 1;
  var totalBudgetCents = 85000;
  final amounts = {'food': 45000, 'coffee': 40000};
  int? foodCarryOverride;
  final writes = <Map<String, dynamic>>[];

  /// Another device saved first: the next write is refused.
  var changedElsewhere = false;

  var offline = false;
  var foodRollover = true;

  /// The month is over: `save_pockets_month_v1` changes no carry-over in it.
  var monthEnded = false;
  var refusesEverything = false;

  /// The whole write is refused when it names a Pocket the budget has not.
  bool namesDeletedPocket(Map<String, dynamic> params) =>
      params['p_expected_revision'] == revision &&
      ((params['p_snapshot'] as Map)['pockets'] as List).cast<Map>().any(
        (pocket) =>
            pocket['id'] == _funId && !amounts.containsKey(pocket['id']),
      );

  /// The whole write is refused when it changes a carry-over that it may not.
  bool refusesCarry(Map<String, dynamic> params) {
    if (refusesEverything) return true;
    final snapshot = params['p_snapshot'] as Map<String, dynamic>;
    return (snapshot['pockets'] as List).cast<Map>().any(
      (pocket) =>
          pocket['id'] == 'food' &&
          pocket.containsKey('carryOverrideCents') &&
          pocket['carryOverrideCents'] != foodCarryOverride &&
          (monthEnded || !foodRollover || pocket['rolloverEnabled'] == false),
    );
  }

  Map<String, dynamic> save(Map<String, dynamic> params) {
    writes.add(params);
    if (changedElsewhere) {
      changedElsewhere = false;
      revision++;
    }
    if (params['p_expected_revision'] != revision) {
      return {
        'success': false,
        'code': 'REVISION_CONFLICT',
        'currentRevision': revision,
      };
    }
    revision++;
    final snapshot = params['p_snapshot'] as Map<String, dynamic>;
    final carryOnly = snapshot['carryOverridesOnly'] == true;
    if (!carryOnly) {
      totalBudgetCents = snapshot['totalBudgetCents'] as int;
    }
    for (final pocket in (snapshot['pockets'] as List).cast<Map>()) {
      if (!carryOnly) {
        amounts[pocket['id'] as String] = pocket['budgetAmountCents'] as int;
        if (pocket['id'] == 'food') {
          foodRollover = pocket['rolloverEnabled'] as bool? ?? foodRollover;
        }
      }
      if (pocket['id'] == 'food' && pocket.containsKey('carryOverrideCents')) {
        foodCarryOverride = pocket['carryOverrideCents'] as int?;
      }
    }
    return {
      'success': true,
      'budgetId': 'budget',
      'revision': revision,
      if (carryOnly) 'carryOverridesOnly': true,
      'canonicalPocketIds': {
        for (final pocket in (snapshot['pockets'] as List).cast<Map>())
          if ('${pocket['id']}'.startsWith('optimistic-'))
            pocket['id']: '00000000-0000-4000-8000-0000000000f2',
      },
    };
  }

  Map<String, dynamic> month() => {
    'selected_currency': 'EUR',
    'budget': {
      'id': 'budget',
      'currency': 'EUR',
      'total_budget_cents': totalBudgetCents,
    },
    'envelopes': [
      for (final MapEntry(key: id, value: amount) in amounts.entries)
        {
          'id': id,
          'name': id,
          'currency': 'EUR',
          'budget_amount_cents': amount,
          'rollover_enabled': id == 'food' && foodRollover,
          'rollover_negative': false,
          'opening_rollover_cents': 0,
          'automatic_incoming_cents': id == 'food' ? 5000 : 0,
          'rollover_from_previous_cents': id == 'food'
              ? foodCarryOverride ?? 5000
              : 0,
          'carry_override_cents': id == 'food' ? foodCarryOverride : null,
          'available_budget_cents':
              amount + (id == 'food' ? foodCarryOverride ?? 5000 : 0),
          'spent_cents': 0,
          'remaining_cents':
              amount + (id == 'food' ? foodCarryOverride ?? 5000 : 0),
          'calculation_mode': 'v2',
          'currency_tracking': 'base',
        },
    ],
    'allocations': [
      for (final MapEntry(key: id, value: amount) in amounts.entries)
        {'envelope_id': id, 'amount_cents': amount},
    ],
    'category_links': <Object>[],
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
  late List<AppMutationErrorEvent> events;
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
        final isSave = path.endsWith('/rpc/save_pockets_month_v1');
        final params = isSave
            ? jsonDecode(request.body) as Map<String, dynamic>
            : const <String, dynamic>{};
        if (isSave && server.namesDeletedPocket(params)) {
          server.writes.add(params);
          return http.Response(
            jsonEncode({
              'code': '42501',
              'message': 'Pocket does not belong to this budget scope',
            }),
            403,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (isSave && server.refusesCarry(params)) {
          server.writes.add(params);
          return http.Response(
            jsonEncode({'code': '22023', 'message': 'Carry-over refused'}),
            400,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        final Object body = isSave
            ? server.save(params)
            : path.endsWith('/rpc/get_pockets_month_v4')
            ? server.month()
            : const <Object>[];
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });

  PocketsNotifier notifier() => container.read(pocketsProvider(scope).notifier);
  PocketsState state() => container.read(pocketsProvider(scope));
  int? carry(String id) =>
      state().saved.singleWhere((pocket) => pocket.id == id).carryOverrideCents;

  setUp(() async {
    server = _Server();
    database = MonekoDatabase.inMemory();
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
    events = [];
    container.listen(appMutationErrorProvider, (_, next) {
      if (next != null) events.add(next);
    });
    container.listen(pocketsProvider(scope), (_, _) {});
    await notifier().load(bypassCache: true, force: true);
    expect(state().serverRevision, 1);
  });
  tearDown(() {
    container.dispose();
    database.close();
  });

  /// A 900 total saved here while another device changed the plan.
  Future<void> holdTotalOf900() async {
    server.changedElsewhere = true;
    await expectLater(notifier().saveTotalBudget(900), throwsA(anything));
    final held = (await database.getOutboxMutations()).single;
    expect(held.status, localMutationStatusNeedsReview);
    expect((jsonDecode(held.payloadJson) as Map)['totalBudgetCents'], 90000);
    expect(state().totalBudget, 850);
    expect(state().reviewMutations, hasLength(1));
    events.clear();
    server.writes.clear();
  }

  test('a carry-over edit never replaces a plan held for review', () async {
    await holdTotalOf900();
    final held = (await database.getOutboxMutations()).single;

    await expectLater(
      notifier().saveCurrentCarryOverride(pocketId: 'food', cents: 10000),
      throwsA(
        isA<PocketsEarlierChangeWaiting>().having(
          (waiting) => waiting.needsReview,
          'needsReview',
          isTrue,
        ),
      ),
    );

    final kept = (await database.getOutboxMutations()).single;
    expect(kept.status, localMutationStatusNeedsReview);
    expect(kept.payloadJson, held.payloadJson);
    expect(server.writes, isEmpty);
    expect(carry('food'), isNull);
    expect(state().pendingCarryPocketIds, isEmpty);
    expect(state().reviewMutations, hasLength(1));
    expect(events.single.message, contains('Review saved Pocket plan'));
  });

  test('once the held plan is resolved, the carry-over edit saves', () async {
    await holdTotalOf900();
    await notifier().resolvePocketReview(
      (await database.getOutboxMutations()).single,
      reapply: true,
    );
    expect(server.totalBudgetCents, 90000);
    await notifier().load(bypassCache: true, force: true);

    await notifier().saveCurrentCarryOverride(pocketId: 'food', cents: 10000);

    expect(server.foodCarryOverride, 10000);
    expect(server.totalBudgetCents, 90000);
    expect(carry('food'), 10000);
  });

  test('applying a held plan leaves out a Pocket deleted meanwhile', () async {
    server.amounts[_funId] = 5000;
    await notifier().load(bypassCache: true, force: true);
    const localId = 'optimistic-pocket-1';
    notifier().applyOptimisticPockets(
      pockets: [
        for (final pocket in state().saved)
          pocket.id == 'food'
              ? pocket.copyWith(budgetAmountCents: 46000)
              : pocket,
        PocketEnvelope(
          id: localId,
          name: 'Travel',
          budgetAmountCents: 1000,
          spent: 0,
          currency: 'EUR',
          budgetId: 'budget',
          lastUpdated: DateTime(2026),
        ),
      ],
      budgetId: 'budget',
      envelopeCategories: {
        _funId: ['cinema'],
        localId: ['flights'],
      },
    );
    await notifier().queueCurrentPocketsSnapshotForSync();
    // The partner deletes Fun before this plan is sent.
    server
      ..amounts.remove(_funId)
      ..revision += 1;
    await container.read(mobileOutboxDrainerProvider).drain();
    final held = (await database.getOutboxMutations()).single;
    expect(held.status, localMutationStatusNeedsReview);
    server.writes.clear();

    await notifier().resolvePocketReview(held, reapply: true);

    final sent = ((server.writes.single['p_snapshot'] as Map)['pockets'] as List)
        .cast<Map>();
    expect(sent.map((pocket) => pocket['id']), ['food', 'coffee', localId]);
    expect(sent.last['categories'], ['flights']);
    expect(server.amounts, containsPair('food', 46000));
    expect(
      (await database.getOutboxMutations()).single.status,
      localMutationStatusSynced,
    );
  });

  test('an edit an older version queued across currencies waits for review and '
      "keeps this currency's total", () async {
    final before = state();
    notifier().applyOptimisticPockets(
      pockets: [
        for (final pocket in state().saved)
          pocket.id == 'food'
              ? pocket.copyWith(budgetAmountCents: 46000)
              : pocket,
      ],
      budgetId: 'budget',
    );
    await notifier().queueCurrentPocketsSnapshotForSync(
      rollbackState: before,
    );
    final row = (await database.getOutboxMutations()).single;
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    await database.enqueueMutation(
      clientMutationId: row.clientMutationId,
      entityType: row.entityType,
      entityId: row.entityId,
      operation: row.operation,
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

    await container.read(mobileOutboxDrainerProvider).drain();

    final held = (await database.getOutboxMutations()).single;
    expect(held.status, localMutationStatusNeedsReview);
    expect(server.writes, isEmpty);

    await notifier().resolvePocketReview(held, reapply: true);

    expect(server.amounts, {'food': 46000, 'coffee': 40000});
    expect(server.totalBudgetCents, 85000);
    expect(
      (await database.getOutboxMutations()).single.status,
      localMutationStatusSynced,
    );
  });

  /// A 100 carry-over for food saved without a connection.
  Future<void> carryWhileOffline() async {
    server.offline = true;
    await notifier().saveCurrentCarryOverride(pocketId: 'food', cents: 10000);
    expect(carry('food'), 10000);
    expect(
      (await database.getOutboxMutations()).single.status,
      localMutationStatusQueued,
    );
  }

  Future<void> sync() async {
    // The offline save's own reload is over before the connection returns.
    await Future<void>.delayed(pocketsSilentReloadDebounce * 3);
    server.offline = false;
    await container.read(mobileOutboxDrainerProvider).drain();
    // The open screen reads the saved plan by itself.
    for (var i = 0; i < 300 && state().serverRevision != server.revision; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(state().serverRevision, server.revision);
  }

  Map<String, dynamic> sentFood() =>
      ((server.writes.last['p_snapshot'] as Map)['pockets'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((pocket) => pocket['id'] == 'food');

  test('turning rollover off keeps the plan of a waiting carry-over', () async {
    await carryWhileOffline();
    notifier().applyOptimisticPockets(
      pockets: [
        for (final pocket in state().saved)
          pocket.id == 'food'
              ? pocket.copyWith(
                  budgetAmountCents: 46000,
                  rolloverEnabled: false,
                )
              : pocket,
      ],
      budgetId: 'budget',
    );
    await notifier().queueCurrentPocketsSnapshotForSync();

    await sync();

    expect(server.writes, hasLength(2));
    expect(sentFood(), isNot(contains('carryOverrideCents')));
    expect(server.amounts, {'food': 46000, 'coffee': 40000});
    expect(server.foodRollover, isFalse);
    expect(server.foodCarryOverride, isNull);
    expect(
      (await database.getOutboxMutations()).single.status,
      localMutationStatusSynced,
    );
    expect(events.single.feature, pocketCarryNotSavedFeature);
  });

  for (final sentBy in ['the background sync', 'the next save']) {
    test('a carry-over whose month ended does not take the plan down '
        '($sentBy)', () async {
      await carryWhileOffline();
      if (sentBy == 'the background sync') {
        await notifier().saveTotalBudget(900);
        server.monthEnded = true;
        await sync();
      } else {
        server
          ..offline = false
          ..monthEnded = true;
        await notifier().saveTotalBudget(900);
      }

      expect(server.totalBudgetCents, 90000);
      expect(server.foodCarryOverride, isNull);
      expect(
        (await database.getOutboxMutations()).single.status,
        localMutationStatusSynced,
      );
      expect(state().totalBudget, 900);
      expect(carry('food'), isNull);
      expect(events.single.feature, pocketCarryNotSavedFeature);
    });
  }

  test('a plan refused for another reason is still refused once', () async {
    await signInForTest('user');
    await carryWhileOffline();
    await notifier().saveTotalBudget(900);
    server
      ..offline = false
      ..monthEnded = true
      ..refusesEverything = true;
    await container.read(mobileOutboxDrainerProvider).drain();

    expect(server.totalBudgetCents, 85000);
    expect(
      (await database.getOutboxMutations()).single.status,
      localMutationStatusCancelled,
    );
    expect(events.single.feature, 'pockets');
  });

  test('loading and saving a plan keep every cent', () async {
    server
      ..totalBudgetCents = 85019
      ..amounts.addAll({'food': 45007, 'coffee': 40004});
    await notifier().load(bypassCache: true, force: true);
    expect(state().saved.map((pocket) => pocket.budgetAmountCents), [
      45007,
      40004,
    ]);

    final before = state();
    notifier().applyOptimisticPockets(
      pockets: [
        for (final pocket in before.saved)
          pocket.id == 'food' ? pocket.copyWith(color: '#112233') : pocket,
      ],
      budgetId: before.budgetId,
    );
    final change = await notifier().queueCurrentPocketsSnapshotForSync(
      rollbackState: before,
    );
    await notifier().persistQueuedPocketsSnapshotNow(change);
    expect(server.amounts, {'food': 45007, 'coffee': 40004});
    expect(server.totalBudgetCents, 85019);

    // The same total again moves nothing.
    await notifier().saveTotalBudget(850.19);
    expect(server.amounts, {'food': 45007, 'coffee': 40004});

    await notifier().saveTotalBudget(900.07);
    expect(server.totalBudgetCents, 90007);
  });
}
