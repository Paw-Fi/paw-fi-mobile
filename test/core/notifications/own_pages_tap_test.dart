import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_initialization_provider_v2.dart';
import 'package:moneko/core/app/router.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/navigation/navigation_ready_provider.dart';
import 'package:moneko/core/notifications/notification_dispatcher.dart';
import 'package:moneko/core/notifications/notification_intent_parser.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/bank_accounts_provider.dart';
import 'package:moneko/features/home/presentation/state/bank_connections_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/import_review/data/import_review_repository.dart';
import 'package:moneko/features/import_review/domain/import_review_models.dart';
import 'package:moneko/features/import_review/presentation/pages/import_review_page.dart';
import 'package:moneko/features/import_review/presentation/providers/import_review_provider.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_page_command_provider.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/features/wallets/presentation/pages/bank_connections_page.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _id = '11111111-1111-4111-8111-111111111111';
const _user = AppUser(uid: 'u1', email: 'u1@example.com');

class _TestAuth extends Auth {
  _TestAuth(this._initial);
  final AppUser _initial;
  @override
  AppUser build() => _initial;
}

class _Initialization extends AppInitializationV2 {
  @override
  AppInitializationState build() =>
      const AppInitializationState(state: AppInitState.initialized);
}

class _NoSubscription extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => null;
}

class _Selection extends SelectedHouseholdNotifier {
  _Selection(super.ref, super.prefs, super.userId);
  @override
  Future<void> selectHousehold(String householdId) async =>
      state = SelectedHouseholdState(householdId: householdId);
}

class _Reviews implements ImportReviewRepository {
  final opened = <(String, String?)>[];

  @override
  Future<ImportReview> inspect({
    required String reviewId,
    required String? token,
  }) async {
    opened.add((reviewId, token));
    return const ImportReview(
      status: 'pending',
      version: 1,
      expiresAt: null,
      items: [ImportReviewItem(id: 'item', summary: 'Lawson 渋谷', issues: [])],
    );
  }

  @override
  Future<ImportReview> submit({
    required String reviewId,
    required String? token,
    required int version,
    required Map<String, List<String>?> selections,
    String? destinationId,
  }) => throw UnimplementedError();
}

/// What the server sends, as strings. The first two come from the queue, the
/// last one straight from the email import.
const _reviewPushes = <Map<String, dynamic>>[
  {
    'event_type': 'email_import_review_expiring',
    'notification_id': 'row-1',
    'expires_at': '2026-12-30T08:00:00+00:00',
    'deep_link': 'moneko://import-review/$_id',
  },
  {
    'event_type': 'email_import_review_expiring',
    'event_id': 'row-1',
    'review_id': _id,
    'expires_at': '2026-12-30T08:00:00+00:00',
    'deep_link': 'moneko://import-review/$_id',
  },
  {
    'event_type': 'email_import_review_required',
    'notification_type': 'email_import_review_required',
    'review_id': _id,
    'review_count': '2',
    'saved_count': '0',
    'deep_link': 'moneko://import-review/$_id',
  },
];
const _bankPush = <String, dynamic>{
  'event_type': 'bank_sign_in_required',
  'notification_id': 'row-2',
  'deep_link': 'moneko://bank-connections?connection_id=$_id',
};
const _latePaymentsPush = <String, dynamic>{
  'event_type': 'recurring_reminder',
  'notification_id': 'row-3',
  'household_id': '',
  'deep_link': 'moneko://recurring',
};

void main() {
  late _Reviews reviews;
  late ProviderContainer container;

  /// The real parser, dispatcher and page routes, over an empty dashboard.
  Future<void> pump(WidgetTester tester, {AppUser user = _user}) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await OnboardingAccountState(prefs, _user.uid).markCompleted();
    reviews = _Reviews();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authProvider.overrideWith(() => _TestAuth(user)),
        appInitializationV2Provider.overrideWith(_Initialization.new),
        subscriptionNotifierProvider.overrideWith(_NoSubscription.new),
        navigationReadyProvider.overrideWith((ref) => true),
        importReviewRepositoryProvider.overrideWithValue(reviews),
        selectedHouseholdProvider.overrideWith(
          (ref) => _Selection(ref, prefs, _user.uid),
        ),
        bankConnectionsProvider.overrideWith((ref) async => const []),
        allVisibleBankAccountsProvider.overrideWith((ref) async => const []),
      ],
    );
    addTearDown(container.dispose);
    final app = container.read(routerProvider);
    addTearDown(app.dispose);
    final router = GoRouter(
      navigatorKey: rootNavigatorKey,
      initialLocation: dashboardLocation,
      routes: [
        GoRoute(
          path: dashboardLocation,
          builder: (_, _) => const Scaffold(body: Text('Dashboard')),
        ),
        ...app.configuration.routes.whereType<GoRoute>().where(
          (route) => {
            '/import-review/:reviewId',
            '/bank-connections',
          }.contains(route.path),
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

  NotificationDispatcher dispatcher() =>
      container.read(notificationDispatcherProvider);

  Future<void> tap(WidgetTester tester, Map<String, dynamic> data) async {
    await dispatcher().enqueueIntent(NotificationIntentParser().fromData(data));
    await tester.pumpAndSettle();
  }

  for (final (index, data) in _reviewPushes.indexed) {
    testWidgets('push ${index + 1} opens the review for its owner', (
      tester,
    ) async {
      await pump(tester);
      await tap(tester, data);
      expect(find.byType(ImportReviewPage), findsOneWidget);
      expect(find.text('Lawson 渋谷'), findsWidgets);
      expect(reviews.opened, [(_id, null)], reason: 'no secret in a push');

      rootNavigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('Dashboard'), findsOneWidget);
    });
  }

  testWidgets('a tap opens the banks and marks the one to reconnect', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, _bankPush);
    expect(
      tester
          .widget<BankConnectionsPage>(find.byType(BankConnectionsPage))
          .initialConnectionId,
      _id,
    );
  });

  testWidgets('a push about late payments opens the list of its Space', (
    tester,
  ) async {
    await pump(tester);
    ({ViewMode mode, String? space, int tab, bool showsAll}) shown() => (
      mode: container.read(viewModeProvider).mode,
      space: container.read(selectedHouseholdProvider).householdId,
      tab: container.read(mainShellTabIndexProvider),
      showsAll: container.read(recurringPageCommandProvider) != null,
    );
    (String?, String)? also() =>
        switch (container.read(recurringPushVisitProvider)) {
          final visit? => (visit.householdId, visit.currencies.join('+')),
          null => null,
        };
    void leave() {
      container.read(mainShellTabIndexProvider.notifier).state = 0;
      container.read(recurringPageCommandProvider.notifier).state = null;
    }

    await tap(tester, {
      ..._latePaymentsPush,
      'notification_id': 'row-4',
      'household_id': _id,
      'currencies': 'EUR,USD',
    });
    const inSpace = (
      mode: ViewMode.household,
      space: _id,
      tab: 1,
      showsAll: true,
    );
    expect(shown(), inSpace);
    expect(also(), (_id, 'EUR+USD'));

    // The same link without a push, as from the widget, changes no Space.
    leave();
    expect(also(), isNull);
    await dispatcher().enqueueIntent(
      NotificationIntentParser().fromUri(Uri.parse('moneko://recurring'))!,
    );
    await tester.pumpAndSettle();
    expect(shown(), (
      mode: ViewMode.household,
      space: _id,
      tab: 1,
      showsAll: false,
    ));
    expect(also(), isNull);

    // While the list is open already.
    await tap(tester, {
      ..._latePaymentsPush,
      'notification_id': 'row-5',
      'currencies': 'JPY',
    });
    expect(also(), (null, 'JPY'));

    // A push sent before they were named.
    leave();
    await tap(tester, _latePaymentsPush);
    expect(also(), isNull);
    expect(shown(), (
      mode: ViewMode.personal,
      space: _id,
      tab: 1,
      showsAll: true,
    ));
  });

  testWidgets('both wait for the sign-in', (tester) async {
    await pump(tester, user: AppUser.empty);
    await tap(tester, _reviewPushes.first);
    expect(find.text('Dashboard'), findsOneWidget);
    expect(reviews.opened, isEmpty);

    container.read(authProvider.notifier).state = _user;
    await dispatcher().replayPendingIntents();
    await tester.pumpAndSettle();
    expect(find.byType(ImportReviewPage), findsOneWidget);
    expect(reviews.opened, [(_id, null)]);
  });
}
