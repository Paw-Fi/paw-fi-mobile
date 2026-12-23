import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/home/presentation/widgets/text_input_drawer.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _declinedKey = 'ai_text_input_mic_prompt_declined';
const _recorderChannel = MethodChannel('com.llfbandit.record/messages');

class _TestAuth extends Auth {
  _TestAuth([this.user]);

  final AppUser? user;

  @override
  AppUser build() => user ?? AppUser.empty;
}

class _HouseholdRepository extends Mock implements HouseholdRepository {}

Future<void> _pumpLauncher(
  WidgetTester tester,
  SharedPreferences prefs, {
  ValueChanged<String>? onSubmit,
  ValueChanged<AiInputTarget>? onTarget,
  Household? destination,
  ValueChanged<Future<void>>? onExitTransition,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authProvider.overrideWith(
          () => destination == null
              ? _TestAuth()
              : _TestAuth(
                  const AppUser(
                    uid: 'owner',
                    email: 'alex@sample.test',
                    displayName: 'Alex',
                  ),
                ),
        ),
        if (destination != null) ...[
          userProfileProvider('owner').overrideWith((_) async => null),
          userHouseholdsProvider('owner').overrideWith(
            (ref) => UserHouseholdsNotifier(
              _HouseholdRepository(),
              'owner',
              ref,
              initialHouseholds: [destination],
            ),
          ),
          shortcutDestinationWalletsByHouseholdIdProvider(
            destination.id,
          ).overrideWith((_) async => []),
        ],
        sharedPreferencesProvider.overrideWithValue(prefs),
        householdScopeProvider.overrideWithValue(
          const HouseholdScope(
            viewMode: ViewMode.personal,
            selected: SelectedHouseholdState(),
            portfolioHouseholdIds: {},
          ),
        ),
        selectedHomeCurrencyCodeProvider.overrideWithValue('EUR'),
        householdRepositoryProvider.overrideWithValue(_HouseholdRepository()),
        preloadedUserHouseholdsProvider('').overrideWith((ref) => []),
        walletsByHouseholdIdProvider(null).overrideWith((ref) => []),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showTextInputDrawer(context, (text, target) async {
                    onSubmit?.call(text);
                    onTarget?.call(target);
                  }, onExitTransition: onExitTransition),
              child: const Text('Open drawer'),
            ),
          ),
        ),
      ),
    ),
  );
}

void _mockMic(WidgetTester tester, Future<bool> Function(bool) hasPermission) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_recorderChannel, (call) async {
    if (call.method != 'hasPermission') return null;
    return hasPermission(call.arguments['request'] as bool);
  });
  addTearDown(() => messenger.setMockMethodCallHandler(_recorderChannel, null));
}

Future<void> _openDrawer(WidgetTester tester) async {
  await tester.tap(find.text('Open drawer'));
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

Future<void> _closeDrawer(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'drawer preserves text when switching Space and resets on reopen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      _mockMic(tester, (_) async => true);
      String? submitted;
      AiInputTarget? target;
      final destination = Household(
        id: 'travel',
        name: 'A very long Space name for a trip across multiple countries',
        ownerId: 'owner',
        isPortfolio: true,
        currency: 'USD',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      await _pumpLauncher(
        tester,
        prefs,
        destination: destination,
        onSubmit: (text) => submitted = text,
        onTarget: (value) => target = value,
      );
      await _openDrawer(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      expect(find.text('Adding to'), findsOneWidget);
      final field = find.byType(TextField);
      const draft = 'قهوة ٤';
      await tester.enterText(field, draft);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Alex'));
      await tester.tap(find.text('Alex'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('${destination.name} · Private Space'));
      await tester.pumpAndSettle();
      expect(find.text(draft), findsOneWidget);
      final submit = find.widgetWithText(PrimaryAdaptiveButton, 'Add Entry');
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(submitted, draft);
      expect(target?.householdId, 'travel');
      expect(target?.isPortfolio, isTrue);
      expect(target?.pocket, isNull);
      expect(target?.defaultCurrency, 'USD');

      tester.view.resetViewInsets();
      await _openDrawer(tester);
      expect(find.text('Alex'), findsOneWidget);
      expect(find.text(destination.name), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a native denial is saved without showing the Settings sheet', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var requests = 0;
    _mockMic(tester, (request) async {
      if (request) {
        requests++;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      return false;
    });
    await _pumpLauncher(tester, prefs);

    await _openDrawer(tester);
    expect(requests, 1);
    await prefs.reload();
    expect(prefs.getBool(_declinedKey), isTrue);
    expect(find.text('Microphone is off'), findsNothing);

    await _closeDrawer(tester);
    await _openDrawer(tester);
    expect(requests, 1);
    expect(find.text('Microphone is off'), findsNothing);
    expect(find.byIcon(Icons.mic_off_rounded), findsOneWidget);
    await _closeDrawer(tester);
  });

  testWidgets('Not Now stops prompts on open and keeps text and mic usable', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var requests = 0;
    var granted = false;
    _mockMic(tester, (request) async {
      if (request) requests++;
      return granted;
    });
    String? submitted;
    var exited = false;
    await _pumpLauncher(
      tester,
      prefs,
      onSubmit: (text) => submitted = text,
      onExitTransition: (exit) => exit.then((_) => exited = true),
    );

    await _openDrawer(tester);
    expect(requests, 1);
    await tester.tap(find.text('Not Now'));
    await tester.pumpAndSettle();
    await prefs.reload();
    expect(prefs.getBool(_declinedKey), isTrue);

    await _closeDrawer(tester);
    await _openDrawer(tester);
    exited = false;
    expect(requests, 1);
    expect(find.text('Not Now'), findsNothing);
    final textField = find.byType(TextField);
    final addEntry = AppLocalizations.of(tester.element(textField))!.addEntry;
    await tester.enterText(textField, 'Coffee 4 EUR');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PrimaryAdaptiveButton, addEntry));
    await tester.pump();
    expect(submitted, 'Coffee 4 EUR');
    expect(exited, isFalse);
    await tester.pumpAndSettle();
    expect(exited, isTrue);

    await _openDrawer(tester);
    await tester.tap(find.byIcon(Icons.mic_off_rounded));
    await tester.pumpAndSettle();
    expect(requests, 2);
    expect(find.text('Open Settings'), findsOneWidget);
    await tester.tap(find.text('Not Now'));
    await tester.pumpAndSettle();
    await _closeDrawer(tester);

    granted = true;
    await _openDrawer(tester);
    expect(requests, 2);
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
    await _closeDrawer(tester);
  });
}
