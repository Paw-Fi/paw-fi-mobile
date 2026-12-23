import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/constants/budget_templates.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/edit_pocket_envelope_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/toast_counting.dart';

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'actor', email: '');
}

class _QuietAnalytics extends AnalyticsNotifier {
  _QuietAnalytics(super.ref);

  @override
  void refresh(String userId) {}
}

class _LoadedPockets extends PocketsNotifier {
  _LoadedPockets(super.ref, super.params, PocketsState loaded) {
    state = loaded;
  }

  @override
  Future<void> load({bool bypassCache = false, bool force = false}) async {}
}

const _nameTaken =
    'You already have a Pocket with this name this month. Choose another '
    'name.';

void main() {
  const foodId = '00000000-0000-4000-8000-000000000001';
  const rentId = '00000000-0000-4000-8000-000000000002';
  final month = DateTime(2026, 12);
  final single = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    periodMonth: month,
    currency: 'EUR',
  );
  final several = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    periodMonth: month,
    currency: 'EUR',
    selectedCurrencies: const ['EUR', 'USD'],
  );
  PocketEnvelope pocket(String id, String name) => PocketEnvelope(
    id: id,
    name: name,
    budgetAmountCents: 40000,
    spent: 0,
    currency: 'EUR',
    lastUpdated: month,
  );
  PocketsState loaded(List<PocketEnvelope> pockets, {double total = 1000}) =>
      PocketsState.initial().copyWith(
        isLoading: false,
        currency: 'EUR',
        periodMonth: month,
        budgetId: 'budget-EUR',
        serverRevision: 7,
        totalBudget: total,
        savedTotalBudget: total,
        saved: pockets,
        editing: pockets,
        envelopeCategories: {
          for (final pocket in pockets) pocket.id: ['groceries'],
        },
      );
  final foodAndRent = [pocket(foodId, 'Food'), pocket(rentId, 'Rent')];

  late MonekoDatabase database;
  late SharedPreferences prefs;
  late List<Map<String, dynamic>> sent;
  // This month's total in the budgets table.
  late int targetTotalCents;
  // A code the server refuses the save with.
  String? refusal;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-key',
      httpClient: MockClient((request) async {
        http.Response json(Object body, [int status = 200]) => http.Response(
          jsonEncode(body),
          status,
          headers: {'content-type': 'application/json'},
          request: request,
        );
        final path = request.url.path;
        final query = request.url.queryParameters;
        if (path.endsWith('/save_pockets_month_v1')) {
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          sent.add(params);
          if (refusal != null) {
            return json({'code': 'P0001', 'message': refusal!}, 400);
          }
          return json({
            'success': true,
            'budgetId': 'budget-${params['p_currency']}',
            'revision': 8,
            'canonicalPocketIds': {
              for (final pocket
                  in ((params['p_snapshot'] as Map)['pockets'] as List)
                      .cast<Map>())
                if ('${pocket['id']}'.startsWith('optimistic-'))
                  pocket['id']: 'copied-${params['p_currency']}',
            },
          });
        }
        if (path.endsWith('/get_pockets_month_v4')) {
          return json({'server_revision': 7, 'envelopes': <Object>[]});
        }
        if (path.endsWith('/budgets')) {
          final isSource = query['period_month']!.contains('2026-11');
          final currency = query['currency'] == 'eq.USD' ? 'USD' : 'EUR';
          return json([
            {
              'id': '${isSource ? 'source' : 'budget'}-$currency',
              'total_budget_cents': isSource ? 100000 : targetTotalCents,
              'currency': currency,
              'period_month': isSource ? '2026-11-01' : '2026-12-01',
            },
          ]);
        }
        if (path.endsWith('/budget_envelopes')) {
          final currency = query['budget_id']!.contains('USD') ? 'USD' : 'EUR';
          final row = {
            'id': 'source-pocket-$currency',
            'name': 'Travel',
            'budget_amount_cents': 50000,
            'color': null,
            'icon': 'flight',
            'logo_url': null,
            'rollover_group_id': 'group-$currency',
            'rollover_enabled': true,
            'rollover_negative': false,
            'rollover_cap_cents': 20000,
            'opening_rollover_cents': 0,
            'currency_tracking': 'all',
          };
          // Like the server: only the columns asked for.
          final columns = query['select']!.split(',').toSet();
          return json([
            {
              for (final MapEntry(:key, :value) in row.entries)
                if (columns.contains(key)) key: value,
            },
          ]);
        }
        return json(<Object>[]);
      }),
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    database = MonekoDatabase.inMemory();
    sent = [];
    targetTotalCents = 0;
    refusal = null;
  });
  tearDown(() => database.close());

  ProviderContainer container(PocketsScopeParams scope, PocketsState state) {
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedIn.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        localDatabaseProvider.overrideWith((ref) async => database),
        networkReachabilityProvider.overrideWith((ref) => const Stream.empty()),
        localTransactionRevisionProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        analyticsProvider.overrideWith(_QuietAnalytics.new),
        userCategoryListsProvider.overrideWith(
          (ref) async => const UserCategoryLists(
            expenseCategories: ['groceries', 'housing'],
            incomeCategories: [],
          ),
        ),
        pocketsProvider(
          scope,
        ).overrideWith((ref) => _LoadedPockets(ref, scope, state)),
      ],
    );
    addTearDown(container.dispose);
    container.read(pocketsProvider(scope));
    return container;
  }

  Map<String, dynamic> snapshotOf(Map<String, dynamic> request) =>
      Map<String, dynamic>.from(request['p_snapshot'] as Map);

  for (final (name, scope) in [
    ('one currency', single),
    ('several currencies', several),
  ]) {
    test('copying last month ($name) keeps the total already set and every '
        "Pocket's settings", () async {
      targetTotalCents = 75000;
      final scoped = container(scope, loaded(const [], total: 750));
      await scoped
          .read(pocketsProvider(scope).notifier)
          .copyPocketsFromMonth(DateTime(2026, 11));

      expect(sent, hasLength(scope == single ? 1 : 2));
      for (final request in sent) {
        final snapshot = snapshotOf(request);
        expect(snapshot['totalBudgetCents'], 75000);
        final copied = (snapshot['pockets'] as List).single as Map;
        expect(copied['currencyTracking'], 'all');
        expect(copied['rolloverCapCents'], 20000);
        expect(copied['rolloverGroupId'], 'group-${request['p_currency']}');
      }
    });

    test('copying last month ($name) copies the total when none is '
        'set', () async {
      final scoped = container(scope, loaded(const [], total: 0));
      await scoped
          .read(pocketsProvider(scope).notifier)
          .copyPocketsFromMonth(DateTime(2026, 11));
      for (final request in sent) {
        expect(snapshotOf(request)['totalBudgetCents'], 100000);
      }
      expect(sent, isNotEmpty);
    });
  }

  test('a copy held for review keeps the currency tracking it copied', () {
    final draft = buildPocketReviewDraft(
      current: loaded(const []),
      rawPockets: [
        {
          'id': 'optimistic-pocket-1-0',
          'name': 'Travel',
          'budgetAmountCents': 50000,
          'rolloverGroupId': 'group-EUR',
          'currencyTracking': 'all',
        },
      ],
      deletedPocketIds: const [],
      replaceCategories: true,
      replaceMissingPockets: false,
      householdId: null,
    );
    expect(draft.pockets.single.currencyTracking, 'all');
  });

  Future<void> open(
    WidgetTester tester,
    ProviderContainer container, {
    PocketEnvelope? existing,
    List<PocketEnvelope> allPockets = const [],
    List<String> otherPlanNames = const [],
    ValueChanged<PocketTemplate>? onSaveOffline,
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MutationErrorHost(
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => EditPocketEnvelopeSheet.show(
                    context: context,
                    scopeParams: single,
                    existingEnvelope: existing,
                    initialCategories: const ['groceries'],
                    totalBudget: 1000,
                    unallocatedBudget: 200,
                    budgetId: 'budget-EUR',
                    allPockets: allPockets,
                    otherPlanNames: otherPlanNames,
                    onSaveOffline: onSaveOffline,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> saveAs(WidgetTester tester, String name) async {
    await tester.enterText(find.byType(TextField).first, name);
    await tester.pump();
    await tester.tap(find.byType(MonekoSheetConfirmButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets("renaming a Pocket to another Pocket's name is refused before "
      'anything is saved', (tester) async {
    await open(
      tester,
      container(single, loaded(foodAndRent)),
      existing: foodAndRent.first,
      allPockets: foodAndRent,
    );
    await saveAs(tester, ' RENT ');
    expect(find.text(_nameTaken), findsOneWidget);
    expect(find.byType(EditPocketEnvelopeSheet), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
    expect(await database.getOutboxMutations(), isEmpty);
    expect(sent, isEmpty);
  });

  testWidgets('a plan that is not saved yet cannot hold one name twice', (
    tester,
  ) async {
    final saved = <String>[];
    await open(
      tester,
      container(single, loaded(const [])),
      existing: foodAndRent.first,
      otherPlanNames: const ['Rent'],
      onSaveOffline: (template) => saved.add(template.name),
    );
    await saveAs(tester, 'rent');
    expect(find.text(_nameTaken), findsOneWidget);
    expect(saved, isEmpty);
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('a queued Pocket whose name was taken meanwhile is undone, '
      'explained and not sent again', (tester) async {
    refusal = 'POCKET_NAME_TAKEN';
    final scoped = container(single, loaded(foodAndRent));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scoped,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MutationErrorHost(child: Scaffold(body: SizedBox.expand())),
        ),
      ),
    );
    await tester.runAsync(() async {
      await database.enqueueMutation(
        clientMutationId: 'queued-save',
        entityType: 'pockets_month',
        entityId: 'personal:personal:2026-12-01:EUR',
        operation: 'save_pockets_month',
        payload: buildPocketsMonthMutationPayload(
          userId: 'actor',
          scopeType: PocketsScopeType.personal,
          householdId: null,
          periodMonth: '2026-12-01',
          currency: 'EUR',
          budgetId: 'budget-EUR',
          totalBudgetCents: 100000,
          pockets: [...foodAndRent, pocket('optimistic-pocket-1', 'Travel')],
          envelopeCategories: const {},
          mutationRevision: 'first',
          expectedServerRevision: 7,
          rollbackState: loaded(foodAndRent),
        ),
      );
      await scoped.read(mobileOutboxDrainerProvider).drain();
      await scoped.read(mobileOutboxDrainerProvider).drain();
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(_nameTaken), findsOneWidget);
    expect(sent, hasLength(1));
    expect(
      (await tester.runAsync(database.getOutboxMutations))!.single.status,
      localMutationStatusCancelled,
    );
    await tester.pump(const Duration(seconds: 8));
  });
}
