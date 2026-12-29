import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/router.dart';
import 'package:moneko/core/navigation/navigation_ready_provider.dart';
import 'package:moneko/core/notifications/notification_dispatcher.dart';
import 'package:moneko/core/notifications/notification_intent_parser.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _spaceId = '11111111-1111-4111-8111-111111111111';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'u1', email: 'u1@example.com');
}

class _Selection extends SelectedHouseholdNotifier {
  _Selection(super.ref, super.prefs, super.userId);

  @override
  Future<void> selectHousehold(String householdId) async =>
      state = SelectedHouseholdState(householdId: householdId);
}

void main() {
  late ProviderContainer container;

  /// Taps a push in an app that is set to [language], with the real parser and
  /// dispatcher over an empty dashboard.
  Future<void> tap(
    WidgetTester tester,
    String language,
    Map<String, dynamic> data,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authProvider.overrideWith(_TestAuth.new),
        selectedHouseholdProvider.overrideWith(
          (ref) => _Selection(ref, prefs, 'u1'),
        ),
        navigationReadyProvider.overrideWith((ref) => true),
      ],
    );
    addTearDown(container.dispose);
    final router = GoRouter(
      navigatorKey: rootNavigatorKey,
      initialLocation: dashboardLocation,
      routes: [
        GoRoute(
          path: dashboardLocation,
          builder: (_, _) => const Scaffold(body: Text('Dashboard')),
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
          locale: Locale(language),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Completes only once a sheet it opened is closed again.
    unawaited(
      container
          .read(notificationDispatcherProvider)
          .enqueueIntent(NotificationIntentParser().fromData(data)),
    );
    await tester.pumpAndSettle();
  }

  String? selectedSpace() =>
      container.read(selectedHouseholdProvider).householdId;

  testWidgets('a removed expense opens its Space and says so in the app\'s '
      'language', (tester) async {
    await tap(tester, 'de', {
      'event_type': 'expense_deleted',
      'household_id': _spaceId,
      'notification_id': 'n-1',
      'expense_id': '22222222-2222-4222-8222-222222222222',
      'deep_link': 'moneko://household/$_spaceId',
    });
    expect(selectedSpace(), _spaceId);
    expect(find.text('Transaktion gelöscht'), findsOneWidget);
    // Lets the message go away again.
    await tester.pumpAndSettle(const Duration(seconds: 8));
  });

  testWidgets('a push an older server queued shows nobody\'s bare name', (
    tester,
  ) async {
    await tap(tester, 'de', {
      'event_type': 'member_joined',
      'household_id': _spaceId,
      'event_id': 'n-2',
      'sender_name': 'Alex',
      'deep_link': 'moneko://household/$_spaceId',
    });
    expect(selectedSpace(), _spaceId);
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('Alex'), findsNothing);
  });

  for (final (name, title) in [('', '予算'), ('Haushalt', 'Haushalt')]) {
    testWidgets('a budget called "$name" is titled $title', (tester) async {
      await tap(tester, 'ja', {
        'event_type': 'budget_alert',
        'household_id': _spaceId,
        'notification_id': 'n-3',
        'budget_id': '33333333-3333-4333-8333-333333333333',
        'budget_name': name,
        'spent_cents': '15000',
        'budget_cents': '10000',
        'percentage_used': '150',
        'deep_link': 'moneko://budget/33333333-3333-4333-8333-333333333333',
      });
      expect(find.text(title), findsOneWidget);
      expect(find.text('予算オーバー'), findsOneWidget);
    });
  }
}
