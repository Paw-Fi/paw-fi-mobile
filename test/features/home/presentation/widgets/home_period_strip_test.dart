import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/home_period_strip_provider.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/home/presentation/widgets/home_header_sliver.dart';
import 'package:moneko/features/home/presentation/widgets/home_period_chip.dart';
import 'package:moneko/features/home/presentation/widgets/home_period_strip_sliver.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/date_period_selector.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Repository extends Mock implements HouseholdRepository {}

class _Auth extends Auth {
  @override
  AppUser build() =>
      const AppUser(uid: 'preview-user', email: 'user@example.com');
}

final _now = DateTime(2027, 1, 1);
const _page = PageStorageKey<String>('page');

/// The real top bar over a page with the real strip, on preview data.
Future<ProviderContainer> _pumpHome(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
  Size size = const Size(393, 800),
  double textScale = 1,
  int rows = 30,
  ValueNotifier<Key>? pageKey,
}) async {
  final currentPage = pageKey ?? ValueNotifier<Key>(_page);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  SharedPreferences.setMockInitialValues({
    'home_period_view_feature_seen_v1': true,
  });
  final container = ProviderContainer(
    overrides: [
      authProvider.overrideWith(_Auth.new),
      userProfileProvider('preview-user').overrideWith((_) async => null),
      sharedPreferencesProvider.overrideWithValue(
        await SharedPreferences.getInstance(),
      ),
      householdRepositoryProvider.overrideWithValue(_Repository()),
      preloadedUserHouseholdsProvider('preview-user').overrideWith((_) => []),
      supabaseClientProvider.overrideWithValue(
        SupabaseClient(
          'https://example.test',
          'test-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
      ),
      previewModeProvider.overrideWith(
        (_) => PreviewModeNotifier(initiallyActive: true),
      ),
      homePeriodNowProvider.overrideWithValue(_now),
      homePeriodClockProvider.overrideWithValue(() => _now),
      homePeriodFinancialMonthStartDayProvider.overrideWithValue(1),
      selectedHomeCurrencyCodeProvider.overrideWithValue('USD'),
      mainShellTabIndexProvider.overrideWith((_) => 0),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData(fontFamily: 'Nunito'),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              const HomeHeaderSliver(),
              Expanded(
                child: HomePeriodStripScrollObserver(
                  child: ValueListenableBuilder(
                    valueListenable: currentPage,
                    builder: (context, key, _) => CustomScrollView(
                      key: key,
                      slivers: [
                        const HomePeriodStripSliver(),
                        SliverList.builder(
                          itemCount: rows,
                          itemBuilder: (_, index) =>
                              SizedBox(height: 60, child: Text('row $index')),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

/// Size of a text's letters on screen, after any shrinking to fit.
double _renderedFontSize(WidgetTester tester, Finder text) {
  final box = tester.renderObject<RenderParagraph>(
    find.descendant(of: text, matching: find.byType(RichText)),
  );
  final shrunk = tester.getRect(text).height / box.size.height;
  return box.textScaler.scale(box.text.style!.fontSize!) * shrunk;
}

void main() {
  setUpAll(() async {
    // The test font's letters are all squares, far wider than real ones.
    final font = File('lib/assets/fonts/Nunito.ttf').readAsBytesSync();
    final loader = FontLoader('Nunito')
      ..addFont(Future.value(ByteData.sublistView(font)));
    await loader.load();
  });

  const name = 'Sarah Collins';
  final strip = find.byType(DatePeriodSelector);
  final chip = find.byType(HomePeriodChip);
  final page = find.byKey(_page);

  Future<void> selectSeptember(
    WidgetTester tester,
    ProviderContainer container,
  ) async {
    await container
        .read(homePeriodSelectionProvider('preview-user').notifier)
        .select(DateTime(2026, 9));
    await tester.pumpAndSettle();
  }

  double pageOffset(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(of: page, matching: find.byType(Scrollable)).first,
      )
      .position
      .pixels;

  testWidgets('scrolling folds the strip into the top bar and back', (
    tester,
  ) async {
    final container = await _pumpHome(tester);
    await selectSeptember(tester, container);
    expect(chip, findsNothing);
    expect(find.text(name), findsOneWidget);
    final headerHeight = tester.getSize(find.byType(HomeHeaderSliver)).height;

    await tester.drag(page, const Offset(0, -300));
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: chip, matching: find.textContaining('2026')),
      findsOneWidget,
    );
    expect(find.text(name), findsNothing);
    // Screen readers get the name and the period, and no hidden months.
    expect(find.semantics.byLabel(RegExp(name)), findsOne);
    expect(find.semantics.byLabel('September 2026'), findsOne);
    expect(find.semantics.byLabel('October 2026'), findsNothing);
    // The period needs no row of its own.
    expect(tester.getSize(find.byType(HomeHeaderSliver)).height, headerHeight);

    await tester.drag(page, const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(chip, findsNothing);
    expect(find.text(name), findsOneWidget);
  });

  testWidgets('the strip moves exactly with the page', (tester) async {
    await _pumpHome(tester);
    final stripTop = tester.getTopLeft(strip).dy;
    final rowTop = tester.getTopLeft(find.text('row 5')).dy;

    final gesture = await tester.startGesture(const Offset(200, 600));
    await gesture.moveBy(const Offset(0, -20));
    await gesture.moveBy(const Offset(0, -15));
    await tester.pump();

    final moved = rowTop - tester.getTopLeft(find.text('row 5')).dy;
    expect(moved, greaterThan(0));
    expect(stripTop - tester.getTopLeft(strip).dy, moved);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a tap opens the strip where the user is, a drag closes it', (
    tester,
  ) async {
    final container = await _pumpHome(tester);
    await tester.drag(page, const Offset(0, -500));
    await tester.pumpAndSettle();
    final offset = pageOffset(tester);
    final stripState = tester.state(strip);

    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(pageOffset(tester), offset);
    expect(
      tester.getTopLeft(strip).dy,
      moreOrLessEquals(tester.getTopLeft(page).dy, epsilon: 0.5),
    );
    // A new strip would flash unloaded months while it finds its place.
    expect(tester.state(strip), same(stripState));

    await tester.tap(find.bySemanticsLabel('September 2026').last);
    await tester.pumpAndSettle();
    expect(
      container.read(homePeriodSelectionProvider('preview-user')).selectedDate,
      DateTime(2026, 9),
    );
    expect(pageOffset(tester), offset);
    expect(strip.hitTestable(), findsOneWidget);

    await tester.dragFrom(const Offset(200, 600), const Offset(0, -60));
    await tester.pumpAndSettle();
    expect(
      container.read(homePeriodStripProvider),
      HomePeriodStripState.folded,
    );
    expect(chip, findsOneWidget);
    expect(tester.state(strip), same(stripState));
  });

  testWidgets('a folded strip leaves taps to the page under it', (
    tester,
  ) async {
    final container = await _pumpHome(tester);
    await tester.drag(page, const Offset(0, -500));
    await tester.pumpAndSettle();
    final selected = container.read(
      homePeriodSelectionProvider('preview-user'),
    );

    await tester.tapAt(tester.getTopLeft(page) + const Offset(100, 50));
    await tester.pumpAndSettle();
    expect(
      container.read(homePeriodSelectionProvider('preview-user')),
      selected,
    );
  });

  testWidgets('another tab gets its full top bar', (tester) async {
    final container = await _pumpHome(tester);
    await tester.drag(page, const Offset(0, -300));
    await tester.pumpAndSettle();

    container.read(mainShellTabIndexProvider.notifier).state = 2;
    await tester.pumpAndSettle();
    expect(chip, findsNothing);
    expect(find.text(name), findsOneWidget);

    container.read(mainShellTabIndexProvider.notifier).state = 0;
    await tester.pumpAndSettle();
    expect(chip, findsOneWidget);
  });

  testWidgets('the page never rests with part of the strip gone', (
    tester,
  ) async {
    final container = await _pumpHome(tester);
    Future<void> dragSlowly(double distance) async {
      await tester.timedDrag(
        page,
        Offset(0, distance),
        const Duration(seconds: 1),
      );
      await tester.pumpAndSettle();
    }

    // Not far enough to fold: back to the top.
    await dragSlowly(-45);
    expect(pageOffset(tester), 0);
    expect(strip.hitTestable(), findsOneWidget);

    await dragSlowly(-70);
    expect(pageOffset(tester), HomePeriodStripSliver.height);
    expect(
      container.read(homePeriodStripProvider),
      HomePeriodStripState.folded,
    );

    await tester.drag(page, const Offset(0, -300));
    await tester.pumpAndSettle();
    // Back up, but not far enough to unfold.
    await dragSlowly(pageOffset(tester) - HomePeriodStripSliver.height + 30);
    expect(pageOffset(tester), HomePeriodStripSliver.height);
  });

  testWidgets('a late tap on the leaving chip does not hide the strip', (
    tester,
  ) async {
    final container = await _pumpHome(tester);
    await tester.drag(page, const Offset(0, -300));
    await tester.pumpAndSettle();
    final chipCenter = tester.getCenter(chip);

    await tester.drag(page, const Offset(0, 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(chip, findsOneWidget);
    await tester.tapAt(chipCenter);
    await tester.pump(const Duration(milliseconds: 20));
    await tester.tapAt(chipCenter);
    await tester.pumpAndSettle();

    expect(
      container.read(homePeriodStripProvider),
      HomePeriodStripState.inPage,
    );
    expect(strip.hitTestable(), findsOneWidget);
  });

  testWidgets('each Space comes back where it was left', (tester) async {
    final pageKey = ValueNotifier<Key>(_page);
    addTearDown(pageKey.dispose);
    final container = await _pumpHome(tester, pageKey: pageKey);
    await tester.drag(page, const Offset(0, -500));
    await tester.pumpAndSettle();
    final offset = pageOffset(tester);

    for (var visit = 0; visit < 2; visit++) {
      pageKey.value = const PageStorageKey<String>('another Space');
      await tester.pumpAndSettle();
      expect(
        container.read(homePeriodStripProvider),
        HomePeriodStripState.inPage,
      );
      expect(chip, findsNothing);

      pageKey.value = _page;
      await tester.pumpAndSettle();
      expect(pageOffset(tester), offset);
      expect(
        container.read(homePeriodStripProvider),
        HomePeriodStripState.folded,
      );
    }
  });

  testWidgets('a page too short to scroll keeps its strip', (tester) async {
    final container = await _pumpHome(tester, rows: 2);
    await tester.drag(page, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(
      container.read(homePeriodStripProvider),
      HomePeriodStripState.inPage,
    );
    expect(chip, findsNothing);
  });

  testWidgets('the day view names the full date', (tester) async {
    final container = await _pumpHome(tester);
    final selection = container.read(
      homePeriodSelectionProvider('preview-user').notifier,
    );
    await selection.setMode(HomePeriodMode.daily);
    await selection.select(DateTime(2026, 12, 31));
    await tester.pumpAndSettle();
    await tester.drag(page, const Offset(0, -300));
    await tester.pumpAndSettle();

    expect(find.semantics.byLabel('Dec 31, 2026'), findsOne);
  });

  for (final (locale, size, textScale) in [
    (const Locale('de'), const Size(320, 640), 1.0),
    (const Locale('ru'), const Size(320, 640), 1.6),
    (const Locale('ur'), const Size(360, 720), 1.3),
    (const Locale('zh', 'TW'), const Size(320, 640), 1.0),
    (const Locale('vi'), const Size(375, 667), 2.0),
    (const Locale('en'), const Size(320, 640), 2.0),
    (const Locale('ru'), const Size(320, 640), 2.0),
  ]) {
    testWidgets('the year fits in $locale at ${size.width} x$textScale', (
      tester,
    ) async {
      final container = await _pumpHome(
        tester,
        locale: locale,
        size: size,
        textScale: textScale,
      );
      await selectSeptember(tester, container);
      await tester.drag(page, const Offset(0, -300));
      // Every frame of the change has to fit, not only the last one.
      for (var frame = 0; frame < 25; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.takeException(), isNull);
      }
      await tester.pumpAndSettle();
      final year = find.descendant(
        of: chip,
        matching: find.textContaining('2026'),
      );
      expect(year, findsOneWidget);
      expect(_renderedFontSize(tester, year), greaterThanOrEqualTo(12));
    });
  }
}
