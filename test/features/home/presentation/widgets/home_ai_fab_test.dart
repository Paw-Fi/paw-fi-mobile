import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/navigation/route_aware_native_tab_bar.dart';
import 'package:moneko/core/network/ai_analysis_wake.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/app_lock/data/app_lock_repository.dart';
import 'package:moneko/features/app_lock/domain/app_lock_passcode_hasher.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/providers/expense_activity_provider.dart';
import 'package:moneko/features/home/presentation/state/ai_hold_quick_action_preference.dart';
import 'package:moneko/features/home/presentation/state/expense_save_providers.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart';
import 'package:moneko/features/home/presentation/widgets/transaction_receipt_image.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/transaction_category_avatar.dart';
// Test-only fake uses path_provider's existing transitive platform interface.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../../helpers/fake_ai_consent.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _SignedOutAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: '', email: '');
}

class _HouseholdRepository extends Mock implements HouseholdRepository {}

class _AppLockRepository extends Mock implements AppLockRepository {}

class _AppLockHasher extends Mock implements AppLockPasscodeHasher {}

class _AppLockBiometrics extends Mock implements AppLockBiometricService {}

class _DisabledAppLock extends AppLockController {
  _DisabledAppLock()
    : super(
        userId: 'owner',
        repository: _AppLockRepository(),
        hasher: _AppLockHasher(),
        biometricService: _AppLockBiometrics(),
        isEnabledFlagSet: false,
        setEnabledFlag: (_) async {},
      );
}

class _QuietWake extends AiAnalysisWake {
  @override
  Future<void> wake() async {}
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => root;
}

/// A microphone that hears a voice.
class _Microphone extends Fake implements RecordPlatform {
  String? path;
  @override
  Future<void> create(String recorderId) async {}
  @override
  Future<void> dispose(String recorderId) async {}
  @override
  Future<bool> hasPermission(String recorderId, {bool request = true}) async =>
      true;
  @override
  Stream<RecordState> onStateChanged(String recorderId) => const Stream.empty();
  @override
  Future<Amplitude> getAmplitude(String recorderId) async =>
      Amplitude(current: -12, max: -12);
  @override
  Future<void> start(
    String recorderId,
    RecordConfig config, {
    required String path,
  }) async {
    this.path = path;
    File(path).writeAsBytesSync(List.filled(64, 1));
  }

  @override
  Future<String?> stop(String recorderId) async => path;
}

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
      () => messenger.setMockMethodCallHandler(recorderChannel, null),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            floatingActionButton:
                floatingActionButton ?? const HomeAiExpandableFab(),
            bottomNavigationBar: RouteAwareNativeTabBar(
              builder: (_) => SizedBox(
                key: const ValueKey('test-tab-bar'),
                height: 72,
                child: TextButton(
                  onPressed: onTabTap,
                  child: const Text('Home'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('the FAB can be unmounted before its entry menu opens', (
    tester,
  ) async {
    final container = idleContainer();
    addTearDown(container.dispose);
    await pumpFab(tester, container);
    expect(fab, findsOneWidget);
    expect(manual, findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());

    expect(fab, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opening the menu reads what the account decided about AI', (
    tester,
  ) async {
    final consent = FakeAiConsent();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedOutAuth.new),
        aiConsentUserIdProvider.overrideWithValue('owner'),
        aiProcessingConsentRepositoryProvider.overrideWithValue(consent),
      ],
    );
    addTearDown(container.dispose);
    await pumpFab(tester, container);
    expect(consent.reads, 0);
    await tester.tap(fab);
    expect(consent.reads, 1);
    await tester.pumpAndSettle();
    expect(manual, findsOneWidget);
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
          aiProcessingConsentRepositoryProvider.overrideWithValue(
            FakeAiConsent(),
          ),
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
              imagePath: null,
              imageUrl: null,
              canDiscard: false,
              title: 'Coffee $index',
              space: null,
              saved: 0,
              amount: null,
              currency: null,
              transactionId: null,
              transactionIsRecurring: false,
              transactionVisual: null,
              showConfirmation: false,
              awaitingAnalysis: false,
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
          imagePath: null,
          imageUrl: null,
          canDiscard: false,
          title: 'Coffee 4',
          space: 'Add',
          saved: 1,
          amount: 25,
          currency: 'JPY',
          transactionId: null,
          transactionIsRecurring: false,
          transactionVisual: (
            category: 'food',
            categoryIconKey: null,
            merchant: 'Coffee 4',
            merchantId: null,
            merchantDomain: null,
            merchantLogoUrl: null,
            merchantStructuredName: null,
            householdId: null,
          ),
          showConfirmation: true,
          awaitingAnalysis: false,
        ),
      });
      await tester.pumpAndSettle();
      expect(find.text('Expense activity'), findsOneWidget);
      expect(find.textContaining('1 added'), findsWidgets);
      expect(find.textContaining('1 added ·'), findsOneWidget);
      expect(find.textContaining('· Add'), findsNothing);
      final avatar = find.byType(TransactionCategoryAvatar);
      expect(avatar, findsOneWidget);
      expect(tester.widget<TransactionCategoryAvatar>(avatar).category, 'food');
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

  testWidgets(
    'failed image activity can be removed without closing the sheet',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync('ai-activity-test');
      final database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.openInMemory(),
      );
      final repository = AiInputCaptureRepository(
        database,
        directory: () async => directory,
      );
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          aiInputCaptureRepositoryProvider.overrideWith(
            (ref) async => repository,
          ),
          networkReachabilityProvider.overrideWith(
            (ref) => Stream.value(false),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
        await directory.delete(recursive: true);
      });

      final imageCapture = (await tester.runAsync(() async {
        final text = await repository.capture(
          userId: 'owner',
          body: {'userId': 'owner', 'text': 'Coffee'},
          target: {},
        );
        await repository.checkpoint(text, {'requiresAnalysisRetry': true});
        final image = await repository.capture(
          userId: 'owner',
          body: {
            'userId': 'owner',
            'image': {
              'data':
                  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4'
                  'nGPoSA8FAAK/AUUnkiPsAAAAAElFTkSuQmCC',
              'contentType': 'image/png',
            },
          },
          target: {},
        );
        return repository.checkpoint(image, {'requiresAnalysisRetry': true});
      }))!;

      await pumpFab(tester, container);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('expense-activity-pill')));
      await tester.pumpAndSettle();
      final imageRow = find.byKey(ValueKey(imageCapture.id));
      final preview = tester.widget<TransactionReceiptImage>(
        find.descendant(
          of: imageRow,
          matching: find.byType(TransactionReceiptImage),
        ),
      );
      expect(preview.localImagePath, imageCapture.payload['localImagePath']);
      final remove = find.descendant(
        of: imageRow,
        matching: find.byTooltip('Remove'),
      );
      expect(
        find.descendant(of: imageRow, matching: find.byTooltip('Retry')),
        findsOneWidget,
      );
      final closeIcon = tester.widget<Icon>(
        find.descendant(of: remove, matching: find.byIcon(Icons.close)),
      );
      expect(
        closeIcon.color,
        Theme.of(tester.element(remove)).colorScheme.destructive,
      );

      final resume = container.read(aiInputResumeControllerProvider);
      expect(resume.tryStart(imageCapture.id), isTrue);
      container.read(aiInputResumeSignalProvider.notifier).state++;
      await tester.pumpAndSettle();
      expect(imageRow, findsOneWidget);
      expect(remove, findsNothing);
      resume.finish(imageCapture.id);
      container.read(aiInputResumeSignalProvider.notifier).state++;
      await tester.pumpAndSettle();

      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(imageRow, findsNothing);
      expect(find.text('Expense activity'), findsOneWidget);
      expect(find.text('Coffee'), findsOneWidget);
      expect((await repository.pending('owner')).single.body['text'], 'Coffee');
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
    await pumpFab(
      tester,
      container,
      floatingActionButton: ValueListenableBuilder(
        valueListenable: moveAnchor,
        builder: (context, moved, _) => SlideTransition(
          key: ValueKey(moved),
          position: AlwaysStoppedAnimation(
            moved ? const Offset(-1, 0) : Offset.zero,
          ),
          child: HomeAiExpandableFab(key: fabKey),
        ),
      ),
    );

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

      for (final label in [
        'Text/Audio',
        'Take photo',
        'Files',
        'Manual entry',
      ]) {
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      final manualRow = find.widgetWithText(MenuItemButton, 'Manual entry');
      expect(
        tester.getRect(manualRow).bottom,
        lessThan(tester.getRect(fab).top),
      );
      expect(tester.getRect(manualRow).right, tester.getRect(fab).right);
      expect(tabBar, findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(manual, findsNothing);
      expect(fab, findsOneWidget);
    },
  );

  testWidgets('a tab remains tappable and Back dismisses only the popup', (
    tester,
  ) async {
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

  testWidgets('keyboard focus moves through the menu and Escape dismisses it', (
    tester,
  ) async {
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

  testWidgets('the popup scrolls above the FAB on a short screen', (
    tester,
  ) async {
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

  testWidgets(
    'a completed single transaction shows its details and opens its editor',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final directory = Directory.systemTemp.createTempSync(
        'ai-activity-detail-test',
      );
      final database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.openInMemory(),
      );
      final repository = AiInputCaptureRepository(
        database,
        directory: () async => directory,
      );
      final capturedAt = DateTime.utc(2026, 10, 3, 12);
      final input = await tester.runAsync(() async {
        final capture = await repository.capture(
          userId: 'owner',
          body: {'userId': 'owner', 'text': 'Bakery 12.34 EUR'},
          target: const {'spaceLabel': 'Personal'},
          capturedAt: capturedAt,
        );
        final entry = ExpenseEntry(
          id: capture.transactionId(0),
          userId: 'owner',
          date: capturedAt,
          amountCents: 1234,
          currency: 'EUR',
          category: 'food',
          createdAt: capturedAt,
          merchant: 'Bakery',
          type: 'expense',
          clientRecordId: capture.transactionId(0),
        );
        await database.writeOptimisticTransaction(
          entry: entry,
          clientMutationId: 'activity-detail-child',
          operation: 'create',
          payload: {
            'aiCaptureId': capture.id,
            'requestBody': {'userId': 'owner'},
            'transaction': entry.toJson(),
          },
        );
        await database.markMutationSynced(capture.mutation.clientMutationId);
        return capture;
      });
      expect(input, isNotNull);
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          aiInputCaptureRepositoryProvider.overrideWith(
            (ref) async => repository,
          ),
          localDatabaseProvider.overrideWith((ref) async => database),
          networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
          sharedPreferencesProvider.overrideWithValue(
            await SharedPreferences.getInstance(),
          ),
          appUserContactProvider.overrideWithValue(null),
          appLockControllerProvider.overrideWith((ref) => _DisabledAppLock()),
          householdRepositoryProvider.overrideWithValue(_HouseholdRepository()),
          preloadedUserHouseholdsProvider('owner').overrideWith((ref) => []),
          walletsByCurrencyStateProvider.overrideWith(
            (ref, query) => const AsyncData([]),
          ),
          userCategoryListsProvider.overrideWith(
            (ref) async => const UserCategoryLists(
              expenseCategories: [],
              incomeCategories: [],
            ),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
        await directory.delete(recursive: true);
      });

      await pumpFab(tester, container);
      await tester.pumpAndSettle();

      expect(find.textContaining('Bakery'), findsOneWidget);
      expect(find.textContaining('12.34'), findsOneWidget);
      final activityRow = container
          .read(expenseActivityProvider('owner'))
          .valueOrNull
          ?.values
          .single;
      expect(activityRow?.transactionVisual?.category, 'food');
      expect(activityRow?.transactionVisual?.merchant, 'Bakery');

      await tester.tap(find.byKey(const ValueKey('expense-activity-pill')));
      for (
        var frame = 0;
        frame < 10 && find.text('Category').evaluate().isEmpty;
        frame++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();

      expect(find.text('Category'), findsOneWidget);
      expect(find.text('Bakery'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final allows in [true, false]) {
    testWidgets('a held recording asks again when AI was turned off elsewhere '
        'meanwhile, instead of being lost (allows: $allows)', (tester) async {
      SharedPreferences.setMockInitialValues({
        aiHoldQuickActionPreferenceKey:
            AiHoldQuickAction.recordAudio.storageValue,
      });
      final preferences = await SharedPreferences.getInstance();
      final directory = Directory.systemTemp.createTempSync('held-recording-');
      final previousPaths = PathProviderPlatform.instance;
      final previousRecorder = RecordPlatform.instance;
      final microphone = _Microphone();
      PathProviderPlatform.instance = _Paths(directory.path);
      RecordPlatform.instance = microphone;
      final database = MonekoDatabase.inMemory();
      final repository = AiInputCaptureRepository(
        database,
        directory: () async => directory,
      );
      final consent = FakeAiConsent(true);
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          aiProcessingConsentRepositoryProvider.overrideWithValue(consent),
          aiAnalysisWakeProvider.overrideWithValue(_QuietWake()),
          aiInputCaptureRepositoryProvider.overrideWith(
            (ref) async => repository,
          ),
          localDatabaseProvider.overrideWith((ref) async => database),
          // Queued: nothing is sent.
          networkReachabilityProvider.overrideWith(
            (ref) => Stream.value(false),
          ),
          sharedPreferencesProvider.overrideWithValue(preferences),
          appUserContactProvider.overrideWithValue(null),
          appLockControllerProvider.overrideWith((ref) => _DisabledAppLock()),
          householdRepositoryProvider.overrideWithValue(_HouseholdRepository()),
          preloadedUserHouseholdsProvider('owner').overrideWith((ref) => []),
          walletsByCurrencyStateProvider.overrideWith(
            (ref, query) => const AsyncData([]),
          ),
          userCategoryListsProvider.overrideWith(
            (ref) async => const UserCategoryLists(
              expenseCategories: [],
              incomeCategories: [],
            ),
          ),
        ],
      );
      addTearDown(() async {
        PathProviderPlatform.instance = previousPaths;
        RecordPlatform.instance = previousRecorder;
        container.dispose();
        await database.close();
        directory.deleteSync(recursive: true);
      });
      // Files are read and written outside of the test's clock.
      Future<void> settle([int milliseconds = 50]) async {
        await tester.runAsync(
          () => Future<void>.delayed(Duration(milliseconds: milliseconds)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }

      await pumpFab(tester, container);
      container.listen(networkReachabilityProvider, (_, __) {});
      await settle();
      final hold = await tester.startGesture(tester.getCenter(fab));
      await tester.pump(const Duration(milliseconds: 300));
      await settle();
      expect(microphone.path, isNotNull);

      // Another device turns AI off, which this one learns meanwhile.
      consent.decide(false);
      final notifier = container.read(aiProcessingConsentProvider.notifier);
      await notifier.refresh();
      await settle(1100);
      expect(container.read(aiProcessingConsentProvider).mayProcess, isFalse);
      await hold.up();
      final dialog = find.byType(AiProcessingConsentDialog);
      for (var i = 0; i < 20 && dialog.evaluate().isEmpty; i++) {
        await settle();
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(dialog, findsOneWidget);
      expect(await repository.pending('owner'), isEmpty);

      final l10n = AppLocalizations.of(tester.element(dialog))!;
      final answer = find.text(
        allows ? l10n.aiConsentAllow : l10n.aiConsentNotNow,
      );
      await tester.ensureVisible(answer);
      await tester.tap(answer);
      final recording = File(microphone.path!);
      for (var i = 0; i < 60 && recording.existsSync(); i++) {
        await settle();
      }
      expect(recording.existsSync(), isFalse);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(dialog, findsNothing);
      final pending = await repository.pending('owner');
      expect(pending, hasLength(allows ? 1 : 0));
      if (allows) {
        final body = await tester.runAsync(
          () => repository.requestBody(pending.single),
        );
        expect(
          (body!['audio'] as Map)['data'],
          base64Encode(List.filled(64, 1)),
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpWidget(const SizedBox.shrink());
      await settle();
    });
  }

  testWidgets('manual option opens the unified editor with a fresh draft', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_TestAuth.new),
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        appUserContactProvider.overrideWithValue(null),
        householdRepositoryProvider.overrideWithValue(_HouseholdRepository()),
        preloadedUserHouseholdsProvider('owner').overrideWith((ref) => []),
        walletsByCurrencyStateProvider.overrideWith(
          (ref, query) => const AsyncData([]),
        ),
        userCategoryListsProvider.overrideWith(
          (ref) async => const UserCategoryLists(
            expenseCategories: [],
            incomeCategories: [],
          ),
        ),
      ],
    );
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
