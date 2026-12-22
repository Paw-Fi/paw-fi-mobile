import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/presentation/pages/pockets_page.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_plan_exists_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/pockets_grid_section.dart';
import 'package:moneko/features/pockets/presentation/widgets/pockets_header_card.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _GuestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: '', email: '');
}

class _Repository extends Mock implements HouseholdRepository {}

class _Households extends UserHouseholdsNotifier {
  _Households(Ref ref) : super(_Repository(), '', ref);

  @override
  Future<void> load() async => state = const AsyncData([]);
}

/// A loaded month whose plan total identifies the period it belongs to.
class _Plan extends PocketsNotifier {
  _Plan(super.ref, super.params, {required double total}) {
    state = state.copyWith(
      isLoading: false,
      currency: 'MYR',
      periodMonth: params.normalizedPeriodMonth,
      financialMonthStartDay: params.normalizedFinancialMonthStartDay,
      totalBudget: total,
      savedTotalBudget: total,
    );
  }

  @override
  Future<void> load({bool bypassCache = false, bool force = false}) async {}
}

void main() {
  setUpAll(() => initializeDateFormatting());

  // 19 Dec 2026: with start day 29 the current cycle is 29 Nov - 28 Dec.
  final now = DateTime(2026, 12, 19, 10);

  Future<({ProviderContainer container, List<DateTime?> asked})> pumpPockets(
    WidgetTester tester, {
    required int startDay,
    required DateTime? plannedPeriod,
    DateTime? requestedMonth,
    Future<void>? answerAfter,
    bool cachedNoPlan = false,
  }) async {
    SharedPreferences.setMockInitialValues({
      'onboarding_tour_completed_pockets_budget_header_v1': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final asked = <DateTime?>[];
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_GuestAuth.new),
        userHouseholdsProvider('').overrideWith(_Households.new),
        previewModeProvider.overrideWith(
          (ref) => PreviewModeNotifier(initiallyActive: true),
        ),
        sharedPreferencesProvider.overrideWithValue(prefs),
        localTransactionRevisionProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        financialMonthStartDayProvider.overrideWithValue(startDay),
        appPreferredTimezoneProvider.overrideWithValue('UTC'),
        selectedHomeCurrencyCodeProvider.overrideWithValue('MYR'),
        pocketWallClockProvider.overrideWithValue(() => now),
        pocketPlanExistsProvider.overrideWith((ref, params) async* {
          asked.add(params.normalizedPeriodMonth);
          // An out-of-date answer from this device, before the server's.
          if (cachedNoPlan) {
            yield const PocketPlanExistence(exists: false, isSettled: false);
          }
          if (answerAfter != null) await answerAfter;
          yield PocketPlanExistence(
            exists:
                plannedPeriod != null &&
                params.normalizedPeriodMonth == plannedPeriod,
            isSettled: true,
          );
        }),
        pocketsProvider.overrideWith(
          (ref, params) => _Plan(
            ref,
            params,
            total: params.normalizedPeriodMonth == plannedPeriod ? 6050 : 6155,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(mainShellTabIndexProvider.notifier).state = 2;
    if (requestedMonth != null) {
      container.read(pocketsMonthNavigationProvider.notifier).state = (
        userId: '',
        month: requestedMonth,
      );
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PocketsPage(),
        ),
      ),
    );
    await settle(tester);
    return (container: container, asked: asked);
  }

  PageController controllerOf(WidgetTester tester) =>
      tester.widget<PageView>(find.byType(PageView).first).controller!;

  Finder activeGrid() => find.byWidgetPredicate(
    (widget) => widget is PocketsGridSection && widget.isActiveMonth,
  );

  String activeLabel(WidgetTester tester) => tester
      .widget<Text>(
        find.descendant(
          of: activeGrid(),
          matching: find.byKey(const ValueKey('pockets-header-month-label')),
        ),
      )
      .data!;

  Future<void> swipeToNextPeriod(WidgetTester tester) async {
    await tester.drag(find.byType(PageView).first, const Offset(-500, 0));
    await settle(tester);
  }

  testWidgets(
    'start day 29: a plan saved for the next cycle can be opened by swiping',
    (tester) async {
      final next = DateTime(2026, 12, 29);
      final pumped = await pumpPockets(
        tester,
        startDay: 29,
        plannedPeriod: next,
      );
      expect(pumped.asked, contains(next));
      expect(controllerOf(tester).page, 1000);
      expect(activeLabel(tester), contains('Nov'));

      await swipeToNextPeriod(tester);

      expect(controllerOf(tester).page, 1001);
      final grid = tester.widget<PocketsGridSection>(activeGrid());
      expect(grid.scopeParams.normalizedPeriodMonth, next);
      final label = activeLabel(tester);
      expect(label, contains('29'));
      expect(label, contains('Dec'));
      expect(label, contains('Jan'));
      expect(
        find.descendant(
          of: activeGrid(),
          matching: find.textContaining('6,050'),
        ),
        findsWidgets,
      );

      // Never more than one period ahead.
      await swipeToNextPeriod(tester);
      expect(controllerOf(tester).page, 1001);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'start day 29: a request for the planned next cycle waits for the plan '
    'answer and opens it',
    (tester) async {
      final next = DateTime(2026, 12, 29);
      final answer = Completer<void>();
      final pumped = await pumpPockets(
        tester,
        startDay: 29,
        plannedPeriod: next,
        requestedMonth: next,
        answerAfter: answer.future,
      );
      // Unanswered, the request is neither consumed nor settled early.
      expect(controllerOf(tester).page, 1000);
      expect(pumped.container.read(pocketsMonthNavigationProvider), isNotNull);

      answer.complete();
      await settle(tester);

      expect(controllerOf(tester).page, 1001);
      expect(
        tester
            .widget<PocketsGridSection>(activeGrid())
            .scopeParams
            .normalizedPeriodMonth,
        next,
      );
      expect(pumped.container.read(pocketsMonthNavigationProvider), isNull);
    },
  );

  testWidgets(
    'start day 29: a stale cached "no plan" does not consume a request for '
    'the next cycle; the server answer opens it',
    (tester) async {
      final next = DateTime(2026, 12, 29);
      final answer = Completer<void>();
      final pumped = await pumpPockets(
        tester,
        startDay: 29,
        plannedPeriod: next,
        requestedMonth: next,
        answerAfter: answer.future,
        cachedNoPlan: true,
      );
      expect(controllerOf(tester).page, 1000);
      expect(pumped.container.read(pocketsMonthNavigationProvider), isNotNull);

      answer.complete();
      await settle(tester);

      expect(controllerOf(tester).page, 1001);
      expect(
        tester
            .widget<PocketsGridSection>(activeGrid())
            .scopeParams
            .normalizedPeriodMonth,
        next,
      );
      expect(pumped.container.read(pocketsMonthNavigationProvider), isNull);
    },
  );

  testWidgets(
    'a request waiting for the plan answer is dropped when the user leaves '
    'the Pockets tab; a late answer does not move them',
    (tester) async {
      final next = DateTime(2026, 12, 29);
      final answer = Completer<void>();
      final pumped = await pumpPockets(
        tester,
        startDay: 29,
        plannedPeriod: next,
        requestedMonth: next,
        answerAfter: answer.future,
      );
      expect(pumped.container.read(pocketsMonthNavigationProvider), isNotNull);

      pumped.container.read(mainShellTabIndexProvider.notifier).state = 0;
      await settle(tester);
      expect(pumped.container.read(pocketsMonthNavigationProvider), isNull);

      pumped.container.read(mainShellTabIndexProvider.notifier).state = 2;
      answer.complete();
      await settle(tester);
      expect(controllerOf(tester).page, 1000);
    },
  );

  testWidgets(
    'a request waiting for the plan answer is dropped when the user moves to '
    'another month meanwhile',
    (tester) async {
      final next = DateTime(2026, 12, 29);
      final answer = Completer<void>();
      final pumped = await pumpPockets(
        tester,
        startDay: 29,
        plannedPeriod: next,
        requestedMonth: next,
        answerAfter: answer.future,
      );
      await tester.drag(find.byType(PageView).first, const Offset(500, 0));
      await settle(tester);
      expect(controllerOf(tester).page, 999);

      answer.complete();
      await settle(tester);

      expect(controllerOf(tester).page, 999);
      expect(pumped.container.read(pocketsMonthNavigationProvider), isNull);
    },
  );

  testWidgets('without a next plan, a request for it stays on this cycle', (
    tester,
  ) async {
    final pumped = await pumpPockets(
      tester,
      startDay: 29,
      plannedPeriod: null,
      requestedMonth: DateTime(2026, 12, 29),
    );
    expect(controllerOf(tester).page, 1000);
    expect(
      tester
          .widget<PocketsGridSection>(activeGrid())
          .scopeParams
          .normalizedPeriodMonth,
      DateTime(2026, 11, 29),
    );
    expect(pumped.container.read(pocketsMonthNavigationProvider), isNull);
  });

  for (final canOpen in [true, false]) {
    testWidgets('month picker ${canOpen ? 'reaches' : 'stops before'} the '
        'next cycle', (tester) async {
      final theme = ThemeData.light();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: theme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(
                child: PocketsHeaderCard(
                  totalBudget: 6000,
                  periodMonth: DateTime(2026, 11, 29),
                  financialMonthStartDay: 29,
                  colorScheme: theme.colorScheme,
                  onTotalChanged: (_) {},
                  currency: 'MYR',
                  canOpenNextPeriod: canOpen,
                  onDateSelected: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(CupertinoIcons.chevron_down));
      await tester.pumpAndSettle();

      // The picker bounds come from the real clock.
      final current = financialCycleStartForDate(DateTime.now(), startDay: 29);
      expect(
        tester
            .widget<CupertinoDatePicker>(find.byType(CupertinoDatePicker))
            .maximumDate,
        canOpen ? addFinancialCycles(current, 1, startDay: 29) : current,
      );
    });
  }

  testWidgets('start day 29 without a next plan cannot go forward', (
    tester,
  ) async {
    final pumped = await pumpPockets(tester, startDay: 29, plannedPeriod: null);
    expect(pumped.asked, contains(DateTime(2026, 12, 29)));

    await swipeToNextPeriod(tester);

    expect(controllerOf(tester).page, 1000);
    expect(
      tester
          .widget<PocketsGridSection>(activeGrid())
          .scopeParams
          .normalizedPeriodMonth,
      DateTime(2026, 11, 29),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('start day 1 without a next plan is unchanged', (tester) async {
    final pumped = await pumpPockets(tester, startDay: 1, plannedPeriod: null);
    expect(pumped.asked, contains(DateTime(2027, 1, 1)));
    expect(activeLabel(tester), 'December 2026');

    await swipeToNextPeriod(tester);

    expect(controllerOf(tester).page, 1000);
    expect(activeLabel(tester), 'December 2026');
    expect(tester.takeException(), isNull);
  });
}

Future<void> settle(WidgetTester tester) async {
  for (var frame = 0; frame < 12; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
