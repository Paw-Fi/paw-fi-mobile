import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:moneko/core/app/router.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/pages/transactions_page.dart';
import 'package:moneko/features/home/presentation/state/budget_companion_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_snapshot_models.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection.dart';
import 'package:moneko/features/home/presentation/widgets/dashboard_budget_header.dart';
import 'package:moneko/features/home/presentation/widgets/dashboard_lazy_widgets.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user-1', email: 'test@example.com');
}

Future<void> _pump(
  WidgetTester tester, {
  double width = 390,
  double scale = 1,
  Locale locale = const Locale('en'),
  String currency = 'USD',
  bool dark = false,
  HomePeriodMode mode = HomePeriodMode.monthly,
  AsyncValue<BudgetCompanionSummary> summary = const AsyncData(
    BudgetCompanionSummary(spent: 400, budget: 700),
  ),
  VoidCallback? onRetry,
  VoidCallback? onBudgetTap,
}) async {
  tester.view.physicalSize = Size(width, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(
          size: Size(width, 1200),
          textScaler: TextScaler.linear(scale),
          disableAnimations: true,
        ),
        child: Scaffold(
          body: SingleChildScrollView(
            child: DashboardBudgetHeader(
              summary: summary,
              currency: currency,
              mode: mode,
              selectedDate: DateTime(2026, 10, 9),
              onBudgetTap: onBudgetTap ?? () {},
              onSpentTap: () {},
              onBudgetSummaryTap: () {},
              onRetry: onRetry ?? () {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await initializeDateFormatting();
    final font = FontLoader('Nunito')
      ..addFont(rootBundle.load('lib/assets/fonts/Nunito.ttf'));
    await font.load();
  });

  testWidgets('spent and budget cards sit below the chart with chevrons', (
    tester,
  ) async {
    await _pump(tester);
    final spent = tester.getRect(find.text(r'$400'));
    final budget = tester.getRect(find.text(r'$700'));
    expect(tester.getRect(find.text('Spent')).bottom, lessThan(spent.top));
    expect(tester.getRect(find.text('Budget')).bottom, lessThan(budget.top));
    expect(spent.width, budget.width);
    expect(spent.top, budget.top);
    expect(spent.right, lessThan(budget.left));
    final gauge = tester.getRect(find.byType(BudgetGaugeIndicator));
    expect(spent.left, closeTo(gauge.left, .1));
    expect(budget.right, closeTo(gauge.right, .1));
    expect(
      tester.getRect(find.text('Spent')).center.dx,
      closeTo(spent.center.dx, .1),
    );
    expect(
      tester.getRect(find.text('Budget')).center.dx,
      closeTo(budget.center.dx, .1),
    );
    expect(tester.getTopLeft(find.text('Spent')).dy, greaterThan(gauge.bottom));
    expect(
      tester.getTopLeft(find.text('Budget')).dy,
      greaterThan(gauge.bottom),
    );
    expect(find.byIcon(Icons.chevron_right_rounded), findsNWidgets(2));
  });

  testWidgets('cards send the selected financial cycle to their destinations', (
    tester,
  ) async {
    final month = DateTime(2026, 2, 28);
    final end = DateTime(2026, 3, 30);
    final period = (start: month, end: end, householdId: 'space-1');
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        includeUpcomingRecurringInPocketsProvider.overrideWith((ref) => false),
        budgetCompanionRequestProvider.overrideWithValue(
          BudgetCompanionRequest(
            query: DashboardScopeQuery(
              userId: 'user-1',
              householdId: 'space-1',
              selectedCurrency: 'USD',
              startDate: month,
              endDate: end,
            ),
            pocketsScope: PocketsScopeParams(
              scope: PocketsScopeType.household,
              householdId: 'space-1',
              periodMonth: month,
              financialMonthStartDay: 31,
            ),
            mode: HomePeriodMode.monthly,
            currency: 'USD',
          ),
        ),
        budgetCompanionDataProvider.overrideWithValue(
          const BudgetCompanionData(
            summary: AsyncData(BudgetCompanionSummary(spent: 400, budget: 700)),
            categories: AsyncData([]),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    DashboardTransactionsPeriod? openedPeriod;
    final transactionsRoute = dashboardTransactionsRoute();
    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        GoRoute(
          path: '/dashboard',
          builder: (_, _) => const Scaffold(
            body: SingleChildScrollView(child: LazyDashboardBudgetHeader()),
          ),
        ),
        GoRoute(
          path: transactionsRoute.path,
          name: transactionsRoute.name,
          redirect: transactionsRoute.redirect,
          builder: (context, state) {
            final page = transactionsRoute.builder!(context, state);
            if (page is! TransactionsPage) return page;
            openedPeriod = (
              start: page.initialStartDate!,
              end: page.initialEndDate!,
              householdId: page.householdId,
            );
            return const Scaffold();
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
          restorationScopeId: 'dashboard-budget-header',
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Spent'));
    await tester.tap(find.text('Spent'));
    await tester.pumpAndSettle();
    expect(openedPeriod, period);
    expect(container.read(mainShellTabIndexProvider), 0);

    openedPeriod = null;
    await tester.restartAndRestore();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(openedPeriod, period);

    router.pop();
    await tester.pumpAndSettle();

    // Older versions pushed an in-memory record that GoRouter restored as null.
    unawaited(
      router.pushNamed<void>(dashboardTransactionsRouteName, extra: period),
    );
    await tester.pumpAndSettle();
    expect(openedPeriod, period);
    openedPeriod = null;
    await tester.restartAndRestore();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(openedPeriod, isNull);
    expect(router.routerDelegate.currentConfiguration.uri.path, '/dashboard');
    expect(router.canPop(), isFalse);

    await tester.ensureVisible(find.text('Budget'));
    await tester.tap(find.text('Budget'));
    expect(container.read(mainShellTabIndexProvider), 2);
    expect(container.read(pocketsMonthNavigationProvider), (
      userId: 'user-1',
      month: month,
    ));
  });

  testWidgets('gauge keeps the original semicircle and companion placement', (
    tester,
  ) async {
    await _pump(tester);
    final gauge = find.byType(BudgetGaugeIndicator);
    final indicator = tester.widget<BudgetGaugeIndicator>(gauge);
    final paint = find.descendant(
      of: gauge,
      matching: find.byType(CustomPaint),
    );
    expect(
      paint,
      paints
        ..arc(
          startAngle: math.pi,
          sweepAngle: math.pi,
          strokeWidth: 24,
          strokeCap: StrokeCap.round,
        )
        ..arc(startAngle: math.pi, hasMaskFilter: true)
        ..arc(
          startAngle: math.pi,
          sweepAngle: math.pi * (400 / 700),
          color: indicator.color,
          strokeWidth: 24,
          strokeCap: StrokeCap.round,
        ),
    );
    final gaugeRect = tester.getRect(gauge);
    final mascot = tester.getRect(find.byType(Image));
    final bubble = tester.getRect(
      find.byKey(const ValueKey('budget-companion-bubble')),
    );
    expect(mascot.center.dx, gaugeRect.center.dx);
    expect(mascot.bottom - gaugeRect.top, closeTo(14, .01));
    expect(bubble.left - gaugeRect.center.dx, closeTo(36, .01));
  });

  testWidgets('a short amount straddles the original semicircle', (
    tester,
  ) async {
    await _pump(tester);
    final primary = find.byKey(
      const ValueKey('budget-companion-primary-amount'),
    );
    final amount = tester.widget<Text>(primary);
    expect(amount.data, r'$300');
    expect(amount.textSpan, isNull);
    expect(amount.style!.fontSize, 34);
    expect(find.text('57%'), findsNothing);
    expect(find.text('OCT · REMAINING'), findsOneWidget);
    expect(find.text(r'$300 left'), findsNothing);
    final gauge = tester.getRect(find.byType(BudgetGaugeIndicator));
    final period = tester.getRect(find.text('OCT · REMAINING'));
    expect(gauge.contains(period.topLeft), isTrue);
    expect(gauge.contains(period.bottomRight), isTrue);
    expect(
      tester.getRect(primary).center.dx,
      closeTo(tester.getRect(find.byType(DashboardBudgetHeader)).center.dx, .1),
    );
    final amountRect = tester.getRect(primary);
    expect(amountRect.top, lessThan(gauge.bottom));
    expect(amountRect.bottom, greaterThan(gauge.bottom));
    expect(amountRect.center.dy, closeTo(gauge.bottom, .1));
    expect(period.bottom, lessThan(amountRect.top));
  });

  for (final sample in [
    (0.0, 'USD', true),
    (99.0, 'USD', true),
    (999.0, 'USD', true),
    (1000.12, 'USD', true),
    (5722.0, 'USD', true),
    (9999.0, 'USD', true),
    (9999.99, 'USD', true),
    (10000.0, 'USD', false),
    (10000.12, 'USD', false),
    (99999.0, 'USD', false),
    (100000.0, 'USD', false),
    (1000000.0, 'USD', false),
    (100000000.0, 'USD', false),
    (100.12, 'CAD', true),
    (999.999, 'CAD', false),
    (1000.12, 'CAD', false),
    (1000.0, 'IDR', false),
    (1000000000.0, 'IDR', false),
    (99.12, 'CHF', true),
    (100.12, 'CHF', false),
    (9.12, 'MAD', true),
    (10.12, 'MAD', false),
  ]) {
    testWidgets(
      '${sample.$1} ${sample.$2} keeps the month and amount together',
      (tester) async {
        final spent = sample.$1 == 0 ? 1.0 : 0.0;
        final budget = sample.$1 == 0 ? 1.0 : sample.$1;
        await _pump(
          tester,
          width: 320,
          currency: sample.$2,
          summary: AsyncData(
            BudgetCompanionSummary(spent: spent, budget: budget),
          ),
        );

        final context = tester.element(find.byType(DashboardBudgetHeader));
        final primary = find.byKey(
          const ValueKey('budget-companion-primary-amount'),
        );
        final amountText = tester.widget<Text>(primary);
        final amountRect = tester.getRect(primary);
        final gaugeRect = tester.getRect(find.byType(BudgetGaugeIndicator));
        final periodRect = tester.getRect(
          find.byKey(const ValueKey('budget-companion-period')),
        );
        final detailRect = tester.getRect(
          find.byKey(const ValueKey('budget-companion-budget-amount')),
        );

        expect(
          amountText.data,
          formatCurrency(sample.$1, sample.$2, context: context),
        );
        expect(amountText.style!.fontSize, 34);
        expect(amountRect.left, greaterThanOrEqualTo(0));
        expect(amountRect.right, lessThanOrEqualTo(320));
        if (sample.$3) {
          expect(gaugeRect.contains(periodRect.topLeft), isTrue);
          expect(amountRect.center.dy, closeTo(gaugeRect.bottom, .1));
        } else {
          expect(amountRect.top, greaterThanOrEqualTo(gaugeRect.bottom));
        }

        expect(periodRect.bottom, lessThan(amountRect.top));
        expect(detailRect.top, greaterThan(gaugeRect.bottom));
        expect(detailRect.left, greaterThanOrEqualTo(0));
        expect(detailRect.right, lessThanOrEqualTo(320));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a wider amount moves below the rounded endpoints', (
    tester,
  ) async {
    Future<void> pumpRemaining(double remaining) => _pump(
      tester,
      width: 320,
      summary: AsyncData(BudgetCompanionSummary(spent: 0, budget: remaining)),
    );

    await pumpRemaining(999);
    var amount = tester.getRect(
      find.byKey(const ValueKey('budget-companion-primary-amount')),
    );
    var gauge = tester.getRect(find.byType(BudgetGaugeIndicator));
    expect(amount.top, lessThan(gauge.bottom));
    expect(amount.bottom, greaterThan(gauge.bottom));

    await pumpRemaining(987654321098.76);
    amount = tester.getRect(
      find.byKey(const ValueKey('budget-companion-primary-amount')),
    );
    gauge = tester.getRect(find.byType(BudgetGaugeIndicator));
    expect(amount.top, greaterThanOrEqualTo(gauge.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a short amount that renders too wide moves below the gauge', (
    tester,
  ) async {
    await _pump(
      tester,
      width: 280,
      scale: 2,
      locale: const Locale('ur'),
      currency: 'PKR',
      summary: const AsyncData(
        BudgetCompanionSummary(spent: 0, budget: 9999.99),
      ),
    );
    final amount = tester.getRect(
      find.byKey(const ValueKey('budget-companion-primary-amount')),
    );
    final gauge = tester.getRect(find.byType(BudgetGaugeIndicator));
    expect(amount.top, greaterThan(gauge.bottom));
    expect(tester.takeException(), isNull);
  });

  // The Home filter also accepts stored currencies without a registered symbol.
  for (final entry in [
    ...currencyOptions.entries,
    const MapEntry('BHD', 'BHD'),
  ]) {
    testWidgets('${entry.key} (${entry.value}) clears the gauge arc', (
      tester,
    ) async {
      // Exercise each symbol at its compact digit limit, including cents.
      final digits = 5 - entry.value.characters.length;
      final remaining = math.pow(10, math.max(0, digits)).toDouble() - .01;
      for (final (locale, scale) in [
        (const Locale('en'), 1.0),
        (const Locale('ur'), 2.0),
      ]) {
        await _pump(
          tester,
          width: 280,
          scale: scale,
          locale: locale,
          currency: entry.key,
          summary: AsyncData(
            BudgetCompanionSummary(spent: 0, budget: remaining),
          ),
        );
        final primary = find.byKey(
          const ValueKey('budget-companion-primary-amount'),
        );
        final gauge = find.byType(BudgetGaugeIndicator);
        final gaugeRect = tester.getRect(gauge);
        final text = tester.widget<Text>(primary).data!;
        expect(text, startsWith(entry.value));
        expect(
          text,
          formatCurrency(
            remaining,
            entry.key,
            context: tester.element(primary),
          ),
        );
        if (tester.getTopLeft(primary).dy < gaugeRect.bottom) {
          final paragraph = tester.renderObject<RenderParagraph>(primary);
          final textBoxes = paragraph.getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: text.length),
          );
          expect(textBoxes, isNotEmpty);
          // The inner edges of the round caps are about 23 px from either end.
          for (final box in textBoxes) {
            expect(
              paragraph.localToGlobal(box.toRect().topLeft).dx,
              greaterThan(gaugeRect.left + 23),
            );
            expect(
              paragraph.localToGlobal(box.toRect().topRight).dx,
              lessThan(gaugeRect.right - 23),
            );
          }
        }
        expect(tester.takeException(), isNull);
      }
    });
  }

  for (final sample in [
    (const Locale('en'), 'IDR'),
    (const Locale('de'), 'EUR'),
    (const Locale('zh'), 'VND'),
    (const Locale('ur'), 'PKR'),
  ]) {
    for (final width in [280.0, 320.0]) {
      for (final scale in [1.0, 1.5, 2.0, 3.0]) {
        testWidgets(
          'exact ${sample.$2} amount at ${sample.$1} ${width}px ${scale}x',
          (tester) async {
            await _pump(
              tester,
              width: width,
              scale: scale,
              locale: sample.$1,
              currency: sample.$2,
              dark: scale >= 2,
              summary: const AsyncData(
                BudgetCompanionSummary(
                  spent: 123456789012.34,
                  budget: 987654321098.76,
                ),
              ),
            );
            final context = tester.element(find.byType(DashboardBudgetHeader));
            final formatted = formatCurrency(
              987654321098.76 - 123456789012.34,
              sample.$2,
              context: context,
            );
            final finder = find.byKey(
              const ValueKey('budget-companion-primary-amount'),
            );
            expect(finder, findsOneWidget);
            final text = tester.widget<Text>(finder);
            expect(text.maxLines, isNull);
            expect(text.overflow, isNot(TextOverflow.ellipsis));
            expect(text.textScaler, isNull);
            final rect = tester.getRect(finder);
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(width));
            expect(text.data, formatted);
            expect(text.textSpan, isNull);
            expect(text.style!.fontSize, 34);
            expect(
              rect.center.dx,
              closeTo(
                tester.getRect(find.byType(DashboardBudgetHeader)).center.dx,
                .1,
              ),
            );
            final bubble = tester.getRect(
              find.byKey(const ValueKey('budget-companion-bubble')),
            );
            final image = tester.getRect(find.byType(Image));
            expect(bubble.overlaps(image), isFalse);
            expect(
              bubble.bottom,
              lessThan(tester.getTopLeft(find.byType(BudgetGaugeIndicator)).dy),
            );
            final l10n = AppLocalizations.of(context)!;
            expect(
              find.text(l10n.budgetCompanionLeft(formatted)),
              findsNothing,
            );
            final spent = formatCurrency(
              123456789012.34,
              sample.$2,
              context: context,
            );
            final budget = formatCurrency(
              987654321098.76,
              sample.$2,
              context: context,
            );
            for (final (key, label, value) in [
              ('budget-companion-spent-amount', l10n.spent, spent),
              ('budget-companion-budget-amount', l10n.budget, budget),
            ]) {
              final cardAmount = find.byKey(ValueKey(key));
              final text = tester.widget<Text>(cardAmount);
              expect(text.data, value);
              expect(text.maxLines, isNull);
              expect(text.textScaler, isNull);
              expect(
                tester.getRect(cardAmount).top,
                greaterThan(
                  tester.getRect(find.byType(BudgetGaugeIndicator)).bottom,
                ),
              );
              final card = find.ancestor(
                of: cardAmount,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Semantics &&
                      widget.properties.label == label &&
                      widget.properties.value == value,
                ),
              );
              expect(card, findsOneWidget);
            }
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets('uncached loading has no fake financial values', (tester) async {
    await _pump(tester, summary: const AsyncLoading());
    expect(find.byType(DashboardBudgetHeaderSkeleton), findsOneWidget);
    expect(find.text(r'$0'), findsNothing);
    expect(
      find.byKey(const ValueKey('budget-companion-primary-amount')),
      findsOneWidget,
    );
  });

  testWidgets('cached refresh and failed refresh keep the real amount', (
    tester,
  ) async {
    const cached = AsyncData(BudgetCompanionSummary(spent: 400, budget: 700));
    for (final summary in [
      const AsyncLoading<BudgetCompanionSummary>().copyWithPrevious(cached),
      const AsyncError<BudgetCompanionSummary>(
        'offline',
        StackTrace.empty,
      ).copyWithPrevious(cached),
    ]) {
      await _pump(tester, summary: summary);
      expect(find.text(r'$300'), findsOneWidget);
      expect(find.text(r'$400'), findsOneWidget);
      expect(find.text(r'$700'), findsOneWidget);
      expect(find.byType(DashboardBudgetHeaderSkeleton), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('missing budget keeps spending and budget setup reachable', (
    tester,
  ) async {
    var taps = 0;
    await _pump(
      tester,
      width: 280,
      scale: 3,
      summary: const AsyncData(BudgetCompanionSummary(spent: 400)),
      onBudgetTap: () => taps++,
    );
    expect(find.text(r'$400'), findsOneWidget);
    expect(find.text('OCT · SPENT'), findsOneWidget);
    expect(find.text('No budget set yet'), findsOneWidget);
    final action = find.text('Set Budget');
    await tester.ensureVisible(action);
    await tester.tap(action);
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('selected historical day stays accurate with large text', (
    tester,
  ) async {
    await _pump(
      tester,
      width: 280,
      scale: 3,
      mode: HomePeriodMode.daily,
      summary: const AsyncData(BudgetCompanionSummary(spent: 123456789.01)),
    );
    expect(find.text('Oct 9, 2026 · Spent'), findsOneWidget);
    expect(find.text(r'$123,456,789.01'), findsOneWidget);
    expect(find.text('spent today'), findsNothing);
    expect(find.byType(BudgetGaugeIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large-text error can grow and retry remains reachable', (
    tester,
  ) async {
    var retries = 0;
    await _pump(
      tester,
      width: 280,
      scale: 3,
      locale: const Locale('de'),
      summary: const AsyncError('offline', StackTrace.empty),
      onRetry: () => retries++,
    );
    final context = tester.element(find.byType(DashboardBudgetHeader));
    final retry = find.text(AppLocalizations.of(context)!.retry);
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    expect(retries, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('overspending replaces remaining with the exact excess', (
    tester,
  ) async {
    await _pump(
      tester,
      summary: const AsyncData(BudgetCompanionSummary(spent: 800, budget: 700)),
    );
    expect(find.text(r'$100'), findsOneWidget);
    expect(find.text('OCT · OVER BUDGET'), findsOneWidget);
    expect(find.text('OCT · REMAINING'), findsNothing);
    expect(find.text(r'$800'), findsOneWidget);
    expect(find.text(r'$700'), findsOneWidget);
    expect(find.text(r'$100 left'), findsNothing);
    expect(find.text('No budget set yet'), findsNothing);
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets(
      '$locale keeps the main number centered without attached labels',
      (tester) async {
        await _pump(tester, locale: locale, width: 320, scale: 2);
        final primary = find.byKey(
          const ValueKey('budget-companion-primary-amount'),
        );
        final text = tester.widget<Text>(primary);
        final context = tester.element(primary);
        expect(text.data, formatCurrency(300, 'USD', context: context));
        expect(text.textSpan, isNull);
        expect(text.textDirection, TextDirection.ltr);
        final header = tester.getRect(find.byType(DashboardBudgetHeader));
        expect(
          tester.getRect(primary).center.dx,
          closeTo(header.center.dx, .1),
        );
        final caption = tester.getRect(
          find.byKey(const ValueKey('budget-companion-period')),
        );
        final gauge = tester.getRect(find.byType(BudgetGaugeIndicator));
        final detail = tester.getRect(
          find.byKey(const ValueKey('budget-companion-budget-amount')),
        );
        expect(caption.center.dx, closeTo(gauge.center.dx, .1));
        expect(caption.bottom, lessThan(tester.getTopLeft(primary).dy));
        expect(detail.top, greaterThan(gauge.bottom));
        expect(
          gauge.contains(caption.topLeft) &&
              gauge.contains(caption.bottomRight),
          isTrue,
          reason: 'The caption must stay inside the gauge.',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
