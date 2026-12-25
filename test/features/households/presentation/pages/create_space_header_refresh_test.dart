import 'dart:async';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/services/currency_preference_service.dart';
import 'package:moneko/features/home/presentation/state/currency_preference_service_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_user_context_provider.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/home_header_sliver.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/pages/create_space_page.dart';
import 'package:moneko/features/households/presentation/pages/invite_members_page.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/presentation/providers/shared_subscription_seats_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';

class _Repository extends Mock implements HouseholdRepository {}

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'u1', email: 'user@example.com');
}

class _Subscription extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => null;
}

Household _space(String id, {bool private = false}) => Household(
      id: id,
      name: 'Space $id',
      ownerId: id == 'old' ? 'someone-else' : 'u1',
      currency: 'USD',
      isPortfolio: private,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

void main() {
  // The Supabase client is started and ended outside the tests' fake clock.
  // Ended inside a widget test, its shutdown waits for work that only that
  // test's clock would run, and the test never finishes.
  final requests = <http.Request>[];
  setUpAll(() async {
    registerFallbackValue(HouseholdRole.admin);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.test',
      anonKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response('[]', 200,
            request: request, headers: {'content-type': 'application/json'});
      }),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  testWidgets('Home header restores each Space’s saved currency',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'moneko_view_mode': 'personal',
      'selected_currency': 'USD',
    });
    final prefs = await SharedPreferences.getInstance();
    requests.clear();
    final preferences = CurrencyPreferenceService(preferences: prefs);
    final family = _space('family').copyWith(currency: 'EUR');
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_Auth.new),
      sharedPreferencesProvider.overrideWithValue(prefs),
      currencyPreferenceServiceProvider.overrideWithValue(preferences),
      householdRepositoryProvider.overrideWithValue(_Repository()),
      preloadedUserHouseholdsProvider('u1').overrideWith((ref) => [family]),
      userProfileProvider('u1').overrideWith((ref) async => null),
      subscriptionNotifierProvider.overrideWith(_Subscription.new),
      coverImagesProvider.overrideWith((ref) async => []),
      networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
      homePeriodFinancialMonthStartDayProvider.overrideWithValue(1),
      mainShellTabIndexProvider.overrideWith((ref) => 1),
      dashboardCurrencySummariesProvider.overrideWith((ref) async => []),
      dashboardCurrencyTransactionCountsProvider
          .overrideWith((ref) async => const {}),
    ]);
    addTearDown(container.dispose);
    container.read(homeFilterProvider.notifier).setAccountDefaults(
          HomeFilterState(selectedCurrency: 'USD'),
        );

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: HomeHeaderSliver())),
    ));
    await tester.pumpAndSettle();
    expect(find.text('USD'), findsOneWidget);

    await tester.tap(find.text('user'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(family.name));
    await tester.pumpAndSettle();
    expect(find.text('EUR'), findsOneWidget);

    await tester.tap(find.text('EUR'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'GBP');
    await tester.pumpAndSettle();
    final poundRow = find.descendant(
      of: find.byKey(const Key('GBP')),
      matching: find.text('GBP'),
    );
    await tester.ensureVisible(poundRow);
    await tester.tap(poundRow);
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('GBP'), findsOneWidget);
    expect(preferences.getSpaceSelection('u1', family.id), ['GBP']);
    expect(await preferences.getSelectedCurrency(), 'USD');
    expect(
        requests.where((request) =>
            request.url.path.endsWith('/update-preferred-currency')),
        isEmpty);

    await tester.tap(find.text(family.name));
    await tester.pumpAndSettle();
    await tester.tap(find.text('user'));
    await tester.pumpAndSettle();
    expect(find.text('USD'), findsOneWidget);

    await tester.tap(find.text('user'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(family.name));
    await tester.pumpAndSettle();
    expect(find.text('GBP'), findsOneWidget);
  });

  for (final dark in [false, true]) {
    testWidgets(
      dark
          ? 'Space picker works in dark mode with large RTL text'
          : 'Space picker works in light mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 680);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final repository = _Repository();
        when(
          () => repository.getUserHouseholds('u1'),
        ).thenAnswer((_) async => []);
        var seatRead = Completer<SharedSubscriptionSeats>();
        var requests = 0;
        final container = ProviderContainer(
          overrides: [
            authProvider.overrideWith(_Auth.new),
            sharedPreferencesProvider.overrideWithValue(prefs),
            householdRepositoryProvider.overrideWithValue(repository),
            preloadedUserHouseholdsProvider('u1').overrideWith((_) => []),
            subscriptionNotifierProvider.overrideWith(_Subscription.new),
            coverImagesProvider.overrideWith((_) async => []),
            sharedSubscriptionSeatsProvider('u1').overrideWith((_) {
              requests++;
              return seatRead.future;
            }),
          ],
        );
        addTearDown(container.dispose);
        container.read(homeFilterProvider.notifier).setSelectedCurrency('USD');

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: dark
                  ? AppTheme.darkTheme().copyWith(platform: TargetPlatform.iOS)
                  : AppTheme.lightTheme(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(dark ? 2 : 1),
                  disableAnimations: dark,
                ),
                child: Directionality(
                  textDirection: dark ? TextDirection.rtl : TextDirection.ltr,
                  child: child!,
                ),
              ),
              home: const CreateSpacePage(initialIsSharedSpace: false),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final privateOption = find.widgetWithText(
          RadioListTile<bool>,
          'Private Space',
        );
        final sharedOption = find.widgetWithText(
          RadioListTile<bool>,
          'Shared Space',
        );
        final unavailable = find.text('Live seat count unavailable');
        final available = find.text(dark ? '0/5' : '2/5');
        final sharing = find.text('Share your Plus');
        final autoSplit = find.text('Auto split');
        final toggle = find.byType(AdaptiveSwitch);
        const sharingHelp =
            'Eligible members who join automatically share your active Plus subscription. '
            'When all shared seats are occupied, additional members can still join using their own plan.';
        final nameField = find.byType(EditableText);
        final cover = find.bySemanticsLabel('Household cover image');
        expect(tester.getCenter(cover).dx, closeTo(160, 1));
        expect(
          tester.getBottomLeft(cover).dy,
          lessThan(tester.getTopLeft(nameField).dy),
        );
        expect(
          tester.getBottomLeft(nameField).dy,
          lessThan(tester.getTopLeft(privateOption).dy),
        );
        expect(find.text('Manage money on your own'), findsOneWidget);
        expect(find.text('Manage money together'), findsOneWidget);
        expect(sharing, findsNothing);
        await tester.ensureVisible(privateOption);
        await tester.pumpAndSettle();

        expect(
          tester.getSemantics(privateOption),
          isSemantics(isChecked: true, isInMutuallyExclusiveGroup: true),
        );
        expect(requests, 0);
        expect(available, findsNothing);
        expect(unavailable, findsNothing);
        expect(find.text('Auto split'), findsNothing);
        await tester.ensureVisible(nameField);
        await tester.enterText(nameField, 'Weekend trip');

        await tester.ensureVisible(sharedOption);
        await tester.tap(sharedOption);
        await tester.pumpAndSettle();
        expect(
          tester.getSemantics(sharedOption),
          isSemantics(isChecked: true, isInMutuallyExclusiveGroup: true),
        );
        final sharedSurface = tester
            .element(sharedOption)
            .findAncestorWidgetOfExactType<AnimatedContainer>();
        expect(sharedSurface, isNotNull);
        final sharedContents = find.byWidget(sharedSurface!);
        expect(
          find.descendant(of: sharedContents, matching: autoSplit),
          findsOneWidget,
        );
        expect(sharing, findsOneWidget);
        expect(
          find.descendant(of: sharedContents, matching: sharing),
          findsNothing,
        );
        expect(
          tester.getBottomLeft(autoSplit).dy,
          lessThan(tester.getTopLeft(sharing).dy),
        );
        expect(find.text('Automatically split new expenses'), findsOneWidget);
        expect(tester.widget<AdaptiveSwitch>(toggle).value, isTrue);
        await tester.ensureVisible(sharing);
        await tester.pumpAndSettle();
        expect(requests, 1);
        expect(find.bySemanticsLabel('Loading...'), findsOneWidget);
        expect(available, findsNothing);
        expect(unavailable, findsNothing);

        seatRead.complete(
          SharedSubscriptionSeats(limit: 5, remaining: dark ? 0 : 2),
        );
        await tester.pumpAndSettle();
        expect(available, findsOneWidget);
        expect(find.text('Auto split'), findsOneWidget);
        expect(find.text('Continue'), findsOneWidget);
        expect(
          tester.widget<EditableText>(nameField).controller.text,
          'Weekend trip',
        );

        expect(
          find.text(dark ? 'All seats filled' : 'Seats available'),
          findsOneWidget,
        );
        expect(find.text('One subscription, up to 5 others'), findsOneWidget);
        expect(find.text(sharingHelp, findRichText: true), findsNothing);

        final helpButton = find.byTooltip(sharingHelp);
        await tester.ensureVisible(helpButton);
        await tester.tap(helpButton);
        await tester.pumpAndSettle();
        expect(find.text(sharingHelp, findRichText: true), findsOneWidget);
        Tooltip.dismissAllToolTips();
        await tester.pumpAndSettle();

        await tester.ensureVisible(autoSplit);
        await tester.tap(autoSplit);
        await tester.pumpAndSettle();
        expect(tester.widget<AdaptiveSwitch>(toggle).value, isFalse);

        if (!dark) {
          seatRead = Completer<SharedSubscriptionSeats>();
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 220));
          expect(requests, 2);
          expect(available, findsOneWidget);
          expect(unavailable, findsNothing);
          seatRead.complete(
            const SharedSubscriptionSeats(limit: 5, remaining: 1),
          );
          await tester.pumpAndSettle();
          expect(find.text('1/5'), findsOneWidget);

          seatRead = Completer<SharedSubscriptionSeats>();
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 220));
          expect(requests, 3);
          seatRead.completeError(StateError('Offline'));
          await tester.pumpAndSettle();
          expect(find.text('Seats available (last known)'), findsOneWidget);
        }

        await tester.ensureVisible(privateOption);
        await tester.tap(privateOption);
        await tester.pumpAndSettle();
        expect(available, findsNothing);
        expect(find.text('1/5'), findsNothing);
        expect(autoSplit, findsNothing);
        expect(sharing, findsNothing);
        expect(find.text('Create Private Space'), findsOneWidget);

        seatRead = Completer<SharedSubscriptionSeats>();
        await tester.ensureVisible(sharedOption);
        await tester.tap(sharedOption);
        await tester.pumpAndSettle();
        expect(tester.widget<AdaptiveSwitch>(toggle).value, isFalse);
        if (dark) {
          seatRead.completeError(StateError('RPC unavailable'));
          await tester.pumpAndSettle();
          expect(unavailable, findsOneWidget);
        } else {
          seatRead.complete(
            const SharedSubscriptionSeats(limit: 5, remaining: null),
          );
          await tester.pumpAndSettle();
          expect(find.text('Plus required to share seats'), findsOneWidget);
        }
        expect(find.text('Continue'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final scenario in const [
    (private: false, closeDuringSave: false),
    (private: true, closeDuringSave: false),
    (private: false, closeDuringSave: true),
  ]) {
    final private = scenario.private;
    final closeDuringSave = scenario.closeDuringSave;
    testWidgets(
        'new ${private ? 'private' : 'shared'} space is selected in mounted header after closing${closeDuringSave ? ' during save' : ''}',
        (tester) async {
      SharedPreferences.setMockInitialValues({'moneko_view_mode': 'household'});
      final prefs = await SharedPreferences.getInstance();
      final repository = _Repository();
      final client = SupabaseClient('https://example.test', 'test-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
          httpClient: MockClient((request) async => http.Response('[]', 200,
              headers: {'content-type': 'application/json'},
              request: request)));
      final original = _space('old');
      final created = _space('new', private: private);
      final saveResponse = Completer<Household>();
      when(() => repository.createHousehold(
          name: 'Space new',
          currency: 'USD',
          coverImageUrl: null,
          isPortfolio: private,
          autoSplitEnabled: private ? null : true)).thenAnswer((_) async {
        if (closeDuringSave) return await saveResponse.future;
        return created;
      });
      when(() => repository.getHouseholdMembers(any()))
          .thenAnswer((_) async => []);
      when(() => repository.getHouseholdInvites(any()))
          .thenAnswer((_) async => []);
      final readStarted = Completer<void>();
      final staleRead = Completer<List<Household>>();
      when(() => repository.getUserHouseholds('u1')).thenAnswer((_) {
        readStarted.complete();
        return staleRead.future;
      });
      final container = ProviderContainer(overrides: [
        authProvider.overrideWith(_Auth.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        householdRepositoryProvider.overrideWithValue(repository),
        supabaseClientProvider.overrideWithValue(client),
        preloadedUserHouseholdsProvider('u1').overrideWith((ref) => [original]),
        userProfileProvider('u1').overrideWith((ref) async => null),
        subscriptionNotifierProvider.overrideWith(_Subscription.new),
        sharedSubscriptionSeatsProvider('u1').overrideWith(
          (_) async => const SharedSubscriptionSeats(limit: 5, remaining: null),
        ),
        coverImagesProvider.overrideWith((ref) async => []),
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
        selectedHomeCurrencyCodeProvider.overrideWithValue('USD'),
        homePeriodFinancialMonthStartDayProvider.overrideWithValue(1),
        mainShellTabIndexProvider.overrideWith((ref) => 1),
      ]);
      addTearDown(container.dispose);
      container.read(homeFilterProvider.notifier).setSelectedCurrency('USD');
      await container
          .read(selectedHouseholdProvider.notifier)
          .selectHousehold(original.id);
      await tester.pumpWidget(UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Builder(
                builder: (context) => Scaffold(
                        body: Column(children: [
                      const HomeHeaderSliver(),
                      if (private)
                        TextButton(
                            onPressed: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                    builder: (_) => const CreateSpacePage(
                                        initialIsSharedSpace: false))),
                            child: const Text('New private space')),
                    ]))),
          )));
      await tester.pumpAndSettle();
      final catalog = container.read(userHouseholdsProvider('u1').notifier);
      final loading = catalog.load();
      await tester.pump();
      await tester.runAsync(() => readStarted.future);
      if (private) {
        await tester.tap(find.text('New private space'));
      } else {
        await tester.tap(find.text(original.name));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Create Space').last);
      }
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).first, created.name);
      final submit = find.text(private ? 'Create Private Space' : 'Continue');
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      if (closeDuringSave) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pageBack();
        await tester.pumpAndSettle();
        saveResponse.complete(created);
      }
      await tester.pumpAndSettle();
      if (!private && !closeDuringSave) {
        expect(find.byType(InviteMembersPage), findsOneWidget);
        // Skip invitation using Back, then close the creation page normally.
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      staleRead.complete([original]);
      await tester.runAsync(() => loading);
      await tester.pumpAndSettle();
      expect(container.read(selectedHouseholdProvider).householdId, created.id);
      expect(container.read(viewModeProvider).mode, ViewMode.household);
      expect(find.text(created.name), findsOneWidget);
      await tester.tap(find.text(created.name));
      await tester.pumpAndSettle();
      expect(find.text(created.name), findsNWidgets(2));
      expect(find.text(original.name), findsOneWidget);
      verifyNever(() => repository.createInvite(
          householdId: any(named: 'householdId'),
          isReusable: any(named: 'isReusable'),
          invitedRole: any(named: 'invitedRole'),
          expiresInDays: any(named: 'expiresInDays')));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
