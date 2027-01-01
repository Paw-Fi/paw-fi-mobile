import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection.dart';
import 'package:moneko/shared/widgets/date_period_selector.dart';

void main() {
  testWidgets('disabled future period has no tap action', (tester) async {
    var selections = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatePeriodSelector(
            mode: HomePeriodMode.daily,
            selectedDate: DateTime(2026, 7, 26),
            now: DateTime(2026, 7, 26),
            financialMonthStartDay: 1,
            onDateSelected: (_) => selections += 1,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('Jul 27, unavailable'));
    expect(selections, 0);
  });

  testWidgets('tapping a valid day invokes callback once', (tester) async {
    final selections = <DateTime>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatePeriodSelector(
            mode: HomePeriodMode.daily,
            selectedDate: DateTime(2026, 7, 26),
            now: DateTime(2026, 7, 26),
            financialMonthStartDay: 1,
            onDateSelected: selections.add,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('Jul 25'));
    expect(selections, [DateTime(2026, 7, 25)]);
  });

  testWidgets(
    'requires a deliberate drag before snapping to a 7-day page boundary',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 350,
              child: DatePeriodSelector(
                mode: HomePeriodMode.daily,
                selectedDate: DateTime(2026, 7, 26),
                now: DateTime(2026, 7, 26),
                financialMonthStartDay: 1,
                onDateSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final listFinder = find.byType(Scrollable);
      expect(listFinder, findsOneWidget);

      final state = tester.state(listFinder);
      final scrollPosition = (state as ScrollableState).position;
      const pageExtent = 350.0; // 7 items * 50px

      final initialOffset = scrollPosition.pixels;

      // A short drag beyond half a page remains on the current page.
      await tester.drag(listFinder, const Offset(200, 0));
      await tester.pumpAndSettle();

      expect(scrollPosition.pixels, initialOffset);

      // A larger swipe advances to the previous 7-day page.
      await tester.drag(listFinder, const Offset(250, 0));
      await tester.pumpAndSettle();

      expect(scrollPosition.pixels, initialOffset - pageExtent);

      // Drag left (swipe left) to snap back to the original 7-day page.
      await tester.drag(listFinder, const Offset(-250, 0));
      await tester.pumpAndSettle();

      expect(scrollPosition.pixels, initialOffset);

      // Drag left (swipe left) to Page 1 (future 7 days)
      await tester.drag(listFinder, const Offset(-250, 0));
      await tester.pumpAndSettle();

      expect(scrollPosition.pixels, initialOffset + pageExtent);

      // Attempting to drag left again cannot advance past Page 1 (maxScrollExtent)
      await tester.drag(listFinder, const Offset(-250, 0));
      await tester.pumpAndSettle();

      expect(scrollPosition.pixels, initialOffset + pageExtent);
    },
  );

  testWidgets(
    'new user stays on current period followed by six disabled periods',
    (tester) async {
      final now = DateTime(2026, 7, 26);
      List<DateTime>? visiblePeriods;

      Widget buildSelector(DateTime? minimumAvailableDate) {
        return MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 350,
              child: DatePeriodSelector(
                mode: HomePeriodMode.daily,
                selectedDate: now,
                now: now,
                financialMonthStartDay: 1,
                minimumAvailableDate: minimumAvailableDate,
                onVisiblePeriodsChanged: (periods) => visiblePeriods = periods,
                onDateSelected: (_) {},
              ),
            ),
          ),
        );
      }

      // The minimum date can arrive after the selector has restored its initial
      // position, as happens when returning to Home while user data refreshes.
      await tester.pumpWidget(buildSelector(null));
      await tester.pumpAndSettle();
      await tester.pumpWidget(buildSelector(now));
      await tester.pumpAndSettle();

      expect(visiblePeriods, hasLength(7));
      expect(visiblePeriods!.first, now);
      expect(visiblePeriods!.last, DateTime(2026, 8, 1));

      final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
      final settledOffset = scrollable.position.pixels;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(scrollable.position.pixels, settledOffset);
      expect(find.bySemanticsLabel('Jul 25'), findsNothing);
    },
  );

  testWidgets(
    'preview range shows a disabled future month after five past and current months',
    (tester) async {
      final now = DateTime(2026, 7, 26);
      List<DateTime>? visiblePeriods;
      final selections = <DateTime>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DatePeriodSelector(
              mode: HomePeriodMode.monthly,
              selectedDate: now,
              now: now,
              financialMonthStartDay: 1,
              minimumAvailableDate: DateTime(2026, 2, 26),
              maximumAvailableDate: DateTime(2026, 8, 26),
              onVisiblePeriodsChanged: (periods) => visiblePeriods = periods,
              onDateSelected: selections.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(visiblePeriods, <DateTime>[
        DateTime(2026, 2, 1),
        DateTime(2026, 3, 1),
        DateTime(2026, 4, 1),
        DateTime(2026, 5, 1),
        DateTime(2026, 6, 1),
        DateTime(2026, 7, 1),
        DateTime(2026, 8, 1),
      ]);

      await tester.tap(find.bySemanticsLabel('Aug, unavailable'));
      expect(selections, isEmpty);
    },
  );

  testWidgets('handles an unavailable range without throwing', (tester) async {
    final now = DateTime(2026, 7, 26);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 350,
            child: DatePeriodSelector(
              mode: HomePeriodMode.daily,
              selectedDate: now,
              now: now,
              financialMonthStartDay: 1,
              minimumAvailableDate: now.add(const Duration(days: 1)),
              maximumAvailableDate: now,
              onDateSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'monthly mode renders budget percentage status inside circle when status provided',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DatePeriodSelector(
              mode: HomePeriodMode.monthly,
              selectedDate: DateTime(2026, 7, 15),
              now: DateTime(2026, 7, 26),
              financialMonthStartDay: 15,
              statusForPeriod: (period) => const DatePeriodRingStatus(
                progress: 0.7,
                color: Colors.amber,
                percentage: 70,
              ),
              onDateSelected: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('70%'), findsWidgets);
    },
  );

  testWidgets('monthly ring animates progress and color changes', (
    tester,
  ) async {
    var ringColor = Colors.amber;

    Widget buildSelector() {
      return MaterialApp(
        home: Scaffold(
          body: DatePeriodSelector(
            mode: HomePeriodMode.monthly,
            selectedDate: DateTime(2026, 7, 1),
            now: DateTime(2026, 7, 26),
            financialMonthStartDay: 1,
            statusForPeriod: (_) => DatePeriodRingStatus(
              progress: 0.7,
              color: ringColor,
              percentage: 70,
            ),
            onDateSelected: (_) {},
          ),
        ),
      );
    }

    await tester.pumpWidget(buildSelector());
    await tester.pump(); // Complete the selector's initial post-frame scroll.
    var indicator = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator).first,
    );
    expect(indicator.value, 0);

    await tester.pump(const Duration(milliseconds: 225));
    indicator = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator).first,
    );
    expect(indicator.value, greaterThan(0));
    expect(indicator.value, lessThan(0.7));

    await tester.pumpAndSettle();
    indicator = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator).first,
    );
    expect(indicator.value, 0.7);
    expect(indicator.color, Colors.amber);

    ringColor = Colors.blue;
    await tester.pumpWidget(buildSelector());
    await tester.pump(const Duration(milliseconds: 225));
    indicator = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator).first,
    );
    expect(indicator.color, isNot(Colors.amber));
    expect(indicator.color, isNot(Colors.blue));

    await tester.pumpAndSettle();
    indicator = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator).first,
    );
    expect(indicator.color, Colors.blue);
  });

  testWidgets(
    'monthly mode renders zero percent instead of the cycle start day',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DatePeriodSelector(
              mode: HomePeriodMode.monthly,
              selectedDate: DateTime(2026, 7, 1),
              now: DateTime(2026, 7, 26),
              financialMonthStartDay: 1,
              statusForPeriod: (_) => const DatePeriodRingStatus(
                progress: 0,
                color: Colors.grey,
                percentage: 0,
              ),
              onDateSelected: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('0%'), findsWidgets);
      expect(find.text('1'), findsNothing);
    },
  );

  testWidgets(
    'reports the snapped seven-period viewport independently of selection',
    (tester) async {
      List<DateTime>? visiblePeriods;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DatePeriodSelector(
              mode: HomePeriodMode.monthly,
              selectedDate: DateTime(2026, 3, 1),
              now: DateTime(2026, 7, 26),
              financialMonthStartDay: 1,
              onVisiblePeriodsChanged: (periods) => visiblePeriods = periods,
              onDateSelected: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(visiblePeriods, hasLength(7));
      expect(visiblePeriods, contains(DateTime(2026, 7, 1)));
    },
  );

  testWidgets('a month with unknown progress shows no percentage, never 0%', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DatePeriodSelector(
            mode: HomePeriodMode.monthly,
            selectedDate: DateTime(2026, 7, 1),
            now: DateTime(2026, 7, 26),
            financialMonthStartDay: 1,
            statusForPeriod: (_) => const DatePeriodRingStatus(
              progress: 0,
              color: Colors.grey,
              isUnknown: true,
            ),
            onDateSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('0%'), findsNothing);
    expect(find.text('–'), findsWidgets);
    final indicator = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator).first,
    );
    expect(indicator.value, 0);
  });

  group('year shelves', () {
    final shelves = find.byKey(const ValueKey('date-period-shelves'));

    Future<void> pumpStrip(
      WidgetTester tester, {
      required DateTime now,
      DateTime? selectedDate,
      HomePeriodMode mode = HomePeriodMode.monthly,
      int financialMonthStartDay = 1,
      Locale locale = const Locale('en'),
      ValueChanged<DateTime>? onDateSelected,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: [locale],
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 420,
                child: DatePeriodSelector(
                  key: ValueKey(now),
                  mode: mode,
                  selectedDate: selectedDate ?? now,
                  now: now,
                  financialMonthStartDay: financialMonthStartDay,
                  onDateSelected: onDateSelected ?? (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    double shelvesOpacity(WidgetTester tester) =>
        tester.widget<AnimatedOpacity>(shelves).opacity;

    final card = find.byKey(const ValueKey('date-period-selected-card'));
    Rect selectedCard(WidgetTester tester) => tester.getRect(card);

    testWidgets('names both years where they meet', (tester) async {
      await pumpStrip(tester, now: DateTime(2027, 1, 1));

      expect(shelvesOpacity(tester), 1);
      // August to December, then January and February.
      expect(tester.getTopLeft(find.text('2026')).dx, lessThan(60));
      expect(tester.getTopLeft(find.text('2027')).dx, greaterThan(300));
    });

    testWidgets('shows no year while only this year is in view', (
      tester,
    ) async {
      await pumpStrip(tester, now: DateTime(2027, 8, 20));
      expect(shelvesOpacity(tester), 0);

      // Swiping back to last year brings its name.
      await tester.drag(find.byType(Scrollable), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(shelvesOpacity(tester), 1);
      expect(find.text('2026'), findsOneWidget);
    });

    testWidgets('keeps the year in view while its months are swiped', (
      tester,
    ) async {
      await pumpStrip(tester, now: DateTime(2027, 1, 1));
      await tester.drag(find.byType(Scrollable), const Offset(300, 0));
      await tester.pumpAndSettle();

      // January to July 2026 fill the strip.
      expect(find.text('2027'), findsNothing);
      expect(tester.getTopLeft(find.text('2026')).dx, lessThan(60));
      expect(find.bySemanticsLabel('March 2026'), findsOneWidget);

      final gesture = await tester.startGesture(const Offset(200, 40));
      await gesture.moveBy(const Offset(-30, 0));
      await gesture.moveBy(const Offset(-70, 0));
      await tester.pump();
      expect(tester.getTopLeft(find.text('2026')).dx, lessThan(60));
      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('a financial cycle belongs to the year it starts in', (
      tester,
    ) async {
      await pumpStrip(
        tester,
        now: DateTime(2027, 1, 5),
        selectedDate: DateTime(2026, 12, 15),
        financialMonthStartDay: 15,
      );

      expect(
        tester.getTopLeft(find.text('2027')).dx,
        greaterThan(tester.getCenter(find.text('Dec')).dx),
      );
    });

    testWidgets('the selected card slides to the new month', (tester) async {
      final now = DateTime(2027, 1, 1);
      await pumpStrip(tester, now: now);
      final from = selectedCard(tester).left;

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 420,
                child: DatePeriodSelector(
                  key: ValueKey(now),
                  mode: HomePeriodMode.monthly,
                  selectedDate: DateTime(2026, 9),
                  now: now,
                  financialMonthStartDay: 1,
                  onDateSelected: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 60));
      final between = selectedCard(tester).left;
      await tester.pumpAndSettle();
      final to = selectedCard(tester).left;

      expect(between, lessThan(from));
      expect(between, greaterThan(to));
      // Four months of a seventh of the strip each.
      expect(from - to, moreOrLessEquals(4 * 60, epsilon: 0.5));
    });

    testWidgets('days are grouped and named by month', (tester) async {
      await pumpStrip(
        tester,
        mode: HomePeriodMode.daily,
        now: DateTime(2027, 1, 1),
      );
      expect(find.text('December 2026'), findsOneWidget);
      expect(find.textContaining('Jan'), findsOneWidget);
      expect(find.bySemanticsLabel('Dec 31, 2026'), findsOneWidget);

      await pumpStrip(
        tester,
        mode: HomePeriodMode.daily,
        now: DateTime(2027, 7, 20),
      );
      expect(shelvesOpacity(tester), 1);
      expect(find.text('July'), findsOneWidget);
    });

    testWidgets('keeps its months when the screen turns', (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Widget strip(double width) => MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: DatePeriodSelector(
                mode: HomePeriodMode.monthly,
                selectedDate: DateTime(2027, 1, 1),
                now: DateTime(2027, 1, 1),
                financialMonthStartDay: 1,
                onDateSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(strip(390));
      await tester.pumpAndSettle();

      // Already right in the first frame, and after everything settled.
      for (final width in [840.0, 390.0]) {
        await tester.pumpWidget(strip(width));
        expect(find.text('2026'), findsOneWidget);
        expect(find.text('2027'), findsOneWidget);
        await tester.pumpAndSettle();
        expect(find.text('2026'), findsOneWidget);
        expect(
          tester.getCenter(find.text('Aug')).dx,
          moreOrLessEquals(width / 14, epsilon: 1),
        );
      }

      // A swipe in the new width still snaps to whole pages.
      await tester.pumpWidget(strip(840));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(Scrollable), const Offset(600, 0));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.text('Jan')).dx,
        moreOrLessEquals(840 / 14, epsilon: 1),
      );
    });

    for (final theme in [AppTheme.lightTheme(), AppTheme.darkTheme()]) {
      testWidgets('looks like the other cards in ${theme.brightness.name}', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: DatePeriodSelector(
                mode: HomePeriodMode.monthly,
                selectedDate: DateTime(2026, 12),
                now: DateTime(2027, 1, 1),
                financialMonthStartDay: 1,
                onDateSelected: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        Color colorIn(Finder parent) =>
            (tester
                        .widget<DecoratedBox>(
                          find
                              .descendant(
                                of: parent,
                                matching: find.byType(DecoratedBox),
                              )
                              .first,
                        )
                        .decoration
                    as BoxDecoration)
                .color!;
        final shelf = colorIn(shelves);
        expect(shelf, theme.colorScheme.cardSurface);
        // The selected month stands out on its card, and without one.
        final selected = colorIn(
          find.ancestor(of: card, matching: find.byType(Stack)).first,
        );
        expect(selected, theme.colorScheme.periodSelectedSurface);
        expect(selected, isNot(shelf));
        expect(selected, isNot(theme.colorScheme.appBackground));
      });
    }

    testWidgets('mirrors in right-to-left languages', (tester) async {
      await pumpStrip(
        tester,
        now: DateTime(2027, 1, 1),
        locale: const Locale('ur'),
      );

      expect(
        tester.getCenter(find.text('2026')).dx,
        greaterThan(tester.getCenter(find.text('2027')).dx),
      );
      expect(selectedCard(tester).center.dx, moreOrLessEquals(90, epsilon: 1));
    });

    testWidgets('writes the year the way the language does', (tester) async {
      await pumpStrip(
        tester,
        now: DateTime(2027, 1, 1),
        locale: const Locale('ja'),
      );
      expect(find.text('2026年'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
