import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/onboarding/domain/onboarding_budget_sync_service.dart';
import 'package:moneko/features/pockets/presentation/constants/budget_templates.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref, this.refreshedUsers);

  final List<String> refreshedUsers;

  @override
  void refresh(String userId) => refreshedUsers.add(userId);
}

typedef _Handler = http.Response Function(http.Request request);

const _json = {'content-type': 'application/json'};

http.Response _ok(http.Request request, Object body, {int status = 200}) =>
    http.Response(jsonEncode(body), status, headers: _json, request: request);

void main() {
  final requests = <http.Request>[];
  late _Handler handler;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        requests.add(request);
        return handler(request);
      }),
    );
  });

  setUp(requests.clear);

  Iterable<http.Request> requestsFor(String method, String table) =>
      requests.where(
        (request) =>
            request.method == method && request.url.pathSegments.last == table,
      );

  /// Answers inserts with generated ids and everything else with [rows].
  _Handler backend({
    required List<Map<String, dynamic>> Function(int lookup) budgets,
    List<Map<String, dynamic>> envelopes = const [],
    http.Response Function(http.Request request)? budgetInsert,
  }) {
    var budgetLookups = 0;
    var envelopeInserts = 0;
    return (request) {
      final table = request.url.pathSegments.last;
      if (request.method == 'GET' && table == 'budgets') {
        return _ok(request, budgets(budgetLookups++));
      }
      if (request.method == 'GET' && table == 'budget_envelopes') {
        return _ok(request, envelopes);
      }
      if (request.method == 'POST' && table == 'budgets') {
        return budgetInsert?.call(request) ??
            _ok(request, {'id': 'new-budget'}, status: 201);
      }
      if (request.method == 'POST' && table == 'budget_envelopes') {
        envelopeInserts++;
        return _ok(request, {'id': 'envelope-$envelopeInserts'}, status: 201);
      }
      return http.Response('', 204, request: request);
    };
  }

  Future<({ProviderContainer container, List<String> refreshed, Object? error})>
  run(
    WidgetTester tester, {
    required PocketsScopeParams scopeParams,
    double totalBudget = 1000,
    List<PocketTemplate>? pockets,
    Set<String> builtinCategoryNames = const {'groceries'},
    String currency = 'EUR',
  }) async {
    final refreshed = <String>[];
    late WidgetRef widgetRef;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          analyticsProvider.overrideWith((ref) => _Analytics(ref, refreshed)),
        ],
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Consumer(
            builder: (context, ref, _) {
              widgetRef = ref;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SizedBox)),
    );

    final error = await tester.runAsync(() async {
      try {
        await OnboardingBudgetSyncService.createStarterBudget(
          ref: widgetRef,
          scopeParams: scopeParams,
          userId: 'user-1',
          selectedCurrency: currency,
          totalBudget: totalBudget,
          pockets:
              pockets ??
              [
                PocketTemplate(
                  name: 'Groceries',
                  weight: 1,
                  iconName: 'local_grocery_store',
                  suggestedCategories: const ['Groceries'],
                ),
              ],
          builtinCategoryNames: builtinCategoryNames,
        );
        return null;
      } catch (error) {
        return error;
      }
    });
    return (container: container, refreshed: refreshed, error: error);
  }

  testWidgets(
    'household budget replaces prior Pockets and splits cents by weight',
    (tester) async {
      handler = backend(
        budgets: (_) => [
          {'id': 'space-budget'},
        ],
        envelopes: [
          {'id': 'old-1'},
          {'id': 'old-2'},
          {'id': null},
        ],
      );

      final result = await run(
        tester,
        scopeParams: PocketsScopeParams(
          scope: PocketsScopeType.household,
          householdId: 'space-1',
          periodMonth: DateTime(2026, 12, 10),
          financialMonthStartDay: 25,
        ),
        totalBudget: 1500.5,
        pockets: [
          PocketTemplate(
            name: 'Living',
            weight: 0.6,
            iconName: 'house',
            color: const Color(0xFF336699),
            suggestedCategories: const ['Groceries', 'Rent'],
          ),
          PocketTemplate(name: 'Fun', weight: 0.4, iconName: 'celebration'),
        ],
        builtinCategoryNames: const {'groceries', 'rent'},
      );

      // The Space budget is looked up by household, not by member.
      final lookup = requestsFor('GET', 'budgets').single.url.queryParameters;
      expect(lookup['household_id'], 'eq.space-1');
      expect(lookup.containsKey('user_id'), isFalse);
      expect(lookup['currency'], 'eq.EUR');
      // A cycle starting on Nov 25 belongs to the November budget month.
      expect(lookup['period_month'], 'eq.2026-11-01');

      final update = requestsFor('PATCH', 'budgets').single;
      expect(update.url.queryParameters['id'], 'eq.space-budget');
      final budget = jsonDecode(update.body) as Map<String, dynamic>;
      expect(budget['total_budget_cents'], 150050);
      expect(budget['household_id'], 'space-1');
      expect(budget['period_month'], '2026-11-01');
      expect(requestsFor('POST', 'budgets'), isEmpty);

      // Only real envelope ids are removed, children before parents.
      final deletes = requests.where((r) => r.method == 'DELETE').toList();
      expect(deletes.map((r) => r.url.pathSegments.last), [
        'envelope_category_links',
        'envelope_allocations',
        'budget_envelopes',
      ]);
      expect(
        deletes[0].url.queryParameters['envelope_id'],
        'in.("old-1","old-2")',
      );
      expect(
        deletes[1].url.queryParameters['envelope_id'],
        'in.("old-1","old-2")',
      );
      expect(deletes[2].url.queryParameters['budget_id'], 'eq.space-budget');

      final envelopes = requestsFor(
        'POST',
        'budget_envelopes',
      ).map((r) => jsonDecode(r.body) as Map<String, dynamic>).toList();
      expect(envelopes.map((e) => e['budget_amount_cents']), [90030, 60020]);
      expect(envelopes.map((e) => e['color']), ['#336699', null]);
      expect(envelopes.every((e) => e['household_id'] == 'space-1'), isTrue);
      expect(envelopes.every((e) => e['currency'] == 'EUR'), isTrue);

      final allocations = requestsFor('POST', 'envelope_allocations').toList();
      expect(allocations, hasLength(2));
      expect(
        allocations.first.url.queryParameters['on_conflict'],
        'envelope_id,period_month',
      );
      final allocation = jsonDecode(allocations.first.body);
      expect(allocation['envelope_id'], 'envelope-1');
      expect(allocation['amount_cents'], 90030);
      expect(allocation['period_month'], '2026-11-01');

      final links =
          jsonDecode(requestsFor('POST', 'envelope_category_links').single.body)
              as List;
      expect(links, [
        {'envelope_id': 'envelope-1', 'category': 'groceries'},
        {'envelope_id': 'envelope-1', 'category': 'rent'},
      ]);
      // Built-in categories never create custom category rows.
      expect(requestsFor('POST', 'user_transaction_categories'), isEmpty);

      expect(result.refreshed, ['user-1']);
      expect(result.container.read(widgetSyncVersionProvider), 1);
    },
  );

  testWidgets('custom categories are upserted with the pocket icon key', (
    tester,
  ) async {
    handler = backend(budgets: (_) => const []);
    const icons = {
      'house': 'apartment',
      'bolt': 'bolt',
      'credit_card': 'card',
      'savings': 'savings',
      'groups': 'people',
      'child_care': 'child',
      'local_grocery_store': 'grocery',
      'restaurant': 'restaurant',
      'directions_car': 'car',
      'subscriptions': 'tv',
      'pets': 'pet',
      'flight': 'plane',
      'calendar_today': 'bill',
      'coffee': 'coffee',
      'celebration': 'party',
      'account_balance_wallet': 'bank',
      ' pets ': 'pet',
      'rocket': 'tag',
      '': 'tag',
    };

    final result = await run(
      tester,
      scopeParams: PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 3, 31),
      ),
      pockets: [
        for (final (index, icon) in icons.keys.indexed)
          PocketTemplate(
            name: 'Pocket $index',
            weight: 1 / icons.length,
            iconName: icon,
            color: index == 0 ? const Color(0xFF102030) : null,
            suggestedCategories: ['Category $index', 'GROCERIES'],
          ),
      ],
    );

    expect(result.error, isNull);
    final lookup = requestsFor('GET', 'budgets').single.url.queryParameters;
    expect(lookup['user_id'], 'eq.user-1');
    expect(lookup['household_id'], 'is.null');
    expect(lookup['period_month'], 'eq.2026-03-01');

    final created =
        jsonDecode(requestsFor('POST', 'budgets').single.body)
            as Map<String, dynamic>;
    expect(created['household_id'], isNull);
    expect(created['total_budget_cents'], 100000);

    final upsert = requestsFor('POST', 'user_transaction_categories').single;
    expect(
      upsert.url.queryParameters['on_conflict'],
      'user_id,name,transaction_type',
    );
    final categories = (jsonDecode(upsert.body) as List)
        .cast<Map<String, dynamic>>()
        .toList();
    expect(categories, hasLength(icons.length));
    expect(categories.map((c) => c['icon_key']), icons.values);
    expect(categories.map((c) => c['name']), [
      for (var index = 0; index < icons.length; index++) 'category $index',
    ]);
    expect(categories.every((c) => c['transaction_type'] == 'expense'), isTrue);
    expect(categories.every((c) => c['user_id'] == 'user-1'), isTrue);
    expect(categories.first['color_argb'], 0xFF102030);
    expect(categories[1]['color_argb'], isNull);

    // Every pocket links its custom category and the built-in one.
    final links =
        jsonDecode(requestsFor('POST', 'envelope_category_links').single.body)
            as List;
    expect(links, hasLength(icons.length * 2));
    // A new budget has no previous Pockets to delete.
    expect(requests.where((r) => r.method == 'DELETE'), isEmpty);
  });

  testWidgets('a concurrent budget insert is resolved by updating the winner', (
    tester,
  ) async {
    handler = backend(
      budgets: (lookup) => lookup == 0
          ? const []
          : [
              {'id': 'raced-budget'},
            ],
      budgetInsert: (request) => _ok(request, {
        'code': '23505',
        'message': 'duplicate key value',
      }, status: 409),
    );

    final result = await run(
      tester,
      scopeParams: PocketsScopeParams(
        scope: PocketsScopeType.portfolio,
        householdId: 'portfolio-1',
        periodMonth: DateTime(2026, 6, 15),
      ),
    );

    expect(result.error, isNull);
    expect(requestsFor('GET', 'budgets'), hasLength(2));
    expect(
      requestsFor('GET', 'budgets').last.url.queryParameters['household_id'],
      'eq.portfolio-1',
    );
    final update = requestsFor('PATCH', 'budgets').single;
    expect(update.url.queryParameters['id'], 'eq.raced-budget');
    expect(
      jsonDecode(
        requestsFor('POST', 'budget_envelopes').single.body,
      )['budget_id'],
      'raced-budget',
    );
  });

  testWidgets('a conflict whose winner cannot be found is not swallowed', (
    tester,
  ) async {
    handler = backend(
      budgets: (_) => const [],
      budgetInsert: (request) => _ok(request, {
        'code': '23505',
        'message': 'duplicate key value',
      }, status: 409),
    );

    final result = await run(
      tester,
      scopeParams: PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 6, 1),
      ),
    );
    expect(
      result.error,
      isA<PostgrestException>().having((e) => e.code, 'code', '23505'),
    );
    expect(requestsFor('POST', 'budget_envelopes'), isEmpty);
  });

  testWidgets('non-conflict insert failures stop before writing Pockets', (
    tester,
  ) async {
    handler = backend(
      budgets: (_) => const [],
      budgetInsert: (request) => _ok(request, {
        'code': '42501',
        'message': 'permission denied',
      }, status: 403),
    );

    final result = await run(
      tester,
      scopeParams: PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 6, 1),
      ),
    );
    expect(
      result.error,
      isA<PostgrestException>().having((e) => e.code, 'code', '42501'),
    );
    // Only the initial lookup ran; there was no conflict re-lookup.
    expect(requestsFor('GET', 'budgets'), hasLength(1));
    expect(requestsFor('POST', 'budget_envelopes'), isEmpty);
  });
}
