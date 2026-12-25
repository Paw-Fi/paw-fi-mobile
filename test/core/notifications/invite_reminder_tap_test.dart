import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/app/router.dart';
import 'package:moneko/core/navigation/navigation_ready_provider.dart';
import 'package:moneko/core/navigation/pending_space_link.dart';
import 'package:moneko/core/notifications/notification_dispatcher.dart';
import 'package:moneko/core/notifications/notification_intent_parser.dart';
import 'package:moneko/features/app_lock/data/app_lock_repository.dart';
import 'package:moneko/features/app_lock/domain/app_lock_passcode_hasher.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/data/services/device_registration_service.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/households/presentation/widgets/household_invitation_sheet.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _spaceId = '11111111-1111-4111-8111-111111111111';
const _ownSpaceId = '99999999-9999-4999-8999-999999999999';
const _user = AppUser(uid: 'u1', email: 'u1@example.com');

/// What the two push functions send for an invite reminder. The values are
/// strings, and one of them adds the whole payload.
List<Map<String, dynamic>> _pushes({required bool toInviter}) {
  final data = <String, dynamic>{
    'event_type': toInviter
        ? 'invite_reminder_inviter'
        : 'invite_reminder_invitee',
    'household_id': _spaceId,
    'invite_id': '22222222-2222-4222-8222-222222222222',
    if (!toInviter) 'invite_token': 'token',
    'deep_link': toInviter
        ? 'moneko://household/$_spaceId/settings?tab=2'
        : 'moneko://households/join?token=token',
  };
  return [
    {
      ...data,
      'notification_id': 'row-1',
      'click_action': 'FLUTTER_NOTIFICATION_CLICK',
    },
    {
      ...data,
      'event_id': 'row-1',
      'expires_at': '2026-12-21T12:00:00+00:00',
      'inviter_id': '33333333-3333-4333-8333-333333333333',
      'inviter_name': 'Host',
      'invited_email': 'u1@example.com',
      'reminder_tier': '1',
      'household_name': 'Trip',
      if (!toInviter) 'personal_message': 'null',
    },
  ];
}

class _TestAuth extends Auth {
  _TestAuth(this._initial);
  final AppUser _initial;
  @override
  AppUser build() => _initial;
}

class _Repository extends Mock implements HouseholdRepository {}

class _LockRepository extends Mock implements AppLockRepository {}

class _Hasher extends Mock implements AppLockPasscodeHasher {}

class _Biometrics extends Mock implements AppLockBiometricService {}

class _Selection extends SelectedHouseholdNotifier {
  _Selection(super.ref, super.prefs, super.userId) {
    state = const SelectedHouseholdState(householdId: _ownSpaceId);
  }
  @override
  Future<void> selectHousehold(String householdId) async =>
      state = SelectedHouseholdState(householdId: householdId);
}

/// The app around the tap: the real parser, dispatcher and navigation.
class _App {
  final repository = _Repository();
  late SharedPreferences prefs;
  late ProviderContainer container;

  PendingSpaceLink? get link => container.read(pendingSpaceLinkProvider);
  String? get selectedSpace =>
      container.read(selectedHouseholdProvider).householdId;
  NotificationDispatcher get dispatcher =>
      container.read(notificationDispatcherProvider);

  Future<void> pump(
    WidgetTester tester, {
    AppUser user = _user,
    bool isReady = true,
  }) async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    await OnboardingAccountState(prefs, _user.uid).markCompleted();
    when(() => repository.validateInvite('token')).thenAnswer(
      (_) async => {
        'valid': true,
        'household': {'id': _spaceId, 'name': 'Trip'},
        'invite': {'is_reusable': false, 'invited_role': 'member'},
      },
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authProvider.overrideWith(() => _TestAuth(user)),
        householdRepositoryProvider.overrideWithValue(repository),
        selectedHouseholdProvider.overrideWith(
          (ref) => _Selection(ref, prefs, _user.uid),
        ),
        appLockControllerProvider.overrideWith(
          (ref) => AppLockController(
            userId: _user.uid,
            repository: _LockRepository(),
            hasher: _Hasher(),
            biometricService: _Biometrics(),
            isEnabledFlagSet: false,
            setEnabledFlag: (_) async {},
          ),
        ),
        navigationReadyProvider.overrideWith((ref) => isReady),
      ],
    );
    addTearDown(container.dispose);
    final router = GoRouter(
      navigatorKey: rootNavigatorKey,
      initialLocation: '/wallets',
      routes: [
        for (final path in ['/wallets', dashboardLocation])
          GoRoute(
            path: path,
            builder: (_, __) => Scaffold(body: Text('at $path')),
          ),
        GoRoute(
          path: '/households/:householdId/invites',
          builder: (_, state) => Scaffold(
            body: Text('invites of ${state.pathParameters['householdId']}'),
          ),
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

  /// Hands the data on as the push service does. It completes only once the
  /// invitation is closed again.
  Future<void> tap(WidgetTester tester, Map<String, dynamic> data) async {
    unawaited(
      dispatcher.enqueueIntent(NotificationIntentParser().fromData(data)),
    );
    await tester.pump();
    await tester.pump();
  }
}

void main() {
  late _App app;
  setUp(() => app = _App());

  for (final (index, data) in _pushes(toInviter: true).indexed) {
    void expectInvitations() {
      expect(find.text('invites of $_spaceId'), findsOneWidget);
      expect(find.byType(HouseholdInvitationSheet), findsNothing);
      expect(app.selectedSpace, _spaceId);
      expect(app.link, isNull);
    }

    group('push function ${index + 1} to the inviter', () {
      testWidgets('opens the invitations of the Space', (tester) async {
        await app.pump(tester);
        await app.tap(tester, data);
        await tester.pumpAndSettle();
        expectInvitations();
      });

      testWidgets('waits until the app has started', (tester) async {
        await app.pump(tester, isReady: false);
        await app.tap(tester, data);
        expect(find.text('at /wallets'), findsOneWidget);
        app.container.read(navigationReadyProvider.notifier).state = true;
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();
        expectInvitations();
      });

      testWidgets('waits for the sign-in', (tester) async {
        await app.pump(tester, user: AppUser.empty);
        await app.tap(tester, data);
        await tester.pumpAndSettle();
        expect(find.text('at /wallets'), findsOneWidget);
        expect(app.selectedSpace, _ownSpaceId);
        app.container.read(authProvider.notifier).state = _user;
        await app.dispatcher.replayPendingIntents();
        await tester.pumpAndSettle();
        expectInvitations();
      });
    });
  }

  for (final (index, data) in _pushes(toInviter: false).indexed) {
    /// They are not in the Space yet: it is only shown, never selected or
    /// read, and joining needs their own tap.
    Future<void> expectInvitation(WidgetTester tester) async {
      expect(
        tester
            .widget<HouseholdInvitationSheet>(
              find.byType(HouseholdInvitationSheet),
            )
            .token,
        'token',
      );
      expect(find.text('Trip'), findsOneWidget);
      expect(find.text('at /wallets'), findsOneWidget);
      expect(app.selectedSpace, _ownSpaceId);
      verify(() => app.repository.validateInvite('token')).called(1);
      verifyNoMoreInteractions(app.repository);
      rootNavigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(app.link, isNull);
    }

    group('push function ${index + 1} to the invited person', () {
      testWidgets('shows the invitation over the open screen', (tester) async {
        await app.pump(tester);
        await app.tap(tester, data);
        await tester.pumpAndSettle();
        await expectInvitation(tester);
      });

      testWidgets('waits until the app has started', (tester) async {
        await app.pump(tester, isReady: false);
        await app.tap(tester, data);
        await tester.pumpAndSettle();
        expect(find.byType(HouseholdInvitationSheet), findsNothing);
        app.container.read(navigationReadyProvider.notifier).state = true;
        unawaited(app.dispatcher.replayPendingIntents());
        await tester.pumpAndSettle();
        await expectInvitation(tester);
      });

      testWidgets('waits for the sign-in, as any invitation link', (
        tester,
      ) async {
        await app.pump(tester, user: AppUser.empty);
        await app.tap(tester, data);
        await tester.pumpAndSettle();
        expect(app.link, const PendingSpaceLink.invite('token'));
        expect(
          guestLocation(app.prefs, spaceLink: app.link),
          spaceLinkLocation,
        );
        app.container.read(authProvider.notifier).state = _user;
        unawaited(app.dispatcher.replayPendingIntents());
        await tester.pumpAndSettle();
        await expectInvitation(tester);
      });
    });
  }

  test('receiving a reminder touches no data of the Space', () async {
    SharedPreferences.setMockInitialValues({});
    for (final toInviter in [true, false]) {
      for (final data in _pushes(toInviter: toInviter)) {
        expect(await clearHouseholdMutationCaches(data), isNull);
      }
    }
  });
}
