import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: CategoryCustomizationSheet()),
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

  testWidgets('rules explain themselves and are labelled All Spaces', (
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
          useCount: 2,
          lastUsedAt: null,
        ),
      ],
    );
    await tester.pumpAndSettle();

    expect(find.text('AI MAPPINGS'), findsOneWidget);
    expect(find.text('All Spaces'), findsOneWidget);
    expect(
      find.text(
        'When the AI picks the first category, Moneko saves it under the '
        'second. Applies in all your spaces.',
      ),
      findsOneWidget,
    );
    expect(find.text('Restaurants'), findsWidgets);
    expect(find.text('Groceries'), findsWidgets);
    expect(find.text('Created in an older version'), findsNothing);
  });

  testWidgets('a held rule offers Activate and Remove, through the outbox', (
    tester,
  ) async {
    final (database, _, _) = await pumpSheet(
      tester,
      cached: const [],
      rules: [
        const UserCategoryRemapPreference(
          transactionType: 'expense',
          fromCategory: 'restaurants',
          toCategory: 'groceries',
          useCount: 1,
          lastUsedAt: null,
          held: true,
        ),
      ],
    );
    await database.replaceCategoryRemapsFromRemote(
      userId: 'category-owner',
      remaps: [
        LocalCategoryRemapPreference(
          userId: 'category-owner',
          transactionType: 'expense',
          fromCategory: 'restaurants',
          toCategory: 'groceries',
          useCount: 1,
          lastUsedAt: DateTime.utc(2026, 11, 1),
          held: true,
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('Created in an older version'), findsOneWidget);

    await openMenu(tester, 'Created in an older version');
    expect(find.text('Activate'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
    await tester.tap(find.text('Activate'));
    await tester.pumpAndSettle();

    final mutation = (await database.getOutboxMutations()).single;
    expect(mutation.operation, 'activate_category_remap');
    expect(
      (await database.getCategoryRemapPreferences(
        userId: 'category-owner',
      )).single.held,
      isFalse,
    );
  });

  testWidgets('nothing cached shows a skeleton, never an empty list', (
    tester,
  ) async {
    final response = Completer<FunctionResponse>();
    await pumpSheet(tester, listResponse: () => response.future);

    expect(find.text('REMEMBERED CATEGORIES'), findsOneWidget);
    expect(find.byKey(const ValueKey('remembered-skeleton')), findsOneWidget);
    expect(find.textContaining('Nothing remembered yet'), findsNothing);

    response.complete(
      listed([
        serverPreference('セブンイレブン', 'groceries'),
        serverPreference('كارفور', 'restaurants'),
        serverPreference('बिग बाज़ार', 'groceries'),
      ]),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('remembered-skeleton')), findsNothing);
    for (final label in ['セブンイレブン', 'كارفور', 'बिग बाज़ार']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.textContaining('Nothing remembered yet'), findsNothing);
  });

  testWidgets('a resolved empty Space shows the empty state', (tester) async {
    await pumpSheet(tester, listResponse: () async => listed(const []));
    await tester.pumpAndSettle();

    expect(find.textContaining('Nothing remembered yet'), findsOneWidget);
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
    expect(find.textContaining('Nothing remembered yet'), findsNothing);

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

  testWidgets('change and remove are immediate, pending, and queued', (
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
    await tester.tap(find.text('Change category'));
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
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();

    expect(find.text('Corner Shop'), findsNothing);
    mutations = await database.getOutboxMutations();
    expect(
      mutations.map((mutation) => mutation.operation),
      containsAll(['update_preference', 'delete_preference']),
    );
  });

  testWidgets('older remembered descriptions are listed and removable', (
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
    expect(
      find.text('Remembered in an older version · All Spaces'),
      findsOneWidget,
    );

    await openMenu(tester, 'weekly shop');
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();

    expect(find.text('weekly shop'), findsNothing);
    expect(
      (await database.getOutboxMutations()).single.operation,
      'delete_remembered_description',
    );
  });

  testWidgets('deleting a category re-reads rules and remembered categories', (
    tester,
  ) async {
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
