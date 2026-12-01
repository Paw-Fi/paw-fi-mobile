import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/expense_save_providers.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _HouseholdRepository extends Mock implements HouseholdRepository {}

void main() {
  const recorderChannel = MethodChannel('com.llfbandit.record/messages');
  final fab = find.byType(HomeAiExpandableFab);
  final manual = find.text('Manual entry');

  Future<void> pumpFab(
    WidgetTester tester,
    ProviderContainer container, {
    double textScale = 1,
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
        home: const Scaffold(
          floatingActionButton: HomeAiExpandableFab(),
        ),
      ),
    ));
  }

  testWidgets(
      'capture and manual options fit on a narrow phone with large text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await pumpFab(tester, container, textScale: 2);

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();

    for (final label in ['Text/Audio', 'Take photo', 'Files', 'Manual entry']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    expect(tester.takeException(), isNull);

    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(manual, findsNothing);
    expect(fab, findsOneWidget);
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
    expect(find.text('Category'), findsOneWidget);
    final draft = container.read(pendingExpenseProvider);
    expect(draft?.currency, 'EUR');
    expect(draft?.amount, 0);
    expect(draft?.description, isNull);
    expect(tester.takeException(), isNull);
  });
}
