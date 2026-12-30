import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthClientOptions, SupabaseClient;

import '../../helpers/fake_ai_consent.dart';

class TestConsentAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'A', email: 'a@example.com');

  void setUser(String userId) => state = AppUser(uid: userId, email: '');
}

const _yes = AiProcessingConsent(isAllowed: true);
const _no = AiProcessingConsent(isAllowed: false);
const _outdatedYes = AiProcessingConsent(
  isAllowed: true,
  disclosureVersion: '2026-10-10.v1',
);

void main() {
  late FakeAiConsent consent;
  late ProviderContainer container;

  AiProcessingConsentState state() =>
      container.read(aiProcessingConsentProvider);
  AiProcessingConsentNotifier notifier() =>
      container.read(aiProcessingConsentProvider.notifier);
  void setActor(String userId) =>
      (container.read(authProvider.notifier) as TestConsentAuth).setUser(
        userId,
      );
  // A read that is running behind has arrived.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  void open(FakeAiConsent account) {
    consent = account;
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(TestConsentAuth.new),
        aiProcessingConsentRepositoryProvider.overrideWithValue(consent),
      ],
    );
    addTearDown(container.dispose);
    container.listen(aiProcessingConsentProvider, (_, __) {});
  }

  group('the account decides', () {
    for (final (isAllowed, choice) in [
      (true, true),
      (false, false),
      (null, null),
    ]) {
      test('a new device asks it first, and learns $isAllowed', () async {
        open(FakeAiConsent(isAllowed));
        expect(state().isKnown, isFalse);
        expect(state().mayProcess, isFalse);

        expect(await notifier().refresh(), isAllowed == true);
        expect(state().isKnown, isTrue);
        expect(state().choice, choice);
        expect(consent.device['A']?.isAllowed, isAllowed);
      });
    }

    test('a yes this device knows counts at once and without a connection, '
        'while the account is read behind it', () async {
      final answer = Completer<AiProcessingConsent?>();
      open(
        FakeAiConsent()
          ..device['A'] = _yes
          ..onRead = () => answer.future,
      );
      expect(state().mayProcess, isTrue);
      expect(await notifier().refresh(), isTrue);
      expect(consent.reads, 1);

      answer.completeError(TimeoutException('offline'));
      await settle();
      expect(state().mayProcess, isTrue);
      expect(state().isUnreadable, isFalse);
    });

    test('a no given on another device stops this one', () async {
      open(FakeAiConsent(false)..device['A'] = _yes);
      expect(await notifier().refresh(), isTrue);
      await settle();
      expect(state().mayProcess, isFalse);
      expect(state().choice, isFalse);
      expect(consent.device['A']?.isAllowed, isFalse);
      expect(await notifier().refresh(), isFalse);
    });

    test('a yes given on another device is learned by a device that said no '
        'before', () async {
      open(FakeAiConsent(true)..device['A'] = _no);
      expect(await notifier().refresh(), isFalse);
      await settle();
      expect(await notifier().refresh(), isTrue);
    });

    test('without the account and without a copy nothing may be sent, until it '
        'can be read', () async {
      open(FakeAiConsent(true)..onRead = () async => throw StateError('down'));
      expect(await notifier().refresh(), isFalse);
      expect(state().isUnreadable, isTrue);
      expect(state().isKnown, isFalse);

      consent.onRead = null;
      expect(await notifier().refresh(), isTrue);
      expect(state().isUnreadable, isFalse);
    });

    test('a yes to an earlier explanation asks again', () async {
      open(
        FakeAiConsent()
          ..account = _outdatedYes
          ..device['A'] = _outdatedYes,
      );
      expect(state().mayProcess, isFalse);
      expect(await notifier().refresh(), isFalse);
      await settle();
      expect(state().choice, isNull);
      expect(state().isKnown, isTrue);
    });

    test('every account has its own choice', () async {
      open(FakeAiConsent(true));
      expect(await notifier().refresh(), isTrue);

      setActor('B');
      consent.decide(null);
      expect(state().mayProcess, isFalse);
      expect(await notifier().refresh(), isFalse);

      setActor('A');
      consent.onRead = () async => throw StateError('offline');
      expect(await notifier().refresh(), isTrue);
    });

    test('nobody is asked and nothing is saved while signed out', () async {
      open(FakeAiConsent(true));
      setActor('');
      await settle();
      final reads = consent.reads;
      expect(await notifier().refresh(), isFalse);
      expect(await notifier().setAllowed(true), isFalse);
      expect(consent.reads, reads);
      expect(consent.saves, isEmpty);
    });
  });

  group('changing the choice', () {
    test(
      'a yes counts once the server has it, and only one change runs',
      () async {
        open(FakeAiConsent());
        await notifier().refresh();
        final saved = Completer<AiProcessingConsent>();
        consent.onSave = (_) => saved.future;

        final result = notifier().setAllowed(true);
        expect(state().isSaving, isTrue);
        expect(state().mayProcess, isFalse);
        expect(await notifier().setAllowed(false), isFalse);

        saved.complete(_yes);
        expect(await result, isTrue);
        expect(state().mayProcess, isTrue);
        expect(state().isSaving, isFalse);
        expect(consent.saves, [true]);
        expect(consent.device['A']?.isAllowed, isTrue);
      },
    );

    test('a yes the server did not get leaves AI off', () async {
      open(
        FakeAiConsent()
          ..onSave = (_) async => throw TimeoutException('offline'),
      );
      await notifier().refresh();
      expect(await notifier().setAllowed(true), isFalse);
      expect(state().choice, isNull);
      expect(state().isSaving, isFalse);
      expect(consent.device, isEmpty);
    });

    test('a no stops this device at once', () async {
      open(FakeAiConsent(true));
      await notifier().refresh();
      final saved = Completer<AiProcessingConsent>();
      consent.onSave = (_) => saved.future;

      final result = notifier().setAllowed(false);
      expect(state().mayProcess, isFalse);
      expect(state().choice, isFalse);
      expect(await notifier().refresh(), isFalse);

      saved.complete(_no);
      expect(await result, isTrue);
      expect(state().choice, isFalse);
      expect(consent.device['A']?.isAllowed, isFalse);
    });

    test('a no the server did not get is taken back: it would go on using AI '
        'everywhere else', () async {
      open(FakeAiConsent(true));
      await notifier().refresh();
      consent.onSave = (_) async => throw TimeoutException('offline');
      expect(await notifier().setAllowed(false), isFalse);
      expect(state().choice, isTrue);
      expect(state().isSaving, isFalse);
      expect(consent.device['A']?.isAllowed, isTrue);
    });

    test('an answer read before a change does not undo it', () async {
      open(FakeAiConsent(true));
      await notifier().refresh();
      final [duringSave, afterSave] = [
        Completer<AiProcessingConsent?>(),
        Completer<AiProcessingConsent?>(),
      ];

      // It arrives while the change is on its way.
      consent.onRead = () => duringSave.future;
      unawaited(notifier().refresh());
      final saved = Completer<AiProcessingConsent>();
      consent.onSave = (_) => saved.future;
      final result = notifier().setAllowed(false);
      duringSave.complete(_yes);
      await settle();
      expect(state().choice, isFalse);

      // It is asked before the change is stored and arrives after it.
      consent.onRead = () => afterSave.future;
      unawaited(notifier().refresh());
      saved.complete(_no);
      expect(await result, isTrue);
      afterSave.complete(_yes);
      await settle();
      expect(state().choice, isFalse);
      expect(consent.device['A']?.isAllowed, isFalse);
    });

    test('an answer for A does not decide for B, nor for A signed in '
        'again', () async {
      for (final returns in [false, true]) {
        open(FakeAiConsent());
        await notifier().refresh();
        final asked = notifier();
        final saved = Completer<AiProcessingConsent>();
        consent.onSave = (_) => saved.future;
        final result = asked.setAllowed(true);
        setActor('B');
        if (returns) setActor('A');
        saved.complete(_yes);
        expect(await result, isFalse);
        expect(asked.isCurrentActor, isFalse);
        expect(consent.device, isEmpty);
      }
    });
  });

  group('what the account and this device keep', () {
    late SharedPreferences preferences;
    late List<http.Request> requests;
    late http.Response Function(http.Request) answer;
    late AiProcessingConsentRepository repository;
    final key = AiProcessingConsentRepository.storageKey('A');
    Map<String, Object?> row(bool isAllowed) => {
      'user_id': 'A',
      'is_allowed': isAllowed,
      'disclosure_version': aiProcessingDisclosureVersion,
      'decided_at': '2026-12-30T12:00:00Z',
    };

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      preferences = await SharedPreferences.getInstance();
      requests = [];
      final client = SupabaseClient(
        'http://localhost',
        'test',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          requests.add(request);
          return answer(request);
        }),
      );
      addTearDown(client.dispose);
      repository = AiProcessingConsentRepository(
        () => client,
        () => preferences,
      );
    });

    http.Response json(http.Request request, Object? body, [int code = 200]) =>
        http.Response(
          jsonEncode(body),
          code,
          request: request,
          headers: {'content-type': 'application/json'},
        );

    test('the account is asked for its own row', () async {
      answer = (request) => json(request, [row(true)]);
      final choice = await repository.read('A');
      expect(choice?.isCurrent, isTrue);
      expect(requests.single.method, 'GET');
      expect(requests.single.url.path, '/rest/v1/ai_processing_choices');
      expect(requests.single.url.queryParameters['user_id'], 'eq.A');

      answer = (request) => json(request, <Object>[]);
      expect(await repository.read('A'), isNull);
    });

    test(
      'the server dates the choice and gets the explanation it is about',
      () async {
        answer = (request) => json(request, row(false));
        final choice = await repository.save(false);
        expect(choice.isAllowed, isFalse);
        expect(
          requests.single.url.path,
          '/rest/v1/rpc/set_ai_processing_choice_v1',
        );
        expect(jsonDecode(requests.single.body), {
          'p_is_allowed': false,
          'p_disclosure_version': aiProcessingDisclosureVersion,
        });
      },
    );

    test(
      'a refusal or an answer that is no choice is not taken for one',
      () async {
        answer = (request) => json(request, {'message': 'denied'}, 403);
        await expectLater(repository.read('A'), throwsA(anything));
        await expectLater(repository.save(true), throwsA(anything));
        answer = (request) => json(request, {'is_allowed': 'true'});
        await expectLater(repository.save(true), throwsFormatException);
      },
    );

    test('the copy survives a restart', () async {
      await repository.store('A', _yes);
      expect(repository.stored('A')?.isCurrent, isTrue);
      expect(repository.stored('B'), isNull);
      await repository.store('A', _no);
      expect(repository.stored('A')?.isAllowed, isFalse);
      await repository.store('A', null);
      expect(repository.stored('A'), isNull);
    });

    test('what a device decided by itself up to 6.0.5 does not count, and '
        'neither does a broken copy', () async {
      for (final text in [
        jsonEncode({
          'user_id': 'A',
          'granted': true,
          'disclosure_version': aiProcessingDisclosureVersion,
          'granted_at': '2026-10-10T12:00:00Z',
          'revoked_at': null,
        }),
        'broken JSON',
        'null',
      ]) {
        await preferences.setString(key, text);
        expect(repository.stored('A'), isNull, reason: text);
      }
    });
  });

  group('the dialog', () {
    final allow = find.text('Allow AI processing');
    final notNow = find.text('Not now');
    final deny = find.text("Don't allow");
    final dialog = find.byType(AiProcessingConsentDialog);

    Future<void> tap(WidgetTester tester, Finder button) async {
      await tester.ensureVisible(button);
      await tester.tap(button);
    }

    Future<List<bool>> launch(
      WidgetTester tester, {
      bool canDeny = false,
      double scale = 1,
      Locale locale = const Locale('en'),
    }) async {
      final results = <bool>[];
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: locale,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () async => results.add(
                    await ensureAiProcessingConsent(
                      context,
                      ref,
                      canDeny: canDeny,
                    ),
                  ),
                  child: const Text('AI'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('AI'));
      await tester.pumpAndSettle();
      return results;
    }

    testWidgets('does not open for an account that has said yes', (
      tester,
    ) async {
      open(FakeAiConsent(true));
      expect(await launch(tester), [true]);
      expect(dialog, findsNothing);
      expect(consent.saves, isEmpty);
    });

    testWidgets('"Not now" stores nothing and asks again next time', (
      tester,
    ) async {
      open(FakeAiConsent());
      final results = await launch(tester);
      expect(deny, findsNothing);
      await tap(tester, notNow);
      await tester.pumpAndSettle();
      expect(results, [false]);
      expect(consent.saves, isEmpty);

      await tester.tap(find.text('AI'));
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget);
    });

    testWidgets('a yes is saved before anything goes on', (tester) async {
      open(FakeAiConsent());
      final saved = Completer<AiProcessingConsent>();
      consent.onSave = (_) => saved.future;
      final results = await launch(tester);
      await tap(tester, allow);
      await tester.pump();
      expect(results, isEmpty);
      expect(find.text('Saving your choice...'), findsOneWidget);
      saved.complete(_yes);
      await tester.pumpAndSettle();
      expect(results, [true]);
      expect(consent.saves, [true]);
      expect(dialog, findsNothing);
    });

    for (final isSaved in [true, false]) {
      testWidgets('it cannot be left while the choice is on its way, which '
          '${isSaved ? 'arrives' : 'fails'}', (tester) async {
        open(FakeAiConsent());
        final saved = Completer<AiProcessingConsent>();
        consent.onSave = (_) => saved.future;
        final results = await launch(tester);
        await tap(tester, allow);
        await tester.pump();
        await tap(tester, notNow);
        await tester.binding.handlePopRoute();
        await tester.tapAt(const Offset(5, 5));
        await tester.pump(const Duration(milliseconds: 300));
        expect(dialog, findsOneWidget);
        expect(results, isEmpty);

        if (isSaved) {
          saved.complete(_yes);
          await tester.pumpAndSettle();
          expect(results, [true]);
          return;
        }
        // It says so, and both buttons work again.
        saved.completeError(TimeoutException('offline'));
        await tester.pumpAndSettle();
        final failure = find.textContaining('Could not verify or save');
        expect(failure, findsOneWidget);
        expect(results, isEmpty);
        consent.onSave = null;
        await tap(tester, allow);
        await tester.pumpAndSettle();
        expect(results, [true]);
      });
    }

    testWidgets('Settings can store a no as well', (tester) async {
      open(FakeAiConsent());
      consent.onSave = (_) async => throw TimeoutException('offline');
      final results = await launch(tester, canDeny: true);
      expect(notNow, findsNothing);
      await tap(tester, deny);
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget, reason: 'the server did not get it');
      expect(state().choice, isNull);

      consent.onSave = null;
      await tap(tester, deny);
      await tester.pumpAndSettle();
      expect(results, [false]);
      expect(consent.saves, [false, false]);
      expect(state().choice, isFalse);
    });

    testWidgets('only an account that has not decided is asked in passing', (
      tester,
    ) async {
      Future<void> ask(FakeAiConsent account) async {
        open(account);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            key: UniqueKey(),
            container: container,
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Consumer(
                builder: (context, ref, _) => TextButton(
                  onPressed: () => askAboutAiProcessing(context, ref),
                  child: const Text('AI'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('AI'));
        await tester.pumpAndSettle();
      }

      for (final decided in [true, false]) {
        await ask(FakeAiConsent(decided));
        expect(dialog, findsNothing);
      }
      // It stays quiet when nobody can tell, instead of asking by mistake.
      await ask(FakeAiConsent()..onRead = () async => throw StateError('down'));
      expect(dialog, findsNothing);
      expect(find.textContaining('Could not verify'), findsNothing);

      await ask(FakeAiConsent());
      expect(dialog, findsOneWidget);
      await tap(tester, deny);
      await tester.pumpAndSettle();
      expect(consent.saves, [false]);
    });

    testWidgets('it does not open while the choice cannot be read', (
      tester,
    ) async {
      open(FakeAiConsent()..onRead = () async => throw StateError('down'));
      expect(await launch(tester), [false]);
      expect(dialog, findsNothing);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    });

    testWidgets('it waits for a slow answer although nothing else watches the '
        'choice', (tester) async {
      final answer = Completer<AiProcessingConsent?>();
      consent = FakeAiConsent()..onRead = () => answer.future;
      container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(TestConsentAuth.new),
          aiProcessingConsentRepositoryProvider.overrideWithValue(consent),
        ],
      );
      addTearDown(container.dispose);
      final results = await launch(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(results, isEmpty);
      answer.complete(_yes);
      await tester.pumpAndSettle();
      expect(results, [true]);
    });

    testWidgets('two inputs started at once are asked once and only the first '
        'goes on', (tester) async {
      open(FakeAiConsent());
      Future<bool>? first;
      Future<bool>? duplicate;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () {
                    first = ensureAiProcessingConsent(context, ref);
                    duplicate = ensureAiProcessingConsent(context, ref);
                  },
                  child: const Text('Two captures'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Two captures'));
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget);
      expect(await duplicate, isFalse);
      await tap(tester, allow);
      await tester.pumpAndSettle();
      expect(await first, isTrue);
      expect(consent.saves, [true]);
    });

    for (final isSaving in [true, false]) {
      testWidgets('signing in as somebody else closes it'
          '${isSaving ? ' while it saves' : ''} and decides nothing for '
          'them', (tester) async {
        open(FakeAiConsent());
        final saved = Completer<AiProcessingConsent>();
        consent.onSave = (_) => saved.future;
        final results = await launch(tester);
        if (isSaving) {
          await tap(tester, allow);
          await tester.pump();
        }
        setActor('B');
        await tester.pumpAndSettle();
        expect(results, [false]);
        expect(dialog, findsNothing);
        saved.complete(_yes);
        await tester.pumpAndSettle();
        expect(state().mayProcess, isFalse);
        expect(consent.device['B'], isNull);
        expect(consent.saves, isSaving ? [true] : isEmpty);
      });
    }

    for (final size in const [Size(375, 667), Size(667, 375)]) {
      testWidgets('at $size a no is in view like a yes, without scrolling', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        open(FakeAiConsent());
        final results = await launch(tester, canDeny: true);
        expect(allow.hitTestable(), findsOneWidget);
        await tester.tap(deny.hitTestable());
        await tester.pumpAndSettle();
        expect(results, [false]);
        expect(tester.takeException(), isNull);
      });
    }

    for (final locale in AppLocalizations.supportedLocales) {
      testWidgets('in $locale its buttons are reachable on a small phone with '
          'large text', (tester) async {
        tester.view.physicalSize = const Size(320, 600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        open(FakeAiConsent());
        final results = await launch(tester, scale: 2.5, locale: locale);
        final texts = lookupAppLocalizations(locale);
        expect(find.text(texts.aiConsentDataDisclosure), findsOneWidget);
        expect(find.text(texts.aiConsentChoiceDisclosure), findsOneWidget);
        await tap(tester, find.text(texts.aiConsentNotNow));
        await tester.pumpAndSettle();
        expect(results, [false]);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
