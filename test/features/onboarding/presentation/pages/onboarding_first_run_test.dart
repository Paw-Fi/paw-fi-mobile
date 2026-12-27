import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/navigation/pending_space_link.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/onboarding/data/first_expense_pocket.dart';
import 'package:moneko/features/onboarding/data/logged_expense_sync.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_feedback.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_first_run_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_intent_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_intro_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_post_auth_flow_actions.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_pre_auth_flow_page.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/data/models/subscription_details.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_management_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _TestAuth extends Auth {
  _TestAuth(this._user);
  final AppUser _user;
  @override
  AppUser build() => _user;
}

class _Subscription extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => null;
  @override
  Future<void> refresh() async {}
}

class _Management extends SubscriptionManagementNotifier {
  @override
  Future<SubscriptionDetails?> build() async => null;
  @override
  Future<void> refresh() async {}
  @override
  Future<void> grantPaywallReturnTrial() async {}
}

const _user = AppUser(uid: 'u1', email: 'u1@example.com');

late ProviderContainer container;
late GoRouter router;

String get _location => router.routeInformationProvider.value.uri.toString();

Future<SharedPreferences> _pump(
  WidgetTester tester, {
  AppUser user = _user,
  String location = onboardingPostLocation,
  OnboardingPreauthDraft? draft,
  List<Override> overrides = const [],
  double textScale = 1,
  Size size = const Size(390, 844),
  TextDirection? direction,
  Locale locale = const Locale('en'),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  if (draft != null) {
    await OnboardingPreauthDraftStore(prefs, uid: user.uid).save(draft);
  }
  container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      authProvider.overrideWith(() => _TestAuth(user)),
      subscriptionNotifierProvider.overrideWith(_Subscription.new),
      subscriptionManagementProvider.overrideWith(_Management.new),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  Widget page(String text) => Scaffold(body: Text(text));
  router = GoRouter(
    initialLocation: location,
    routes: [
      GoRoute(
        path: '/onboarding',
        builder: (_, state) => switch (state.uri.queryParameters['stage']) {
          'intro' => const OnboardingIntroPage(),
          'pre' => const OnboardingPreAuthFlowPage(),
          'post' => const OnboardingFirstRunPage(),
          null => const OnboardingIntentPage(),
          final stage => page('stage $stage'),
        },
      ),
      GoRoute(path: '/login', builder: (_, __) => page('login')),
      GoRoute(path: '/dashboard', builder: (_, __) => page('dashboard')),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        theme: ThemeData.light(useMaterial3: true),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: locale,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: direction == null
              ? child!
              : Directionality(textDirection: direction, child: child!),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return prefs;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.dragUntilVisible(
      finder,
      find.byType(ListView).last,
      const Offset(0, -120),
    );
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

ParsedExpense _expense(double amount, {String category = 'dining out'}) =>
    ParsedExpense(
      amount: amount,
      category: category,
      currency: 'EUR',
      currencySymbol: '€',
      date: DateTime(2026, 12, 23),
    );

Override _synced(List<LoggedExpenseSync> states) =>
    loggedExpenseSyncProvider.overrideWith((ref, ids) async => states);

OnboardingLoggedExpensePreview _preview(List<ParsedExpense> items) =>
    OnboardingLoggedExpensePreview(
      localIds: [for (final (index, _) in items.indexed) 'local-$index'],
      sourceLabel: '',
      amount: items.first.amount,
      currency: 'EUR',
      description: '',
      category: items.first.category,
      items: items,
    );

Household _space(String id, String name) => Household(
  id: id,
  name: name,
  ownerId: 'u1',
  currency: 'EUR',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

OnboardingPreauthDraft _draft(String intent, {String firstAction = ''}) =>
    OnboardingPreauthDraft.initial()
        .withAnswer('intent', intent)
        .withAnswer('currency', 'EUR')
        .copyWith(
          intent: intent,
          firstAction: firstAction,
          selectedCurrency: 'EUR',
        );

void main() {
  // The test font draws every letter as a full square, so what fits here fits
  // on a real phone.
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('setup is translated and fits a small phone in $locale', (
      tester,
    ) async {
      final l10n = lookupAppLocalizations(locale);
      final english = lookupAppLocalizations(const Locale('en'));
      if (locale.languageCode != 'en') {
        expect(
          l10n.onboardingIntentTitle,
          isNot(english.onboardingIntentTitle),
        );
        expect(
          l10n.onboardingFeedbackStar(5),
          isNot(english.onboardingFeedbackStar(5)),
        );
      }
      Future<void> open(String location, {OnboardingPreauthDraft? draft}) =>
          _pump(
            tester,
            location: location,
            draft: draft,
            locale: locale,
            size: const Size(320, 640),
          );

      await open(onboardingIntroLocation);
      expect(find.text(l10n.onboardingIntroCarouselTitle), findsOneWidget);
      for (var slide = 0; slide < 5; slide++) {
        expect(find.text(l10n.onboardingIntentTitle), findsNothing);
        await tester.tap(find.text(l10n.next));
        await tester.pumpAndSettle();
      }
      expect(find.text(l10n.onboardingIntentTitle), findsOneWidget);

      await open('/onboarding');
      expect(find.text(l10n.onboardingIntentTitle), findsOneWidget);

      final budget = _draft(OnboardingIntent.makeBudget);
      await open(onboardingBudgetLocation, draft: budget);
      expect(find.text(l10n.onboardingBudgetSetupTitle), findsOneWidget);
      await _tap(tester, find.text(l10n.onboardingBudgetSeePlan));
      expect(find.text(l10n.onboardingBudgetPlanTitle), findsOneWidget);
      expect(find.text(l10n.onboardingConfirmPlanSave), findsOneWidget);

      await open(
        onboardingPostLocation,
        draft: budget.copyWith(planChoice: OnboardingPlanChoice.saved),
      );
      await _tap(tester, find.byKey(const ValueKey('onboarding-star-2')));
      expect(find.text(l10n.onboardingFeedbackWhyLow), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost', anonKey: 'key');
  });

  group('the introduction', () {
    testWidgets('leads to the first choice after its last picture', (
      tester,
    ) async {
      final prefs = await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingIntroLocation,
      );
      expect(find.text('No more money stress'), findsOneWidget);
      expect(
        find.text('Log expenses your way', findRichText: true),
        findsOneWidget,
      );

      // Swiping past the last picture stays there; only the button leads on.
      for (var swipe = 0; swipe < 6; swipe++) {
        await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
        await tester.pumpAndSettle();
      }
      expect(
        find.text('Never miss a transaction', findRichText: true),
        findsOneWidget,
      );
      expect(guestLocation(prefs, spaceLink: null), onboardingIntroLocation);

      await _tap(tester, find.text('Next'));
      expect(find.text('What brings you to Moneko?'), findsOneWidget);
      // Going back from sign-in returns to the choice, not to the pictures.
      expect(guestLocation(prefs, spaceLink: null), onboardingIntentLocation);
    });

    for (final (platform, picture, text) in [
      (TargetPlatform.iOS, 'intro5.webp', 'Apple Pay'),
      (TargetPlatform.android, 'intro5_android.webp', 'bank app'),
    ]) {
      testWidgets('ends with the $text picture and text on ${platform.name}', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          await _pump(
            tester,
            user: AppUser.empty,
            location: onboardingIntroLocation,
          );
          for (var slide = 0; slide < 4; slide++) {
            await tester.tap(find.text('Next'));
            await tester.pumpAndSettle();
          }
          expect(find.textContaining(text), findsOneWidget);
          expect(
            find.image(AssetImage('lib/assets/images/onboarding/$picture')),
            findsOneWidget,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    testWidgets('fits a small phone, large type and right-to-left', (
      tester,
    ) async {
      await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingIntroLocation,
        size: const Size(320, 568),
        textScale: 2,
        direction: TextDirection.rtl,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.text('Snap receipts. Done', findRichText: true),
        findsOneWidget,
      );
    });
  });

  group('the first screen', () {
    testWidgets('offers the four paths, sign-in and a labelled demo', (
      tester,
    ) async {
      final prefs = await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingIntentLocation,
      );
      for (final text in [
        'What brings you to Moneko?',
        'Make a budget',
        'Decide what you can spend this month',
        'Track my spending',
        'Add an expense or import transactions',
        'Split expenses with someone',
        'Share costs and see who owes what',
        'Join a Shared Space',
        'Open an invitation or a Space you already joined',
        'Uses sample data, not yours',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      await _tap(tester, find.text('Explore a demo'));
      expect(_location, '/dashboard');
      expect(container.read(previewModeProvider).isActive, isTrue);
      expect(prefs.getString(kPreviewExitRouteKey), onboardingIntentLocation);
    });

    testWidgets('leads a guest who splits expenses to an account', (
      tester,
    ) async {
      await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingIntentLocation,
      );
      await _tap(tester, find.text('Split expenses with someone'));
      expect(find.text('stage save_budget'), findsOneWidget);
      final draft = container.read(onboardingPreauthDraftStoreProvider).load();
      expect(draft.intent, OnboardingIntent.splitExpenses);
      expect(draft.wantsStarterPockets, isFalse);
    });

    testWidgets('joining opens a link and never creates a Space', (
      tester,
    ) async {
      await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingIntentLocation,
      );
      await _tap(tester, find.text('Join a Shared Space'));
      await tester.enterText(find.byType(EditableText), 'https://example.com');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Open invitation'));
      expect(find.textContaining("isn't a Moneko invitation"), findsOneWidget);
      expect(container.read(pendingSpaceLinkProvider), isNull);

      await tester.enterText(
        find.byType(EditableText),
        'https://moneko.io/invites/abc123',
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Open invitation'));
      expect(
        container.read(pendingSpaceLinkProvider),
        const PendingSpaceLink.invite('abc123'),
      );
    });

    testWidgets('"I already joined" asks for the account, not for a link', (
      tester,
    ) async {
      await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingIntentLocation,
      );
      await _tap(tester, find.text('Join a Shared Space'));
      await _tap(tester, find.text('I already joined'));
      expect(
        container.read(pendingSpaceLinkProvider),
        const PendingSpaceLink.joined(),
      );
    });

    testWidgets('a signed-in user may enter without choosing', (tester) async {
      final prefs = await _pump(tester);
      await _tap(tester, find.text('Do this later'));
      expect(_location, '/dashboard');
      expect(prefs.getBool('onboarding_completed:u1'), isTrue);
    });

    testWidgets('fits a small phone, large type and right-to-left', (
      tester,
    ) async {
      await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingIntentLocation,
        size: const Size(320, 568),
        textScale: 2,
        direction: TextDirection.rtl,
      );
      expect(tester.takeException(), isNull);
      await _tap(tester, find.text('Join a Shared Space'));
      expect(tester.takeException(), isNull);
    });
  });

  group('making a budget', () {
    testWidgets('needs only a currency and labels its amount an estimate', (
      tester,
    ) async {
      await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingBudgetLocation,
        draft: _draft(OnboardingIntent.makeBudget),
      );
      await _tap(tester, find.text('See my plan'));
      expect(find.text('Your starting plan'), findsOneWidget);
      expect(find.textContaining('This amount is an estimate'), findsOneWidget);
      expect(find.text('€2,000'), findsOneWidget);
      await _tap(tester, find.text('Continue'));
      expect(find.text('stage save_budget'), findsOneWidget);
      final draft = container.read(onboardingPreauthDraftStoreProvider).load();
      // A guest has not agreed to save anything yet.
      expect(draft.planChoice, isEmpty);
      expect(draft.finalAnswers, {'intent': 'make_budget', 'currency': 'EUR'});
    });

    testWidgets('can start with one category', (tester) async {
      await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingBudgetLocation,
        draft: _draft(OnboardingIntent.makeBudget).copyWith(currentStep: 1),
      );
      await _tap(tester, find.text('Start with one category'));
      await _tap(tester, find.text('Groceries').last);
      final draft = container.read(onboardingPreauthDraftStoreProvider).load();
      expect(draft.starterCategory, 'groceries');
      expect(find.text('Use the full plan'), findsOneWidget);
      expect(find.textContaining('This amount is an estimate'), findsOneWidget);
    });

    testWidgets('that cannot cover known costs offers a way out', (
      tester,
    ) async {
      await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingBudgetLocation,
        draft: _draft(OnboardingIntent.makeBudget)
            .withAnswer('monthly_spending_limit', 500)
            .copyWith(
              currentStep: 1,
              monthlyBudget: 500,
              housingType: 'rent',
              housingPayment: 900,
            ),
      );
      expect(find.textContaining('higher than this amount'), findsOneWidget);
      await _tap(tester, find.text('Track my spending instead'));
      final draft = container.read(onboardingPreauthDraftStoreProvider).load();
      expect(draft.intent, OnboardingIntent.trackSpending);
      expect(draft.wantsStarterPockets, isFalse);
      expect(find.text('stage save_budget'), findsOneWidget);
    });

    testWidgets('the questions are optional and can be left at any point', (
      tester,
    ) async {
      await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingBudgetLocation,
        draft: _draft(OnboardingIntent.makeBudget).copyWith(currentStep: 1),
      );
      await _tap(tester, find.text('Answer a few questions'));
      await _tap(tester, find.text('Back to my plan'));
      expect(find.text('Your starting plan'), findsOneWidget);
    });
  });

  group('the first action', () {
    testWidgets('shows the logged expense and what its Pocket has left', (
      tester,
    ) async {
      final prefs = await _pump(
        tester,
        draft: _draft(
          OnboardingIntent.trackSpending,
          firstAction: OnboardingFirstAction.addExpense,
        ),
        overrides: [
          onboardingPostAuthLogExpenseActionProvider.overrideWithValue(
            (_, __, ___) async => _preview([_expense(12)]),
          ),
          _synced([LoggedExpenseSync.saved]),
          firstExpensePocketRemainingProvider.overrideWithValue(
            (_) async => 13800,
          ),
        ],
      );
      await _tap(tester, find.text('Type or speak'));
      expect(find.text('€12 logged for Dining Out.'), findsOneWidget);
      expect(find.text('€138 left in this Pocket this cycle.'), findsOneWidget);
      await _tap(tester, find.text('Continue'));
      expect(find.text('How was getting started?'), findsOneWidget);
      expect(prefs.getBool('onboarding_completed:u1'), isNull);
    });

    testWidgets('says nothing about a Pocket it cannot confirm', (
      tester,
    ) async {
      await _pump(
        tester,
        draft: _draft(
          OnboardingIntent.trackSpending,
          firstAction: OnboardingFirstAction.addExpense,
        ),
        overrides: [
          onboardingPostAuthLogExpenseActionProvider.overrideWithValue(
            (_, __, ___) async => _preview([_expense(12)]),
          ),
          _synced([LoggedExpenseSync.saved]),
          firstExpensePocketRemainingProvider.overrideWithValue(
            (_) async => throw StateError('offline'),
          ),
        ],
      );
      await _tap(tester, find.text('Type or speak'));
      expect(find.text('€12 logged for Dining Out.'), findsOneWidget);
      expect(find.textContaining('left in this Pocket'), findsNothing);
    });

    testWidgets('an expense the server does not have yet is not called saved', (
      tester,
    ) async {
      var state = LoggedExpenseSync.waiting;
      await _pump(
        tester,
        draft: _draft(
          OnboardingIntent.trackSpending,
          firstAction: OnboardingFirstAction.addExpense,
        ),
        overrides: [
          onboardingPostAuthLogExpenseActionProvider.overrideWithValue(
            (_, __, ___) async => _preview([_expense(12)]),
          ),
          loggedExpenseSyncProvider.overrideWith((ref, ids) async => [state]),
          firstExpensePocketRemainingProvider.overrideWithValue(
            (_) async => null,
          ),
        ],
      );
      await tester.tap(find.text('Type or speak'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Saving...'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('Waiting to sync'), findsOneWidget);
      expect(find.text('Continue'), findsOneWidget);
      expect(find.textContaining('logged for'), findsNothing);

      state = LoggedExpenseSync.saved;
      container.invalidate(loggedExpenseSyncProvider);
      await tester.pumpAndSettle();
      expect(find.text('Your first expense is in'), findsOneWidget);
      expect(find.text('€12 logged for Dining Out.'), findsOneWidget);
    });

    testWidgets('an expense the server refused can be entered again', (
      tester,
    ) async {
      await _pump(
        tester,
        draft: _draft(
          OnboardingIntent.trackSpending,
          firstAction: OnboardingFirstAction.addExpense,
        ),
        overrides: [
          onboardingPostAuthLogExpenseActionProvider.overrideWithValue(
            (_, __, ___) async => _preview([_expense(12)]),
          ),
          _synced([LoggedExpenseSync.refused]),
        ],
      );
      await _tap(tester, find.text('Type or speak'));
      expect(find.text("That wasn't saved. Please try again."), findsOneWidget);
      expect(find.text('Type or speak'), findsOneWidget);
    });

    testWidgets('an import counts only once production confirmed it', (
      tester,
    ) async {
      var isConfirmed = false;
      await _pump(
        tester,
        draft: _draft(
          OnboardingIntent.trackSpending,
          firstAction: OnboardingFirstAction.importTransactions,
        ),
        overrides: [
          onboardingImportActionProvider.overrideWithValue(
            (_, __) async => isConfirmed,
          ),
        ],
      );
      await _tap(tester, find.text('Choose a file'));
      expect(find.text('Import your transactions'), findsOneWidget);
      isConfirmed = true;
      await _tap(tester, find.text('Choose a file'));
      expect(find.text('Your transactions are in'), findsOneWidget);
    });

    testWidgets(
      'does not offer a new Space before it knows the existing ones',
      (tester) async {
        var attempts = 0;
        await _pump(
          tester,
          draft: _draft(OnboardingIntent.splitExpenses),
          overrides: [
            onboardingSharedSpacesProvider.overrideWithValue((_) async {
              attempts++;
              if (attempts == 1) throw StateError('offline');
              return [_space('s1', 'Casa Família')];
            }),
          ],
        );
        expect(find.text('Create a Shared Space'), findsNothing);
        await _tap(tester, find.text('Retry'));
        expect(find.text('Casa Família'), findsOneWidget);
        expect(find.text('Create a Shared Space'), findsOneWidget);
      },
    );
  });

  group('feedback', () {
    late List<(String, Map<String, Object?>)> sent;
    late bool isOnline;
    final overrides = [
      onboardingFeedbackSubmitProvider.overrideWithValue(({
        required submissionId,
        required feedback,
      }) async {
        sent.add((submissionId, feedback));
        if (!isOnline) throw StateError('offline');
      }),
    ];
    setUp(() {
      sent = [];
      isOnline = true;
    });
    final saved = _draft(OnboardingIntent.makeBudget)
        .withAnswer('monthly_spending_limit', 1500)
        .copyWith(planChoice: OnboardingPlanChoice.saved);
    Finder star(int n) => find.byKey(ValueKey('onboarding-star-$n'));

    testWidgets('starts without a rating and Skip records nothing', (
      tester,
    ) async {
      final prefs = await _pump(tester, draft: saved, overrides: overrides);
      expect(find.byIcon(Icons.star_rounded), findsNothing);
      expect(find.text('It took too long'), findsNothing);
      await _tap(tester, find.text('Send feedback'));
      expect(sent, isEmpty);
      await _tap(tester, find.text('Skip'));
      expect(sent, isEmpty);
      expect(_location, '/dashboard');
      expect(prefs.getBool('onboarding_completed:u1'), isTrue);
      // The budget's own result.
      expect(container.read(mainShellTabIndexProvider), 2);
    });

    testWidgets('asks why below five stars and forgets it at five', (
      tester,
    ) async {
      await _pump(tester, draft: saved, overrides: overrides);
      await _tap(tester, star(2));
      expect(find.text('What went wrong?'), findsOneWidget);
      await _tap(tester, find.text("It was confusing"));
      await tester.enterText(find.byType(EditableText), '設定が長い');
      await _tap(tester, star(5));
      expect(find.text('What went wrong?'), findsNothing);
      await _tap(tester, star(4));
      expect(find.text('What kept it from 5 stars?'), findsOneWidget);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        isEmpty,
      );
      await _tap(tester, find.text('It took too long'));
      await _tap(tester, find.text("The budget didn't fit me"));
      await _tap(tester, find.text('A feature is missing'));
      expect(find.text('What is missing?'), findsOneWidget);
      await _tap(tester, find.text('A feature is missing'));
      expect(find.text('Anything else?'), findsOneWidget);
      await tester.enterText(find.byType(EditableText), '設定が長い');
      await _tap(tester, find.text('Send feedback'));
      expect(sent.single.$2, {
        'rating': 4,
        'reasons': ['budget_fit', 'too_long'],
        'reason': '設定が長い',
        'answers': {
          'intent': 'make_budget',
          'currency': 'EUR',
          'monthly_spending_limit': 1500,
        },
      });
      expect(_location, '/dashboard');
    });

    testWidgets('a failed save can be retried as the same answer or skipped', (
      tester,
    ) async {
      isOnline = false;
      await _pump(tester, draft: saved, overrides: overrides);
      await _tap(tester, star(3));
      await _tap(tester, find.text('Send feedback'));
      expect(find.textContaining("Couldn't send"), findsOneWidget);
      expect(find.text('Skip'), findsOneWidget);
      expect(_location, onboardingPostLocation);
      isOnline = true;
      await _tap(tester, find.text('Retry'));
      expect(sent, hasLength(2));
      expect(sent[0].$1, sent[1].$1);
      expect(_location, '/dashboard');
    });

    testWidgets('offers the reason of the path the user took', (tester) async {
      for (final (intent, action, own) in [
        (
          OnboardingIntent.trackSpending,
          OnboardingFirstAction.addExpense,
          OnboardingFeedbackReason.addExpense,
        ),
        (
          OnboardingIntent.trackSpending,
          OnboardingFirstAction.importTransactions,
          OnboardingFeedbackReason.importing,
        ),
        (
          OnboardingIntent.splitExpenses,
          '',
          OnboardingFeedbackReason.sharedSpace,
        ),
      ]) {
        final offered = onboardingFeedbackReasons(
          _draft(intent, firstAction: action),
        );
        expect(offered.first, own);
        expect(offered, isNot(contains(OnboardingFeedbackReason.budgetFit)));
      }
    });

    testWidgets('the reasons fit a small phone with large type', (
      tester,
    ) async {
      await _pump(
        tester,
        draft: saved,
        overrides: overrides,
        size: const Size(320, 568),
        textScale: 2,
        direction: TextDirection.rtl,
      );
      await _tap(tester, star(1));
      await _tap(tester, find.text("Unsure about my data"));
      await _tap(tester, find.text('Send feedback'));
      expect(tester.takeException(), isNull);
      expect(sent.single.$2['reasons'], ['data_trust']);
    });

    testWidgets('each star names its rating', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, draft: saved, overrides: overrides);
      expect(find.bySemanticsLabel('1 star'), findsOneWidget);
      expect(find.bySemanticsLabel('5 stars'), findsOneWidget);
      semantics.dispose();
    });
  });
}
