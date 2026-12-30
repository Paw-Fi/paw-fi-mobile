import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/network/network_request_evidence.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/app_lock/data/app_lock_repository.dart';
import 'package:moneko/features/app_lock/domain/app_lock_passcode_hasher.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_cancellation_provider.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/providers/expense_activity_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/home/presentation/widgets/expense_activity_pill.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/fake_ai_consent.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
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

class _ReadyResponseNotKept implements Exception {}

/// Cannot keep an analysis result, and its discard check cannot read the
/// local database either (closed on sign-out).
class _UnreadableCancellationRepository extends AiInputCaptureRepository {
  _UnreadableCancellationRepository(super.database, {required super.directory});

  var checks = 0;

  @override
  Future<AiInputCapture> checkpoint(
    AiInputCapture capture,
    Map<String, dynamic> changes,
  ) async {
    if (changes.containsKey('readyResponse')) throw _ReadyResponseNotKept();
    return super.checkpoint(capture, changes);
  }

  @override
  Future<bool> isCancelled(AiInputCapture capture) async {
    checks++;
    throw StateError('The local database was closed');
  }
}

class _PausedDrainer extends MobileOutboxDrainer {
  _PausedDrainer()
    : super(() async => throw StateError('network disabled in fixture'));
  @override
  Future<int> drain({int maxMutations = 20}) async => 0;
}

http.Response _analysis() => http.Response(
  jsonEncode({
    'success': true,
    'data': {
      'interactiveVersion': 1,
      'requireCorrection': false,
      'items': [
        {
          'type': 'expense',
          'amount': 50,
          'category': 'food',
          'currency': 'JPY',
          'date': '2026-10-03',
          'description': '小商店で買い物',
          'merchant': '小商店',
          'transactionTime': '18:30:00',
          'destination': {
            'householdId': null,
            'isPortfolio': false,
            'accountId': null,
            'accountCurrency': null,
            'spaceLabel': 'Personal',
          },
        },
      ],
    },
  }),
  200,
  headers: {'content-type': 'application/json'},
);

/// Support tickets: "the app keeps saying offline though Wi-Fi works"; held AI
/// inputs were saved days later and users re-entered them. Offline needs real
/// request evidence, and an input whose request cannot connect waits for an
/// automatic retry that saves it exactly once.
void main() {
  late Future<http.Response> Function(http.Request) requestHandler;
  // Answers analysis requests at the transport level when set: a response
  // that never arrives, or one whose body never finishes.
  Future<http.StreamedResponse>? Function(http.BaseRequest)? transport;
  setUp(() => transport = null);
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      // The app's own recording client, so response tracking is real.
      httpClient: NetworkEvidenceHttpClient(
        MockClient.streaming((request, body) async {
          final bytes = await body.toBytes();
          final raw = transport?.call(request);
          if (raw != null) return raw;
          final copy = http.Request(request.method, request.url)
            ..headers.addAll(request.headers)
            ..bodyBytes = bytes;
          final response = await requestHandler(copy);
          return http.StreamedResponse(
            Stream.value(response.bodyBytes),
            response.statusCode,
            headers: response.headers,
            request: request,
          );
        }),
        evidence: NetworkRequestEvidence(),
      ),
    );
  });
  tearDown(() => aiInteractiveAnalysisTimeout = const Duration(seconds: 150));

  Future<
    ({
      ProviderContainer container,
      MonekoDatabase database,
      AiInputCaptureRepository repository,
      AiInputCapture capture,
      BuildContext Function() context,
      WidgetRef Function() ref,
    })
  >
  mount(
    WidgetTester tester, {
    required List<Override> network,
    AiInputCaptureRepository Function(
      MonekoDatabase database,
      Future<Directory> Function() directory,
    )?
    repositoryFor,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final root = Directory.systemTemp.createTempSync('moneko-ai-hold-');
    final database = MonekoDatabase.inMemory();
    Future<Directory> directory() async => root;
    final repository =
        repositoryFor?.call(database, directory) ??
        AiInputCaptureRepository(database, directory: directory);
    final capture = (await tester.runAsync(
      () => repository.capture(
        userId: 'owner',
        body: {'userId': 'owner', 'text': '買い物５０円'},
        target: {'accountType': 'personal'},
      ),
    ))!;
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
        ...network,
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
    return (
      container: container,
      database: database,
      repository: repository,
      capture: capture,
      context: () => mountedContext,
      ref: () => mountedRef,
    );
  }

  Future<void> resume(
    WidgetTester tester,
    BuildContext context,
    WidgetRef ref,
  ) async {
    // The same background resume MainShell runs.
    await tester.runAsync(
      () => resumePendingAiInputs(context, ref, backgroundOnly: true),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<List<LocalMutationOutboxData>> transactionMutations(
    MonekoDatabase database,
  ) async => (await database.getOutboxMutations())
      .where((row) => row.entityType == 'transaction')
      .toList();

  testWidgets('a failing probe alone does not hold the input: it is analysed '
      'and saved', (tester) async {
    var analyses = 0;
    requestHandler = (request) async {
      if (request.url.path.startsWith('/rest/v1/')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.url.path, '/functions/v1/analyze-expense');
      analyses++;
      return _analysis();
    };
    final app = await mount(
      tester,
      network: [
        networkReachabilityProbeProvider.overrideWithValue(() async => false),
        networkRequestEvidenceProvider.overrideWithValue(
          NetworkRequestEvidence(),
        ),
      ],
    );
    expect(app.container.read(networkReachabilityProvider).valueOrNull, isTrue);

    await resume(tester, app.context(), app.ref());

    expect(analyses, 1);
    expect(await app.repository.pending('owner'), isEmpty);
    final rows = await app.database.getRecentTransactions(
      userId: 'owner',
      householdId: null,
    );
    expect(rows.map((row) => row.id), [app.capture.transactionId(0)]);
    expect(await transactionMutations(app.database), hasLength(1));
    // Sync is gated on the same decision, so it is not paused either.
    expect(app.container.read(networkReachabilityProvider).valueOrNull, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an input whose request cannot connect, with nothing reaching '
      'the server since, waits without a failure mark or a used attempt, then '
      'is saved exactly once by a later retry', (tester) async {
    var analyses = 0;
    var connected = false;
    requestHandler = (request) async {
      if (request.url.path.startsWith('/rest/v1/')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.url.path, '/functions/v1/analyze-expense');
      analyses++;
      if (!connected) {
        throw const SocketException('Connection reset by peer');
      }
      return _analysis();
    };
    var now = DateTime.utc(2026, 12, 22, 9);
    var retriesDue = 0;
    final app = await mount(
      tester,
      network: [
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
        aiInputResumeControllerProvider.overrideWith((ref) {
          final controller = AiInputResumeController(
            now: () => now,
            onRetryDue: () => retriesDue++,
          );
          ref.onDispose(controller.dispose);
          return controller;
        }),
      ],
    );
    await tester.runAsync(
      () => app.container.read(networkReachabilityProvider.future),
    );
    final l10n = AppLocalizations.of(app.context())!;

    await resume(tester, app.context(), app.ref());

    // Reachability still says online (it confirms an outage only after its
    // probes), but nothing has reached the server since: a connection hold.
    expect(analyses, 1);
    expect(find.text(l10n.failedToAnalyze), findsNothing);
    final held = (await app.repository.pending('owner')).single;
    expect(held.id, app.capture.id);
    expect(held.payload['analysisError'], isNull);
    expect(held.payload['requiresAnalysisRetry'], isNot(isTrue));
    expect(held.payload['failedAutomaticAnalyses'], isNull);
    expect(held.payload['connectionFailedAt'], isA<String>());
    expect(held.readyResponse, isNull);
    expect(
      (await app.database.getOutboxMutations()).single.status,
      'awaiting_ai',
    );
    expect(
      await app.database.getRecentTransactions(
        userId: 'owner',
        householdId: null,
      ),
      isEmpty,
    );

    // Not retried again before its delay.
    await resume(tester, app.context(), app.ref());
    expect(analyses, 1);

    now = now.add(AiInputResumeController.retryDelay(1));
    connected = true;
    await resume(tester, app.context(), app.ref());
    expect(analyses, 2);
    expect(await app.repository.pending('owner'), isEmpty);

    // Later resumes find nothing left to analyse or save.
    app.container.read(aiInputResumeControllerProvider).wake();
    await resume(tester, app.context(), app.ref());
    await resume(tester, app.context(), app.ref());
    expect(analyses, 2);
    final rows = await app.database.getRecentTransactions(
      userId: 'owner',
      householdId: null,
    );
    expect(rows.map((row) => row.id), [app.capture.transactionId(0)]);
    final saves = await transactionMutations(app.database);
    expect(saves, hasLength(1));
    // The save keeps the capture-derived identity, so a replay is not a new row.
    expect(saves.single.entityId, app.capture.transactionId(0));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a confirmed outage holds the input without a request and '
      'processes it exactly once after recovery', (tester) async {
    var analyses = 0;
    requestHandler = (request) async {
      if (request.url.path.startsWith('/rest/v1/')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      analyses++;
      return _analysis();
    };
    var probeAnswer = false;
    final evidence = NetworkRequestEvidence()..recordUnreachable();
    final app = await mount(
      tester,
      network: [
        networkReachabilityProbeProvider.overrideWithValue(
          () async => probeAnswer,
        ),
        networkRequestEvidenceProvider.overrideWithValue(evidence),
      ],
    );
    await tester.pump(
      networkReachabilityConfirmDelay + const Duration(milliseconds: 100),
    );
    expect(
      app.container.read(networkReachabilityProvider).valueOrNull,
      isFalse,
    );

    await resume(tester, app.context(), app.ref());
    expect(analyses, 0);
    expect((await app.repository.pending('owner')).single.id, app.capture.id);

    // A request reaches the server again; recovery wakes held captures.
    probeAnswer = true;
    evidence.recordReached();
    await tester.pump();
    expect(app.container.read(networkReachabilityProvider).valueOrNull, isTrue);
    app.container.read(aiInputResumeControllerProvider).wake();
    await resume(tester, app.context(), app.ref());
    await resume(tester, app.context(), app.ref());
    expect(analyses, 1);
    expect(await app.repository.pending('owner'), isEmpty);
    expect(await transactionMutations(app.database), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  ({
    Future<http.Response> Function(http.Request) handler,
    int Function() analyses,
  })
  countingAnalysis() {
    var analyses = 0;
    return (
      handler: (request) async {
        if (request.url.path.startsWith('/rest/v1/')) {
          return http.Response(
            '[]',
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.url.path, '/functions/v1/analyze-expense');
        analyses++;
        return _analysis();
      },
      analyses: () => analyses,
    );
  }

  Future<void> expectSavedOnce(
    WidgetTester tester,
    MonekoDatabase database,
    AiInputCapture capture,
  ) async {
    final rows = await database.getRecentTransactions(
      userId: 'owner',
      householdId: null,
    );
    expect(rows.map((row) => row.id), [capture.transactionId(0)]);
    final saves = await transactionMutations(database);
    expect(saves, hasLength(1));
    expect(saves.single.entityId, capture.transactionId(0));
    final request =
        (jsonDecode(saves.single.payloadJson) as Map)['requestBody'] as Map;
    // The capture-derived key the server deduplicates a replayed save by.
    expect(request['idempotencyKey'], 'mobile:${capture.transactionId(0)}');
  }

  for (final stalledBody in [false, true]) {
    testWidgets(
      stalledBody
          ? 'an analysis whose response body stalls is a retryable error that '
                'resumes automatically and saves once'
          : 'an analysis that times out before any response after a failed '
                'request, while reachability is online, resumes automatically '
                'and saves once',
      (tester) async {
        aiInteractiveAnalysisTimeout = const Duration(milliseconds: 300);
        final counting = countingAnalysis();
        requestHandler = counting.handler;
        var answered = false;
        var stalls = 0;
        transport = (request) {
          if (answered || !request.url.path.endsWith('/analyze-expense')) {
            return null;
          }
          stalls++;
          if (!stalledBody) return Completer<http.StreamedResponse>().future;
          final body = StreamController<List<int>>();
          addTearDown(body.close);
          return Future.value(
            http.StreamedResponse(
              body.stream,
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            ),
          );
        };
        var now = DateTime.utc(2026, 12, 22, 9);
        final app = await mount(
          tester,
          network: [
            networkReachabilityProvider.overrideWith(
              (ref) => Stream.value(true),
            ),
            // The latest other request failed to connect.
            networkRequestEvidenceProvider.overrideWithValue(
              stalledBody
                  ? (NetworkRequestEvidence()..recordReached())
                  : (NetworkRequestEvidence()..recordUnreachable()),
            ),
            aiInputResumeControllerProvider.overrideWith((ref) {
              final controller = AiInputResumeController(now: () => now);
              ref.onDispose(controller.dispose);
              return controller;
            }),
          ],
        );
        await tester.runAsync(
          () => app.container.read(networkReachabilityProvider.future),
        );
        final l10n = AppLocalizations.of(app.context())!;

        await resume(tester, app.context(), app.ref());
        expect(stalls, 1);
        expect(find.text(l10n.failedToAnalyze), findsNothing);
        final held = (await app.repository.pending('owner')).single;
        expect(held.readyResponse, isNull);
        // Reachability is online, so no outage is confirmed either way.
        expect(held.payload['analysisError'], isA<String>());
        expect(held.payload['autoRetryAnalysis'], isTrue);
        expect(held.payload['failedAutomaticAnalyses'], 1);

        // Not again before its delay.
        await resume(tester, app.context(), app.ref());
        expect(stalls, 1);
        expect(counting.analyses(), 0);

        now = now.add(AiInputResumeController.retryDelay(1));
        answered = true;
        await resume(tester, app.context(), app.ref());
        expect(counting.analyses(), 1);
        expect(await app.repository.pending('owner'), isEmpty);
        app.container.read(aiInputResumeControllerProvider).wake();
        await resume(tester, app.context(), app.ref());
        expect(counting.analyses(), 1);
        await expectSavedOnce(tester, app.database, app.capture);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  // Slowness, or a connection a gateway keeps resetting while everything else
  // gets answered, is not an outage: retrying it silently must end.
  for (final failure in [
    'timing out',
    'stalling',
    'having its connection reset',
  ]) {
    testWidgets(
      'an analysis that keeps $failure on a reachable network waits as queued, '
      'stops retrying automatically after three automatic attempts, and a '
      'manual retry starts the count again',
      (tester) async {
        aiInteractiveAnalysisTimeout = const Duration(milliseconds: 300);
        requestHandler = countingAnalysis().handler;
        var attempts = 0;
        transport = (request) {
          if (!request.url.path.endsWith('/analyze-expense')) return null;
          attempts++;
          switch (failure) {
            case 'timing out':
              return Completer<http.StreamedResponse>().future;
            case 'stalling':
              final body = StreamController<List<int>>();
              addTearDown(body.close);
              return Future.value(
                http.StreamedResponse(
                  body.stream,
                  200,
                  headers: {'content-type': 'application/json'},
                  request: request,
                ),
              );
            default:
              // After the request (a large upload) was sent.
              return Future.error(
                http.ClientException(
                  'Connection closed before full header was received',
                  request.url,
                ),
              );
          }
        };
        var now = DateTime.utc(2026, 12, 22, 9);
        final evidence = NetworkRequestEvidence()..recordReached();
        final reset = failure == 'having its connection reset';
        final app = await mount(
          tester,
          network: [
            networkReachabilityProvider.overrideWith(
              (ref) => Stream.value(true),
            ),
            // Other requests got responses meanwhile.
            networkRequestEvidenceProvider.overrideWithValue(evidence),
            aiInputResumeControllerProvider.overrideWith((ref) {
              final controller = AiInputResumeController(now: () => now);
              ref.onDispose(controller.dispose);
              return controller;
            }),
          ],
        );
        await tester.runAsync(
          () => app.container.read(networkReachabilityProvider.future),
        );
        final l10n = AppLocalizations.of(app.context())!;
        Future<AiInputCapture> current() async =>
            (await app.repository.pending('owner')).single;

        if (reset) {
          // Its first connection failure is a hold: nothing has reached the
          // server after it yet.
          await resume(tester, app.context(), app.ref());
          expect(attempts, 1);
          final first = await current();
          expect(first.payload['analysisError'], isNull);
          expect(first.payload['failedAutomaticAnalyses'], isNull);
          now = now.add(AiInputResumeController.retryDelay(1));
        }
        final before = attempts;
        for (var attempt = 1; attempt <= 3; attempt++) {
          // Other requests keep reaching the server between attempts.
          evidence.recordReached();
          await resume(tester, app.context(), app.ref());
          expect(attempts, before + attempt);
          final capture = await current();
          expect(capture.payload['failedAutomaticAnalyses'], attempt);
          expect(capture.payload['analysisError'], isA<String>());
          expect(
            capture.payload['autoRetryAnalysis'] == true,
            attempt < 3,
            reason: 'automatic retry after attempt $attempt',
          );
          final status = await activityStatus(
            tester,
            app.container,
            app.capture.id,
          );
          // Waiting, without attention, until the limit is reached.
          expect(
            status,
            attempt < 3
                ? ExpenseActivityStatus.queued
                : ExpenseActivityStatus.retry,
          );
          expect(needsExpenseAttention(status), attempt == 3);
          // Well past its delay, however many waits it has had.
          now = now.add(const Duration(hours: 1));
        }

        // No fourth automatic attempt, however much later or how often.
        now = now.add(const Duration(days: 1));
        app.container.read(aiInputResumeControllerProvider).wake();
        evidence.recordReached();
        await resume(tester, app.context(), app.ref());
        await resume(tester, app.context(), app.ref());
        expect(attempts, before + 3);

        // A manual retry resets the count; that attempt is not automatic.
        evidence.recordReached();
        late Future<void> manual;
        await tester.runAsync(() async {
          manual = resumePendingAiInputs(
            app.context(),
            app.ref(),
            captureId: app.capture.id,
          );
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await pumpUntilFound(tester, find.text(l10n.retry));
        await tester.tap(find.text(l10n.retry));
        await pumpUntilFound(tester, find.text(l10n.retry), minimumRounds: 8);
        expect(attempts, before + 4);
        Navigator.of(app.context()).pop();
        await tester.pump();
        await tester.runAsync(() => manual);
        final afterManual = await current();
        expect(afterManual.payload['failedAutomaticAnalyses'], isNull);
        expect(afterManual.payload['autoRetryAnalysis'], isTrue);

        // So it is retried automatically again, after its delay.
        now = now.add(AiInputResumeController.retryDelay(1));
        evidence.recordReached();
        await resume(tester, app.context(), app.ref());
        expect(attempts, before + 5);
        expect((await current()).payload['failedAutomaticAnalyses'], 1);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('while an outage is confirmed, a waiting input is held without '
      'limit and without using its automatic attempts', (tester) async {
    final counting = countingAnalysis();
    requestHandler = counting.handler;
    var now = DateTime.utc(2026, 12, 22, 9);
    final app = await mount(
      tester,
      network: [
        networkReachabilityProvider.overrideWith((ref) => Stream.value(false)),
        networkRequestEvidenceProvider.overrideWithValue(
          NetworkRequestEvidence()..recordUnreachable(),
        ),
        aiInputResumeControllerProvider.overrideWith((ref) {
          final controller = AiInputResumeController(now: () => now);
          ref.onDispose(controller.dispose);
          return controller;
        }),
      ],
    );
    await tester.runAsync(
      () => app.container.read(networkReachabilityProvider.future),
    );
    await tester.runAsync(
      () => app.repository.checkpoint(app.capture, {
        'analysisError': 'This took too long. Please try again.',
        'requiresAnalysisRetry': true,
        'autoRetryAnalysis': true,
        'failedAutomaticAnalyses': 2,
      }),
    );
    for (var round = 1; round <= 5; round++) {
      await resume(tester, app.context(), app.ref());
      now = now.add(AiInputResumeController.retryDelay(round));
    }
    expect(counting.analyses(), 0);
    final held = (await app.repository.pending('owner')).single;
    expect(held.payload['failedAutomaticAnalyses'], 2);
    // Still waiting for its automatic retry, not "Failed to analyze".
    final status = await activityStatus(tester, app.container, app.capture.id);
    expect(status, ExpenseActivityStatus.offline);
    expect(needsExpenseAttention(status), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dismissing the prompt of an input that retries automatically '
      'leaves it retrying automatically', (tester) async {
    final counting = countingAnalysis();
    requestHandler = counting.handler;
    var now = DateTime.utc(2026, 12, 22, 9);
    final app = await mount(
      tester,
      network: [
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
        networkRequestEvidenceProvider.overrideWithValue(
          NetworkRequestEvidence()..recordReached(),
        ),
        aiInputResumeControllerProvider.overrideWith((ref) {
          final controller = AiInputResumeController(now: () => now);
          ref.onDispose(controller.dispose);
          return controller;
        }),
      ],
    );
    await tester.runAsync(
      () => app.container.read(networkReachabilityProvider.future),
    );
    final l10n = AppLocalizations.of(app.context())!;
    await tester.runAsync(
      () => app.repository.checkpoint(app.capture, {
        'analysisError': 'This took too long. Please try again.',
        'requiresAnalysisRetry': true,
        'autoRetryAnalysis': true,
        'failedAutomaticAnalyses': 1,
      }),
    );
    late Future<void> opened;
    await tester.runAsync(() async {
      opened = resumePendingAiInputs(
        app.context(),
        app.ref(),
        captureId: app.capture.id,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await pumpUntilFound(tester, find.text(l10n.retry));
    Navigator.of(app.context()).pop();
    await tester.pump();
    await tester.runAsync(() => opened);
    expect(counting.analyses(), 0);
    final kept = (await app.repository.pending('owner')).single;
    expect(kept.payload['autoRetryAnalysis'], isTrue);
    expect(kept.payload['failedAutomaticAnalyses'], 1);

    // Its automatic retry still comes, after the delay.
    await resume(tester, app.context(), app.ref());
    expect(counting.analyses(), 0);
    now = now.add(const Duration(hours: 1));
    await resume(tester, app.context(), app.ref());
    expect(counting.analyses(), 1);
    await expectSavedOnce(tester, app.database, app.capture);
    await tester.pumpWidget(const SizedBox());
  });

  for (final passed in [false, true]) {
    testWidgets(
      passed
          ? 'after a restart, a wait that has already passed retries at once'
          : 'after a restart, a restored wait retries when it is due, without '
                'a wake',
      (tester) async {
        final counting = countingAnalysis();
        requestHandler = counting.handler;
        var retriesDue = 0;
        final app = await mount(
          tester,
          network: [
            networkReachabilityProvider.overrideWith(
              (ref) => Stream.value(true),
            ),
            aiInputResumeControllerProvider.overrideWith((ref) {
              final controller = AiInputResumeController(
                onRetryDue: () => retriesDue++,
              );
              ref.onDispose(controller.dispose);
              return controller;
            }),
          ],
        );
        await tester.runAsync(
          () => app.container.read(networkReachabilityProvider.future),
        );
        // Persisted by the previous run of the app.
        final due = DateTime.now().toUtc().add(
          passed
              ? const Duration(minutes: -1)
              : const Duration(milliseconds: 400),
        );
        await tester.runAsync(
          () => app.repository.checkpoint(app.capture, {
            'autoRetryAt': due.toIso8601String(),
            'autoRetryHolds': 2,
          }),
        );
        await resume(tester, app.context(), app.ref());
        if (!passed) {
          expect(counting.analyses(), 0);
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 700)),
          );
          // MainShell resumes on this signal.
          expect(retriesDue, 1);
          await resume(tester, app.context(), app.ref());
        }
        expect(counting.analyses(), 1);
        await expectSavedOnce(tester, app.database, app.capture);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('the first submission whose request cannot connect, while '
      'reachability still says online, is saved for later, not failed', (
    tester,
  ) async {
    var analyses = 0;
    requestHandler = (request) async {
      if (request.url.path.endsWith('/analyze-expense')) {
        analyses++;
        throw const SocketException('Network is unreachable');
      }
      return http.Response(
        request.url.path.startsWith('/rest/v1/') ? '[]' : '{}',
        200,
        headers: {'content-type': 'application/json'},
      );
    };
    final app = await mount(
      tester,
      network: [
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
        networkRequestEvidenceProvider.overrideWithValue(
          NetworkRequestEvidence(),
        ),
      ],
    );
    await tester.runAsync(
      () => app.container.read(networkReachabilityProvider.future),
    );
    final l10n = AppLocalizations.of(app.context())!;
    await tester.runAsync(
      () => handleAiAudioBytes(
        app.context(),
        app.ref(),
        audioBytes: Uint8List.fromList(List.filled(64, 1)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(analyses, 1);
    expect(find.text(l10n.failedToAnalyze), findsNothing);
    expect(find.text(l10n.aiInputSavedForLater), findsWidgets);
    final submitted = (await app.repository.pending(
      'owner',
    )).where((capture) => capture.id != app.capture.id).single;
    expect(submitted.payload['analysisError'], isNull);
    expect(submitted.payload['requiresAnalysisRetry'], isNot(isTrue));
    expect(submitted.payload['failedAutomaticAnalyses'], isNull);
    expect(
      await activityStatus(tester, app.container, submitted.id),
      ExpenseActivityStatus.queued,
    );
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an automatic resume right after the app returns, with '
      'reachability rebuilt as online, holds a connection failure; it counts '
      'only once a request has reached the server after the previous one', (
    tester,
  ) async {
    var analyses = 0;
    requestHandler = (request) async {
      if (request.url.path.startsWith('/rest/v1/')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      analyses++;
      throw const SocketException('Connection refused');
    };
    var now = DateTime.utc(2026, 12, 22, 9);
    // Fresh after the return: no outcome recorded yet in this session.
    final evidence = NetworkRequestEvidence();
    final app = await mount(
      tester,
      network: [
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
        networkRequestEvidenceProvider.overrideWithValue(evidence),
        aiInputResumeControllerProvider.overrideWith((ref) {
          final controller = AiInputResumeController(now: () => now);
          ref.onDispose(controller.dispose);
          return controller;
        }),
      ],
    );
    await tester.runAsync(
      () => app.container.read(networkReachabilityProvider.future),
    );
    // Its previous connection failure, before the app went away.
    final earlier = DateTime.now().toUtc().subtract(const Duration(hours: 1));
    await tester.runAsync(
      () => app.repository.checkpoint(app.capture, {
        'connectionFailedAt': earlier.toIso8601String(),
        'failedAutomaticAnalyses': 1,
      }),
    );

    await resume(tester, app.context(), app.ref());
    expect(analyses, 1);
    var held = (await app.repository.pending('owner')).single;
    expect(held.payload['analysisError'], isNull);
    expect(held.payload['failedAutomaticAnalyses'], 1);
    expect(
      DateTime.parse(
        held.payload['connectionFailedAt'] as String,
      ).isAfter(earlier),
      isTrue,
    );

    // Something reaches the server; the input still fails by connection.
    evidence.recordReached();
    now = now.add(const Duration(hours: 1));
    await resume(tester, app.context(), app.ref());
    expect(analyses, 2);
    held = (await app.repository.pending('owner')).single;
    expect(held.payload['failedAutomaticAnalyses'], 2);
    expect(held.payload['analysisError'], isA<String>());
    expect(held.payload['autoRetryAnalysis'], isTrue);
    expect(
      await activityStatus(tester, app.container, app.capture.id),
      ExpenseActivityStatus.queued,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('discarding a waiting input that retries automatically cancels '
      'it for good: no retry, no outbox work, no save', (tester) async {
    final counting = countingAnalysis();
    requestHandler = counting.handler;
    var now = DateTime.utc(2026, 12, 22, 9);
    var retriesDue = 0;
    final app = await mount(
      tester,
      network: [
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
        networkRequestEvidenceProvider.overrideWithValue(
          NetworkRequestEvidence()..recordReached(),
        ),
        aiInputResumeControllerProvider.overrideWith((ref) {
          final controller = AiInputResumeController(
            now: () => now,
            onRetryDue: () => retriesDue++,
          );
          ref.onDispose(controller.dispose);
          return controller;
        }),
      ],
    );
    await tester.runAsync(
      () => app.container.read(networkReachabilityProvider.future),
    );
    final due = now.add(const Duration(minutes: 2));
    await tester.runAsync(
      () => app.repository.checkpoint(app.capture, {
        'analysisError': 'This took too long. Please try again.',
        'requiresAnalysisRetry': true,
        'autoRetryAnalysis': true,
        'failedAutomaticAnalyses': 1,
        'autoRetryAt': due.toIso8601String(),
        'autoRetryHolds': 1,
      }),
    );
    // Its wait is restored, as after a restart.
    await resume(tester, app.context(), app.ref());
    final controller = app.container.read(aiInputResumeControllerProvider);
    expect(controller.retryAt(app.capture.id), due);
    expect(
      await activityStatus(tester, app.container, app.capture.id),
      ExpenseActivityStatus.queued,
    );

    await tester.runAsync(
      () => app.container
          .read(aiInputCancellationProvider)
          .discardCapture(userId: 'owner', captureId: app.capture.id),
    );
    expect(await app.repository.pending('owner'), isEmpty);
    expect(controller.retryAt(app.capture.id), isNull);
    expect(await app.database.getPendingAiInputs('owner'), isEmpty);

    now = now.add(const Duration(days: 1));
    controller.wake();
    await resume(tester, app.context(), app.ref());
    expect(counting.analyses(), 0);
    expect(retriesDue, 0);
    expect(await transactionMutations(app.database), isEmpty);
    expect(
      await app.database.getRecentTransactions(
        userId: 'owner',
        householdId: null,
      ),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a run whose input was discarded under it stops quietly: no '
      'error, no save', (tester) async {
    late AiInputCaptureRepository repository;
    var analyses = 0;
    requestHandler = (request) async {
      if (request.url.path.startsWith('/rest/v1/')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      analyses++;
      // Removed while this run, started from an older list, was analysing.
      await repository.cancel((await repository.pending('owner')).single);
      return _analysis();
    };
    final app = await mount(
      tester,
      network: [
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
      ],
    );
    repository = app.repository;
    await tester.runAsync(
      () => app.container.read(networkReachabilityProvider.future),
    );
    final l10n = AppLocalizations.of(app.context())!;
    await resume(tester, app.context(), app.ref());
    expect(analyses, 1);
    expect(find.byKey(const Key('toast_dismissible')), findsNothing);
    expect(find.text(l10n.failedToAnalyze), findsNothing);
    expect(await app.repository.pending('owner'), isEmpty);
    expect(await transactionMutations(app.database), isEmpty);
    expect(
      await app.database.getRecentTransactions(
        userId: 'owner',
        householdId: null,
      ),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a failed run whose discard check cannot read the database '
      'keeps its own error: logged and shown', (tester) async {
    var analyses = 0;
    requestHandler = (request) async {
      if (request.url.path.startsWith('/rest/v1/')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      analyses++;
      return _analysis();
    };
    late _UnreadableCancellationRepository repository;
    final app = await mount(
      tester,
      network: [
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
      ],
      repositoryFor: (database, directory) => repository =
          _UnreadableCancellationRepository(database, directory: directory),
    );
    await tester.runAsync(
      () => app.container.read(networkReachabilityProvider.future),
    );
    final logs = <String>[];
    final print = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null) logs.add(message);
    };
    try {
      await resume(tester, app.context(), app.ref());
    } finally {
      debugPrint = print;
    }
    expect(analyses, 1);
    expect(repository.checks, 1);
    final failures = logs.where((line) => line.contains('errorType=')).toList();
    expect(failures, isNotEmpty);
    expect(failures.last, contains('stage=checkpoint_ready_response'));
    expect(failures.last, contains('errorType=_ReadyResponseNotKept'));
    expect(logs.where((line) => line.contains('StateError')), isEmpty);
    expect(find.byKey(const Key('toast_dismissible')), findsOneWidget);
    expect(await transactionMutations(app.database), isEmpty);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('removing an input that has just started analysing does '
      'nothing and says nothing; the run saves it once', (tester) async {
    late Future<void> Function() remove;
    var analyses = 0;
    requestHandler = (request) async {
      if (request.url.path.startsWith('/rest/v1/')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      analyses++;
      await remove();
      return _analysis();
    };
    final app = await mount(
      tester,
      network: [
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
      ],
    );
    remove = () => discardAiInput(
      app.context(),
      app.ref(),
      userId: 'owner',
      captureId: app.capture.id,
    );
    await tester.runAsync(
      () => app.container.read(networkReachabilityProvider.future),
    );
    final l10n = AppLocalizations.of(app.context())!;
    await resume(tester, app.context(), app.ref());
    expect(analyses, 1);
    expect(find.text(l10n.failedToDelete), findsNothing);
    expect(await app.repository.pending('owner'), isEmpty);
    await expectSavedOnce(tester, app.database, app.capture);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an onboarding input says "saved for later" when its user '
      'submits or opens it, never on background retries', (tester) async {
    var analyses = 0;
    requestHandler = (request) async {
      if (request.url.path.startsWith('/rest/v1/')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      analyses++;
      throw const SocketException('Network is unreachable');
    };
    var now = DateTime.utc(2026, 12, 22, 9);
    final app = await mount(
      tester,
      network: [
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
        networkRequestEvidenceProvider.overrideWithValue(
          NetworkRequestEvidence(),
        ),
        aiInputResumeControllerProvider.overrideWith((ref) {
          final controller = AiInputResumeController(now: () => now);
          ref.onDispose(controller.dispose);
          return controller;
        }),
      ],
    );
    await tester.runAsync(
      () => app.container.read(networkReachabilityProvider.future),
    );
    await tester.runAsync(
      () => app.repository.checkpoint(app.capture, {'isOnboarding': true}),
    );
    final l10n = AppLocalizations.of(app.context())!;
    final toast = find.text(l10n.aiInputSavedForLater);

    for (var retry = 1; retry <= 2; retry++) {
      await resume(tester, app.context(), app.ref());
      expect(analyses, retry);
      expect(toast, findsNothing, reason: 'background retry $retry');
      now = now.add(const Duration(hours: 1));
    }

    // Opened by its user: told it is kept.
    await tester.runAsync(
      () => resumePendingAiInputs(
        app.context(),
        app.ref(),
        captureId: app.capture.id,
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(analyses, 3);
    expect(toast, findsWidgets);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a restart keeps a held input waiting for its retry delay', (
    tester,
  ) async {
    var analyses = 0;
    var connected = false;
    requestHandler = (request) async {
      if (request.url.path.startsWith('/rest/v1/')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      analyses++;
      if (!connected) throw const SocketException('Network is unreachable');
      return _analysis();
    };
    var now = DateTime.utc(2026, 12, 22, 9);
    final app = await mount(
      tester,
      network: [
        networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
        aiInputResumeControllerProvider.overrideWith((ref) {
          final controller = AiInputResumeController(now: () => now);
          ref.onDispose(controller.dispose);
          return controller;
        }),
      ],
    );
    await tester.runAsync(
      () => app.container.read(networkReachabilityProvider.future),
    );
    await resume(tester, app.context(), app.ref());
    expect(analyses, 1);
    final held = (await app.repository.pending('owner')).single;
    expect(
      DateTime.parse(held.payload['autoRetryAt'] as String),
      now.add(AiInputResumeController.retryDelay(1)),
    );

    // The app restarts: a new controller knows nothing in memory.
    app.container.invalidate(aiInputResumeControllerProvider);
    await resume(tester, app.context(), app.ref());
    expect(analyses, 1);

    now = now.add(AiInputResumeController.retryDelay(1));
    connected = true;
    await resume(tester, app.context(), app.ref());
    expect(analyses, 2);
    await expectSavedOnce(tester, app.database, app.capture);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an outage confirmed while a clarification is answered keeps '
      'the input waiting, not failed', (tester) async {
    final counting = countingAnalysis();
    requestHandler = counting.handler;
    final app = await mount(
      tester,
      network: [
        networkReachabilityProvider.overrideWith((ref) => Stream.value(false)),
      ],
    );
    await tester.runAsync(
      () => app.container.read(networkReachabilityProvider.future),
    );
    const question = 'レシートの合計は？';
    await tester.runAsync(
      () => app.repository.checkpoint(app.capture, {
        'question': {
          'question': question,
          'choices': ['５０円', '５００円'],
          'allowCustomResponse': true,
        },
      }),
    );
    final l10n = AppLocalizations.of(app.context())!;
    late Future<void> processing;
    await tester.runAsync(() async {
      processing = resumePendingAiInputs(
        app.context(),
        app.ref(),
        captureId: app.capture.id,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    for (
      var attempt = 0;
      attempt < 20 && find.text(question).evaluate().isEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('５０円'));
    await tester.tap(find.text('５０円'));
    for (var attempt = 0; attempt < 10; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    // Not a failure: no "failed to analyze" prompt.
    expect(find.text(l10n.failedToAnalyze), findsNothing);
    await tester.runAsync(() => processing);
    expect(counting.analyses(), 0);
    final held = (await app.repository.pending('owner')).single;
    expect(held.payload['analysisError'], isNull);
    expect(held.payload['requiresAnalysisRetry'], isNot(isTrue));
    expect(held.payload['question'], isNull);
    expect((held.payload['answers'] as List).single, {
      'question': question,
      'answer': '５０円',
    });
    await tester.pumpWidget(const SizedBox());
  });

  group('resume controller', () {
    test('a capture held for its connection is retried with backoff; others '
        'wait for a wake', () {
      var now = DateTime.utc(2026, 12, 22);
      final controller = AiInputResumeController(now: () => now);
      addTearDown(controller.dispose);

      expect(controller.tryStart('held'), isTrue);
      controller.finish('held', waitingForConnection: true);
      expect(controller.tryStart('held'), isFalse);
      now = now.add(const Duration(seconds: 30));
      expect(controller.tryStart('held'), isTrue);
      controller.finish('held', waitingForConnection: true);
      now = now.add(const Duration(seconds: 30));
      // The second hold waits twice as long.
      expect(controller.tryStart('held'), isFalse);
      now = now.add(const Duration(seconds: 30));
      expect(controller.tryStart('held'), isTrue);
      controller.finish('held');
      now = now.add(const Duration(hours: 1));
      expect(controller.tryStart('held'), isFalse);
      controller.wake();
      expect(controller.tryStart('held'), isTrue);
      controller.finish('held');

      expect(
        AiInputResumeController.retryDelay(20),
        const Duration(minutes: 15),
      );
    });

    test(
      'announces a held capture once its delay passes, not after a wake',
      () {
        fakeAsync((async) {
          final start = DateTime.utc(2026, 12, 22);
          var due = 0;
          final controller = AiInputResumeController(
            now: () => start.add(async.elapsed),
            onRetryDue: () => due++,
          );
          expect(controller.tryStart('held'), isTrue);
          controller.finish('held', waitingForConnection: true);
          async.elapse(const Duration(seconds: 29));
          expect(due, 0);
          async.elapse(const Duration(seconds: 1));
          expect(due, 1);
          expect(controller.tryStart('held'), isTrue);
          controller.finish('held', waitingForConnection: true);
          controller.wake();
          async.elapse(const Duration(minutes: 5));
          expect(due, 1);
          expect(controller.tryStart('held'), isTrue);
          controller.finish('held', waitingForConnection: true);
          controller.dispose();
          async.elapse(const Duration(minutes: 5));
          expect(due, 1);
        });
      },
    );
  });
}

/// Pumps (letting real timers run) until [finder] finds something, after at
/// least [minimumRounds] rounds.
Future<void> pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  int minimumRounds = 0,
}) async {
  for (
    var round = 0;
    round < 60 && (round < minimumRounds || finder.evaluate().isEmpty);
    round++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pump(const Duration(milliseconds: 400));
}

/// The capture's status from the real activity provider, read through a
/// short-lived subscription (one kept open across resumes stalls this
/// harness, whose resumes run outside the fake-async zone).
Future<ExpenseActivityStatus> activityStatus(
  WidgetTester tester,
  ProviderContainer container,
  String captureId,
) async {
  final activity = container.listen(
    expenseActivityProvider('owner'),
    (_, _) {},
  );
  try {
    for (
      var round = 0;
      round < 20 && activity.read().valueOrNull == null;
      round++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    return activity.read().requireValue[captureId]!.status;
  } finally {
    activity.close();
    await tester.pump();
  }
}
