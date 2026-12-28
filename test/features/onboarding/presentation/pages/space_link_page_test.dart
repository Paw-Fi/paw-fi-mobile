import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:moneko/core/navigation/pending_space_link.dart';
import 'package:moneko/features/app_lock/data/app_lock_repository.dart';
import 'package:moneko/features/app_lock/domain/app_lock_passcode_hasher.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/presentation/pages/account_check_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/space_link_page.dart';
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

class _Repository extends Mock implements HouseholdRepository {}

class _LockRepository extends Mock implements AppLockRepository {}

class _Hasher extends Mock implements AppLockPasscodeHasher {}

class _Biometrics extends Mock implements AppLockBiometricService {}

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

class _Selection extends SelectedHouseholdNotifier {
  _Selection(super.ref, super.prefs, super.userId);
  @override
  Future<void> selectHousehold(String householdId) async =>
      state = SelectedHouseholdState(
        householdId: householdId,
        household: _space(householdId, 'Space $householdId'),
      );
}

Household _space(String id, String name, {bool isPortfolio = false}) =>
    Household(
      id: id,
      name: name,
      ownerId: 'owner',
      currency: 'EUR',
      isPortfolio: isPortfolio,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

const _user = AppUser(uid: 'u1', email: 'u1@example.com');
final _l10n = lookupAppLocalizations(const Locale('en'));

class _Harness {
  final repository = _Repository();
  late SharedPreferences prefs;
  late ProviderContainer container;
  late GoRouter router;
  AccountContents contents = AccountContents.empty;
  Object? contentsError;

  PendingSpaceLink? get link => container.read(pendingSpaceLinkProvider);
  OnboardingAccountState get account => OnboardingAccountState(prefs, 'u1');
  String get location => router.routeInformationProvider.value.uri.toString();

  Future<void> pump(
    WidgetTester tester, {
    PendingSpaceLink? link,
    AppUser user = _user,
    OnboardingPreauthDraft? guestDraft,
  }) async {
    SharedPreferences.setMockInitialValues({
      if (link != null) pendingSpaceLinkKey: link.encode(),
    });
    prefs = await SharedPreferences.getInstance();
    if (guestDraft != null) {
      await OnboardingPreauthDraftStore(prefs).save(guestDraft);
    }
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authProvider.overrideWith(() => _TestAuth(user)),
        currentUserIdProvider.overrideWithValue(user.isEmpty ? null : user.uid),
        householdRepositoryProvider.overrideWithValue(repository),
        selectedHouseholdProvider.overrideWith(
          (ref) => _Selection(ref, prefs, user.uid),
        ),
        subscriptionNotifierProvider.overrideWith(_Subscription.new),
        subscriptionManagementProvider.overrideWith(_Management.new),
        accountContentsReaderProvider.overrideWithValue((_) async {
          if (contentsError case final error?) throw error;
          return contents;
        }),
        appLockControllerProvider.overrideWith(
          (ref) => AppLockController(
            userId: user.uid,
            repository: _LockRepository(),
            hasher: _Hasher(),
            biometricService: _Biometrics(),
            isEnabledFlagSet: false,
            setEnabledFlag: (_) async {},
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    // The production decision, without the rest of the app's routes.
    router = GoRouter(
      initialLocation: '/splash',
      redirect: (context, state) {
        final pending = container.read(pendingSpaceLinkProvider);
        final home = user.isEmpty
            ? guestLocation(prefs, spaceLink: pending)
            : signedInLocation(prefs, user.uid, spaceLink: pending);
        return state.matchedLocation == '/splash' ? home : null;
      },
      routes: [
        for (final path in [
          '/splash',
          '/dashboard',
          '/login',
          '/register',
          '/onboarding',
        ])
          GoRoute(
            path: path,
            builder: (_, state) => Scaffold(body: Text('at ${state.uri}')),
          ),
        GoRoute(
          path: spaceLinkLocation,
          builder: (_, __) => const SpaceLinkPage(),
        ),
        GoRoute(
          path: accountCheckLocation,
          builder: (_, __) => const AccountCheckPage(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void members(List<Household> spaces) {
    when(
      () => repository.getUserHouseholds(any()),
    ).thenAnswer((_) async => spaces);
    when(
      () => repository.getHouseholdMembers(any()),
    ).thenAnswer((_) async => []);
  }
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.pumpAndSettle();
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://localhost', anonKey: 'key');
  });

  late _Harness harness;
  setUp(() => harness = _Harness());

  void expectOpened(String id) {
    expect(harness.location, dashboardLocation);
    expect(harness.container.read(selectedHouseholdProvider).householdId, id);
    expect(harness.container.read(viewModeProvider).mode, ViewMode.household);
    expect(harness.link, isNull);
    expect(harness.account.hasEntered, isTrue);
  }

  testWidgets('a direct link opens its Space and skips personal setup', (
    tester,
  ) async {
    harness.members([_space('s1', 'One'), _space('s2', 'Two')]);
    await harness.pump(tester, link: const PendingSpaceLink.space('s2'));
    expectOpened('s2');
    expect(harness.account.isCompleted, isFalse);
  });

  testWidgets('a link never opens a Space the account is not in', (
    tester,
  ) async {
    harness.members([_space('s1', 'One')]);
    await harness.pump(tester, link: const PendingSpaceLink.space('s9'));
    expect(find.text("You're not in this Space"), findsOneWidget);
    expect(
      harness.container.read(selectedHouseholdProvider).householdId,
      isNot('s9'),
    );
    // Still waiting, so another account can use it.
    expect(harness.link, const PendingSpaceLink.space('s9'));
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a failed membership read keeps the link and offers a retry', (
    tester,
  ) async {
    when(
      () => harness.repository.getUserHouseholds(any()),
    ).thenThrow(StateError('offline'));
    await harness.pump(tester, link: const PendingSpaceLink.space('s1'));
    expect(find.text("Couldn't reach Moneko"), findsOneWidget);
    expect(harness.link, const PendingSpaceLink.space('s1'));
    harness.members([_space('s1', 'One')]);
    await _tap(tester, _l10n.tryAgain);
    expectOpened('s1');
  });

  group('someone who joined on the web and installed the app', () {
    setUp(() => harness.contents = AccountContents.sharedSpacesOnly);

    testWidgets('goes straight to their only Space', (tester) async {
      harness.members([_space('s1', 'One')]);
      await harness.pump(tester);
      expectOpened('s1');
    });

    testWidgets('chooses between several', (tester) async {
      harness.members([_space('s1', 'One'), _space('s2', 'Two')]);
      await harness.pump(tester);
      expect(find.text('Which Space do you want to open?'), findsOneWidget);
      await _tap(tester, 'Two');
      expectOpened('s2');
    });
  });

  testWidgets('"I already joined" without a Space explains what to do', (
    tester,
  ) async {
    harness.members([_space('p1', 'Private', isPortfolio: true)]);
    await harness.pump(tester, link: const PendingSpaceLink.joined());
    expect(find.text('No Shared Space on this account'), findsOneWidget);
    expect(find.text('Use another account'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  group('the account check', () {
    testWidgets('sends an account with data to its dashboard', (tester) async {
      harness.contents = AccountContents.personalData;
      await harness.pump(tester);
      expect(harness.location, dashboardLocation);
      expect(harness.account.isCompleted, isTrue);
    });

    testWidgets('sets up only an account confirmed empty', (tester) async {
      await harness.pump(tester);
      // The first page of the setup.
      expect(harness.location, onboardingHeardAboutLocation);
    });

    testWidgets('never takes an unreadable account for a new one', (
      tester,
    ) async {
      harness.contentsError = StateError('offline');
      await harness.pump(tester);
      expect(find.text("Couldn't load your account"), findsOneWidget);
      expect(harness.account.isConfirmedNew, isFalse);
      harness
        ..contentsError = null
        ..contents = AccountContents.personalData;
      await _tap(tester, _l10n.tryAgain);
      expect(harness.location, dashboardLocation);
    });
  });

  group('an invitation', () {
    Map<String, dynamic> valid() => {
      'valid': true,
      'household': {'id': 's1', 'name': 'One'},
      'invite': {'is_reusable': true, 'invited_role': 'member'},
    };

    testWidgets('waits through sign-up and is shown before anything else', (
      tester,
    ) async {
      when(
        () => harness.repository.validateInvite('token'),
      ).thenAnswer((_) async => valid());
      await harness.pump(
        tester,
        link: const PendingSpaceLink.invite('token'),
        user: AppUser.empty,
      );
      expect(find.text("You're invited"), findsOneWidget);
      expect(find.text('One'), findsOneWidget);
      await _tap(tester, _l10n.createAccount);
      expect(harness.location, '/register');
      expect(harness.link, const PendingSpaceLink.invite('token'));
    });

    testWidgets('needs a tap to join, then opens the Space', (tester) async {
      harness.members([_space('s1', 'One')]);
      when(
        () => harness.repository.validateInvite('token'),
      ).thenAnswer((_) async => valid());
      when(
        () => harness.repository.acceptInvite('token'),
      ).thenAnswer((_) async => {'success': true, 'household_id': 's1'});
      await harness.pump(
        tester,
        link: const PendingSpaceLink.invite('token'),
        guestDraft: OnboardingPreauthDraft.initial().copyWith(
          intent: OnboardingIntent.makeBudget,
          selectedCurrency: 'EUR',
        ),
      );
      verifyNever(() => harness.repository.acceptInvite(any()));
      await _tap(tester, _l10n.joinHouseholdName('One'));
      verify(() => harness.repository.acceptInvite('token')).called(1);
      expectOpened('s1');
      // The interrupted budget waits on this account.
      expect(
        OnboardingPreauthDraftStore(
          harness.prefs,
          uid: 'u1',
        ).load().selectedCurrency,
        'EUR',
      );
    });

    testWidgets('that is refused never blocks the app', (tester) async {
      when(
        () => harness.repository.validateInvite('token'),
      ).thenAnswer((_) async => {'valid': false, 'error_code': 'EXPIRED'});
      await harness.pump(
        tester,
        link: const PendingSpaceLink.invite('token'),
        user: AppUser.empty,
      );
      expect(find.text(_l10n.householdInviteExpired), findsOneWidget);
      await _tap(tester, 'Continue to Moneko');
      expect(harness.link, isNull);
      expect(harness.location, onboardingIntroLocation);
    });
  });
}
