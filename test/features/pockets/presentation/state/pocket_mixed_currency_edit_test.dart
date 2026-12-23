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
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/pages/pocket_details_page.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_details_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/edit_pocket_envelope_sheet.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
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

class _NoWallets extends ScopedWalletsNotifier {
  @override
  Future<List<WalletEntity>> build() async => [];
}

/// The production notifier with a month already loaded; saves cannot reach
/// the server.
class _LoadedPockets extends PocketsNotifier {
  _LoadedPockets(super.ref, super.params, PocketsState loaded) {
    state = loaded;
  }

  @override
  Future<void> load({bool bypassCache = false, bool force = false}) async {}

  @override
  Future<PocketMonthWriteResult> persistQueuedPocketsSnapshotNow(
    PocketsMutationHandle mutation,
  ) async {
    throw TimeoutException('offline');
  }
}

void main() {
  final month = DateTime(2026, 12);
  PocketEnvelope pocket(String id, String currency, int cents) =>
      PocketEnvelope(
        id: id,
        name: id,
        budgetAmountCents: cents,
        spent: 0,
        currency: currency,
        lastUpdated: month,
      );
  final food = pocket('food', 'EUR', 40000);
  final rent = pocket('rent', 'EUR', 60000);
  final travel = pocket('travel', 'USD', 50000);
  const categories = {
    'food': ['groceries'],
    'rent': ['housing'],
    'travel': ['travel'],
  };

  final mixedScope = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    periodMonth: month,
    currency: 'EUR',
    selectedCurrencies: const ['EUR', 'USD'],
  );
  final eurScope = nativePocketsScopeParams(
    mixedScope,
    currency: 'eur',
    periodMonth: month,
  );
  // EUR 1,000 and USD 500: the page shows about EUR 1,450.
  final mixedState = PocketsState.initial().copyWith(
    isLoading: false,
    currency: 'EUR',
    periodMonth: month,
    budgetId: 'eur-budget',
    serverRevision: 7,
    totalBudget: 1450,
    savedTotalBudget: 1450,
    nativeBudgetByCurrency: const {'EUR': 1000, 'USD': 500},
    saved: [food, rent, travel],
    editing: [food, rent, travel],
    envelopeCategories: categories,
    savedEnvelopeCategories: categories,
  );
  final eurState = PocketsState.initial().copyWith(
    isLoading: false,
    currency: 'EUR',
    periodMonth: month,
    budgetId: 'eur-budget',
    serverRevision: 7,
    totalBudget: 1000,
    savedTotalBudget: 1000,
    saved: [food, rent],
    editing: [food, rent],
    envelopeCategories: const {
      'food': ['groceries'],
      'rent': ['housing'],
    },
    savedEnvelopeCategories: const {
      'food': ['groceries'],
      'rent': ['housing'],
    },
  );

  late MonekoDatabase database;
  late ProviderContainer container;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-key',
      httpClient: MockClient(
        (request) async => http.Response(
          request.url.path.endsWith('/envelope_category_links')
              ? jsonEncode([
                  {'category': 'groceries'},
                ])
              : '[]',
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        ),
      ),
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    database = MonekoDatabase.inMemory();
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedIn.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        localDatabaseProvider.overrideWith((ref) async => database),
        networkReachabilityProvider.overrideWith((ref) => const Stream.empty()),
        localTransactionRevisionProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        analyticsProvider.overrideWith(_QuietAnalytics.new),
        scopedWalletsProvider.overrideWith(_NoWallets.new),
        userCategoryListsProvider.overrideWith(
          (ref) async => const UserCategoryLists(
            expenseCategories: ['groceries', 'housing', 'travel'],
            incomeCategories: [],
          ),
        ),
        pocketsProvider(
          mixedScope,
        ).overrideWith((ref) => _LoadedPockets(ref, mixedScope, mixedState)),
        pocketsProvider(
          eurScope,
        ).overrideWith((ref) => _LoadedPockets(ref, eurScope, eurState)),
        pocketDetailsProvider.overrideWith(
          (ref, query) => PocketDetailsData(
            transactions: [],
            aggregateTransactions: [],
            linkedCategories: [],
            categorySpending: [],
            dailySpending: [],
            totalSpentLastMonth: 0,
            projectedSpend: 0,
            dailyAverage: 0,
            rolloverHistory: [],
            rolloverBreakdown: null,
          ),
        ),
      ],
    );
  });

  tearDown(() {
    container.dispose();
    database.close();
  });

  Future<void> openEditor(WidgetTester tester) async {
    tester.view.physicalSize = const Size(600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PocketDetailsPage(pocketId: 'food', scopeParams: mixedScope),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.edit).first);
    await tester.pumpAndSettle();
    expect(find.byType(EditPocketEnvelopeSheet), findsOneWidget);
  }

  Future<Map<String, dynamic>> queued() async => Map<String, dynamic>.from(
    jsonDecode((await database.getOutboxMutations()).single.payloadJson) as Map,
  );
  List<String> ids(Map<String, dynamic> payload) => [
    for (final row in payload['pockets'] as List) (row as Map)['id'] as String,
  ];
  PocketsState mixed() => container.read(pocketsProvider(mixedScope));

  testWidgets(
    'editing a Pocket with two currencies selected saves only its own plan',
    (tester) async {
      await openEditor(tester);
      await tester.enterText(find.byType(TextField).first, 'Groceries');
      await tester.pump();
      await tester.tap(find.byType(MonekoSheetConfirmButton));
      await tester.pumpAndSettle();

      final payload = await queued();
      expect(payload['currency'], 'EUR');
      expect(payload['totalBudgetCents'], 100000);
      expect(ids(payload), unorderedEquals(['food', 'rent']));
      // The view of both currencies shows it at once, its total unchanged.
      expect(mixed().saved.map((pocket) => pocket.name), [
        'Groceries',
        'rent',
        'travel',
      ]);
      expect(mixed().totalBudget, 1450);
      await tester.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'deleting a Pocket with two currencies selected keeps both totals',
    (tester) async {
      await openEditor(tester);
      final l10n = lookupAppLocalizations(const Locale('en'));
      final delete = find.descendant(
        of: find.byType(EditPocketEnvelopeSheet),
        matching: find.text(l10n.delete),
      );
      await tester.ensureVisible(delete);
      await tester.tap(delete);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.delete).last);
      await tester.pumpAndSettle();

      final payload = await queued();
      expect(payload['totalBudgetCents'], 100000);
      expect(payload['deletedPocketIds'], ['food']);
      expect(ids(payload), ['rent']);
      expect(mixed().saved.map((pocket) => pocket.id), ['rent', 'travel']);
      expect(mixed().totalBudget, 1450);
      await tester.pump(const Duration(seconds: 8));
    },
  );

  test('nothing is queued from a view of several currencies', () async {
    final notifier = container.read(pocketsProvider(mixedScope).notifier);
    await expectLater(
      notifier.queueCurrentPocketsSnapshotForSync(),
      throwsA(isA<Exception>()),
    );
    expect(await database.getOutboxMutations(), isEmpty);
  });

  test('a converted total queued by an older version is never sent', () async {
    final before = mixedState.toCacheJson();
    var sent = 0;
    Future<PocketMonthWriteResult> send(Map<String, dynamic> snapshot) =>
        savePocketMonthSnapshot(
          userId: 'actor',
          scope: 'personal',
          householdId: null,
          periodMonth: '2026-12-01',
          currency: 'EUR',
          expectedRevision: 7,
          mutationId: 'month:first',
          snapshot: snapshot,
          invokeRpc: (_, _) async {
            sent++;
            return {
              'success': true,
              'budgetId': 'eur-budget',
              'revision': 8,
              'canonicalPocketIds': <String, String>{},
            };
          },
        );
    final snapshot = <String, dynamic>{
      'currency': 'EUR',
      'totalBudgetCents': 145000,
      'selectedCurrencies': ['EUR', 'USD'],
      'rollbackState': jsonDecode(jsonEncode(before)),
      'pockets': <Object>[],
    };
    await expectLater(send(snapshot), throwsA(isA<PocketMonthWriteRejected>()));
    expect(sent, 0);
    // Only the EUR plan exists: the total was not converted.
    await send({
      ...snapshot,
      'totalBudgetCents': 100000,
      'rollbackState': jsonDecode(
        jsonEncode(
          mixedState
              .copyWith(
                nativeBudgetByCurrency: const {'EUR': 1000, 'USD': 0},
                saved: [food, rent],
              )
              .toCacheJson(),
        ),
      ),
    });
    expect(sent, 1);
  });
}
