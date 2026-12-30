import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/pockets/data/pocket_assignment_mutation_service.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/app_lock/data/app_lock_repository.dart';
import 'package:moneko/features/app_lock/domain/app_lock_passcode_hasher.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_cancellation_provider.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/widgets/ai_transaction_receipt.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/merchant_logo.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../../../../helpers/fake_ai_consent.dart';

/// A save looks up its Space in the background without waiting for it. That
/// read has to end within the test: one that fails after the test disposed its
/// container is reported as an error of the finished test.
Future<void> _finishSpaceRead(
  WidgetTester tester,
  ProviderContainer container,
  String householdId,
) => tester.runAsync(
  () => container
      .read(householdProvider(householdId).future)
      .then<void>((_) {}, onError: (_) {}),
);

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
  void changeUser() {
    state = const AppUser(uid: 'other', email: 'other@example.com');
  }
}

class _Store implements AppLockKeyValueStore {
  @override
  Future<void> delete(String key) async {}
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
}

class _Biometrics implements AppLockBiometricService {
  @override
  Future<bool> authenticate() async => false;
  @override
  Future<AppLockBiometricAvailability> getAvailability() async =>
      const AppLockBiometricAvailability.unavailable();
}

class _AppLock extends AppLockController {
  _AppLock()
    : super(
        userId: 'owner',
        repository: AppLockRepository(store: _Store()),
        hasher: AppLockPasscodeHasher(),
        biometricService: _Biometrics(),
        isEnabledFlagSet: false,
        setEnabledFlag: (_) async {},
      );
  set isLocked(bool value) => state = value
      ? const AppLockState(status: AppLockStatus.locked)
      : const AppLockState.disabled();
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => '$root/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/documents';
}

/// Runs last before a capture's transactions are stored.
class _BeforeHandoff extends AiInputCancellation {
  _BeforeHandoff(super.ref, this.run);
  final Future<void> Function() run;
  @override
  Future<void> reconcile() => run();
}

class _PausedDrainer extends MobileOutboxDrainer {
  _PausedDrainer()
    : super(() async => throw StateError('network disabled in fixture'));
  @override
  Future<int> drain({int maxMutations = 20}) async => 0;
}

Map<String, dynamic> _item(
  String currency,
  String? wallet, {
  bool income = false,
}) => {
  'type': income ? 'income' : 'expense',
  'amount': income ? 20 : 50,
  'category': income ? 'salary' : 'food',
  'currency': currency,
  'date': '2026-10-03',
  'description': income ? '給料' : '小商店で買い物',
  'merchant': '小商店',
  'merchant_id': 'merchant-id',
  'merchant_structured_name': '小商店',
  'breakdown': ['一品'],
  if (!income) 'transactionTime': '18:30:00',
  if (income) 'isRecurring': true,
  if (income)
    'recurrence_rule': {
      'frequency': 'monthly',
      'anchor_date': '2026-10-03',
      'interval': 1,
    },
  'destination': {
    'householdId': null,
    'isPortfolio': false,
    'accountId': wallet,
    'accountCurrency': wallet == null ? null : currency,
    'spaceLabel': 'Personal',
  },
};

void main() {
  late Future<http.Response> Function(http.Request) requestHandler;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) => requestHandler(request)),
    );
  });

  testWidgets('receipt expands from the FAB and collapses after nine seconds', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        appLockControllerProvider.overrideWith(
          (ref) => AppLockController(
            userId: 'owner',
            repository: AppLockRepository(store: _Store()),
            hasher: AppLockPasscodeHasher(),
            biometricService: _Biometrics(),
            isEnabledFlagSet: false,
            setEnabledFlag: (_) async {},
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SizedBox()),
        ),
      ),
    );
    var removals = 0;
    showAiTransactionReceipt(
      tester.element(find.byType(Scaffold)),
      actorId: 'owner',
      anchor: const Rect.fromLTWH(728, 448, 56, 56),
      onRemoved: () => removals++,
      items: [
        (
          entry: ExpenseEntry(
            id: 'receipt-fixture',
            date: DateTime(2026, 12, 2),
            createdAt: DateTime(2026, 12, 2),
            amountCents: 500,
            currency: 'USD',
          ),
          space: 'Personal',
        ),
      ],
    );

    final icon = find.byType(MerchantLogo);
    final fade = find.ancestor(of: icon, matching: find.byType(FadeTransition));
    final slide = find.ancestor(
      of: icon,
      matching: find.byType(SlideTransition),
    );
    final scale = find.ancestor(
      of: icon,
      matching: find.byType(ScaleTransition),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.widget<FadeTransition>(fade.first).opacity.value,
      inExclusiveRange(0, 1),
    );
    expect(
      tester.widget<SlideTransition>(slide.first).position.value.dy,
      greaterThan(0),
    );
    expect(
      tester.widget<ScaleTransition>(scale.first).scale.value,
      inExclusiveRange(56 / 480, 1),
    );
    await tester.pump(const Duration(milliseconds: 181));
    expect(tester.widget<FadeTransition>(fade.first).opacity.value, 1);
    await tester.pump(const Duration(milliseconds: 8500));
    await tester.pump(const Duration(milliseconds: 499));
    expect(tester.widget<FadeTransition>(fade.first).opacity.value, 1);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.widget<FadeTransition>(fade.first).opacity.value,
      inExclusiveRange(0, 1),
    );
    expect(
      tester.widget<SlideTransition>(slide.first).position.value.dy,
      greaterThan(0),
    );
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();
    expect(icon, findsNothing);
    expect(removals, 1);
  });

  for (final source in [
    'png',
    'pdf',
    'csv',
    'xls',
    'xlsx',
    'onboarding',
    // It arrives while something else asks about AI.
    'asked',
  ]) {
    final ext = source == 'onboarding' || source == 'asked' ? 'csv' : source;
    testWidgets(
      '$source enters the real Home durable capture path while offline',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final root = Directory.systemTemp.createTempSync(
          'moneko-shared-input-',
        );
        final database = MonekoDatabase.inMemory();
        final repository = AiInputCaptureRepository(
          database,
          directory: () async => root,
        );
        final sourceFile = File('${root.path}/旅行.$ext')
          ..writeAsBytesSync([1, 2, 3, 4]);
        final consent = FakeAiConsent(source == 'asked' ? null : true);
        var requests = 0;
        requestHandler = (_) async {
          requests++;
          return http.Response('{}', 500);
        };
        final container = ProviderContainer(
          overrides: [
            authProvider.overrideWith(_Auth.new),
            sharedPreferencesProvider.overrideWithValue(preferences),
            aiProcessingConsentRepositoryProvider.overrideWithValue(consent),
            appUserContactProvider.overrideWithValue(null),
            householdScopeProvider.overrideWithValue(
              const HouseholdScope(
                viewMode: ViewMode.personal,
                selected: SelectedHouseholdState(),
                portfolioHouseholdIds: {},
              ),
            ),
            userHouseholdsProvider('owner').overrideWith(
              (ref) => UserHouseholdsNotifier(
                ref.read(householdRepositoryProvider),
                'owner',
                ref,
                initialHouseholds: [],
              ),
            ),
            walletsByHouseholdIdProvider(null).overrideWith((ref) async => []),
            localDatabaseProvider.overrideWith((ref) async => database),
            aiInputCaptureRepositoryProvider.overrideWith(
              (ref) async => repository,
            ),
            networkReachabilityProvider.overrideWith(
              (ref) => Stream.value(false),
            ),
            mobileOutboxDrainerProvider.overrideWith((ref) => _PausedDrainer()),
            appLockControllerProvider.overrideWith(
              (ref) => AppLockController(
                userId: 'owner',
                repository: AppLockRepository(store: _Store()),
                hasher: AppLockPasscodeHasher(),
                biometricService: _Biometrics(),
                isEnabledFlagSet: false,
                setEnabledFlag: (_) async {},
              ),
            ),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
          root.deleteSync(recursive: true);
        });
        late BuildContext mountedContext;
        late WidgetRef mountedRef;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Consumer(
                builder: (context, ref, _) {
                  mountedContext = context;
                  mountedRef = ref;
                  ref.watch(networkReachabilityProvider);
                  return const Scaffold(body: SizedBox());
                },
              ),
            ),
          ),
        );
        await tester.pump();
        if (source == 'onboarding') {
          await tester.runAsync(
            () => handleAiDocumentInput(
              mountedContext,
              mountedRef,
              bytes: sourceFile.readAsBytesSync(),
              filename: '旅行.csv',
            ),
          );
        } else {
          final dialog = find.byType(AiProcessingConsentDialog);
          if (source == 'asked') {
            unawaited(askAboutAiProcessing(mountedContext, mountedRef));
            await tester.pumpAndSettle();
            expect(dialog, findsOneWidget);
          }
          final share = tester.runAsync(
            () => handleSharedAiInputFiles(
              mountedContext,
              mountedRef,
              files: [AiSharedInputFile(path: sourceFile.path)],
            ),
          );
          if (source == 'asked') {
            final allow = find.text(
              AppLocalizations.of(mountedContext)!.aiConsentAllow,
            );
            tester
                .widget<PrimaryAdaptiveButton>(
                  find.ancestor(
                    of: allow,
                    matching: find.byType(PrimaryAdaptiveButton),
                  ),
                )
                .onPressed!();
          }
          await share;
          await tester.pumpAndSettle();
          expect(dialog, findsNothing);
        }
        await tester.pump();
        final captures = await repository.pending('owner');
        expect(captures, hasLength(1));
        expect(captures.single.payload['isOnboarding'], source == 'onboarding');
        final body = await tester.runAsync(
          () => repository.requestBody(captures.single),
        );
        expect(body!.containsKey('accountId'), isTrue);
        expect(body['accountId'], isNull);
        if (ext == 'png') {
          expect(body['image'], {
            'data': base64Encode([1, 2, 3, 4]),
            'contentType': 'image/png',
          });
        } else {
          final attachment = (body['attachments'] as List).single as Map;
          expect(attachment['data'], base64Encode([1, 2, 3, 4]));
          expect(attachment['filename'], '旅行.$ext');
          expect(
            attachment['contentType'],
            {
              'pdf': 'application/pdf',
              'csv': 'text/csv',
              'xls': 'application/vnd.ms-excel',
              'xlsx':
                  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            }[ext],
          );
        }
        expect(requests, 0);
        expect(
          await database.getRecentTransactions(
            userId: 'owner',
            householdId: null,
          ),
          isEmpty,
        );
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(seconds: 8));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final scenario in [
    'cancel',
    'dismiss',
    'owner-change',
    'retryable',
    'retryable-retry',
    'retryable-success',
    'retryable-cancel',
    'file-stream-failure',
    'offline',
    'receipt-dismiss',
    'receipt-cancel',
    'clarification-cancel',
    'receipt-owner-change',
    'no-consent',
    'revoked-consent',
    'receipt-consent-revoked',
  ]) {
    final cancel =
        scenario == 'cancel' ||
        scenario == 'receipt-cancel' ||
        scenario == 'clarification-cancel' ||
        scenario == 'retryable-retry' ||
        scenario == 'retryable-cancel' ||
        scenario == 'file-stream-failure';
    final isAnalysisFailure = scenario.startsWith('retryable');
    final retrySucceeds = scenario == 'retryable-success';
    final isReceipt = scenario.startsWith('receipt-');
    final isClarification = isReceipt || scenario == 'clarification-cancel';
    final consentBlocked =
        scenario == 'no-consent' || scenario == 'revoked-consent';
    const receiptQuestion = 'レシートの合計は？';
    // ErrorHandler currently normalizes the safe backend message's casing.
    const displayedAnalysisError =
        "We couldn't check the transaction details. Please try again.";
    testWidgets('resumed analysis $scenario preserves durable capture ownership', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final consent = FakeAiConsent(switch (scenario) {
        'no-consent' => null,
        'revoked-consent' => false,
        _ => true,
      });
      final root = Directory.systemTemp.createTempSync('moneko-ai-cancel-');
      final reopenAfterCancel =
          scenario == 'receipt-cancel' || scenario == 'clarification-cancel';
      var database = reopenAfterCancel || retrySucceeds
          ? MonekoDatabase.fromExistingDatabaseForTesting(
              sqlite.sqlite3.open('${root.path}/capture.sqlite'),
            )
          : MonekoDatabase.inMemory();
      var repository = AiInputCaptureRepository(
        database,
        directory: () async => root,
      );
      final capture = (await tester.runAsync(
        () => repository.capture(
          userId: 'owner',
          body: {
            'userId': 'owner',
            if (isReceipt) 'accountId': 'selected-wallet',
            if (isReceipt)
              'image': {'data': 'cmVjZWlwdA==', 'contentType': 'image/png'}
            else if (scenario == 'file-stream-failure')
              'attachments': [
                {
                  'data': base64Encode([1, 2, 3]),
                  'contentType': 'text/csv',
                  'filename': '交易.csv',
                },
              ]
            else
              'text': '買い物５０円',
          },
          target: {
            'accountType': 'personal',
            if (isReceipt) 'accountId': 'selected-wallet',
            if (isReceipt) 'accountCurrency': 'JPY',
          },
        ),
      ))!;
      if (retrySucceeds) {
        await database.upsertTransactions([
          ExpenseEntry(
            id: 'previous',
            userId: 'owner',
            date: DateTime(2026, 10, 1),
            createdAt: DateTime.utc(2026, 10, 1),
            amountCents: 1200,
            currency: 'JPY',
            type: 'expense',
            category: 'food',
          ),
        ]);
      }
      var requests = 0;
      requestHandler = (request) async {
        if (retrySucceeds && request.url.path.startsWith('/rest/v1/')) {
          return http.Response(
            '[]',
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.url.path, '/functions/v1/analyze-expense');
        requests++;
        if (retrySucceeds && requests == 2) {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'interactiveVersion': 1,
                'requireCorrection': false,
                'items': [_item('JPY', null)],
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (isClarification) {
          final body = jsonDecode(request.body) as Map;
          if (isReceipt) {
            expect(body['accountId'], 'selected-wallet');
            expect(body['image'], {
              'data': 'cmVjZWlwdA==',
              'contentType': 'image/png',
            });
          }
          if (requests > 1) {
            return http.Response(
              jsonEncode({'success': false}),
              503,
              headers: {'content-type': 'application/json'},
            );
          }
          expect(body['interactive'], {'version': 1, 'answers': []});
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'interactiveVersion': 1,
                'requireCorrection': true,
                'items': [],
                'correction': {
                  'question': receiptQuestion,
                  'choices': ['５０円', '５００円'],
                  'allowCustomResponse': true,
                },
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({
            'success': false,
            if (isAnalysisFailure) ...{
              'code': 'AI_CLARIFICATION_FAILED',
              'status': 503,
              'error':
                  "We couldn't check the transaction details. Please try again.",
            },
          }),
          isAnalysisFailure ? 503 : 200,
          headers: {'content-type': 'application/json'},
        );
      };
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          sharedPreferencesProvider.overrideWithValue(preferences),
          aiProcessingConsentRepositoryProvider.overrideWithValue(consent),
          appUserContactProvider.overrideWithValue(null),
          localDatabaseProvider.overrideWith((ref) async => database),
          aiInputCaptureRepositoryProvider.overrideWith(
            (ref) async => repository,
          ),
          networkReachabilityProvider.overrideWith(
            (ref) => Stream.value(scenario != 'offline'),
          ),
          mobileOutboxDrainerProvider.overrideWith((ref) => _PausedDrainer()),
          appLockControllerProvider.overrideWith(
            (ref) => AppLockController(
              userId: 'owner',
              repository: AppLockRepository(store: _Store()),
              hasher: AppLockPasscodeHasher(),
              biometricService: _Biometrics(),
              isEnabledFlagSet: false,
              setEnabledFlag: (_) async {},
            ),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
        root.deleteSync(recursive: true);
      });
      late BuildContext mountedContext;
      late WidgetRef mountedRef;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Consumer(
              builder: (context, ref, _) {
                mountedContext = context;
                mountedRef = ref;
                return const Scaffold(body: SizedBox());
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await container.read(networkReachabilityProvider.future);
      late Future<void> processing;
      final haptics = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate')
          haptics.add(call.arguments);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.runAsync(() async {
        processing = resumePendingAiInputs(mountedContext, mountedRef);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump(const Duration(milliseconds: 300));
      final l10n = AppLocalizations.of(mountedContext)!;
      expect(find.byType(AiProcessingConsentDialog), findsNothing);
      final showsDialog = !consentBlocked && scenario != 'offline';
      final dialogText = isClarification
          ? receiptQuestion
          : l10n.failedToAnalyze;
      for (
        var attempt = 0;
        showsDialog && attempt < 20 && find.text(dialogText).evaluate().isEmpty;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      if (showsDialog) {
        expect(find.text(dialogText), findsOneWidget);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        if (isAnalysisFailure) {
          expect(haptics, isEmpty);
          expect(find.text(l10n.aiInputSavedForLater), findsNothing);
          expect(find.text(displayedAnalysisError), findsOneWidget);
          await tester.pump(const Duration(seconds: 5));
          expect(requests, 1);
          if (retrySucceeds) {
            await tester.ensureVisible(find.text(l10n.retry));
            await tester.tap(find.text(l10n.retry));
            await tester.pump(const Duration(milliseconds: 300));
            await tester.runAsync(() => processing);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 200));
            expect(requests, 2);
            expect(find.text(l10n.aiBackgroundQueued), findsNothing);
            expect(
              find.textContaining(l10n.saved, findRichText: true),
              findsOneWidget,
            );
            expect(find.byType(MerchantLogo), findsOneWidget);
            expect(find.byIcon(Icons.check_rounded), findsNothing);
            expect(find.text(l10n.viewDetails), findsOneWidget);
            expect(find.textContaining(l10n.personalScope), findsOneWidget);
            expect(haptics, isEmpty);

            await tester.binding.setSurfaceSize(const Size(320, 640));
            tester.platformDispatcher.textScaleFactorTestValue = 2;
            addTearDown(() => tester.binding.setSurfaceSize(null));
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            await tester.pump();
            expect(find.text(l10n.viewDetails), findsNothing);
            expect(
              find.byTooltip(l10n.viewDetails).hitTestable(),
              findsOneWidget,
            );
            expect(find.textContaining(l10n.personalScope), findsOneWidget);
            expect(tester.takeException(), isNull);
            tester.platformDispatcher.clearTextScaleFactorTestValue();
            await tester.binding.setSurfaceSize(null);
            await tester.pump();

            expect(
              (await database.getTransactionByIdOrClientRecordId(
                capture.transactionId(0),
                visibleOnly: true,
              ))?.userId,
              'owner',
            );
            await tester.tap(find.text(l10n.viewDetails));
            // resumePendingAiInputs built the database provider inside
            // runAsync, so the held-save lookup awaiting its future for this
            // optimistic id resolves only on the real event loop.
            for (
              var frame = 0;
              frame < 10 &&
                  find.byType(MonekoSheetSliverAppBar).evaluate().isEmpty;
              frame++
            ) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 50)),
              );
              await tester.pump(const Duration(milliseconds: 100));
            }
            await tester.pump(const Duration(seconds: 1));
            expect(find.text(l10n.expenseNotFoundOrDeleted), findsNothing);
            expect(find.text(l10n.errorLoadingData), findsNothing);
            expect(find.text(l10n.viewDetails), findsNothing);
            expect(find.byType(BottomSheet), findsOneWidget);
            expect(find.byType(MonekoSheetSliverAppBar), findsOneWidget);
            await tester.pumpWidget(const SizedBox());
            await database.close();
            database = MonekoDatabase.fromExistingDatabaseForTesting(
              sqlite.sqlite3.open('${root.path}/capture.sqlite'),
            );
            expect(await database.getPendingAiInputs('owner'), isEmpty);
            final rows = await database.getRecentTransactions(
              userId: 'owner',
              householdId: null,
            );
            expect(rows.map((entry) => entry.id), [
              capture.transactionId(0),
              'previous',
            ]);
            final summary = await database.getTransactionsFeedSummary(
              const LocalTransactionsFeedQuery(
                userId: 'owner',
                householdId: null,
                currency: 'JPY',
                pageSize: 60,
              ),
            );
            expect(summary.expenseTotalCents, 6200);
            final outbox = await database.getOutboxMutations();
            expect(
              outbox
                  .where((row) => row.entityType == 'transaction')
                  .single
                  .status,
              localMutationStatusQueued,
            );
            return;
          }
          if (scenario == 'retryable-retry') {
            await tester.ensureVisible(find.text(l10n.retry));
            await tester.tap(find.text(l10n.retry));
            await tester.pump(const Duration(milliseconds: 300));
            for (
              var attempt = 0;
              attempt < 20 &&
                  (requests < 2 ||
                      find.text(l10n.failedToAnalyze).evaluate().isEmpty);
              attempt++
            ) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 50)),
              );
              await tester.pump(const Duration(milliseconds: 50));
            }
            await tester.pumpAndSettle();
            expect(requests, 2);
            expect(find.text(l10n.failedToAnalyze), findsOneWidget);
            expect(haptics, isEmpty);
          }
        }
        if (scenario == 'owner-change' || scenario == 'receipt-owner-change') {
          (container.read(authProvider.notifier) as _Auth).changeUser();
          await tester.pump();
        }
        if (scenario == 'receipt-consent-revoked') {
          await tester.runAsync(() async {
            expect(
              await container
                  .read(aiProcessingConsentProvider.notifier)
                  .setAllowed(false),
              isTrue,
            );
          });
          await tester.pump();
          await tester.ensureVisible(find.text('５０円'));
          await tester.tap(find.text('５０円'));
        } else if (cancel ||
            scenario == 'owner-change' ||
            scenario == 'receipt-owner-change') {
          await tester.ensureVisible(find.text(l10n.cancel));
          await tester.tap(find.text(l10n.cancel));
        } else {
          Navigator.of(mountedContext).pop();
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      } else {
        expect(find.text(l10n.failedToAnalyze), findsNothing);
        expect(find.text(receiptQuestion), findsNothing);
      }
      await tester.runAsync(() => processing);
      await tester.pump(const Duration(milliseconds: 300));
      final expectedRequests =
          scenario == 'offline' ||
              consentBlocked ||
              scenario == 'file-stream-failure'
          ? 0
          : scenario == 'retryable-retry'
          ? 2
          : 1;
      expect(requests, expectedRequests);
      expect(find.byType(AiProcessingConsentDialog), findsNothing);
      final pending = await repository.pending('owner');
      expect(pending, cancel ? isEmpty : hasLength(1));
      expect(
        (await database.getOutboxMutations()).single.status,
        cancel ? localMutationStatusCancelled : 'awaiting_ai',
      );
      expect(
        await database.getRecentTransactions(
          userId: 'owner',
          householdId: null,
        ),
        isEmpty,
      );
      if (cancel) {
        if (reopenAfterCancel) {
          await database.close();
          database = MonekoDatabase.fromExistingDatabaseForTesting(
            sqlite.sqlite3.open('${root.path}/capture.sqlite'),
          );
          repository = AiInputCaptureRepository(
            database,
            directory: () async => root,
          );
          container.invalidate(aiInputCaptureRepositoryProvider);
          expect(await repository.pending('owner'), isEmpty);
          expect(
            (await database.getOutboxMutations()).single.status,
            localMutationStatusCancelled,
          );
        }
        container.invalidate(aiInputResumeControllerProvider);
        await tester.runAsync(
          () => resumePendingAiInputs(mountedContext, mountedRef),
        );
        expect(requests, expectedRequests);
        expect(find.text(receiptQuestion), findsNothing);
      } else {
        expect(pending.single.id, capture.id);
        if (scenario == 'retryable') {
          expect(
            pending.single.payload['analysisError'],
            displayedAnalysisError,
          );
          // A new controller models restart; persisted failure still gates HTTP.
          container.invalidate(aiInputResumeControllerProvider);
          await tester.runAsync(() async {
            processing = resumePendingAiInputs(mountedContext, mountedRef);
            await Future<void>.delayed(const Duration(milliseconds: 100));
          });
          for (
            var attempt = 0;
            attempt < 20 && find.text(l10n.failedToAnalyze).evaluate().isEmpty;
            attempt++
          ) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)),
            );
            await tester.pump(const Duration(milliseconds: 50));
          }
          expect(find.text(l10n.failedToAnalyze), findsOneWidget);
          expect(requests, 1);
          Navigator.of(mountedContext).pop();
          await tester.pumpAndSettle();
          await tester.runAsync(() => processing);
          expect(requests, 1);
          expect(
            (await repository.pending('owner')).single.payload['analysisError'],
            pending.single.payload['analysisError'],
          );
        }
        if (consentBlocked) {
          expect(pending.single.payload, capture.payload);
          container.read(aiInputResumeControllerProvider).wake();
          await tester.runAsync(
            () => resumePendingAiInputs(mountedContext, mountedRef),
          );
          await tester.pump(const Duration(milliseconds: 300));
          expect(requests, 0);
          expect(
            (await repository.pending('owner')).single.payload,
            capture.payload,
          );
          expect(find.byType(AiProcessingConsentDialog), findsNothing);
        }
        if (isReceipt) {
          if (scenario == 'receipt-consent-revoked') {
            expect(pending.single.payload['question'], isNull);
            expect(pending.single.payload['answers'], [
              {'question': receiptQuestion, 'answer': '５０円'},
            ]);
          } else {
            expect(
              (pending.single.payload['question'] as Map)['question'],
              receiptQuestion,
            );
          }
          expect(
            await tester.runAsync(
              () => File(
                pending.single.payload['localImagePath'] as String,
              ).exists(),
            ),
            isTrue,
          );
        }
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final mode in ['interactive', 'unassigned', 'legacy', 'offline']) {
    final interactive = mode != 'legacy';
    final householdId = mode == 'offline' ? 'shared-space' : null;
    final expenseWallet = mode == 'unassigned' ? null : 'jpy-wallet';
    final incomeWallet = mode == 'unassigned' ? null : 'usd-wallet';
    for (final marker in mode == 'offline' ? [null] : [true, false, null]) {
      testWidgets(
        'resumed ready result mode=$mode blocker=$marker uses the Home save contract and cannot materialize twice',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final preferences = await SharedPreferences.getInstance();
          // Its own answer, not the one the previous test left behind.
          requestHandler = (request) async => http.Response(
            '[]',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
          final root = Directory.systemTemp.createTempSync('moneko-ai-resume-');
          var database = MonekoDatabase.fromExistingDatabaseForTesting(
            sqlite.sqlite3.open('${root.path}/capture.sqlite'),
          );
          var repository = AiInputCaptureRepository(
            database,
            directory: () async => root,
          );
          final capturedAt = DateTime.utc(2026, 10, 2, 23, 30);
          AiInputCapture? waitingForNetwork;
          if (mode == 'offline') {
            waitingForNetwork = await tester.runAsync(
              () => repository.capture(
                userId: 'owner',
                body: {'userId': 'owner', 'text': 'Lunch'},
                target: {'accountType': 'personal'},
              ),
            );
          }
          var capture = (await tester.runAsync(
            () => repository.capture(
              userId: 'owner',
              body: {
                'userId': 'owner',
                'text': '買い物５０円、給料２０ドル',
                'date': '2026-10-03',
                'currency': 'JPY',
              },
              target: {'accountType': 'personal'},
              preferredTimezone: 'Asia/Tokyo',
              capturedAt: capturedAt,
              isOnboarding: true,
            ),
          ))!;
          final items = [
            _item('JPY', expenseWallet),
            _item('USD', incomeWallet, income: true),
          ];
          for (final item in items) {
            if (marker != null)
              item['merchant_auto_resolution_blocked'] = marker;
            if (householdId != null) {
              (item['destination'] as Map)['householdId'] = householdId;
            }
          }
          capture = await repository.checkpoint(capture, {
            if (mode != 'offline')
              'analysisError':
                  'A prior analysis failed; the ready result is authoritative.',
            'readyResponse': {
              'success': true,
              'data': {
                if (interactive) 'interactiveVersion': 1,
                'requireCorrection': false,
                'preferredTimezone': 'Asia/Tokyo',
                'items': items,
              },
            },
            'destinationKeys': !interactive
                ? ['default']
                : items
                      .map(
                        (item) => jsonEncode([
                          householdId,
                          false,
                          (item['destination'] as Map)['accountId'],
                          (item['destination'] as Map)['accountCurrency'],
                        ]),
                      )
                      .toSet()
                      .toList(),
            'completedDestinations': <String>[],
          });
          await database.close();
          database = MonekoDatabase.fromExistingDatabaseForTesting(
            sqlite.sqlite3.open('${root.path}/capture.sqlite'),
          );
          repository = AiInputCaptureRepository(
            database,
            directory: () async => root,
          );
          expect(
            (await repository.pending('owner')).last.readyResponse,
            capture.readyResponse,
          );
          final container = ProviderContainer(
            overrides: [
              authProvider.overrideWith(_Auth.new),
              sharedPreferencesProvider.overrideWithValue(preferences),
              aiProcessingConsentRepositoryProvider.overrideWithValue(
                FakeAiConsent(true),
              ),
              appUserContactProvider.overrideWithValue(null),
              localDatabaseProvider.overrideWith((ref) async => database),
              aiInputCaptureRepositoryProvider.overrideWith(
                (ref) async => repository,
              ),
              networkReachabilityProvider.overrideWith(
                (ref) => Stream.value(mode != 'offline'),
              ),
              mobileOutboxDrainerProvider.overrideWith(
                (ref) => _PausedDrainer(),
              ),
              appLockControllerProvider.overrideWith(
                (ref) => AppLockController(
                  userId: 'owner',
                  repository: AppLockRepository(store: _Store()),
                  hasher: AppLockPasscodeHasher(),
                  biometricService: _Biometrics(),
                  isEnabledFlagSet: false,
                  setEnabledFlag: (_) async {},
                ),
              ),
            ],
          );
          addTearDown(() async {
            container.dispose();
            await database.close();
            root.deleteSync(recursive: true);
          });
          late BuildContext mountedContext;
          late WidgetRef mountedRef;
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Consumer(
                  builder: (context, ref, _) {
                    mountedContext = context;
                    mountedRef = ref;
                    return const Scaffold(body: SizedBox());
                  },
                ),
              ),
            ),
          );
          await tester.pump();
          await container.read(networkReachabilityProvider.future);
          await tester.runAsync(
            () => resumePendingAiInputs(mountedContext, mountedRef),
          );
          await tester.pump(const Duration(seconds: 2));
          expect(tester.takeException(), isNull);
          expect((await repository.pending('owner')).map((item) => item.id), [
            if (waitingForNetwork != null) waitingForNetwork.id,
          ]);
          final rows = await database.getRecentTransactions(
            userId: 'owner',
            householdId: householdId,
          );
          expect(rows, hasLength(2));
          final expense = rows.singleWhere((row) => row.type == 'expense');
          expect(expense.walletId, interactive ? expenseWallet : null);
          expect(expense.currency, 'JPY');
          expect(expense.merchant, '小商店');
          // 18:30 in the captured zone (Asia/Tokyo), like the date.
          expect(expense.createdAt.toUtc(), DateTime.utc(2026, 10, 3, 9, 30));
          final mutations = (await database.getOutboxMutations())
              .where((row) => row.entityType == 'transaction')
              .toList();
          expect(mutations, hasLength(2));
          final requests = mutations
              .map((row) => jsonDecode(row.payloadJson) as Map)
              .toList();
          final expenseRequest =
              requests.singleWhere(
                    (row) => row['functionName'] == 'save-expense',
                  )['requestBody']
                  as Map;
          expect(expenseRequest['householdId'], householdId);
          expect(expenseRequest.containsKey('accountId'), interactive);
          expect(
            expenseRequest['accountId'],
            interactive ? expenseWallet : null,
          );
          expect(expenseRequest['merchant'], '小商店');
          expect(expenseRequest['merchantId'], 'merchant-id');
          expect(expenseRequest['merchantStructuredName'], '小商店');
          expect(
            expenseRequest.containsKey('merchantAutoResolutionBlocked'),
            marker == true,
          );
          if (marker == true) {
            expect(expenseRequest['merchantAutoResolutionBlocked'], true);
          }
          expect(expenseRequest['breakdown'], ['一品']);
          final incomeRequest =
              requests.singleWhere(
                    (row) => row['functionName'] == 'save-income',
                  )['requestBody']
                  as Map;
          expect(incomeRequest.containsKey('accountId'), interactive);
          expect(incomeRequest['currency'], 'USD');
          expect(incomeRequest['accountId'], interactive ? incomeWallet : null);
          expect(
            incomeRequest.containsKey('merchantAutoResolutionBlocked'),
            marker == true,
          );
          if (marker == true) {
            expect(incomeRequest['merchantAutoResolutionBlocked'], true);
          }
          expect(incomeRequest['isRecurring'], true);
          expect(incomeRequest['recurrence_rule'], {
            'frequency': 'monthly',
            'anchor_date': '2026-10-03',
            'interval': 1,
          });
          expect(
            incomeRequest['clientCreatedAt'],
            capturedAt.toIso8601String(),
          );
          expect(
            requests.every((row) => row['aiCaptureId'] == capture.id),
            isTrue,
          );
          expect(
            container.read(transactionsFeedRefreshSignalProvider),
            greaterThan(0),
          );
          expect(
            container.read(dashboardRefreshSignalProvider),
            greaterThan(0),
          );
          container.read(aiInputResumeControllerProvider).wake();
          await tester.runAsync(
            () => resumePendingAiInputs(mountedContext, mountedRef),
          );
          expect(
            await database.getRecentTransactions(
              userId: 'owner',
              householdId: householdId,
            ),
            hasLength(2),
          );
          (container.read(authProvider.notifier) as _Auth).changeUser();
          await tester.runAsync(
            () => resumePendingAiInputs(mountedContext, mountedRef),
          );
          expect(
            await database.getRecentTransactions(
              userId: 'other',
              householdId: null,
            ),
            isEmpty,
          );
          if (householdId != null) {
            await _finishSpaceRead(tester, container, householdId);
          }
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  for (final way in [
    'by hand',
    'by itself',
    'after a notification',
    'after a notification while something else asks',
  ]) {
    testWidgets('with AI off, an input AI has read is still saved without a '
        'question ($way)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final sent = <String>[];
      final answer = {
        'success': true,
        'data': {
          'interactiveVersion': 1,
          'requireCorrection': false,
          'preferredTimezone': 'Asia/Tokyo',
          'items': [_item('JPY', null)],
        },
      };
      requestHandler = (request) async {
        sent.add(request.url.path);
        return http.Response(
          request.url.path.endsWith('/analyze-expense')
              ? jsonEncode(answer)
              : '[]',
          200,
          request: request,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      };
      final root = Directory.systemTemp.createTempSync('moneko-ai-off-');
      final database = MonekoDatabase.inMemory();
      final repository = AiInputCaptureRepository(
        database,
        directory: () async => root,
      );
      Future<AiInputCapture> capture(String text) async =>
          (await tester.runAsync(
            () => repository.capture(
              userId: 'owner',
              body: {'userId': 'owner', 'text': text},
              target: {'accountType': 'personal'},
              preferredTimezone: 'Asia/Tokyo',
            ),
          ))!;
      var unread = await capture('昼ごはん');
      unread = await repository.checkpoint(unread, {
        'executionId': '${unread.id}:1:1',
      });
      final read = await repository.checkpoint(await capture('買い物５０円'), {
        'readyResponse': answer,
        'destinationKeys': [
          jsonEncode([null, false, null, null]),
        ],
        'completedDestinations': <String>[],
      });
      final consent = FakeAiConsent(false);
      final appLock = _AppLock();
      late final ProviderContainer container;
      container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          sharedPreferencesProvider.overrideWithValue(preferences),
          aiProcessingConsentRepositoryProvider.overrideWithValue(consent),
          appUserContactProvider.overrideWithValue(null),
          localDatabaseProvider.overrideWith((ref) async => database),
          aiInputCaptureRepositoryProvider.overrideWith(
            (ref) async => repository,
          ),
          // The account repeats its no while the entry is being saved.
          aiInputCancellationProvider.overrideWith(
            (ref) => _BeforeHandoff(ref, () async {
              await container
                  .read(aiProcessingConsentProvider.notifier)
                  .refresh();
              await Future<void>.delayed(Duration.zero);
            }),
          ),
          networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
          mobileOutboxDrainerProvider.overrideWith((ref) => _PausedDrainer()),
          appLockControllerProvider.overrideWith((ref) => appLock),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
        root.deleteSync(recursive: true);
      });
      late BuildContext mountedContext;
      late WidgetRef mountedRef;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Consumer(
              builder: (context, ref, _) {
                mountedContext = context;
                mountedRef = ref;
                return const Scaffold(body: SizedBox());
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await container.read(networkReachabilityProvider.future);
      final dialog = find.byType(AiProcessingConsentDialog);
      Future<void> refuseUnread({String? captureId}) async {
        late Future<void> opening;
        await tester.runAsync(() async {
          opening = resumePendingAiInputs(
            mountedContext,
            mountedRef,
            captureId: captureId,
            backgroundOnly: captureId == null,
          );
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(dialog, findsOneWidget);
        final notNow = find.text(
          AppLocalizations.of(mountedContext)!.aiConsentNotNow,
        );
        await tester.ensureVisible(notNow);
        await tester.tap(notNow);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.runAsync(() => opening);
      }

      if (way.startsWith('after a notification')) {
        // It was about the unread one. Nothing is asked over the app lock.
        final tapped = AiInputOpenRequest(
          userId: 'owner',
          captureId: unread.id,
          executionId: '${unread.id}:1:1',
        );
        container.read(aiInputOpenRequestProvider.notifier).state = tapped;
        appLock.isLocked = true;
        await tester.runAsync(
          () => resumePendingAiInputs(
            mountedContext,
            mountedRef,
            backgroundOnly: true,
          ).timeout(const Duration(seconds: 5), onTimeout: () {}),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(dialog, findsNothing);
        expect(container.read(aiInputOpenRequestProvider), tapped);
        appLock.isLocked = false;
        if (way.endsWith('asks')) {
          // The answer holds for both.
          unawaited(ensureAiProcessingConsent(mountedContext, mountedRef));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(dialog, findsOneWidget);
          late Future<void> opening;
          await tester.runAsync(() async {
            opening = resumePendingAiInputs(
              mountedContext,
              mountedRef,
              backgroundOnly: true,
            );
            await Future<void>.delayed(const Duration(milliseconds: 50));
          });
          expect(sent, isEmpty);
          tester
              .widget<PrimaryAdaptiveButton>(
                find.ancestor(
                  of: find.text(
                    AppLocalizations.of(mountedContext)!.aiConsentAllow,
                  ),
                  matching: find.byType(PrimaryAdaptiveButton),
                ),
              )
              .onPressed!();
          await tester.runAsync(() => opening);
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(dialog, findsNothing);
          expect(sent, contains('/functions/v1/analyze-expense'));
          expect((await repository.pending('owner')).single.id, read.id);
          expect(container.read(aiInputOpenRequestProvider), isNull);
          await tester.pump(const Duration(seconds: 8));
          await tester.pumpWidget(const SizedBox());
          return;
        }
        await refuseUnread();
        expect(container.read(aiInputOpenRequestProvider), isNull);
      }
      // A question would keep it waiting.
      await tester.runAsync(
        () => resumePendingAiInputs(
          mountedContext,
          mountedRef,
          captureId: way == 'by hand' ? read.id : null,
          backgroundOnly: way != 'by hand',
        ).timeout(const Duration(seconds: 5), onTimeout: () {}),
      );
      await tester.pump(const Duration(seconds: 2));

      expect(dialog, findsNothing);
      expect(consent.reads, greaterThan(1));
      final rows = await database.getRecentTransactions(
        userId: 'owner',
        householdId: null,
      );
      expect(rows.single.id, read.transactionId(0));
      expect((await repository.pending('owner')).map((item) => item.id), [
        unread.id,
      ], reason: 'what AI has not read waits');

      // Opened by hand, it asks. The receipt of the saved entry is gone by then.
      for (var second = 0; second < 12; second++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.byType(MerchantLogo), findsNothing);
      await refuseUnread(captureId: unread.id);
      expect(
        (await repository.pending('owner')).single.payload,
        unread.payload,
      );
      expect(sent, isNot(contains('/functions/v1/analyze-expense')));
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final erased in [false, true]) {
    testWidgets(
      'the receipt copy of a capture stays only with its transactions '
      '(account erased before they are stored: $erased)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final root = Directory.systemTemp.createTempSync('moneko-ai-receipt-');
        final previousPaths = PathProviderPlatform.instance;
        PathProviderPlatform.instance = _Paths(root.path);
        addTearDown(() => PathProviderPlatform.instance = previousPaths);
        requestHandler = (_) async => http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
        final database = MonekoDatabase.fromExistingDatabaseForTesting(
          sqlite.sqlite3.open('${root.path}/capture.sqlite'),
        );
        final repository = AiInputCaptureRepository(
          database,
          directory: () async =>
              Directory('${root.path}/support/pending_ai_inputs'),
        );
        final copies = Directory('${root.path}/documents/pending_ai_inputs');
        final capture = (await tester.runAsync(
          () => repository.capture(
            userId: 'owner',
            body: {
              'userId': 'owner',
              'image': {
                'data': base64Encode([1, 2, 3]),
                'contentType': 'image/jpeg',
              },
            },
            target: {'accountType': 'personal'},
            preferredTimezone: 'Asia/Tokyo',
            isOnboarding: true,
          ),
        ))!;
        await repository.checkpoint(capture, {
          'readyResponse': {
            'success': true,
            'data': {
              'interactiveVersion': 1,
              'requireCorrection': false,
              'preferredTimezone': 'Asia/Tokyo',
              'items': [_item('JPY', 'jpy-wallet')],
            },
          },
          'destinationKeys': [
            jsonEncode([null, false, 'jpy-wallet', 'JPY']),
          ],
          'completedDestinations': <String>[],
        });
        var copied = 0;
        final container = ProviderContainer(
          overrides: [
            authProvider.overrideWith(_Auth.new),
            sharedPreferencesProvider.overrideWithValue(preferences),
            aiProcessingConsentRepositoryProvider.overrideWithValue(
              FakeAiConsent(true),
            ),
            appUserContactProvider.overrideWithValue(null),
            localDatabaseProvider.overrideWith((ref) async => database),
            aiInputCaptureRepositoryProvider.overrideWith(
              (ref) async => repository,
            ),
            aiInputCancellationProvider.overrideWith(
              (ref) => _BeforeHandoff(ref, () async {
                if (!copies.existsSync()) return;
                copied = copies.listSync().length;
                if (erased) {
                  await database.clearAllLocalData(eraseParkedForUser: 'owner');
                }
              }),
            ),
            networkReachabilityProvider.overrideWith(
              (ref) => Stream.value(true),
            ),
            mobileOutboxDrainerProvider.overrideWith((ref) => _PausedDrainer()),
            appLockControllerProvider.overrideWith(
              (ref) => AppLockController(
                userId: 'owner',
                repository: AppLockRepository(store: _Store()),
                hasher: AppLockPasscodeHasher(),
                biometricService: _Biometrics(),
                isEnabledFlagSet: false,
                setEnabledFlag: (_) async {},
              ),
            ),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
          root.deleteSync(recursive: true);
        });
        late BuildContext mountedContext;
        late WidgetRef mountedRef;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Consumer(
                builder: (context, ref, _) {
                  mountedContext = context;
                  mountedRef = ref;
                  return const Scaffold(body: SizedBox());
                },
              ),
            ),
          ),
        );
        await tester.pump();
        await container.read(networkReachabilityProvider.future);
        await tester.runAsync(
          () => resumePendingAiInputs(mountedContext, mountedRef),
        );
        await tester.pump(const Duration(seconds: 2));

        expect(copied, 1);
        final transactions = (await database.getOutboxMutations()).where(
          (row) => row.entityType == 'transaction',
        );
        expect(transactions, hasLength(erased ? 0 : 1));
        expect(copies.listSync(), hasLength(erased ? 0 : 1));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final otherSpace in [false, true]) {
    testWidgets('a capture with a Pocket adds only its eligible expenses '
        '(destination in another Space: $otherSpace)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final root = Directory.systemTemp.createTempSync('moneko-ai-pocket-');
      // Reads other than the save (households, Pockets) answer empty.
      requestHandler = (_) async => http.Response(
        '[]',
        200,
        headers: {'content-type': 'application/json'},
      );
      final database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite.sqlite3.open('${root.path}/capture.sqlite'),
      );
      final repository = AiInputCaptureRepository(
        database,
        directory: () async => root,
      );
      final householdId = otherSpace ? 'shared-space' : null;
      var capture = (await tester.runAsync(
        () => repository.capture(
          userId: 'owner',
          body: {'userId': 'owner', 'text': '買い物５０円、給料２０ドル'},
          target: const AiInputTarget(
            accountType: ActiveWalletType.personal,
            householdId: null,
            isPortfolio: false,
            accountId: null,
            accountCurrency: null,
            isSpaceLocked: true,
            pocket: AiInputPocket(id: 'lineage-g', name: 'Groceries'),
          ).toCaptureJson(),
          preferredTimezone: 'Asia/Tokyo',
          capturedAt: DateTime.utc(2026, 10, 2, 23, 30),
          isOnboarding: true,
        ),
      ))!;
      final items = [
        _item('JPY', 'jpy-wallet'),
        _item('USD', 'usd-wallet', income: true),
      ];
      for (final item in items) {
        (item['destination'] as Map)['householdId'] = householdId;
      }
      capture = await repository.checkpoint(capture, {
        'readyResponse': {
          'success': true,
          'data': {
            'interactiveVersion': 1,
            'requireCorrection': false,
            'preferredTimezone': 'Asia/Tokyo',
            'items': items,
          },
        },
        'destinationKeys': items
            .map(
              (item) => jsonEncode([
                householdId,
                false,
                (item['destination'] as Map)['accountId'],
                (item['destination'] as Map)['accountCurrency'],
              ]),
            )
            .toSet()
            .toList(),
        'completedDestinations': <String>[],
      });
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          sharedPreferencesProvider.overrideWithValue(preferences),
          aiProcessingConsentRepositoryProvider.overrideWithValue(
            FakeAiConsent(true),
          ),
          appUserContactProvider.overrideWithValue(null),
          localDatabaseProvider.overrideWith((ref) async => database),
          aiInputCaptureRepositoryProvider.overrideWith(
            (ref) async => repository,
          ),
          networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
          mobileOutboxDrainerProvider.overrideWith((ref) => _PausedDrainer()),
          appLockControllerProvider.overrideWith(
            (ref) => AppLockController(
              userId: 'owner',
              repository: AppLockRepository(store: _Store()),
              hasher: AppLockPasscodeHasher(),
              biometricService: _Biometrics(),
              isEnabledFlagSet: false,
              setEnabledFlag: (_) async {},
            ),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
        root.deleteSync(recursive: true);
      });
      late BuildContext mountedContext;
      late WidgetRef mountedRef;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Consumer(
              builder: (context, ref, _) {
                mountedContext = context;
                mountedRef = ref;
                return const Scaffold(body: SizedBox());
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await container.read(networkReachabilityProvider.future);
      await tester.runAsync(
        () => resumePendingAiInputs(mountedContext, mountedRef),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);

      final mutations = (await database.getOutboxMutations())
          .where((row) => row.entityType == 'transaction')
          .toList();
      expect(mutations, hasLength(2));
      Map requestFor(String function) {
        final row = mutations
            .map((row) => jsonDecode(row.payloadJson) as Map)
            .singleWhere((row) => row['functionName'] == function);
        return row['requestBody'] as Map;
      }

      final expenseRequest = requestFor('save-expense');
      final incomeRequest = requestFor('save-income');
      expect(expenseRequest['pocketId'], otherSpace ? null : 'lineage-g');
      expect(incomeRequest.containsKey('pocketId'), isFalse);
      final pending = pendingPocketAssignmentsFromOutbox(
        mutations,
        userId: 'owner',
      );
      expect(pending.map((item) => item.pocketId), [
        if (!otherSpace) 'lineage-g',
      ]);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'a capture keeps its selection context and sends the destination policy',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final root = Directory.systemTemp.createTempSync('moneko-ai-policy-');
      final database = MonekoDatabase.inMemory();
      final repository = AiInputCaptureRepository(
        database,
        directory: () async => root,
      );
      var requests = 0;
      requestHandler = (_) async {
        requests++;
        return http.Response('{}', 500);
      };
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_Auth.new),
          sharedPreferencesProvider.overrideWithValue(preferences),
          aiProcessingConsentRepositoryProvider.overrideWithValue(
            FakeAiConsent(true),
          ),
          appUserContactProvider.overrideWithValue(null),
          householdScopeProvider.overrideWithValue(
            const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: {},
            ),
          ),
          userHouseholdsProvider('owner').overrideWith(
            (ref) => UserHouseholdsNotifier(
              ref.read(householdRepositoryProvider),
              'owner',
              ref,
              initialHouseholds: [],
            ),
          ),
          walletsByHouseholdIdProvider(null).overrideWith((ref) async => []),
          localDatabaseProvider.overrideWith((ref) async => database),
          aiInputCaptureRepositoryProvider.overrideWith(
            (ref) async => repository,
          ),
          networkReachabilityProvider.overrideWith(
            (ref) => Stream.value(false),
          ),
          mobileOutboxDrainerProvider.overrideWith((ref) => _PausedDrainer()),
          appLockControllerProvider.overrideWith(
            (ref) => AppLockController(
              userId: 'owner',
              repository: AppLockRepository(store: _Store()),
              hasher: AppLockPasscodeHasher(),
              biometricService: _Biometrics(),
              isEnabledFlagSet: false,
              setEnabledFlag: (_) async {},
            ),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
        root.deleteSync(recursive: true);
      });
      late BuildContext mountedContext;
      late WidgetRef mountedRef;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Consumer(
              builder: (context, ref, _) {
                mountedContext = context;
                mountedRef = ref;
                ref.watch(networkReachabilityProvider);
                return const Scaffold(body: SizedBox());
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(
        () => handleAiAudioBytes(
          mountedContext,
          mountedRef,
          audioBytes: Uint8List.fromList(List.filled(64, 1)),
          pocketContext: const AiInputPocketContext(
            pocket: AiInputPocket(
              id: 'lineage-g',
              name: 'Groceries',
              isFixed: true,
            ),
            accountType: ActiveWalletType.personal,
            householdId: null,
          ),
        ),
      );
      await tester.pump();
      final capture = (await repository.pending('owner')).single;
      final target = AiInputTarget.fromCaptureJson(
        Map<String, dynamic>.from(capture.payload['target'] as Map),
      );
      expect(target.isSpaceLocked, isTrue);
      expect(target.pocket?.id, 'lineage-g');
      expect(target.isWalletExplicit, isFalse);
      final body = await tester.runAsync(() => repository.requestBody(capture));
      expect(body!['destinationPolicy'], {
        'version': 1,
        'spaceLocked': true,
        'walletLocked': false,
        'pocketLocked': true,
      });
      expect(requests, 0, reason: 'offline: queued, nothing sent yet');
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpWidget(const SizedBox());
    },
  );
}
