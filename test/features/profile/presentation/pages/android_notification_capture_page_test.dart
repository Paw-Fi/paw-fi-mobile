import 'dart:async';
import 'dart:convert';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_test/flutter_test.dart' as tests;
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/services/notification_capture_service.dart';
import 'package:moneko/core/ui/notifications/issue_report.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_provider.dart';
import 'package:moneko/features/profile/presentation/pages/android_notification_capture_page.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/fake_ai_consent.dart';

const _actor = '11111111-1111-4111-8111-111111111111';
const _otherActor = '22222222-2222-4222-8222-222222222222';
const _captureChannel = MethodChannel('moneko/notification_capture');
const _permissionChannel =
    MethodChannel('flutter.baseflow.com/permissions/methods');

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: _actor, email: 'capture@example.test');
}

class _PlusSubscription extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => Subscription(
        id: 'plus',
        userId: _actor,
        plan: 'lifetime',
        status: 'active',
        createdAt: DateTime(2026),
      );
}

WalletEntity _wallet(String id, String name,
        {String currency = 'EUR', bool isDefault = false}) =>
    WalletEntity(
      id: id,
      userId: _actor,
      householdId: null,
      name: name,
      icon: 'wallet',
      color: '#000000',
      currency: currency,
      openingBalanceCents: 0,
      goalAmountCents: null,
      isDefault: isDefault,
      isSystem: false,
      isArchived: false,
      currentBalanceCents: 0,
    );

class _HouseholdRepository extends Mock implements HouseholdRepository {}

Map<String, dynamic> _session(String actor) => {
      'access_token': 'header.${base64Url.encode(utf8.encode(jsonEncode({
                'sub': actor,
                'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
              }))).replaceAll('=', '')}.signature',
      'refresh_token': 'refresh-$actor',
      'token_type': 'bearer',
      'expires_in': 3600,
      'user': {
        'id': actor,
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-10-01T00:00:00Z',
      },
    };

class _CaptureFixture {
  bool access = false;
  bool nativeEnabled = false;
  bool failSettingsLaunch = false;
  bool hasAuthStorage = true;
  bool knowsAccount = true;
  Map<String, Object?> destination = {
    'scopeId': 'personal',
    'scopeName': 'Personal',
  };
  List<WalletEntity> wallets = [];
  bool failWallets = false;
  int saveStatus = 200;
  String saveBody = '{"contactId":"contact"}';
  int settingsLaunches = 0;
  int accessChecks = 0;
  int contactReads = 0;
  final nativeEnableWrites = <Map<Object?, Object?>>[];
  final nativeCalls = <String>[];
  final saves = <http.Request>[];
  final unexpectedRequests = <Uri>[];
  Completer<void>? saveRelease;
  Completer<void>? accessCheckRelease;
  Completer<void>? enableWriteRelease;
  final ai = FakeAiConsent(true);

  Future<Object?> native(MethodCall call) async {
    nativeCalls.add(call.method);
    switch (call.method) {
      case 'getConfig':
        return {
          'enabled': nativeEnabled,
          ...destination,
          'hasAuthStorage': hasAuthStorage,
          'hasCredentials': hasAuthStorage && knowsAccount,
          'isReady': hasAuthStorage && knowsAccount,
          if (!hasAuthStorage)
            'authStorageFailure': {
              'stage': 'encrypted_preferences',
              'exceptionTypes': [
                'java.security.GeneralSecurityException',
                'javax.crypto.AEADBadTagException',
              ],
              'keyStoreErrorCode': -49,
            },
          'hasNotificationAccess': access,
          'enabledPackages': ['test.bank'],
          'recentApps': [
            {
              'packageName': 'test.bank',
              'appLabel': 'Test Bank',
              'enabled': true
            },
          ],
        };
      case 'checkNotificationAccess':
        accessChecks++;
        final observedAccess = access;
        await accessCheckRelease?.future;
        return observedAccess;
      case 'getRecentApps':
        return [
          {
            'packageName': 'test.bank',
            'appLabel': 'Test Bank',
            'enabled': true
          },
        ];
      case 'setConfig':
        final args = Map<Object?, Object?>.from(call.arguments as Map);
        if (args['enabled'] is bool) {
          nativeEnabled = args['enabled'] as bool;
          if (nativeEnabled) nativeEnableWrites.add(args);
          if (nativeEnabled) await enableWriteRelease?.future;
        }
        return null;
      case 'openNotificationSettings':
        settingsLaunches++;
        if (failSettingsLaunch) {
          throw PlatformException(code: 'settings_unavailable');
        }
        return null;
      case 'syncAuthContext':
        knowsAccount = true;
        return null;
      case 'clearAuthContext':
        return null;
      case 'syncPendingCaptures':
      case 'getPendingCaptureStatus':
        return <String, Object?>{};
      default:
        throw MissingPluginException(
            'Unexpected capture method ${call.method}');
    }
  }

  Future<http.Response> request(http.Request request) async {
    const headers = {'content-type': 'application/json'};
    if (request.url.path == '/rest/v1/user_contacts') {
      contactReads++;
      return http.Response(
        jsonEncode([
          {'id': 'contact', 'wallet_capture_enabled': false}
        ]),
        200,
        headers: headers,
        request: request,
      );
    }
    if (request.url.path == '/functions/v1/update-wallet-capture-setting') {
      saves.add(request);
      await saveRelease?.future;
      return http.Response(saveBody, saveStatus,
          headers: headers, request: request);
    }
    unexpectedRequests.add(request.url);
    return http.Response('{}', 500, headers: headers, request: request);
  }

  Future<void> mount(WidgetTester tester, {bool plusRoute = false}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const AndroidNotificationCapturePage(),
      ),
      GoRoute(
        path: '/plus-locked',
        builder: (context, state) =>
            Text('Plus sheet: ${state.uri.queryParameters['feature']}'),
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        subscriptionNotifierProvider.overrideWith(_PlusSubscription.new),
        aiProcessingConsentRepositoryProvider.overrideWithValue(ai),
        for (final actor in [_actor, _otherActor])
          userHouseholdsProvider(actor).overrideWith((ref) =>
              UserHouseholdsNotifier(_HouseholdRepository(), actor, ref,
                  initialHouseholds: [])),
        // The list behind the currency filter, with only EUR selected.
        walletsByHouseholdIdProvider.overrideWith((ref, _) async =>
            wallets.where((wallet) => wallet.currency == 'EUR').toList()),
        shortcutDestinationWalletsByHouseholdIdProvider.overrideWith(
            (ref, _) async =>
                failWallets ? throw Exception('offline') : wallets),
      ],
      child: plusRoute
          ? MaterialApp.router(
              locale: const Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              routerConfig: router,
            )
          : const MaterialApp(
              locale: Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: AndroidNotificationCapturePage(),
            ),
    ));
    await tester.pumpAndSettle();
    expect(contactReads, 1,
        reason: 'The real page must finish its remote read.');
    expect(nativeCalls, contains('setConfig'));
    expect(tester.widget<AdaptiveSwitch>(captureSwitch).value, isFalse);
    expect(saves, isEmpty);
    expect(tester.takeException(), isNull);
  }

  Finder get captureSwitch => find.byType(AdaptiveSwitch).first;

  // FunctionsClient encodes/decodes JSON on a real isolate; fake-clock pumps
  // alone can settle before the HTTP request has even been dispatched.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
    }
  }

  Future<void> tapEnable(WidgetTester tester) async {
    await tester.ensureVisible(captureSwitch);
    await tester.pumpAndSettle();
    await tester.tap(captureSwitch);
    await settle(tester);
  }

  Future<void> answerAi(WidgetTester tester, String answer) async {
    final button = find.descendant(
        of: find.byType(AiProcessingConsentDialog),
        matching: find.text(answer));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await settle(tester);
  }

  Future<void> leave(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
  }

  Future<void> resume(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
  }

  void expectDisabled(WidgetTester tester) {
    expect(saves, isEmpty);
    expect(nativeEnableWrites, isEmpty);
    expect(nativeEnabled, isFalse);
    expect(tester.widget<AdaptiveSwitch>(captureSwitch).value, isFalse);
  }

  void expectEnabledOnce(WidgetTester tester) {
    expect(saves, hasLength(1),
        reason: 'Granting access must complete the original enable intent. '
            'Native calls: $nativeCalls; unexpected HTTP: $unexpectedRequests');
    expect(jsonDecode(saves.single.body), {'enabled': true});
    expect(saves.single.method.toUpperCase(), 'POST');
    expect(saves.single.headers['Authorization'],
        'Bearer ${Supabase.instance.client.auth.currentSession!.accessToken}');
    expect(nativeEnableWrites, hasLength(1));
    expect(nativeEnabled, isTrue);
    expect(tester.widget<AdaptiveSwitch>(captureSwitch).value, isTrue);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _CaptureFixture fixture;

  void testWidgets(String name, WidgetTesterCallback body) {
    tests.testWidgets(name, (tester) async {
      try {
        await body(tester);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    dotenv.testLoad(
        fileInput: 'SUPABASE_URL=https://capture.test\n'
            'SUPABASE_ANON_KEY=test-anon');
    fixture = _CaptureFixture();
    messenger.setMockMethodCallHandler(_captureChannel, fixture.native);
    messenger.setMockMethodCallHandler(_permissionChannel, (call) async {
      if (call.method == 'checkPermissionStatus') return 1;
      throw MissingPluginException(
          'Unexpected permission method ${call.method}');
    });
    await Supabase.initialize(
      url: 'https://capture.test',
      anonKey: 'test-anon',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient(fixture.request),
    );
    await Supabase.instance.client.auth
        .recoverSession(jsonEncode(_session(_actor)));
    NotificationCaptureService.instance.initializeSessionBridge(
        authReady: () async => Supabase.instance.client.auth);
  });

  tearDown(() async {
    fixture.saveRelease?.complete();
    expect(fixture.unexpectedRequests, isEmpty);
    await Supabase.instance.dispose();
    messenger.setMockMethodCallHandler(_captureChannel, null);
    messenger.setMockMethodCallHandler(_permissionChannel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('already granted access enables capture with one save',
      (tester) async {
    fixture.access = true;
    await fixture.mount(tester);
    await fixture.tapEnable(tester);
    expect(fixture.settingsLaunches, 0);
    fixture.expectEnabledOnce(tester);
  });

  testWidgets('turning capture on explains AI first and needs a yes',
      (tester) async {
    fixture
      ..access = true
      ..ai.decide(null);
    await fixture.mount(tester);
    await fixture.tapEnable(tester);
    expect(find.byType(AiProcessingConsentDialog), findsOneWidget);
    fixture.expectDisabled(tester);

    await fixture.answerAi(tester, 'Not now');
    fixture.expectDisabled(tester);
    expect(fixture.ai.saves, isEmpty);

    await fixture.tapEnable(tester);
    await fixture.answerAi(tester, 'Allow AI processing');
    expect(fixture.ai.saves, [true]);
    fixture.expectEnabledOnce(tester);
  });

  testWidgets('capture that is on says when AI is off, and lets it be allowed',
      (tester) async {
    final notice = find.text('Moneko reads notifications with AI. Nothing is '
        'added while AI processing is off.');
    fixture.access = true;
    await fixture.mount(tester);
    await fixture.tapEnable(tester);
    expect(notice, findsNothing);

    // Turned off in Settings or on another device.
    fixture.ai.decide(false);
    await ProviderScope.containerOf(
      tester.element(find.byType(AndroidNotificationCapturePage)),
    ).read(aiProcessingConsentProvider.notifier).refresh();
    await fixture.settle(tester);
    expect(notice, findsOneWidget);

    final allow = find.text('Allow AI processing');
    await tester.ensureVisible(allow);
    await tester.tap(allow);
    await fixture.settle(tester);
    await fixture.answerAi(tester, 'Allow AI processing');
    expect(fixture.ai.saves, [true]);
    expect(notice, findsNothing);
    // Capture itself was on all the time.
    fixture.expectEnabledOnce(tester);
  });

  testWidgets(
      'grant on return completes Enable Auto Capture without a second tap',
      (tester) async {
    await fixture.mount(tester);
    await fixture.tapEnable(tester);
    expect(fixture.settingsLaunches, 1);
    fixture.expectDisabled(tester);
    await fixture.leave(tester);
    fixture.access = true;
    await fixture.resume(tester);
    expect(fixture.accessChecks, greaterThan(1));
    fixture.expectEnabledOnce(tester);
  });

  testWidgets(
      'denied return consumes intent and unrelated resume cannot enable',
      (tester) async {
    await fixture.mount(tester);
    await fixture.tapEnable(tester);
    expect(fixture.settingsLaunches, 1);
    await fixture.leave(tester);
    await fixture.resume(tester);
    fixture.expectDisabled(tester);
    await fixture.leave(tester);
    fixture.access = true;
    await fixture.resume(tester);
    fixture.expectDisabled(tester);
    // A fresh explicit action must still work after the denied attempt.
    await fixture.tapEnable(tester);
    fixture.expectEnabledOnce(tester);
  });

  testWidgets(
      'repeated resume while enable save is pending sends only one save',
      (tester) async {
    fixture.saveRelease = Completer<void>();
    await fixture.mount(tester);
    await fixture.tapEnable(tester);
    expect(fixture.settingsLaunches, 1);
    await fixture.leave(tester);
    fixture.access = true;
    await fixture.resume(tester);
    await fixture.leave(tester);
    await fixture.resume(tester);
    fixture.saveRelease!.complete();
    fixture.saveRelease = null;
    await fixture.settle(tester);
    await fixture.leave(tester);
    await fixture.resume(tester);
    fixture.expectEnabledOnce(tester);
  });

  testWidgets('standalone Grant Access does not create an enable intent',
      (tester) async {
    await fixture.mount(tester);
    final grant = find.widgetWithText(ElevatedButton, 'Grant Access');
    await tester.ensureVisible(grant);
    await tester.pumpAndSettle();
    await tester.tap(grant);
    await tester.pumpAndSettle();
    expect(fixture.settingsLaunches, 1);
    await fixture.leave(tester);
    fixture.access = true;
    await fixture.resume(tester);
    fixture.expectDisabled(tester);
  });

  testWidgets('the phone knows the account before its settings are written',
      (tester) async {
    // The settings are kept per account: written earlier they would be nobody's.
    fixture.knowsAccount = false;
    await fixture.mount(tester);
    final calls = fixture.nativeCalls;
    expect(calls, contains('syncAuthContext'));
    expect(calls.indexOf('setConfig'),
        greaterThan(calls.indexOf('syncAuthContext')));
    // What was read for nobody is read again.
    expect(
        calls.sublist(calls.indexOf('syncAuthContext')), contains('getConfig'));
  });

  testWidgets('a chosen wallet that is gone shows No wallet and stays chosen',
      (tester) async {
    fixture
      ..access = true
      ..wallets = [_wallet('primary', 'Everyday', isDefault: true)]
      ..destination = {
        ...fixture.destination,
        'accountId': 'archived',
        'accountName': 'Holiday',
      };
    await fixture.mount(tester);
    expect(find.text('No wallet'), findsOneWidget);
    expect(find.textContaining('Everyday'), findsNothing);

    // Turning capture on must not choose the primary wallet either, nor clear
    // the choice, which would save to it.
    await fixture.tapEnable(tester);
    fixture.expectEnabledOnce(tester);
    expect(fixture.nativeEnableWrites.single, isNot(contains('accountId')));
    expect(find.text('No wallet'), findsOneWidget);
  });

  testWidgets('a chosen wallet that exists and the primary one are named',
      (tester) async {
    fixture
      ..wallets = [
        _wallet('primary', 'Everyday', isDefault: true),
        _wallet('holiday', 'Holiday', currency: 'USD'),
      ]
      ..destination = {...fixture.destination, 'accountId': 'holiday'};
    await fixture.mount(tester);
    expect(find.text('Holiday (USD)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());

    fixture
      ..contactReads = 0
      ..destination = {'scopeId': 'personal', 'scopeName': 'Personal'};
    await fixture.mount(tester);
    expect(find.text('Everyday (EUR)'), findsOneWidget);
  });

  testWidgets(
      'the chosen wallet stays named when its list cannot be read again',
      (tester) async {
    fixture
      ..wallets = [_wallet('primary', 'Everyday', isDefault: true)]
      ..destination = {...fixture.destination, 'accountId': 'primary'};
    await fixture.mount(tester);

    fixture.failWallets = true;
    ProviderScope.containerOf(
      tester.element(find.byType(AndroidNotificationCapturePage)),
    ).invalidate(shortcutDestinationWalletsByHouseholdIdProvider(null));
    await tester.pumpAndSettle();
    expect(find.text('Everyday (EUR)'), findsOneWidget);
  });

  testWidgets('a Space the user left shows Personal and No wallet',
      (tester) async {
    fixture
      ..wallets = [_wallet('primary', 'Everyday', isDefault: true)]
      ..destination = {
        'scopeId': '33333333-3333-4333-8333-333333333333',
        'scopeName': 'Family',
        'accountId': 'space-wallet',
      };
    await fixture.mount(tester);
    expect(find.text('Personal'), findsOneWidget);
    expect(find.text('Family'), findsNothing);
    expect(find.text('No wallet'), findsOneWidget);
  });

  testWidgets('leaving during native enable still finishes the remote save',
      (tester) async {
    await fixture.mount(tester);
    await fixture.tapEnable(tester);
    await fixture.leave(tester);
    fixture.enableWriteRelease = Completer<void>();
    fixture.access = true;
    await fixture.resume(tester);
    expect(fixture.nativeEnableWrites, hasLength(1));
    expect(fixture.saves, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.enableWriteRelease!.complete();
    fixture.enableWriteRelease = null;
    await fixture.settle(tester);
    expect(fixture.saves, hasLength(1));
    expect(fixture.nativeEnabled, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'leaving during remote enable does not roll back a successful save',
      (tester) async {
    fixture.saveRelease = Completer<void>();
    await fixture.mount(tester);
    await fixture.tapEnable(tester);
    await fixture.leave(tester);
    fixture.access = true;
    await fixture.resume(tester);
    expect(fixture.saves, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.saveRelease!.complete();
    fixture.saveRelease = null;
    await fixture.settle(tester);
    expect(fixture.nativeEnabled, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rejected automatic enable restores the disabled setting',
      (tester) async {
    fixture.saveStatus = 403;
    await fixture.mount(tester);
    await fixture.tapEnable(tester);
    await fixture.leave(tester);
    fixture.access = true;
    await fixture.resume(tester);
    expect(fixture.saves, hasLength(1));
    expect(fixture.nativeEnabled, isFalse);
    expect(tester.widget<AdaptiveSwitch>(fixture.captureSwitch).value, isFalse);
    await fixture.leave(tester);
    await fixture.resume(tester);
    expect(fixture.saves, hasLength(1));
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });

  testWidgets('a server Plus denial opens the Plus sheet and keeps capture off',
      (tester) async {
    // The device still believes the user has Plus; the server does not.
    fixture.access = true;
    fixture.saveStatus = 403;
    fixture.saveBody = jsonEncode({
      'success': false,
      'error': 'wallet capture requires Moneko Plus.',
      'code': 'SUBSCRIPTION_REQUIRED',
    });
    await fixture.mount(tester, plusRoute: true);
    await fixture.tapEnable(tester);
    expect(fixture.saves, hasLength(1));
    expect(fixture.nativeEnabled, isFalse);
    expect(find.text('Plus sheet: messagingAppCapture'), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('started enable retains its original actor after page dismissal',
      (tester) async {
    await fixture.mount(tester);
    await fixture.tapEnable(tester);
    await fixture.leave(tester);
    fixture.enableWriteRelease = Completer<void>();
    fixture.access = true;
    final originalToken =
        Supabase.instance.client.auth.currentSession!.accessToken;
    await fixture.resume(tester);
    expect(fixture.nativeEnableWrites, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => Supabase.instance.client.auth
        .recoverSession(jsonEncode(_session(_otherActor))));
    fixture.enableWriteRelease!.complete();
    fixture.enableWriteRelease = null;
    await fixture.settle(tester);
    expect(fixture.saves, hasLength(1));
    expect(
        fixture.saves.single.headers['Authorization'], 'Bearer $originalToken');
    expect(tester.takeException(), isNull);
  });

  for (final granted in [true, false]) {
    testWidgets('settings return queues behind an earlier recheck: $granted',
        (tester) async {
      await fixture.mount(tester);
      // An ordinary resume's access read is delayed before the user starts setup.
      fixture.accessCheckRelease = Completer<void>();
      await fixture.leave(tester);
      await fixture.resume(tester);
      await fixture.tapEnable(tester);
      await fixture.leave(tester);
      fixture.access = granted;
      await fixture.resume(tester);
      fixture.accessCheckRelease!.complete();
      fixture.accessCheckRelease = null;
      await fixture.settle(tester);
      if (granted) {
        fixture.expectEnabledOnce(tester);
      } else {
        fixture.expectDisabled(tester);
        await fixture.leave(tester);
        fixture.access = true;
        await fixture.resume(tester);
        fixture.expectDisabled(tester);
      }
    });
  }

  testWidgets('new actor enable survives the previous actor delayed recheck',
      (tester) async {
    await fixture.mount(tester);
    fixture.accessCheckRelease = Completer<void>();
    await fixture.leave(tester);
    await fixture.resume(tester);
    final container = ProviderScope.containerOf(
        tester.element(find.byType(AndroidNotificationCapturePage)));
    await tester.runAsync(() => Supabase.instance.client.auth
        .recoverSession(jsonEncode(_session(_otherActor))));
    container.read(authProvider.notifier).state =
        const AppUser(uid: _otherActor, email: 'other@example.test');
    await tester.pumpAndSettle();
    await fixture.tapEnable(tester);
    await fixture.leave(tester);
    fixture.access = true;
    await fixture.resume(tester);
    fixture.accessCheckRelease!.complete();
    fixture.accessCheckRelease = null;
    await fixture.settle(tester);
    fixture.expectEnabledOnce(tester);
  });

  testWidgets('disposed page cannot finish a stale enable intent',
      (tester) async {
    await fixture.mount(tester);
    await fixture.tapEnable(tester);
    expect(fixture.settingsLaunches, 1);
    await fixture.leave(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.access = true;
    await fixture.resume(tester);
    expect(fixture.saves, isEmpty);
    expect(fixture.nativeEnableWrites, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('account switch cancels the previous actor enable intent',
      (tester) async {
    await fixture.mount(tester);
    await fixture.tapEnable(tester);
    expect(fixture.settingsLaunches, 1);
    await fixture.leave(tester);
    final container = ProviderScope.containerOf(
        tester.element(find.byType(AndroidNotificationCapturePage)));
    await tester.runAsync(() => Supabase.instance.client.auth
        .recoverSession(jsonEncode(_session(_otherActor))));
    container.read(authProvider.notifier).state =
        const AppUser(uid: _otherActor, email: 'other@example.test');
    await tester.pumpAndSettle();
    fixture.access = true;
    await fixture.resume(tester);
    fixture.expectDisabled(tester);
  });

  testWidgets('settings launch failure cancels intent before a later resume',
      (tester) async {
    fixture.failSettingsLaunch = true;
    await fixture.mount(tester);
    await fixture.tapEnable(tester);
    expect(fixture.settingsLaunches, 1);
    fixture.expectDisabled(tester);
    await fixture.leave(tester);
    fixture.access = true;
    await fixture.resume(tester);
    fixture.expectDisabled(tester);
    // Drain the error toast animation before widget-test teardown.
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });

  testWidgets(
      'unavailable secure storage explains what to do and keeps Report issue',
      (tester) async {
    fixture.hasAuthStorage = false;
    fixture.access = true;
    await fixture.mount(tester);
    await fixture.tapEnable(tester);
    expect(
      find.text("Secure storage on this device couldn't be opened. Restart "
          'Moneko and try again. If it keeps happening, contact support.'),
      findsOneWidget,
    );
    expect(find.text('Report issue'), findsOneWidget);
    final report = tester
        .widget<ValueListenableBuilder<IssueReportState>>(
            find.byType(ValueListenableBuilder<IssueReportState>))
        .valueListenable as IssueReport;
    expect(report.snapshot['context'], {
      'feature': 'android_notification_capture',
      'operation': 'open_secure_storage',
      'code': 'encrypted_preferences',
      'errorCode': 'java.security.GeneralSecurityException>'
          'javax.crypto.AEADBadTagException',
      'keyStoreErrorCode': -49,
    });
    expect(fixture.settingsLaunches, 0);
    fixture.expectDisabled(tester);
    // Drain the error toast animation before widget-test teardown.
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });
}
