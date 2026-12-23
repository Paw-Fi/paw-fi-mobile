import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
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
      'canonicalPocketIds': <String, String>{},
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
          'rollover_enabled': id == 'food',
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
        final path = request.url.path;
        final Object body = path.endsWith('/rpc/save_pockets_month_v1')
            ? server.save(jsonDecode(request.body) as Map<String, dynamic>)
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
}
