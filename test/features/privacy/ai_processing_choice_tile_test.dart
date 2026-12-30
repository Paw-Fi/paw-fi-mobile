import 'dart:async';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_choice_tile.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/l10n/app_localizations_en.dart';
import 'package:skeletonizer/skeletonizer.dart';

import '../../helpers/fake_ai_consent.dart';
import 'ai_processing_consent_test.dart' show TestConsentAuth;

/// The row in Settings that lets the account decide about AI.
void main() {
  final strings = AppLocalizationsEn();
  final tile = find.byType(AiProcessingChoiceTile);
  final toggle = find.byType(AdaptiveSwitch);
  final placeholder = find.byWidgetPredicate((w) => w is Skeletonizer);
  final dialog = find.byType(AiProcessingConsentDialog);
  late FakeAiConsent consent;
  late ProviderContainer container;

  AdaptiveSwitch shown(WidgetTester tester) => tester.widget(toggle);
  bool? choice() => container.read(aiProcessingConsentProvider).choice;

  Future<void> pump(
    WidgetTester tester,
    FakeAiConsent account, {
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) async {
    consent = account;
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(TestConsentAuth.new),
        aiProcessingConsentRepositoryProvider.overrideWithValue(consent),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          key: UniqueKey(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: locale,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const Scaffold(
            body: SingleChildScrollView(child: AiProcessingChoiceTile()),
          ),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, Finder button) async {
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> letToastEnd(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  }

  testWidgets('shows no choice before the account has told it', (tester) async {
    final answer = Completer<AiProcessingConsent?>();
    await pump(tester, FakeAiConsent()..onRead = () => answer.future);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(strings.aiProcessingTitle), findsOneWidget);
    expect(placeholder, findsOneWidget);
    expect(toggle.hitTestable(), findsNothing);
    final height = tester.getSize(tile).height;

    answer.complete(const AiProcessingConsent(isAllowed: false));
    await tester.pumpAndSettle();
    expect(placeholder, findsNothing);
    expect(shown(tester).value, isFalse);
    expect(tester.getSize(tile).height, height, reason: 'nothing jumps');
  });

  testWidgets('turning AI off counts at once and needs no question', (
    tester,
  ) async {
    await pump(tester, FakeAiConsent(true));
    await tester.pumpAndSettle();
    expect(shown(tester).value, isTrue);
    final saved = Completer<AiProcessingConsent>();
    consent.onSave = (_) => saved.future;

    await tester.tap(toggle);
    await tester.pump();
    expect(dialog, findsNothing);
    expect(shown(tester).value, isFalse);
    expect(shown(tester).onChanged, isNull);
    expect(container.read(aiProcessingConsentProvider).mayProcess, isFalse);

    saved.complete(const AiProcessingConsent(isAllowed: false));
    await tester.pumpAndSettle();
    expect(shown(tester).value, isFalse);
    expect(shown(tester).onChanged, isNotNull);
    expect(consent.saves, [false]);
  });

  testWidgets('it goes back and says so when the server did not get it', (
    tester,
  ) async {
    await pump(tester, FakeAiConsent(true));
    await tester.pumpAndSettle();
    consent.onSave = (_) async => throw TimeoutException('offline');
    await tap(tester, toggle);
    expect(shown(tester).value, isTrue);
    expect(find.text(strings.failedToUpdateAppSetting), findsOneWidget);
    await letToastEnd(tester);
  });

  testWidgets('turning AI on explains first what is sent', (tester) async {
    await pump(tester, FakeAiConsent(false));
    await tester.pumpAndSettle();
    await tap(tester, toggle);
    expect(find.text(strings.aiConsentDataDisclosure), findsOneWidget);
    expect(shown(tester).value, isFalse, reason: 'not allowed yet');

    await tap(tester, find.text(strings.aiConsentNotNow));
    expect(choice(), isFalse);
    expect(consent.saves, isEmpty);

    await tap(tester, toggle);
    await tap(tester, find.text(strings.aiConsentAllow));
    expect(consent.saves, [true]);
    expect(shown(tester).value, isTrue);
  });

  testWidgets('an account that was never asked can say no as well', (
    tester,
  ) async {
    await pump(tester, FakeAiConsent());
    await tester.pumpAndSettle();
    expect(toggle, findsNothing, reason: 'neither on nor off');
    await tap(tester, find.text(strings.notSet));
    await tap(tester, find.text(strings.aiConsentDeny));
    expect(consent.saves, [false]);
    expect(shown(tester).value, isFalse);
  });

  testWidgets('it can be loaded again when that failed', (tester) async {
    await pump(
      tester,
      FakeAiConsent(true)..onRead = () async => throw StateError('offline'),
    );
    await tester.pumpAndSettle();
    expect(toggle, findsNothing, reason: 'neither on nor off is known');
    consent.onRead = null;
    await tap(tester, find.text(strings.retry));
    expect(shown(tester).value, isTrue);
    expect(find.text(strings.retry), findsNothing);
  });

  testWidgets('opening it shows what another device decided meanwhile', (
    tester,
  ) async {
    await pump(
      tester,
      FakeAiConsent(false)
        ..device['A'] = const AiProcessingConsent(isAllowed: true),
    );
    await tester.pumpAndSettle();
    expect(shown(tester).value, isFalse);
  });

  testWidgets('a screen reader hears what the switch is for', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, FakeAiConsent(true));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text(strings.aiProcessingTitle)),
      matchesSemantics(
        label:
            '${strings.aiProcessingTitle}\n${strings.aiProcessingDescription}',
        hasToggledState: true,
        isToggled: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
        hasFocusAction: true,
        isFocusable: true,
      ),
    );
    semantics.dispose();
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('in $locale it is readable on a small phone, also with large '
        'text', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final texts = lookupAppLocalizations(locale);
      for (final isAllowed in [true, null]) {
        for (final textScale in [1.0, 2.0]) {
          await pump(
            tester,
            FakeAiConsent(isAllowed),
            locale: locale,
            textScale: textScale,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final end = tester.getRect(
            isAllowed == null ? find.text(texts.notSet) : toggle,
          );
          for (final text in [
            texts.aiProcessingTitle,
            texts.aiProcessingDescription,
          ]) {
            expect(tester.getRect(find.text(text)).overlaps(end), isFalse);
          }
        }
      }
    });
  }
}
