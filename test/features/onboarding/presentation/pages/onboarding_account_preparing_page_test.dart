import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_account_preparing_page.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/data/models/subscription_details.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_management_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _TestAuth extends Auth {
  _TestAuth(this._user);

  final AppUser _user;

  @override
  AppUser build() => _user;
}

class _WaitingManagement extends SubscriptionManagementNotifier {
  _WaitingManagement(this._refreshed, [this._details]);

  final Future<void> _refreshed;
  final SubscriptionDetails? _details;

  @override
  Future<SubscriptionDetails?> build() async => _details;

  @override
  Future<void> refresh() => _refreshed;
}

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref);

  @override
  void refresh(String userId) {}
}

Future<http.Response>? _pendingAccountRead;
http.Response? Function(http.Request request)? _respond;

Future<void> pumpPage(
  WidgetTester tester, {
  required SharedPreferences prefs,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authProvider.overrideWith(
          () => _TestAuth(const AppUser(uid: 'u1', email: 'u1@example.com')),
        ),
      ],
      child: MaterialApp(
        theme: ThemeData.light(useMaterial3: true),
        home: const OnboardingAccountPreparingPage(autoStart: false),
      ),
    ),
  );
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'test-anon-key',
      httpClient: MockClient((request) async {
        final answer = _respond?.call(request);
        if (answer != null) return answer;
        final pending = _pendingAccountRead;
        return pending != null ? await pending : http.Response('[]', 200);
      }),
    );
  });

  testWidgets('closing during account preparation skips later widget reads', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    _pendingAccountRead = pending.future;
    addTearDown(() => _pendingAccountRead = null);
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authProvider.overrideWith(
            () => _TestAuth(const AppUser(uid: 'u1', email: 'u1@example.com')),
          ),
        ],
        child: const MaterialApp(home: OnboardingAccountPreparingPage()),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    pending.complete(http.Response('[]', 200));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    expect(tester.takeException(), isNull);
  });

  // This page saves plans as personal budgets, so it must never save one that
  // was made for a Shared Space, nor one the user set aside. An account that
  // already has data sees the plan first.
  const empty = '[]';
  const save = OnboardingPlanChoice.save;
  const later = OnboardingPlanChoice.later;
  for (final (intent, before, account, after, location) in [
    (OnboardingIntent.makeBudget, '', empty, save, 'here'),
    (OnboardingIntent.trackSpending, '', empty, save, 'here'),
    (OnboardingIntent.splitExpenses, '', empty, '', 'here'),
    (OnboardingIntent.makeBudget, later, empty, later, 'here'),
    (OnboardingIntent.makeBudget, '', '[{"id":"x"}]', '', 'plan'),
    // An account that could not be read is not taken for an empty one.
    (OnboardingIntent.makeBudget, '', null, '', 'retry'),
  ]) {
    testWidgets('a $intent plan ("$before") on account $account: "$after"',
        (tester) async {
      _respond = (request) => http.Response(
            account ?? '{"message":"refused"}',
            account == null ? 400 : 200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
      addTearDown(() => _respond = null);
      final prefs = await SharedPreferences.getInstance();
      final store = OnboardingPreauthDraftStore(prefs, uid: 'u1');
      await store.save(
        budgetQuestionIds
            .fold(
              OnboardingPreauthDraft.initial(),
              (draft, question) => draft.withAnswer(question, 'any'),
            )
            .withCurrency('EUR')
            .copyWith(
              intent: intent,
              wantsStarterPockets: true,
              planChoice: before,
            ),
      );
      final subscription = Completer<void>();
      final router = GoRouter(
        initialLocation: onboardingPrepareLocation,
        routes: [
          GoRoute(
            path: '/onboarding',
            builder: (_, state) => state.uri.queryParameters['stage'] == 'pre'
                ? const Text('plan')
                : const OnboardingAccountPreparingPage(),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authProvider.overrideWith(() => _TestAuth(
                const AppUser(uid: 'u1', email: 'u1@example.com'),
              )),
          // What follows needs a subscription; it waits here.
          subscriptionManagementProvider
              .overrideWith(() => _WaitingManagement(subscription.future)),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      final l10n = lookupAppLocalizations(const Locale('en'));
      expect(find.text(l10n.onboardingConfirmPlanSave), findsNothing);
      expect(find.text(l10n.onboardingConfirmPlanLater), findsNothing);
      expect(
        find.text('plan'),
        location == 'plan' ? findsOneWidget : findsNothing,
      );
      expect(
        find.text(l10n.onboardingPreparingCtaTryAgain),
        location == 'retry' ? findsOneWidget : findsNothing,
      );
      // Stored before the save itself, so one that is cut off is made later.
      expect(store.load().planChoice, after);
      await tester.pumpWidget(const SizedBox.shrink());
      subscription.complete();
      await tester.pump(const Duration(milliseconds: 10));
      expect(tester.takeException(), isNull);
    });
  }

  for (final (name, hasPockets, provider, message, isStop) in [
    ('a saved plan goes on by itself', false, 'stripe', 'saved', false),
    ('Pockets that were kept go on by itself', true, 'stripe', 'kept', false),
    ('a restored subscription is shown', false, 'app_store', 'saved', true),
  ]) {
    testWidgets(name, (tester) async {
      var saves = 0;
      http.Response json(http.Request request, Object body) => http.Response(
            jsonEncode(body),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
      _respond = (request) {
        switch (request.url.pathSegments.last) {
          case 'get_pockets_month_v4':
            return json(request, {
              'server_revision': 0,
              'budget': null,
              'envelopes': [
                if (hasPockets) {'id': 'mine', 'name': 'Mine'},
              ],
            });
          case 'save_pockets_month_v1':
            saves++;
            final snapshot = (jsonDecode(request.body)
                as Map<String, dynamic>)['p_snapshot'] as Map;
            return json(request, {
              'success': true,
              'revision': 1,
              'budgetId': 'budget',
              'canonicalPocketIds': {
                for (final (index, pocket)
                    in (snapshot['pockets'] as List).indexed)
                  (pocket as Map)['id']: 'pocket-$index',
              },
            });
        }
        return json(request, const []);
      };
      addTearDown(() => _respond = null);
      final prefs = await SharedPreferences.getInstance();
      final store = OnboardingPreauthDraftStore(prefs, uid: 'u1');
      await store.save(
        budgetQuestionIds
            .fold(
              OnboardingPreauthDraft.initial(),
              (draft, question) => draft.withAnswer(question, 'any'),
            )
            .withCurrency('EUR')
            .copyWith(
              intent: OnboardingIntent.makeBudget,
              wantsStarterPockets: true,
            ),
      );
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final router = GoRouter(
        initialLocation: onboardingPrepareLocation,
        routes: [
          GoRoute(
            path: '/onboarding',
            builder: (_, state) =>
                state.uri.toString() == onboardingPostLocation
                    ? const Text('next')
                    : const OnboardingAccountPreparingPage(),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          localDatabaseProvider.overrideWith((_) async => database),
          analyticsProvider.overrideWith(_Analytics.new),
          authProvider.overrideWith(() => _TestAuth(
                const AppUser(uid: 'u1', email: 'u1@example.com'),
              )),
          subscriptionManagementProvider.overrideWith(() => _WaitingManagement(
                Future.value(),
                SubscriptionDetails(
                  subscription: Subscription(
                    id: 'sub',
                    userId: 'u1',
                    provider: provider,
                    plan: 'plus',
                    status: 'active',
                    currentPeriodEnd:
                        DateTime.now().add(const Duration(days: 30)),
                    createdAt: DateTime.now(),
                  ),
                  invoices: const [],
                ),
              )),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(OnboardingAccountPreparingPage)),
      );
      final l10n = lookupAppLocalizations(const Locale('en'));
      final shown = find.text(message == 'saved'
          ? l10n.onboardingBudgetSavedTitle
          : l10n.onboardingBudgetKeptBody);
      for (var i = 0; i < 100 && shown.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (!isStop) expect(find.text(l10n.continueAction), findsNothing);
      }
      expect(shown, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(saves, hasPockets ? 0 : 1);
      expect(store.load().planChoice, OnboardingPlanChoice.saved);
      if (isStop) {
        expect(find.text('next'), findsNothing);
        expect(
          find.text(l10n.onboardingPreparingTitleAppStoreRestored),
          findsOneWidget,
        );
        await tester.tap(find.text(l10n.continueAction));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(find.text('next'), findsOneWidget);
      expect(find.text(l10n.continueAction), findsNothing);
      expect(container.read(mainShellTabIndexProvider), 2);
      // The message leaves by itself.
      await tester.pump(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Continue stays hidden while setup is still in progress', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();

    await pumpPage(tester, prefs: prefs);

    expect(find.text('Continue'), findsNothing);
  });

  test('a failed setup offers a retry, never Continue', () {
    final l10n = lookupAppLocalizations(const Locale('en'));

    expect(
      onboardingPreparingPrimaryActionLabel(
        l10n,
        isDone: false,
        setupError: 'subscription_setup_failed',
      ),
      l10n.onboardingPreparingCtaTryAgain,
    );
    expect(
      onboardingPreparingPrimaryActionLabel(
        l10n,
        isDone: false,
        setupError: 'budget_setup_failed',
      ),
      'Try again',
    );
    expect(
      onboardingPreparingPrimaryActionLabel(
        l10n,
        isDone: false,
        setupError: 'budget_validation_failed',
      ),
      l10n.onboardingPreparingCtaOpenDashboard,
    );
    expect(
      onboardingPreparingPrimaryActionLabel(
        l10n,
        isDone: true,
        setupError: null,
      ),
      'Continue',
    );
  });

  test(
    'subscription preparation progress advances gradually and remains capped',
    () {
      expect(
        onboardingSubscriptionPreparationVisualProgress(Duration.zero),
        0.1,
      );
      expect(
        onboardingSubscriptionPreparationVisualProgress(
          const Duration(seconds: 10),
        ),
        closeTo(0.35, 0.001),
      );
      expect(
        onboardingSubscriptionPreparationVisualProgress(
          const Duration(seconds: 30),
        ),
        0.6,
      );
    },
  );

  test('completion copy explains Family Sharing access', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final copy = onboardingCompletionCopyForSubscription(
      l10n: l10n,
      details: SubscriptionDetails(
        subscription: Subscription(
          id: 'sub_family',
          userId: 'u1',
          provider: 'app_store',
          appStoreInAppOwnershipType: 'FAMILY_SHARED',
          plan: 'plus',
          status: 'active',
          currentPeriodEnd: DateTime.now().add(const Duration(days: 30)),
          createdAt: DateTime.now(),
        ),
        invoices: const [],
      ),
    );

    expect(
      copy.progressLabel,
      l10n.onboardingPreparingProgressFamilySharingRestored,
    );
    expect(copy.title, l10n.onboardingPreparingTitleFamilySharingRestored);
    expect(copy.body, l10n.onboardingPreparingBodyFamilySharingRestored);
  });

  test('completion copy explains Family Sharing access without provider', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final copy = onboardingCompletionCopyForSubscription(
      l10n: l10n,
      details: SubscriptionDetails(
        subscription: Subscription(
          id: 'sub_family',
          userId: 'u1',
          appStoreInAppOwnershipType: 'FAMILY_SHARED',
          plan: 'plus',
          status: 'active',
          currentPeriodEnd: DateTime.now().add(const Duration(days: 30)),
          createdAt: DateTime.now(),
        ),
        invoices: const [],
      ),
    );

    expect(
      copy.progressLabel,
      l10n.onboardingPreparingProgressFamilySharingRestored,
    );
    expect(copy.title, l10n.onboardingPreparingTitleFamilySharingRestored);
    expect(copy.body, l10n.onboardingPreparingBodyFamilySharingRestored);
  });

  test('completion copy explains owned App Store subscription restore', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final copy = onboardingCompletionCopyForSubscription(
      l10n: l10n,
      details: SubscriptionDetails(
        subscription: Subscription(
          id: 'sub_owned',
          userId: 'u1',
          provider: 'app_store',
          appStoreInAppOwnershipType: 'PURCHASED',
          plan: 'plus',
          status: 'active',
          currentPeriodEnd: DateTime.now().add(const Duration(days: 30)),
          createdAt: DateTime.now(),
        ),
        invoices: const [],
      ),
    );

    expect(
      copy.progressLabel,
      l10n.onboardingPreparingProgressAppStoreRestored,
    );
    expect(copy.title, l10n.onboardingPreparingTitleAppStoreRestored);
    expect(copy.body, l10n.onboardingPreparingBodyAppStoreRestored);
  });
}
