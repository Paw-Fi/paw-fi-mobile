import 'dart:ui' show instantiateImageCodec;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:moneko/features/onboarding/domain/onboarding_budget_sync_service.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_first_run_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_intent_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_intro_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_post_auth_flow_actions.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_pre_auth_flow_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_question_steps.dart';
import 'package:moneko/features/onboarding/presentation/widgets/moneko_guide.dart';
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

/// Opens at the plan, with every question answered.
OnboardingPreauthDraft _answered(OnboardingPreauthDraft draft) =>
    {
      'housing': 'rent',
      'bill_split': 'none',
      'subscriptions': 'few',
      'eating_out': 'sometimes',
      'lifestyle': 'commuter',
      'goal': 'balanced',
      'savings': 'not_sure',
    }.entries.fold(
      draft.copyWith(
        currentStep: 8,
        housingType: 'rent',
        lifestyleFocus: 'commuter',
      ),
      (draft, answer) => draft.withAnswer(answer.key, answer.value),
    );

/// Goes from the currency through every question to the plan.
Future<void> _answerQuestions(WidgetTester tester) async {
  final context = tester.element(find.byType(OnboardingPreAuthFlowPage));
  final l10n = AppLocalizations.of(context)!;
  await _tap(tester, find.text(l10n.continueAction));
  for (final question in onboardingSharedQuestionSteps) {
    expect(find.text(question.getTitle(context)), findsOneWidget);
    expect(find.text(l10n.onboardingBudgetBackToPlan), findsNothing);
    expect(find.text(l10n.onboardingBudgetPlanTitle), findsNothing);
    await _tap(tester, find.text(question.options.first.getLabel(context)));
  }
  expect(find.text(l10n.onboardingBudgetPlanTitle), findsOneWidget);
}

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
      for (final message in [
        l10n.onboardingGuideReadyTrack,
        l10n.onboardingGuideReadyImport,
        l10n.onboardingGuideReadySplit,
        l10n.onboardingGuideReadyBudget,
        l10n.onboardingGuideReadySplitBudget,
      ]) {
        showMonekoReaction(
          tester.element(find.text(l10n.onboardingIntentTitle)),
          mood: MonekoMood.readyTrack,
          message: message,
        );
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
        await _tap(tester, find.text(l10n.onboardingGuideGo));
        expect(find.text(message), findsNothing);
      }

      await open(onboardingBudgetLocation, draft: budget);
      expect(find.text(l10n.onboardingGuideBudget), findsOneWidget);
      expect(find.text(l10n.onboardingBudgetSetupTitle), findsOneWidget);
      await _answerQuestions(tester);
      expect(find.text(l10n.onboardingConfirmPlanSave), findsOneWidget);

      for (final (intent, message) in [
        (OnboardingIntent.trackSpending, l10n.onboardingGuideTrackBudget),
        (OnboardingIntent.splitExpenses, l10n.onboardingGuideSplitBudget),
      ]) {
        await open(onboardingBudgetLocation, draft: _draft(intent));
        expect(find.text(message), findsOneWidget);
        expect(find.text(l10n.skipForNow), findsNothing);
      }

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
        'I already have an account',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      await _tap(tester, find.text('Explore a demo'));
      expect(_location, '/dashboard');
      expect(container.read(previewModeProvider).isActive, isTrue);
      expect(prefs.getString(kPreviewExitRouteKey), onboardingIntentLocation);
    });

    testWidgets('a guest who splits expenses sets a budget first', (
      tester,
    ) async {
      final prefs = await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingIntentLocation,
        draft: _draft(''),
      );
      final store = container.read(onboardingPreauthDraftStoreProvider);
      await _tap(tester, find.text('Split expenses with someone'));
      expect(find.text('Set your monthly budget'), findsOneWidget);
      expect(
        find.textContaining('a budget for your Shared Space'),
        findsOneWidget,
      );
      expect(find.text('Skip for now'), findsNothing);
      expect(guestLocation(prefs, spaceLink: null), onboardingBudgetLocation);

      await _answerQuestions(tester);
      await _tap(tester, find.text('Continue'));
      expect(
        find.textContaining('Your shared budget looks great!'),
        findsOneWidget,
      );
      // Turning back keeps the page and decides nothing.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('Continue'), findsOneWidget);
      expect(store.isPreauthCompleted(), isFalse);

      await _tap(tester, find.text('Continue'));
      await _tap(tester, find.text("Let's go!"));
      expect(find.text('stage save_budget'), findsOneWidget);
      expect(store.load().intent, OnboardingIntent.splitExpenses);
      expect(store.load().hasPlan, isTrue);
    });

    testWidgets('keeps the path when its budget is made', (tester) async {
      for (final (intent, message) in [
        (OnboardingIntent.splitExpenses, 'Your shared budget looks great!'),
        (OnboardingIntent.trackSpending, 'Your plan looks great!'),
      ]) {
        await _pump(
          tester,
          user: AppUser.empty,
          location: onboardingBudgetLocation,
          draft: _draft(intent),
        );
        await _answerQuestions(tester);
        expect(find.text('Skip for now'), findsNothing);
        await _tap(tester, find.text('Continue'));
        expect(find.textContaining(message), findsOneWidget);
        await _tap(tester, find.text("Let's go!"));
        final draft = container
            .read(onboardingPreauthDraftStoreProvider)
            .load();
        expect(draft.intent, intent);
        expect(draft.hasPlan, isTrue);
        expect(draft.planChoice, isEmpty);
        expect(draft.hasPersonalPlan, intent == OnboardingIntent.trackSpending);
      }
    });

    testWidgets('tracking asks for a budget, once', (tester) async {
      Future<void> chooseToTrack(String planChoice) async {
        await _pump(
          tester,
          location: onboardingIntentLocation,
          draft: _draft('').copyWith(planChoice: planChoice),
        );
        await _tap(tester, find.text('Track my spending'));
        await _tap(tester, find.text('Add an expense'));
      }

      await chooseToTrack('');
      expect(find.textContaining("let's set a budget"), findsOneWidget);
      await _answerQuestions(tester);
      await _tap(tester, find.text('Save my budget'));
      expect(find.text('stage prepare'), findsOneWidget);
      final store = container.read(onboardingPreauthDraftStoreProvider);
      expect(store.load().planChoice, OnboardingPlanChoice.save);

      await chooseToTrack(OnboardingPlanChoice.saved);
      expect(find.text('stage prepare'), findsOneWidget);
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

    testWidgets('a signed-in user is not asked to create an account', (
      tester,
    ) async {
      await _pump(
        tester,
        location: onboardingIntentLocation,
        draft: _draft(''),
      );
      await _tap(tester, find.text('Split expenses with someone'));
      await _answerQuestions(tester);
      await _tap(tester, find.text('Continue'));
      expect(find.text('stage prepare'), findsOneWidget);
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

  group('Moneko', () {
    const message = 'Hello there, friend!';
    Future<void> speak(WidgetTester tester, {bool isStill = false}) =>
        tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: isStill),
              child: const Scaffold(
                body: MonekoGuide(mood: MonekoMood.hello, message: message),
              ),
            ),
          ),
        );
    String said(WidgetTester tester) =>
        (tester.widget<Text>(find.text(message)).textSpan! as TextSpan).text!;

    for (final mood in MonekoMood.values) {
      test('is animated as ${mood.name}', () async {
        final picture = await rootBundle.load(mood.image);
        final codec = await instantiateImageCodec(picture.buffer.asUint8List());
        expect(codec.frameCount, greaterThan(1));
        expect(codec.repetitionCount, -1);
      });
    }

    testWidgets('says the message letter by letter', (tester) async {
      await speak(tester);
      expect(said(tester), isEmpty);
      final size = tester.getSize(find.text(message));
      await tester.pump(const Duration(milliseconds: 160));
      expect(said(tester), isNotEmpty);
      expect(said(tester), isNot(message));
      expect(message, startsWith(said(tester)));
      await tester.pumpAndSettle();
      expect(said(tester), message);
      // The bubble had its final size from the start.
      expect(tester.getSize(find.text(message)), size);
    });

    testWidgets('says everything at once without animations', (tester) async {
      await speak(tester, isStill: true);
      expect(said(tester), message);
    });
  });

  group('making a budget', () {
    testWidgets('asks every question and builds the plan from the answers', (
      tester,
    ) async {
      await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingBudgetLocation,
        draft: _draft(OnboardingIntent.makeBudget),
      );
      await _answerQuestions(tester);
      expect(find.text('Your starting plan'), findsOneWidget);
      expect(find.textContaining('This amount is an estimate'), findsOneWidget);
      // A student with a mortgage: less than the usual 2,000.
      expect(find.text('€1,250'), findsOneWidget);
      await _tap(tester, find.text('Continue'));
      expect(find.textContaining('Your plan looks great!'), findsOneWidget);
      await _tap(tester, find.text("Let's go!"));
      expect(find.text('stage save_budget'), findsOneWidget);
      final draft = container.read(onboardingPreauthDraftStoreProvider).load();
      // Decided once there is an account to save it to.
      expect(draft.planChoice, isEmpty);
      expect(draft.finalAnswers, {
        'intent': 'make_budget',
        'currency': 'EUR',
        'housing': 'mortgage',
        'bill_split': 'often',
        'subscriptions': 'many',
        'eating_out': 'often',
        'lifestyle': 'student',
        'goal': 'balanced',
        'savings': 'amount',
      });
    });

    testWidgets('Moneko makes the plan before it is shown', (tester) async {
      await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingBudgetLocation,
        draft: _answered(
          _draft(OnboardingIntent.makeBudget),
        ).withAnswer('savings', null).copyWith(currentStep: 7),
      );
      final last = onboardingSharedQuestionSteps.last.options.first;
      final context = tester.element(find.byType(OnboardingPreAuthFlowPage));
      await tester.tap(find.text(last.getLabel(context)));
      final semantics = tester.ensureSemantics();
      final sentences = [
        'Let me look at your answers...',
        'Picking the right Pockets for you...',
        'Now the amounts... almost done!',
      ];
      for (final (index, wait) in [500, 1500, 1500].indexed) {
        await tester.pump();
        await tester.pump(Duration(milliseconds: wait));
        await tester.pump();
        expect(find.text('Making your plan'), findsOneWidget);
        // The other two only hold their place, unseen and unread.
        for (final (other, sentence) in sentences.indexed) {
          expect(
            find.bySemanticsLabel(sentence),
            other == index ? findsOneWidget : findsNothing,
          );
        }
        expect(find.text('Your starting plan'), findsNothing);
      }
      semantics.dispose();
      // Leaving the app now comes back to the plan.
      final store = container.read(onboardingPreauthDraftStoreProvider);
      expect(store.load().currentStep, 8);
      await tester.pumpAndSettle();
      expect(find.text('Making your plan'), findsNothing);
      expect(find.text('Your starting plan'), findsOneWidget);
    });

    testWidgets('can start with one category', (tester) async {
      await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingBudgetLocation,
        draft: _answered(_draft(OnboardingIntent.makeBudget)),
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
        draft: _answered(_draft(OnboardingIntent.makeBudget))
            .withAnswer('monthly_spending_limit', 500)
            .copyWith(
              monthlyBudget: 500,
              housingType: 'rent',
              housingPayment: 900,
            ),
      );
      expect(find.textContaining('higher than this amount'), findsOneWidget);
      await _tap(tester, find.text('Track my spending instead'));
      await _tap(tester, find.text("Let's go!"));
      final draft = container.read(onboardingPreauthDraftStoreProvider).load();
      expect(draft.intent, OnboardingIntent.trackSpending);
      expect(draft.wantsStarterPockets, isFalse);
      expect(find.text('stage save_budget'), findsOneWidget);
    });

    testWidgets('a plan without all its answers continues at the open one', (
      tester,
    ) async {
      final complete = _answered(_draft(OnboardingIntent.makeBudget));
      for (final (draft, title) in [
        (complete.withAnswer('eating_out', null), 'How often do you eat out?'),
        // The plan was step 1 while the questions were optional.
        (
          _draft(
            OnboardingIntent.makeBudget,
          ).copyWith(currentStep: 1, flowVersion: 7),
          "What's your housing situation?",
        ),
      ]) {
        await _pump(
          tester,
          user: AppUser.empty,
          location: onboardingBudgetLocation,
          draft: draft,
        );
        expect(find.text('Your starting plan'), findsNothing);
        expect(find.text(title), findsOneWidget);
        expect(find.text('Back to my plan'), findsNothing);
      }
    });

    testWidgets('its answers can be changed from the plan', (tester) async {
      await _pump(
        tester,
        user: AppUser.empty,
        location: onboardingBudgetLocation,
        draft: _answered(_draft(OnboardingIntent.makeBudget)),
      );
      expect(find.text('€2,000'), findsOneWidget);
      await _tap(tester, find.text('Change my answers'));
      await _tap(
        tester,
        find.text(
          onboardingSharedQuestionSteps.first.options.first.getLabel(
            tester.element(find.byType(OnboardingPreAuthFlowPage)),
          ),
        ),
      );
      await _tap(tester, find.text('Back to my plan'));
      expect(find.text('Your starting plan'), findsOneWidget);
      expect(find.text('€2,100'), findsOneWidget);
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

    group('a budget made to split expenses', () {
      Future<List<String>> openSpace(
        WidgetTester tester, {
        bool hasPlan = true,
        List<Object> failures = const [],
      }) async {
        final written = <String>[];
        final waiting = [...failures];
        await _pump(
          tester,
          draft: _draft(
            OnboardingIntent.splitExpenses,
          ).copyWith(wantsStarterPockets: hasPlan),
          overrides: [
            onboardingSharedSpacesProvider.overrideWithValue(
              (_) async => [_space('s1', 'Casa Família')],
            ),
            onboardingOpenSpaceProvider.overrideWithValue((_, __) async {}),
            onboardingSpaceBudgetWriterProvider.overrideWithValue((
              _, {
              required spaceId,
              required currency,
              required plan,
            }) async {
              if (waiting.isNotEmpty) throw waiting.removeAt(0);
              written.add('$spaceId $currency ${plan.totalBudget}');
              return StarterBudgetOutcome.created;
            }),
          ],
        );
        await _tap(tester, find.text('Casa Família'));
        return written;
      }

      OnboardingPreauthDraft stored() =>
          container.read(onboardingPreauthDraftStoreProvider).load();

      testWidgets('is saved to that Space without asking', (tester) async {
        final written = await openSpace(tester);
        expect(written, ['s1 EUR 2000.0']);
        expect(stored().planChoice, OnboardingPlanChoice.saved);
        expect(find.text('Your Space is ready'), findsOneWidget);
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();
      });

      testWidgets('can be sent again after a failure', (tester) async {
        final written = await openSpace(
          tester,
          failures: [StateError('offline')],
        );
        expect(written, isEmpty);
        expect(stored().planChoice, isEmpty);
        expect(find.text('Your Space is ready'), findsNothing);

        await _tap(tester, find.text('Try again'));
        expect(written, ['s1 EUR 2000.0']);
        expect(stored().planChoice, OnboardingPlanChoice.saved);
        expect(find.text('Your Space is ready'), findsOneWidget);
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();
      });

      testWidgets('can be left out after a failure', (tester) async {
        final written = await openSpace(
          tester,
          failures: [StateError('offline')],
        );
        await _tap(tester, find.text('Not now'));
        expect(written, isEmpty);
        expect(stored().hasPlan, isFalse);
        expect(find.text('Your Space is ready'), findsOneWidget);
      });

      testWidgets('is not saved when there is none', (tester) async {
        await openSpace(tester, hasPlan: false);
        expect(find.text('Your Space is ready'), findsOneWidget);
      });
    });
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

    testWidgets('starts without a rating and needs one', (tester) async {
      final prefs = await _pump(tester, draft: saved, overrides: overrides);
      expect(find.byIcon(Icons.star_rounded), findsNothing);
      expect(find.text('It took too long'), findsNothing);
      expect(find.text('Skip'), findsNothing);
      await _tap(tester, find.text('Send feedback'));
      expect(sent, isEmpty);
      expect(_location, onboardingPostLocation);
      await _tap(tester, star(5));
      await _tap(tester, find.text('Send feedback'));
      expect(sent.single.$2['rating'], 5);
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

    testWidgets('a rating that cannot be sent keeps nobody out of the app', (
      tester,
    ) async {
      isOnline = false;
      final prefs = await _pump(tester, draft: saved, overrides: overrides);
      await _tap(tester, star(5));
      await _tap(tester, find.text('Send feedback'));
      await _tap(tester, find.text('Skip'));
      expect(sent, hasLength(1));
      expect(_location, '/dashboard');
      expect(prefs.getBool('onboarding_completed:u1'), isTrue);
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
