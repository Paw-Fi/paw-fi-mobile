import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/onboarding/domain/onboarding_budget_sync_service.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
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
const _readRpc = 'get_pockets_month_v4';
const _saveRpc = 'save_pockets_month_v1';

http.Response _ok(http.Request request, Object body, {int status = 200}) =>
    http.Response(jsonEncode(body), status, headers: _json, request: request);

Map<String, dynamic> _month({
  required int revision,
  String? budgetId,
  List<Map<String, dynamic>> envelopes = const [],
}) => {
  'server_revision': revision,
  'budget': budgetId == null ? null : {'id': budgetId},
  'envelopes': envelopes,
};

const _conflict = {
  'success': false,
  'code': 'REVISION_CONFLICT',
  'currentRevision': 99,
};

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

  List<Map<String, dynamic>> rpcCalls(String name) => [
    for (final request in requests)
      if (request.url.pathSegments.last == name)
        jsonDecode(request.body) as Map<String, dynamic>,
  ];

  /// Requests that write a table directly instead of through an RPC.
  Iterable<http.Request> tableWrites() => requests.where(
    (request) =>
        request.method != 'GET' && !request.url.pathSegments.contains('rpc'),
  );

  /// Answers the month read with [reads] in order (the last one repeats) and
  /// the month save with [saves] in order. A save of `null` succeeds.
  _Handler backend({
    required List<Map<String, dynamic>> reads,
    List<Object?> saves = const [null],
  }) {
    var readCount = 0;
    var saveCount = 0;
    return (request) {
      final name = request.url.pathSegments.last;
      if (name == _readRpc) {
        final index = readCount < reads.length ? readCount : reads.length - 1;
        readCount++;
        return _ok(request, reads[index]);
      }
      if (name == _saveRpc) {
        final index = saveCount < saves.length ? saveCount : saves.length - 1;
        saveCount++;
        final answer = saves[index];
        if (answer is http.Response Function(http.Request)) {
          return answer(request);
        }
        if (answer != null) return _ok(request, answer);
        final params = jsonDecode(request.body) as Map<String, dynamic>;
        final pockets = (params['p_snapshot']['pockets'] as List)
            .cast<Map<String, dynamic>>();
        return _ok(request, {
          'success': true,
          'revision': (params['p_expected_revision'] as int) + 1,
          'budgetId': params['p_snapshot']['budgetId'] ?? 'new-budget',
          'canonicalPocketIds': {
            for (final (index, pocket) in pockets.indexed)
              pocket['id']: 'pocket-$index',
          },
        });
      }
      if (name == 'user_transaction_categories') {
        return http.Response('', 201, request: request);
      }
      throw StateError('Unexpected ${request.method} ${request.url}');
    };
  }

  Future<
    ({
      ProviderContainer container,
      List<String> refreshed,
      StarterBudgetOutcome? outcome,
      Object? error,
    })
  >
  run(
    WidgetTester tester, {
    required PocketsScopeParams scopeParams,
    double totalBudget = 1000,
    List<PocketTemplate>? pockets,
    String currency = 'EUR',
    MonekoDatabase? database,
  }) async {
    final localDatabase = database ?? MonekoDatabase.inMemory();
    if (database == null) addTearDown(localDatabase.close);
    final refreshed = <String>[];
    late WidgetRef widgetRef;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          analyticsProvider.overrideWith((ref) => _Analytics(ref, refreshed)),
          localDatabaseProvider.overrideWith((ref) async => localDatabase),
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

    StarterBudgetOutcome? outcome;
    final error = await tester.runAsync(() async {
      try {
        outcome = await OnboardingBudgetSyncService.createStarterBudget(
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
        );
        return null;
      } catch (error) {
        return error;
      }
    });
    return (
      container: container,
      refreshed: refreshed,
      outcome: outcome,
      error: error,
    );
  }

  testWidgets(
    'household starter plan is one revisioned save with exact cents and '
    'category keys',
    (tester) async {
      handler = backend(reads: [_month(revision: 4, budgetId: 'space-budget')]);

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
      );

      expect(result.error, isNull);
      expect(result.outcome, StarterBudgetOutcome.created);

      // The Space month is read by household; a cycle starting on Nov 25
      // belongs to the November budget month.
      final read = rpcCalls(_readRpc).single;
      expect(read['p_scope'], 'household');
      expect(read['p_household_id'], 'space-1');
      expect(read['p_budget_month'], '2026-11-01');
      expect(read['p_currency'], 'EUR');
      expect(read['p_allow_currency_fallback'], false);

      final save = rpcCalls(_saveRpc).single;
      expect(save['p_scope'], 'household');
      expect(save['p_household_id'], 'space-1');
      expect(save['p_period_month'], '2026-11-01');
      expect(save['p_currency'], 'EUR');
      expect(save['p_expected_revision'], 4);
      expect(
        save['p_mutation_id'],
        'onboarding-starter:user-1:household:space-1:EUR:2026-11-01:4',
      );
      final snapshot = save['p_snapshot'] as Map<String, dynamic>;
      expect(snapshot['budgetId'], 'space-budget');
      expect(snapshot['totalBudgetCents'], 150050);
      expect(snapshot['replaceMissingPockets'], false);
      expect(snapshot['deletedPocketIds'], isEmpty);
      final pockets = (snapshot['pockets'] as List).cast<Map>();
      expect(pockets.map((p) => p['budgetAmountCents']), [90030, 60020]);
      expect(pockets.map((p) => p['color']), ['#336699', null]);
      expect(pockets.map((p) => p['currency']), everyElement('EUR'));
      expect(pockets.map((p) => p['categories']), [
        ['groceries', 'rent'],
        isEmpty,
      ]);

      // Nothing is written outside the atomic save; built-in categories
      // never create custom category rows.
      expect(tableWrites(), isEmpty);

      expect(result.refreshed, ['user-1']);
      expect(result.container.read(widgetSyncVersionProvider), 1);
      expect(result.container.read(pocketsRefreshSignalProvider), 1);
    },
  );

  testWidgets('existing Pockets are kept, never replaced', (tester) async {
    handler = backend(
      reads: [
        _month(
          revision: 9,
          budgetId: 'budget-1',
          envelopes: [
            {'id': 'old-1', 'currency': 'EUR'},
          ],
        ),
      ],
    );

    final result = await run(
      tester,
      scopeParams: PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 12, 1),
      ),
    );

    expect(result.error, isNull);
    expect(result.outcome, StarterBudgetOutcome.keptExisting);
    expect(rpcCalls(_saveRpc), isEmpty);
    expect(tableWrites(), isEmpty);
    expect(result.refreshed, isEmpty);
  });

  testWidgets('custom categories are upserted with the pocket icon key', (
    tester,
  ) async {
    handler = backend(reads: [_month(revision: 0)]);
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
    final read = rpcCalls(_readRpc).single;
    expect(read['p_scope'], 'personal');
    expect(read['p_household_id'], isNull);
    expect(read['p_budget_month'], '2026-03-01');

    final upsert = tableWrites().single;
    expect(upsert.url.pathSegments.last, 'user_transaction_categories');
    expect(
      upsert.url.queryParameters['on_conflict'],
      'user_id,name,transaction_type',
    );
    // An existing custom category keeps the user's colour and icon.
    expect(upsert.headers['Prefer'], contains('resolution=ignore-duplicates'));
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
    // Custom categories exist before a Pocket links them.
    expect(
      requests.indexOf(upsert),
      lessThan(requests.indexWhere((r) => r.url.pathSegments.last == _saveRpc)),
    );

    // Each Pocket links its custom category; a built-in category belongs to
    // one Pocket only.
    final snapshot = rpcCalls(_saveRpc).single['p_snapshot'] as Map;
    expect(snapshot['budgetId'], isNull);
    expect(snapshot['totalBudgetCents'], 100000);
    final pockets = (snapshot['pockets'] as List).cast<Map>();
    expect(pockets.first['categories'], ['category 0', 'groceries']);
    expect(pockets.skip(1).map((p) => p['categories']), [
      for (var index = 1; index < icons.length; index++) ['category $index'],
    ]);
    expect(
      pockets.fold<int>(0, (sum, p) => sum + (p['budgetAmountCents'] as int)),
      100000,
    );
  });

  testWidgets('Pockets created meanwhile by another session are kept', (
    tester,
  ) async {
    handler = backend(
      reads: [
        _month(revision: 2),
        _month(
          revision: 3,
          budgetId: 'raced-budget',
          envelopes: [
            {'id': 'raced-pocket', 'currency': 'EUR'},
          ],
        ),
      ],
      saves: [_conflict],
    );

    final result = await run(
      tester,
      scopeParams: PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 6, 1),
      ),
    );

    expect(result.error, isNull);
    expect(result.outcome, StarterBudgetOutcome.keptExisting);
    expect(rpcCalls(_readRpc), hasLength(2));
    expect(rpcCalls(_saveRpc), hasLength(1));
    expect(result.refreshed, isEmpty);
  });

  testWidgets(
    'a concurrent change without Pockets is saved again at its new revision',
    (tester) async {
      handler = backend(
        reads: [
          _month(revision: 2),
          _month(revision: 3, budgetId: 'raced-budget'),
        ],
        saves: [_conflict, null],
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
      expect(result.outcome, StarterBudgetOutcome.created);
      final saves = rpcCalls(_saveRpc);
      expect(saves.map((save) => save['p_expected_revision']), [2, 3]);
      expect(saves.last['p_household_id'], 'portfolio-1');
      expect(saves.last['p_mutation_id'], endsWith(':3'));
      expect(saves.last['p_snapshot']['budgetId'], 'raced-budget');
      expect(result.refreshed, ['user-1']);
    },
  );

  testWidgets('a repeated conflict is not swallowed', (tester) async {
    handler = backend(
      reads: [_month(revision: 2), _month(revision: 3)],
      saves: [_conflict, _conflict],
    );

    final result = await run(
      tester,
      scopeParams: PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 6, 1),
      ),
    );

    expect(result.error, isA<PocketMonthRevisionConflict>());
    expect(rpcCalls(_saveRpc), hasLength(2));
    expect(result.refreshed, isEmpty);
  });

  testWidgets('a rejected save is not swallowed and writes nothing else', (
    tester,
  ) async {
    handler = backend(
      reads: [_month(revision: 0)],
      saves: [
        (http.Request request) => _ok(request, {
          'code': '42501',
          'message': 'permission denied',
        }, status: 403),
      ],
    );

    final result = await run(
      tester,
      scopeParams: PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 6, 1),
      ),
    );

    expect(result.error, isNotNull);
    expect(result.outcome, isNull);
    expect(tableWrites(), isEmpty);
    expect(result.refreshed, isEmpty);
  });

  testWidgets('a month without a revision fails closed', (tester) async {
    handler = backend(reads: [<String, dynamic>{}]);

    final result = await run(
      tester,
      scopeParams: PocketsScopeParams(
        scope: PocketsScopeType.personal,
        periodMonth: DateTime(2026, 6, 1),
      ),
    );

    expect(result.error, isA<PocketMonthRevisionUnavailable>());
    expect(rpcCalls(_saveRpc), isEmpty);
    expect(tableWrites(), isEmpty);
  });

  // Setup can be repeated while a plan made in the app still waits on this
  // device. Saving a starter plan now would move the month on, so the waiting
  // plan could no longer sync.
  for (final (label, status, isKept) in [
    ('waiting to sync', localMutationStatusQueued, true),
    ('held for review', localMutationStatusNeedsReview, true),
    ('already given up', localMutationStatusCancelled, false),
  ]) {
    testWidgets('a repeated setup ${isKept ? 'keeps' : 'ignores'} a plan '
        '$label', (tester) async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      const mutationId =
          'mobile_pockets_user-1_personal_personal_2026-06-01_EUR';
      await database.enqueuePocketMonthMutation(
        clientMutationId: mutationId,
        entityId: 'month',
        build: (_) => {'periodMonth': '2026-06-01', 'currency': 'EUR'},
      );
      final queued = (await database.getOutboxMutations()).single;
      if (status == localMutationStatusNeedsReview) {
        await database.markMutationNeedsReviewIfPayloadMatches(
          clientMutationId: mutationId,
          expectedPayloadJson: queued.payloadJson,
          error: 'refused',
        );
      } else if (status == localMutationStatusCancelled) {
        await database.markMutationCancelled(
          clientMutationId: mutationId,
          error: 'given up',
        );
      }
      handler = backend(reads: [_month(revision: 0)]);

      final result = await run(
        tester,
        scopeParams: PocketsScopeParams(
          scope: PocketsScopeType.personal,
          periodMonth: DateTime(2026, 6, 1),
        ),
        database: database,
      );

      expect(result.error, isNull);
      expect(
        result.outcome,
        isKept
            ? StarterBudgetOutcome.keptExisting
            : StarterBudgetOutcome.created,
      );
      expect(rpcCalls(_saveRpc), hasLength(isKept ? 0 : 1));
      expect(tableWrites(), isEmpty);
      expect((await database.getOutboxMutations()).single.status, status);
    });
  }
}
