import 'dart:async';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/profile/data/notification_choices_repository.dart';
import 'package:moneko/features/profile/presentation/providers/notification_choice_provider.dart';
import 'package:moneko/features/profile/presentation/widgets/notification_choice_tile.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/l10n/app_localizations_en.dart';
import 'package:moneko/shared/widgets/moneko_settings_tile.dart';
import 'package:skeletonizer/skeletonizer.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user_1', email: 'user@example.com');

  void switchTo(String uid) =>
      state = AppUser(uid: uid, email: '$uid@example.com');
}

class _FakeRepository implements NotificationChoicesRepository {
  String reader = 'user_1';
  String? householdId;
  final reads = <Completer<bool>>[];
  final writes = <(bool, Completer<void>)>[];

  @override
  Future<bool> isEnabled(String userId, {String? householdId}) {
    expect((userId, householdId), (reader, this.householdId));
    reads.add(Completer<bool>());
    return reads.last.future;
  }

  @override
  Future<void> setEnabled(String userId, bool enabled, {String? householdId}) {
    expect((userId, householdId), (reader, this.householdId));
    writes.add((enabled, Completer<void>()));
    return writes.last.$2.future;
  }
}

void main() {
  final strings = AppLocalizationsEn();
  final tile = find.byType(NotificationChoiceTile);
  final toggle = find.byType(AdaptiveSwitch);
  final placeholder = find.byWidgetPredicate((w) => w is Skeletonizer);
  late _FakeRepository repository;
  late ProviderContainer container;

  AdaptiveSwitch shown(WidgetTester tester) => tester.widget(toggle);

  Future<void> pump(
    WidgetTester tester, {
    bool isOpen = true,
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) => tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: locale,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: isOpen
              ? NotificationChoiceTile(householdId: repository.householdId)
              : const Text('Home'),
        ),
      ),
    ),
  );

  setUp(() {
    repository = _FakeRepository();
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_TestAuth.new),
        notificationChoicesRepositoryProvider.overrideWithValue(repository),
      ],
    );
    addTearDown(container.dispose);
  });

  testWidgets('shows no choice before the server has told it', (tester) async {
    await pump(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Reminders to log spending'), findsOneWidget);
    expect(placeholder, findsOneWidget);
    expect(toggle.hitTestable(), findsNothing);
    final height = tester.getSize(tile).height;

    repository.reads.single.complete(false);
    await tester.pumpAndSettle();
    expect(placeholder, findsNothing);
    expect(shown(tester).value, isFalse);
    expect(tester.getSize(tile).height, height, reason: 'nothing jumps');
  });

  testWidgets('switches at once and only once while it is being saved', (
    tester,
  ) async {
    await pump(tester);
    repository.reads.single.complete(true);
    await tester.pumpAndSettle();
    expect(shown(tester).value, isTrue);

    await tester.tap(toggle);
    await tester.pump();
    expect(shown(tester).value, isFalse);
    expect(shown(tester).onChanged, isNull);
    await tester.tap(toggle, warnIfMissed: false);
    expect(repository.writes.map((write) => write.$1), [false]);

    repository.writes.single.$2.complete();
    await tester.pumpAndSettle();
    expect(shown(tester).value, isFalse);
    expect(shown(tester).onChanged, isNotNull);
  });

  testWidgets('goes back and says so when it could not be saved', (
    tester,
  ) async {
    await pump(tester);
    repository.reads.single.complete(true);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pump();
    repository.writes.single.$2.completeError(TimeoutException('offline'));
    await tester.pumpAndSettle();
    expect(shown(tester).value, isTrue);
    expect(shown(tester).onChanged, isNotNull);
    expect(find.text(strings.failedToUpdateAppSetting), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });

  testWidgets('a save that fails after somebody else signed in leaves their '
      'choice alone', (tester) async {
    await pump(tester);
    repository.reads.single.complete(true);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pump();

    repository.reader = 'user_2';
    (container.read(authProvider.notifier) as _TestAuth).switchTo('user_2');
    await tester.pump();
    repository.reads.last.complete(false);
    await tester.pumpAndSettle();
    expect(repository.reads, hasLength(2));

    repository.writes.single.$2.completeError(TimeoutException('offline'));
    await tester.pumpAndSettle();
    expect(shown(tester).value, isFalse);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });

  testWidgets('can be loaded again when that failed', (tester) async {
    await pump(tester);
    repository.reads.single.completeError(TimeoutException('offline'));
    await tester.pumpAndSettle();
    expect(toggle, findsNothing, reason: 'neither on nor off is known');
    await tester.tap(find.text(strings.retry));
    await tester.pump();
    repository.reads.last.complete(true);
    await tester.pumpAndSettle();
    expect(repository.reads, hasLength(2));
    expect(shown(tester).value, isTrue);
    expect(find.text(strings.retry), findsNothing);
  });

  for (final isSaved in [true, false]) {
    testWidgets('leaving the settings does not interrupt a save that '
        '${isSaved ? 'works' : 'fails'}', (tester) async {
      await pump(tester);
      repository.reads.single.complete(true);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pump();
      await pump(tester, isOpen: false);
      await tester.pumpAndSettle();
      if (isSaved) {
        repository.writes.single.$2.complete();
      } else {
        repository.writes.single.$2.completeError(StateError('refused'));
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await pump(tester);
      await tester.pump();
      expect(repository.reads, hasLength(2), reason: 'read anew');
      repository.reads.last.complete(!isSaved);
      await tester.pumpAndSettle();
      expect(shown(tester).value, !isSaved);
      expect(container.exists(notificationChoiceProvider(null)), isTrue);
    });
  }

  testWidgets('for a Space it is about what the others enter there', (
    tester,
  ) async {
    repository.householdId = 'space_1';
    await pump(tester);
    repository.reads.single.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('Transactions by others'), findsOneWidget);
    expect(find.text('Reminders to log spending'), findsNothing);

    await tester.tap(toggle);
    await tester.pump();
    expect(shown(tester).value, isFalse);
    expect(repository.writes.map((write) => write.$1), [false]);
    repository.writes.single.$2.complete();
    await tester.pumpAndSettle();
    expect(shown(tester).value, isFalse);
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('in $locale the label is readable on a small phone, also with '
        'large text', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final householdId in [null, 'space_1']) {
        repository
          ..householdId = householdId
          ..reads.clear();
        for (final textScale in [1.0, 2.0]) {
          await pump(tester, locale: locale, textScale: textScale);
          for (final read in repository.reads) {
            if (!read.isCompleted) read.complete(true);
          }
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final label = tester.widget<MonekoSettingsTile>(
            find.byType(MonekoSettingsTile),
          );
          final english = householdId == null
              ? strings.loggingRemindersTitle
              : strings.transactionsByOthersTitle;
          expect(label.label == english, locale.languageCode == 'en');
          final text = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.text(label.label),
              matching: find.byType(RichText),
            ),
          );
          expect(text.didExceedMaxLines, isFalse);
          final [textRect, toggleRect, tileRect] = [
            tester.getRect(find.text(label.label)),
            tester.getRect(toggle),
            tester.getRect(tile),
          ];
          expect(textRect.overlaps(toggleRect), isFalse);
          expect(tileRect.contains(textRect.topLeft), isTrue);
          expect(textRect.bottom, lessThanOrEqualTo(tileRect.bottom));
          // The switch stands where a line ends.
          expect(toggleRect.center.dx < 160, locale.languageCode == 'ur');
        }
      }
    });
  }

  testWidgets('a screen reader hears what the switch is for', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    repository.reads.single.complete(true);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Reminders to log spending')),
      matchesSemantics(
        label: 'Reminders to log spending',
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
}
