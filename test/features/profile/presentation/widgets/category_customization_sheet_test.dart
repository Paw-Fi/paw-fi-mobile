import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/profile/presentation/widgets/category_customization_sheet.dart';
import 'package:moneko/features/home/presentation/state/category_preferences_provider.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  testWidgets('a confirmed category change refreshes after its caller closes',
      (tester) async {
    final response = Completer<FunctionResponse>();
    final client = _CategoryClient();
    final functions = _CategoryFunctions();
    when(() => client.functions).thenReturn(functions);
    when(() => functions.invoke('manage-user-categories',
        body: any(named: 'body'))).thenAnswer((_) => response.future);
    const actor = 'category-owner';
    final refreshes = <String>[];
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_CategoryAuth.new),
      supabaseClientProvider.overrideWithValue(client),
      analyticsProvider
          .overrideWith((ref) => _CategoryAnalytics(ref, refreshes)),
    ]);
    addTearDown(container.dispose);
    late Future<bool> mutation;
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Consumer(
            builder: (_, ref, __) => TextButton(
                  onPressed: () {
                    mutation = setUserCategoryHidden(
                        ref: ref,
                        categoryName: 'groceries',
                        transactionType: 'expense',
                        hidden: true);
                  },
                  child: const Text('Hide category'),
                )),
      ),
    ));
    await tester.tap(find.text('Hide category'));
    verify(() => functions.invoke('manage-user-categories',
        body: any(named: 'body'))).called(1);
    expect(refreshes, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());

    response.complete(FunctionResponse(status: 200, data: {'success': true}));
    await tester.pump();
    expect(await mutation, isTrue);
    expect(refreshes, [actor]);
  });

  const baseConfig = UserCategoryConfig(
    visibleExpenseCategories: <String>['groceries', 'restaurants', 'other'],
    visibleIncomeCategories: <String>['income', 'other'],
    hiddenExpenseCategories: <String>{},
    hiddenIncomeCategories: <String>{},
    customCategories: <UserCustomCategory>[],
  );
  const household = '11111111-1111-4111-8111-111111111111';

  LocalCategoryPreference preference({
    String id = 'pref-1',
    String? householdId,
    String label = 'Blue Bottle',
    String category = 'restaurants',
  }) => LocalCategoryPreference(
    userId: 'category-owner',
    householdId: householdId,
    id: id,
    transactionType: 'expense',
    anchorKind: 'merchant',
    label: label,
    category: category,
    updatedAt: DateTime.utc(2026, 12, 1),
  );

  /// Mounts the settings sheet on a real in-memory cache. `listResponse`
  /// answers `list_preferences`; other actions succeed.
  Future<(MonekoDatabase, ProviderContainer, List<Map<String, dynamic>>)>
  pumpSheet(
    WidgetTester tester, {
    UserCategoryConfig config = baseConfig,
    List<UserCategoryRemapPreference> rules = const [],
    List<LocalCategoryPreference>? cached,
    List<LocalRememberedDescription> remembered = const [],
    String? space,
    Future<FunctionResponse> Function()? listResponse,
    Locale? locale,
  }) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    if (cached != null) {
      await database.replaceCategoryPreferencesFromRemote(
        userId: 'category-owner',
        householdId: space,
        preferences: cached,
        rememberedDescriptions: remembered,
      );
    }
    final requests = <Map<String, dynamic>>[];
    final client = _CategoryClient();
    final functions = _CategoryFunctions();
    when(() => client.functions).thenReturn(functions);
    when(
      () =>
          functions.invoke('manage-user-categories', body: any(named: 'body')),
    ).thenAnswer((invocation) {
      final body = Map<String, dynamic>.from(
        invocation.namedArguments[#body] as Map,
      );
      requests.add(body);
      if (body['action'] == 'list_preferences' && listResponse != null) {
        return listResponse();
      }
      return Future.value(
        FunctionResponse(status: 200, data: {'success': true}),
      );
    });
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_CategoryAuth.new),
        supabaseClientProvider.overrideWithValue(client),
        localDatabaseProvider.overrideWith((ref) async => database),
        currentCategorySpaceProvider.overrideWithValue(space),
        userCategoryConfigProvider.overrideWith((ref) async => config),
        userCategoryRemapsProvider.overrideWith((ref) async => rules),
        // Queued edits stay in the outbox so the test can read them.
        mobileOutboxDrainerProvider.overrideWithValue(
          MobileOutboxDrainer(() => Completer<SyncCoordinator>().future),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: CategoryCustomizationSheet()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return (database, container, requests);
  }

  FunctionResponse listed(
    List<Map<String, dynamic>> preferences, {
    List<Map<String, dynamic>> remembered = const [],
  }) => FunctionResponse(
    status: 200,
    data: {
      'success': true,
      'preferences': preferences,
      'rememberedDescriptions': remembered,
    },
  );

  Map<String, dynamic> serverPreference(String label, String category) => {
    'id': 'server-$label',
    'householdId': null,
    'transactionType': 'expense',
    'anchorKind': 'merchant',
    'anchorKey': label.toLowerCase(),
    'label': label,
    'category': category,
    'updatedAt': '2026-12-09T10:00:00.000Z',
  };

  Future<void> openMenu(WidgetTester tester, String rowText) async {
    await tester.tap(
      find.descendant(
        of: find.ancestor(
          of: find.text(rowText),
          matching: find.byType(ListTile),
        ),
        matching: find.byIcon(Icons.more_vert),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('custom categories preserve stored names across settings UI', (
    tester,
  ) async {
    const categoryName = 'utilities (electricity and water)';
    await pumpSheet(
      tester,
      cached: const [],
      config: const UserCategoryConfig(
        visibleExpenseCategories: <String>[
          'groceries',
          'other',
          'uncategorized',
        ],
        visibleIncomeCategories: <String>['income', 'other'],
        hiddenExpenseCategories: <String>{},
        hiddenIncomeCategories: <String>{},
        customCategories: <UserCustomCategory>[
          UserCustomCategory(
            name: categoryName,
            transactionType: 'expense',
            colorArgb: 0xFF336699,
            iconKey: 'tag',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    final context = tester.element(find.byType(Scaffold));
    final l10n = AppLocalizations.of(context)!;

    expect(find.text(categoryName), findsOneWidget);

    await openMenu(tester, categoryName);

    expect(find.text(categoryName), findsWidgets);

    await tester.tap(find.text(l10n.delete).last);
    await tester.pumpAndSettle();

    expect(
      find.text(l10n.customCategoryDeleteConfirmation(categoryName)),
      findsOneWidget,
    );
  });

  testWidgets('rules keep their original simple list', (tester) async {
    await pumpSheet(
      tester,
      cached: const [],
      rules: const [
        UserCategoryRemapPreference(
          transactionType: 'expense',
          fromCategory: 'restaurants',
          toCategory: 'groceries',
          useCount: 2,
          lastUsedAt: null,
        ),
      ],
    );
    await tester.pumpAndSettle();

    expect(find.text('AI MAPPINGS'), findsOneWidget);
    expect(find.text('Restaurants'), findsWidgets);
    expect(find.text('Groceries'), findsWidgets);
    expect(find.text('All Spaces'), findsNothing);
    expect(find.textContaining('Moneko saves it under'), findsNothing);
  });

  testWidgets('a new rule chooses its category by the name the user sees', (
    tester,
  ) async {
    final (database, _, _) = await pumpSheet(
      tester,
      cached: const [],
      locale: const Locale('ja'),
      config: const UserCategoryConfig(
        visibleExpenseCategories: <String>['groceries', 'restaurants'],
        visibleIncomeCategories: <String>['income'],
        // A hidden category can still be the one that is replaced.
        hiddenExpenseCategories: <String>{'pharmacy'},
        hiddenIncomeCategories: <String>{},
        customCategories: <UserCustomCategory>[],
      ),
    );
    await tester.pumpAndSettle();
    final japanese = lookupAppLocalizations(const Locale('ja'));

    await tester.tap(find.text(japanese.addMapping));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(TextField),
      ),
      findsNothing,
    );
    await tester.tap(find.text(japanese.categoryRuleFrom));
    await tester.pumpAndSettle();
    await tester.tap(find.text(localizedCategoryName(japanese, 'pharmacy')).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(japanese.save));
    await tester.pumpAndSettle();

    final queued = (await database.getOutboxMutations()).single;
    expect(jsonDecode(queued.payloadJson), containsPair('fromCategory', 'pharmacy'));
    expect(jsonDecode(queued.payloadJson), containsPair('toCategory', 'groceries'));
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });

  testWidgets('a rule held from an older app version is not shown', (
    tester,
  ) async {
    await pumpSheet(
      tester,
      cached: const [],
      rules: const [
        UserCategoryRemapPreference(
          transactionType: 'expense',
          fromCategory: 'restaurants',
          toCategory: 'groceries',
          useCount: 1,
          lastUsedAt: null,
          held: true,
        ),
        UserCategoryRemapPreference(
          transactionType: 'expense',
          fromCategory: 'snacks',
          toCategory: 'coffee & tea',
          useCount: 1,
          lastUsedAt: null,
        ),
      ],
    );
    await tester.pumpAndSettle();

    // A rule row shows its source with the target beneath it.
    bool ruleShown(String from, String to) => find
        .ancestor(of: find.text(from), matching: find.byType(ListTile))
        .evaluate()
        .any(
          (tile) => find
              .descendant(
                of: find.byWidget(tile.widget),
                matching: find.text(to),
              )
              .evaluate()
              .isNotEmpty,
        );
    // It is never applied, so showing it would only add a choice to make.
    expect(ruleShown('Restaurants', 'Groceries'), isFalse);
    expect(ruleShown('Snacks', 'Coffee & Tea'), isTrue);
    expect(find.text('Activate'), findsNothing);
  });

  testWidgets('nothing cached shows a skeleton, never an empty list', (
    tester,
  ) async {
    final response = Completer<FunctionResponse>();
    await pumpSheet(tester, listResponse: () => response.future);

    expect(find.byKey(const ValueKey('remembered-skeleton')), findsOneWidget);

    response.complete(
      listed([
        serverPreference('セブンイレブン', 'groceries'),
        serverPreference('كارفور', 'restaurants'),
        serverPreference('बिग बाज़ार', 'groceries'),
      ]),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('remembered-skeleton')), findsNothing);
    expect(find.text('REMEMBERED CATEGORIES'), findsOneWidget);
    for (final label in ['セブンイレブン', 'كارفور', 'बिग बाज़ार']) {
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('with nothing remembered the section does not appear', (
    tester,
  ) async {
    await pumpSheet(tester, listResponse: () async => listed(const []));
    await tester.pumpAndSettle();

    expect(find.text('REMEMBERED CATEGORIES'), findsNothing);
    expect(find.byKey(const ValueKey('remembered-skeleton')), findsNothing);
    expect(find.text('AI MAPPINGS'), findsOneWidget);
  });

  testWidgets('a failed first read hides the section instead of an error', (
    tester,
  ) async {
    await pumpSheet(
      tester,
      listResponse: () async => throw Exception('offline'),
    );
    await tester.pumpAndSettle();

    expect(find.text('REMEMBERED CATEGORIES'), findsNothing);
    expect(find.byKey(const ValueKey('remembered-skeleton')), findsNothing);
  });

  testWidgets('cached rows stay visible while the refresh is in flight', (
    tester,
  ) async {
    final response = Completer<FunctionResponse>();
    final (_, _, requests) = await pumpSheet(
      tester,
      cached: [preference()],
      listResponse: () => response.future,
    );
    // Let the cache read and its cross-fade finish; the server has not
    // answered yet.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(requests.single['action'], 'list_preferences');
    expect(requests.single['householdId'], isNull);
    expect(find.text('Blue Bottle'), findsOneWidget);
    expect(find.byKey(const ValueKey('remembered-skeleton')), findsNothing);

    response.complete(listed([serverPreference('Corner Shop', 'groceries')]));
    await tester.pumpAndSettle();
    expect(find.text('Blue Bottle'), findsNothing);
    expect(find.text('Corner Shop'), findsOneWidget);
  });

  testWidgets('only the current Space is listed', (tester) async {
    final (database, _, _) = await pumpSheet(
      tester,
      cached: [preference(householdId: household, label: 'Shared Bakery')],
      space: household,
    );
    await database.replaceCategoryPreferencesFromRemote(
      userId: 'category-owner',
      householdId: null,
      preferences: [preference(label: 'Personal Cafe')],
      rememberedDescriptions: const [],
    );
    await tester.pumpAndSettle();

    expect(find.text('Shared Bakery'), findsOneWidget);
    expect(find.text('Personal Cafe'), findsNothing);
  });

  testWidgets('edit and delete are immediate, pending, and queued', (
    tester,
  ) async {
    final (database, _, _) = await pumpSheet(
      tester,
      cached: [
        preference(),
        preference(id: 'pref-2', label: 'Corner Shop'),
      ],
    );
    await tester.pumpAndSettle();
    double pendingOpacity(String label) => tester
        .widget<AnimatedOpacity>(
          find.descendant(
            of: find.ancestor(
              of: find.text(label),
              matching: find.byType(ListTile),
            ),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity;
    expect(pendingOpacity('Blue Bottle'), 0);

    await openMenu(tester, 'Blue Bottle');
    // The same Edit and Delete as the rules list above.
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('DELETE'), findsOneWidget);
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groceries').last);
    await tester.pumpAndSettle();

    var mutations = await database.getOutboxMutations();
    expect(mutations.single.operation, 'update_preference');
    expect(pendingOpacity('Blue Bottle'), 1);
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.text('Blue Bottle'),
          matching: find.byType(ListTile),
        ),
        matching: find.text('Groceries'),
      ),
      findsOneWidget,
    );

    await openMenu(tester, 'Corner Shop');
    await tester.tap(find.text('DELETE'));
    await tester.pumpAndSettle();

    expect(find.text('Corner Shop'), findsNothing);
    mutations = await database.getOutboxMutations();
    expect(
      mutations.map((mutation) => mutation.operation),
      containsAll(['update_preference', 'delete_preference']),
    );
  });

  testWidgets('older remembered descriptions join the same list', (
    tester,
  ) async {
    final (database, _, _) = await pumpSheet(
      tester,
      cached: const [],
      remembered: const [
        LocalRememberedDescription(
          userId: 'category-owner',
          transactionType: 'expense',
          matchKey: 'weekly shop',
          category: 'groceries',
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('REMEMBERED CATEGORIES'), findsOneWidget);
    expect(find.textContaining('older version'), findsNothing);

    await openMenu(tester, 'weekly shop');
    expect(find.text('Edit'), findsNothing);
    await tester.tap(find.text('DELETE'));
    await tester.pumpAndSettle();

    expect(find.text('weekly shop'), findsNothing);
    expect(
      (await database.getOutboxMutations()).single.operation,
      'delete_remembered_description',
    );
  });

  testWidgets('deleting a category re-reads rules, remembered categories and '
      'Pocket months', (tester) async {
    var serverRows = [serverPreference('Blue Bottle', 'restaurants')];
    final (database, container, requests) = await pumpSheet(
      tester,
      cached: [preference()],
      listResponse: () async => listed(serverRows),
    );
    await tester.pumpAndSettle();
    requests.clear();
    var ruleReads = 0;
    container.listen(userCategoryRemapsProvider, (_, __) => ruleReads += 1);
    final pocketsStep = container.read(pocketsRefreshSignalProvider);

    late Future<bool> deleted;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Consumer(
            builder: (_, ref, __) => TextButton(
              onPressed: () => deleted = deleteUserCustomCategory(
                ref: ref,
                name: 'restaurants',
                transactionType: 'expense',
              ),
              child: const Text('Delete category'),
            ),
          ),
        ),
      ),
    );
    // The server removed the preference together with its category.
    serverRows = [];
    await tester.tap(find.text('Delete category'));
    await tester.pumpAndSettle();

    expect(await deleted, isTrue);
    expect(
      requests.map((body) => body['action']),
      containsAllInOrder(['delete', 'list_preferences']),
    );
    expect(ruleReads, greaterThan(0));
    // Its entries went to another category on the server.
    expect(container.read(pocketsRefreshSignalProvider), pocketsStep + 1);
    // The server no longer lists the preference, so the cache drops it.
    expect(
      await database.getCategoryPreferences(
        userId: 'category-owner',
        householdId: null,
      ),
      isEmpty,
    );
  });
}

class _CategoryAuth extends Auth {
  @override
  AppUser build() =>
      const AppUser(uid: 'category-owner', email: 'owner@example.test');
}

class _CategoryClient extends Mock implements SupabaseClient {}

class _CategoryFunctions extends Mock implements FunctionsClient {}

class _CategoryAnalytics extends AnalyticsNotifier {
  _CategoryAnalytics(super.ref, this.refreshes);

  final List<String> refreshes;

  @override
  void refresh(String userId) => refreshes.add(userId);
}
