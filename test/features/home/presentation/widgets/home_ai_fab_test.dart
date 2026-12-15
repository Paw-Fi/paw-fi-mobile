import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/navigation/route_aware_native_tab_bar.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/providers/expense_activity_provider.dart';
import 'package:moneko/features/home/presentation/state/expense_save_providers.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _SignedOutAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: '', email: '');
}

class _HouseholdRepository extends Mock implements HouseholdRepository {}

void main() {
  const recorderChannel = MethodChannel('com.llfbandit.record/messages');
  final fab = find.byType(HomeAiExpandableFab);
  final manual = find.text('Manual entry');
  final tabBar = find.byKey(const ValueKey('test-tab-bar'));
  ProviderContainer idleContainer() => ProviderContainer(
        overrides: [authProvider.overrideWith(_SignedOutAuth.new)],
      );

  Future<void> pumpFab(
    WidgetTester tester,
    ProviderContainer container, {
    double textScale = 1,
    VoidCallback? onTabTap,
    Widget? floatingActionButton,
  }) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(recorderChannel, (_) async => null);
    addTearDown(
        () => messenger.setMockMethodCallHandler(recorderChannel, null));
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: Scaffold(
          floatingActionButton:
              floatingActionButton ?? const HomeAiExpandableFab(),
          bottomNavigationBar: RouteAwareNativeTabBar(
            builder: (_) => SizedBox(
              key: const ValueKey('test-tab-bar'),
              height: 72,
              child: TextButton(onPressed: onTabTap, child: const Text('Home')),
            ),
          ),
        ),
      ),
    ));
  }

  testWidgets('the FAB can be unmounted before its entry menu opens',
      (tester) async {
    final container = idleContainer();
    addTearDown(container.dispose);
    await pumpFab(tester, container);
    expect(fab, findsOneWidget);
    expect(manual, findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());

    expect(fab, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the shell and Pocket logging buttons coexist across routes', (
    tester,
  ) async {
    final container = idleContainer();
    addTearDown(container.dispose);
    await pumpFab(tester, container);
    final navigator = Navigator.of(tester.element(fab));

    unawaited(
      navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(
            floatingActionButton: HomeAiExpandableFab(
              pocketContext: AiInputPocketContext(
                pocket: AiInputPocket(
                  id: 'groceries',
                  name: 'Groceries',
                  isFixed: true,
                ),
                accountType: ActiveWalletType.personal,
                householdId: null,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(
      find.byType(HomeAiExpandableFab, skipOffstage: false),
      findsNWidgets(2),
    );

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(manual.hitTestable(), findsOneWidget);

    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(manual, findsNothing);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(
      find.byType(HomeAiExpandableFab, skipOffstage: false),
      findsOneWidget,
    );

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(manual.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'five pending submissions leave the FAB available and stationary',
    (tester) async {
      final events = StreamController<Map<String, ExpenseActivity>>();
      addTearDown(events.close);
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          expenseActivityProvider('owner').overrideWith((ref) => events.stream),
        ],
      );
      addTearDown(container.dispose);
      const scope = (userId: 'owner', onboarding: false);
      final motion = container.read(aiLogMotionProvider(scope).notifier);
      final owner = Object();
      motion.state = (owner: owner, phase: AiLogPhase.working);
      await pumpFab(tester, container);
      final plus = find.byIcon(Icons.add);
      final original = tester.getCenter(plus);
      for (var count = 1; count <= 5; count++) {
        events.add({
          for (var index = 0; index < count; index++)
            '$index': (
              status: ExpenseActivityStatus.analyzing,
              source: ExpenseActivitySource.text,
              title: 'Coffee $index',
              space: null,
              saved: 0,
              amount: null,
              currency: null,
              showConfirmation: false,
            ),
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Processing $count'), findsOneWidget);
        expect(tester.getCenter(plus), original);
        await tester.tap(plus);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(manual.hitTestable(), findsOneWidget);
        await tester.tap(plus);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
      }
      await tester.tap(find.text('Processing 5'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Expense activity'), findsOneWidget);
      events.add({
        '4': (
          status: ExpenseActivityStatus.added,
          source: ExpenseActivitySource.text,
          title: 'Coffee 4',
          space: null,
          saved: 1,
          amount: 25,
          currency: 'JPY',
          showConfirmation: true,
        ),
      });
      await tester.pumpAndSettle();
      expect(find.text('Expense activity'), findsOneWidget);
      expect(find.textContaining('1 added'), findsWidgets);
      events.add({});
      await tester.pumpAndSettle();
      expect(find.text('All caught up'), findsOneWidget);
      await tester.tap(find.text('Add another expense'));
      await tester.pumpAndSettle();
      expect(find.text('Expense activity'), findsNothing);
      expect(manual.hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('an open menu follows a relaid out slide transition', (
    tester,
  ) async {
    final container = idleContainer();
    addTearDown(container.dispose);
    final moveAnchor = ValueNotifier(false);
    addTearDown(moveAnchor.dispose);
    final fabKey = GlobalKey();
    await pumpFab(tester, container,
        floatingActionButton: ValueListenableBuilder(
          valueListenable: moveAnchor,
          builder: (context, moved, _) => SlideTransition(
            key: ValueKey(moved),
            position: AlwaysStoppedAnimation(
                moved ? const Offset(-1, 0) : Offset.zero),
            child: HomeAiExpandableFab(key: fabKey),
          ),
        ));

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    final startLeft = tester.getTopLeft(manual).dx;

    moveAnchor.value = true;
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(manual.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(manual).dx, lessThan(startLeft));
    expect(tabBar, findsOneWidget);
  });

  testWidgets(
      'capture and manual options fit on a narrow phone with large text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = idleContainer();
    addTearDown(container.dispose);
    await pumpFab(tester, container, textScale: 2);

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();

    for (final label in ['Text/Audio', 'Take photo', 'Files', 'Manual entry']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    final manualRow = find.widgetWithText(MenuItemButton, 'Manual entry');
    expect(tester.getRect(manualRow).bottom, lessThan(tester.getRect(fab).top));
    expect(tester.getRect(manualRow).right, tester.getRect(fab).right);
    expect(tabBar, findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(manual, findsNothing);
    expect(fab, findsOneWidget);
  });

  testWidgets('a tab remains tappable and Back dismisses only the popup',
      (tester) async {
    final container = idleContainer();
    addTearDown(container.dispose);
    var tabTaps = 0;
    await pumpFab(tester, container, onTabTap: () => tabTaps++);

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home').hitTestable());
    await tester.pumpAndSettle();
    expect(tabTaps, 1);
    expect(manual, findsNothing);

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(manual, findsNothing);
    expect(tabBar, findsOneWidget);
    expect(fab, findsOneWidget);
  });

  testWidgets('keyboard focus moves through the menu and Escape dismisses it',
      (tester) async {
    final container = idleContainer();
    addTearDown(container.dispose);
    await pumpFab(tester, container);

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    final textAudioContext = tester.element(find.text('Text/Audio'));
    final cameraContext = tester.element(find.text('Take photo'));
    expect(Focus.of(textAudioContext).hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(Focus.of(cameraContext).hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(manual, findsNothing);
    expect(tabBar, findsOneWidget);
  });

  testWidgets('the popup scrolls above the FAB on a short screen',
      (tester) async {
    tester.view.physicalSize = const Size(568, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = idleContainer();
    addTearDown(container.dispose);
    await pumpFab(tester, container, textScale: 2);

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(manual.hitTestable(), findsNothing);
    await tester.ensureVisible(manual);
    await tester.pumpAndSettle();
    expect(manual.hitTestable(), findsOneWidget);
    expect(tester.getRect(manual).bottom, lessThan(tester.getRect(fab).top));
    expect(tabBar, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('manual option opens the unified editor with a fresh draft',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_TestAuth.new),
      sharedPreferencesProvider
          .overrideWithValue(await SharedPreferences.getInstance()),
      appUserContactProvider.overrideWithValue(null),
      householdRepositoryProvider.overrideWithValue(_HouseholdRepository()),
      preloadedUserHouseholdsProvider('owner').overrideWith((ref) => []),
      walletsByCurrencyStateProvider
          .overrideWith((ref, query) => const AsyncData([])),
      userCategoryListsProvider.overrideWith((ref) async =>
          const UserCategoryLists(expenseCategories: [], incomeCategories: [])),
    ]);
    addTearDown(container.dispose);
    container.read(homeFilterProvider.notifier).setSelectedCurrency('EUR');
    await pumpFab(tester, container);

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    await tester.tap(manual);
    await tester.pumpAndSettle();

    expect(manual, findsNothing);
    expect(tabBar, findsNothing);
    expect(find.text('Category'), findsOneWidget);
    final draft = container.read(pendingExpenseProvider);
    expect(draft?.currency, 'EUR');
    expect(draft?.amount, 0);
    expect(draft?.description, isNull);
    expect(tester.takeException(), isNull);
  });
}
