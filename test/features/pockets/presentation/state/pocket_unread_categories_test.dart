import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/edit_pocket_envelope_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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

void main() {
  const foodId = '00000000-0000-4000-8000-000000000001';
  const rentId = '00000000-0000-4000-8000-000000000002';
  final month = DateTime(2026, 12);
  final scope = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    periodMonth: month,
    currency: 'EUR',
  );
  PocketEnvelope pocket(String id, String name) => PocketEnvelope(
    id: id,
    name: name,
    budgetAmountCents: 40000,
    spent: 0,
    currency: 'EUR',
    lastUpdated: month,
  );
  PocketsState loaded(Map<String, List<String>> categories) =>
      PocketsState.initial().copyWith(
        isLoading: false,
        currency: 'EUR',
        periodMonth: month,
        budgetId: 'budget',
        serverRevision: 7,
        totalBudget: 1000,
        savedTotalBudget: 1000,
        saved: [pocket(foodId, 'Food'), pocket(rentId, 'Rent')],
        editing: [pocket(foodId, 'Food'), pocket(rentId, 'Rent')],
        envelopeCategories: categories,
        savedEnvelopeCategories: categories,
        // Where a Pocket may also have no category at all.
        features: const PocketFeatures(
          persistentPockets: true,
          transactionAssignments: true,
          membersCapable: true,
        ),
      );

  late MonekoDatabase database;
  late SharedPreferences prefs;
  late List<Map<String, dynamic>> sent;
  late bool online;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-key',
      httpClient: MockClient((request) async {
        if (!online) throw const SocketException('Network is unreachable');
        Object body = <Object>[];
        if (request.url.path.endsWith('/save_pockets_month_v1')) {
          sent.add(jsonDecode(request.body) as Map<String, dynamic>);
          body = {
            'success': true,
            'budgetId': 'budget',
            'revision': 8,
            'canonicalPocketIds': <String, String>{},
          };
        }
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    database = MonekoDatabase.inMemory();
    sent = [];
    online = false;
  });
  tearDown(() => database.close());

  ProviderContainer container(PocketsState state) {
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

  Future<void> rename(WidgetTester tester, ProviderContainer container) async {
    final state = container.read(pocketsProvider(scope));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => EditPocketEnvelopeSheet.show(
                  context: context,
                  scopeParams: scope,
                  existingEnvelope: state.saved.first,
                  totalBudget: 1000,
                  unallocatedBudget: 200,
                  budgetId: 'budget',
                  allPockets: state.saved,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Groceries');
    await tester.pump();
    await tester.tap(find.byType(MonekoSheetConfirmButton));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 8));
  }

  Future<Map<String, dynamic>> queued() async => Map<String, dynamic>.from(
    jsonDecode((await database.getOutboxMutations()).single.payloadJson) as Map,
  );
  Map<String, dynamic> pocketOf(Map<String, dynamic> snapshot, String id) =>
      Map<String, dynamic>.from(
        (snapshot['pockets'] as List).cast<Map>().singleWhere(
          (pocket) => pocket['id'] == id,
        ),
      );

  testWidgets('renaming a Pocket offline keeps its categories', (tester) async {
    await rename(
      tester,
      container(
        loaded({
          foodId: ['groceries'],
          rentId: ['housing'],
        }),
      ),
    );
    final food = pocketOf(await queued(), foodId);
    expect(food['name'], 'Groceries');
    expect(food['categories'], ['groceries']);
  });

  testWidgets('categories that could not be read are not sent as none', (
    tester,
  ) async {
    await rename(
      tester,
      container(
        loaded({
          rentId: ['housing'],
        }),
      ),
    );
    final payload = await queued();
    expect(pocketOf(payload, foodId)['name'], 'Groceries');
    expect(pocketOf(payload, foodId).containsKey('categories'), isFalse);
    expect(pocketOf(payload, rentId)['categories'], ['housing']);
  });

  /// A rename 6.0.4 queued offline: its categories were stored as none.
  Future<void> queueOldRename({bool emptyCategoriesKnown = false}) =>
      database.enqueueMutation(
        clientMutationId: 'old-save',
        entityType: 'pockets_month',
        entityId: 'personal:personal:2026-12-01:EUR',
        operation: 'save_pockets_month',
        payload: {
          'mutationRevision': 'first',
          'expectedServerRevision': 7,
          'userId': 'actor',
          'scope': 'personal',
          'householdId': null,
          'periodMonth': '2026-12-01',
          'currency': 'EUR',
          'budgetId': 'budget',
          'totalBudgetCents': 100000,
          'replaceMissingPockets': false,
          'replaceCategories': true,
          if (emptyCategoriesKnown) pocketEmptyCategoriesKnownKey: true,
          'deletedPocketIds': <String>[],
          'pockets': [
            {
              'id': foodId,
              'name': 'Groceries',
              'budgetAmountCents': 40000,
              'currency': 'EUR',
              'categories': <String>[],
            },
            {
              'id': rentId,
              'name': 'Rent',
              'budgetAmountCents': 40000,
              'currency': 'EUR',
              'categories': ['housing'],
            },
          ],
        },
      );

  test('a rename an older version queued keeps the categories', () async {
    online = true;
    await queueOldRename();
    await container(loaded({})).read(mobileOutboxDrainerProvider).drain();
    final snapshot = Map<String, dynamic>.from(
      sent.single['p_snapshot'] as Map,
    );
    expect(pocketOf(snapshot, foodId)['name'], 'Groceries');
    expect(pocketOf(snapshot, foodId).containsKey('categories'), isFalse);
    expect(pocketOf(snapshot, rentId)['categories'], ['housing']);
  });

  test('categories the user cleared are sent as none', () async {
    online = true;
    await queueOldRename(emptyCategoriesKnown: true);
    await container(loaded({})).read(mobileOutboxDrainerProvider).drain();
    final snapshot = Map<String, dynamic>.from(
      sent.single['p_snapshot'] as Map,
    );
    expect(pocketOf(snapshot, foodId)['categories'], isEmpty);
  });

  test('a held plan leaves categories it does not list alone', () {
    final current = loaded({
      foodId: ['groceries'],
      rentId: ['housing'],
    });
    final draft = buildPocketReviewDraft(
      current: current,
      rawPockets: [
        {'id': foodId, 'name': 'Groceries', 'budgetAmountCents': 40000},
      ],
      deletedPocketIds: const [],
      replaceCategories: true,
      replaceMissingPockets: false,
      householdId: null,
    );
    expect(draft.pockets.first.name, 'Groceries');
    expect(draft.categories, current.envelopeCategories);
  });
}
