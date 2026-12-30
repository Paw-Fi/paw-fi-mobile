import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/locale_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/pockets/presentation/pages/pockets_ai_budget_suggestions_page.dart';
import 'package:moneko/features/pockets/presentation/state/monthly_intro_insights.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/pockets_ai_budget_intro_sheet.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../helpers/fake_ai_consent.dart';
import '../../../../helpers/toast_counting.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() =>
      const AppUser(uid: 'review-user', email: 'review@example.com');
}

class _CopyPockets extends StateNotifier<PocketsState>
    implements PocketsNotifier {
  _CopyPockets([PocketsState? initialState])
      : super(
            initialState ?? PocketsState.initial().copyWith(isLoading: false));

  final pending = Completer<Map<String, String>>();
  final copiedMonths = <DateTime>[];

  void replace(PocketsState next) => state = next;

  @override
  Future<Map<String, String>> copyPocketsFromMonth(
    DateTime sourceMonth, {
    bool allowQueue = true,
  }) {
    copiedMonths.add(sourceMonth);
    return pending.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() => initializeAppDateFormatting(const Locale('zh', 'TW')));

  final scope = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    currency: 'EUR',
    periodMonth: DateTime(2026, 10),
  );
  final insight = MonthlyIntroState(
    primaryInsight: const MonthlyIntroInsight(
      type: MonthlyInsightType.freshStart,
      priority: 10,
      badge: 'WELCOME',
      headline: 'Fresh start',
      description: 'Plan your month.',
      sentiment: MonthlyInsightSentiment.positive,
    ),
    currentMonth: DateTime(2026, 10),
    previousMonth: DateTime(2026, 9),
    currentMonthName: 'October',
    previousMonthName: 'September',
  );

  Future<void> openCopySheet(WidgetTester tester, _CopyPockets notifier,
      Future<DateTime?> history,
      {ToastCounter? toasts, FakeAiConsent? consent}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith(_TestAuth.new),
        aiProcessingConsentRepositoryProvider
            .overrideWithValue(consent ?? FakeAiConsent(true)),
        pocketsProvider(scope).overrideWith((ref) => notifier),
        latestPreviousPocketMonthProvider(scope).overrideWith((ref) => history),
        monthlyIntroInsightsProvider(MonthlyIntroInsightsParams(
          scopeParams: scope,
          currency: 'EUR',
        )).overrideWithValue(insight),
      ],
      child: MaterialApp(
          builder: toasts?.builder,
          home: Scaffold(
              body: Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () => PocketsAiBudgetIntroSheet.show(
            context: context,
            ref: ref,
            scopeParams: scope,
            currency: 'EUR',
          ),
          child: const Text('Open'),
        ),
      ))),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'keeps the €2888 insight during repeated previous-month refreshes',
      (tester) async {
    SharedPreferences.setMockInitialValues(
        {localePreferenceStorageKey: 'zh_TW'});
    final reviewScope = scope.copyWith(periodMonth: DateTime(2026, 12));
    final previousScope = previousPocketsScopeParams(reviewScope);
    final previousMonth = previousScope.periodMonth!;
    final previousSnapshot = PocketsState.initial().copyWith(
      isLoading: false,
      periodMonth: previousMonth,
      currency: 'EUR',
    );
    final previousPockets = _CopyPockets(PocketsState.initial());
    final recurring = RecurringTransaction(
      id: 'monthly-bill',
      date: previousMonth,
      category: 'Housing',
      amount: 2888,
      currency: 'EUR',
      ownerType: 'me',
      privacyScope: 'private',
      type: 'expense',
      attachments: const [],
      createdAt: previousMonth,
      recurrenceRule:
          RecurrenceRule(frequency: 'monthly', anchorDate: previousMonth),
    );
    final recurringInput =
        StateProvider<AsyncValue<List<RecurringTransaction>>>(
      (_) => AsyncData([recurring]),
    );
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_TestAuth.new),
      pocketsProvider(previousScope).overrideWith((_) => previousPockets),
      localDatabaseProvider
          .overrideWith((_) => throw StateError('Offline test')),
      latestPreviousPocketMonthProvider(reviewScope)
          .overrideWith((_) async => previousMonth),
      recurringExpensesProvider(reviewScope.householdId)
          .overrideWith((ref) => ref.watch(recurringInput)),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: const Locale('zh', 'TW'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: PocketsAiBudgetIntroSheet(
              scopeParams: reviewScope, currency: 'EUR'),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('monthly-insight-loading')), findsOneWidget);
    expect(find.text('歡迎'), findsNothing);
    previousPockets.replace(previousSnapshot);
    await tester.pumpAndSettle();
    expect(find.text('€2888'), findsOneWidget);

    for (final refreshing in [
      previousSnapshot.copyWith(isLoading: true),
      PocketsState.initial(),
      previousSnapshot.copyWith(isLoading: true),
    ]) {
      previousPockets.replace(refreshing);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('€2888'), findsOneWidget);
      expect(find.text('歡迎'), findsNothing);
      expect(find.byKey(const ValueKey('copy-previous-plan')), findsOneWidget);
      previousPockets.replace(previousSnapshot);
      await tester.pump();
    }

    container.read(recurringInput.notifier).state = const AsyncLoading();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('€2888'), findsOneWidget);

    container.read(recurringInput.notifier).state =
        AsyncData([recurring.copyWith(amount: 3000)]);
    await tester.pumpAndSettle();
    expect(find.text('€3000'), findsOneWidget);
    expect(find.text('€2888'), findsNothing);

    container.read(recurringInput.notifier).state = const AsyncData([]);
    await tester.pumpAndSettle();
    expect(find.text('歡迎'), findsOneWidget);
    expect(find.text('€3000'), findsNothing);
  });

  testWidgets('history lookup reserves copy action space until it resolves',
      (tester) async {
    final history = Completer<DateTime?>();
    await openCopySheet(tester, _CopyPockets(), history.future);
    expect(find.byKey(const ValueKey('previous-plan-loading')), findsOneWidget);
    expect(find.byKey(const ValueKey('copy-previous-plan')), findsNothing);
    history.complete(DateTime(2026, 7));
    await tester.pumpAndSettle();
    expect(find.text("Copy last month's pockets"), findsOneWidget);
    expect(tester.widget(find.byKey(const ValueKey('copy-previous-plan'))),
        isA<PrimaryAdaptiveButton>());
    expect(find.byKey(const ValueKey('previous-plan-loading')), findsNothing);
  });

  testWidgets('production intro sheet has no header or close button',
      (tester) async {
    await openCopySheet(
        tester, _CopyPockets(), Future.value(DateTime(2026, 7)));
    expect(find.byType(MonekoSheetCloseButton), findsNothing);
    expect(tester.getSize(find.byType(MonekoSheetHeader)), Size.zero);
    final buildPlan = find.text('Build My October Plan');
    await tester.ensureVisible(buildPlan);
    await tester.tap(buildPlan);
    await tester.pumpAndSettle();
    expect(find.byType(PocketsAiBudgetIntroSheet), findsNothing);
  });

  testWidgets('a plan made by AI is not opened without a yes to AI',
      (tester) async {
    final consent = FakeAiConsent();
    await openCopySheet(
        tester, _CopyPockets(), Future.value(DateTime(2026, 7)),
        consent: consent);
    final buildPlan = find.text('Build My October Plan');
    await tester.ensureVisible(buildPlan);
    await tester.tap(buildPlan);
    await tester.pumpAndSettle();
    expect(find.byType(AiProcessingConsentDialog), findsOneWidget);
    await tester.ensureVisible(find.text('Not now'));
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.byType(PocketsAiBudgetSuggestionsPage), findsNothing);
    expect(consent.saves, isEmpty);
  });

  testWidgets(
      'copy confirmation names the actual source and cancellation does not copy',
      (tester) async {
    final notifier = _CopyPockets();
    await openCopySheet(tester, notifier, Future.value(DateTime(2026, 7)));
    await tester.ensureVisible(find.text("Copy last month's pockets"));
    await tester.tap(find.text("Copy last month's pockets"));
    await tester.pumpAndSettle();
    expect(find.textContaining('July 2026 -> October 2026'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(notifier.copiedMonths, isEmpty);
    expect(find.byType(PocketsAiBudgetIntroSheet), findsOneWidget);
  });

  for (final succeeds in [true, false]) {
    testWidgets(
        'copy uses nearest setup, prevents duplicates, and handles ${succeeds ? 'success' : 'failure'}',
        (tester) async {
      final notifier = _CopyPockets();
      await openCopySheet(tester, notifier, Future.value(DateTime(2026, 7)));
      await tester.ensureVisible(find.text("Copy last month's pockets"));
      await tester.tap(find.text("Copy last month's pockets"));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy pockets'));
      await tester.pumpAndSettle();
      expect(notifier.copiedMonths, [DateTime(2026, 7)]);
      expect(find.text('Copying...'), findsOneWidget);
      expect(
          tester
              .widget<PrimaryAdaptiveButton>(
                  find.byKey(const ValueKey('copy-previous-plan')))
              .onPressed,
          isNull);
      if (succeeds) {
        notifier.pending.complete({'source': 'destination'});
      } else {
        notifier.pending.completeError(StateError('Copy failed'));
      }
      await tester.pumpAndSettle();
      expect(find.byType(PocketsAiBudgetIntroSheet),
          succeeds ? findsNothing : findsOneWidget);
      if (!succeeds) {
        expect(find.text("Copy last month's pockets"), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    });
  }

  for (final outcome in [
    'unreported',
    'reported',
    'offline before queueing',
    'queued',
  ]) {
    testWidgets('a copy failing $outcome shows one message at most',
        (tester) async {
      final toasts = ToastCounter();
      final notifier = _CopyPockets();
      await openCopySheet(tester, notifier, Future.value(DateTime(2026, 7)),
          toasts: toasts);
      await tester.ensureVisible(find.text("Copy last month's pockets"));
      await tester.tap(find.text("Copy last month's pockets"));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy pockets'));
      await tester.pumpAndSettle();
      toasts.count = 0;

      final Object error = switch (outcome) {
        // Only the notifier knows that the copy was queued, and says so.
        'queued' => PocketsChangeQueued(TimeoutException('offline')),
        // Offline before anything was queued: a failure, not "will sync".
        'offline before queueing' => TimeoutException('offline'),
        _ => StateError('Copy rejected'),
      };
      // The notifier reports a failed copy app-wide and marks it.
      if (outcome == 'reported' || outcome == 'offline before queueing') {
        markPocketsFailureReported(error);
      }
      notifier.pending.completeError(error);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      switch (outcome) {
        case 'unreported':
          expect(toasts.count, 1);
          expect(find.byType(PocketsAiBudgetIntroSheet), findsOneWidget);
        case 'reported':
          expect(toasts.count, 0);
          expect(find.byType(PocketsAiBudgetIntroSheet), findsOneWidget);
        case 'offline before queueing':
          // Already reported by the notifier; no "will sync" claim.
          expect(toasts.count, 0);
          expect(find.byType(PocketsAiBudgetIntroSheet), findsOneWidget);
        case 'queued':
          // Queued, not failed: a sync notice, and the sheet closes.
          expect(toasts.count, 1);
          expect(find.text('Copy rejected'), findsNothing);
          expect(
              find.text("You can keep logging expenses offline, and "
                  "everything will sync once you're back online."),
              findsOneWidget);
          expect(find.byType(PocketsAiBudgetIntroSheet), findsNothing);
      }
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    });
  }

  testWidgets(
      'PocketsAiBudgetIntroSheet renders hero insight card and CTA buttons',
      (tester) async {
    final scopeParams = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      currency: 'EUR',
      periodMonth: DateTime(2026, 9, 1),
    );

    final insightParams = MonthlyIntroInsightsParams(
      scopeParams: scopeParams,
      currency: 'EUR',
    );

    final testState = MonthlyIntroState(
      primaryInsight: const MonthlyIntroInsight(
        type: MonthlyInsightType.rolloverCarry,
        priority: 100,
        badge: 'ROLLOVER',
        headline: "You're starting September with €230 extra",
        description:
            "Your unused budget from August has rolled forward. Let's decide where it can help most.",
        metric: '+€230',
        metricLabel: 'Carried forward',
        sentiment: MonthlyInsightSentiment.positive,
      ),
      milestoneText: '16 months with Moneko',
      currentMonth: DateTime(2026, 9, 1),
      previousMonth: DateTime(2026, 8, 1),
      currentMonthName: 'September',
      previousMonthName: 'August',
      monthsUsingMoneko: 16,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          latestPreviousPocketMonthProvider(scopeParams)
              .overrideWith((ref) async => DateTime(2026, 7)),
          monthlyIntroInsightsProvider(insightParams)
              .overrideWithValue(testState),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PocketsAiBudgetIntroSheet(
              scopeParams: scopeParams,
              currency: 'EUR',
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Verify monthly header and kicker
    expect(find.text('HELLO, SEPTEMBER'), findsOneWidget);
    expect(find.text('A fresh month starts here'), findsOneWidget);

    // Verify hero insight card content
    expect(find.text('ROLLOVER'), findsOneWidget);
    expect(
      find.text("You're starting September with €230 extra"),
      findsOneWidget,
    );
    expect(
      find.text(
        "Your unused budget from August has rolled forward. Let's decide where it can help most.",
      ),
      findsOneWidget,
    );
    expect(find.text('€230'), findsOneWidget);
    expect(find.byIcon(Icons.trending_up_rounded), findsOneWidget);
    expect(find.text('Carried forward'), findsOneWidget);

    // Verify milestone badge
    expect(find.text('16 months with Moneko'), findsOneWidget);

    // Verify CTAs
    expect(find.text('Build My September Plan'), findsOneWidget);
    expect(find.text("Copy last month's pockets"), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('copy-previous-plan'))),
      tester.getSize(find.ancestor(
        of: find.text('Build My September Plan'),
        matching: find.byType(PrimaryAdaptiveButton),
      )),
    );
    expect(find.text('Set up manually'), findsNothing);
  });

  testWidgets(
      'PocketsAiBudgetIntroSheet renders supportive overspent pocket adjustment',
      (tester) async {
    final scopeParams = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      currency: 'EUR',
      periodMonth: DateTime(2026, 9, 1),
    );

    final insightParams = MonthlyIntroInsightsParams(
      scopeParams: scopeParams,
      currency: 'EUR',
    );

    final testState = MonthlyIntroState(
      primaryInsight: const MonthlyIntroInsight(
        type: MonthlyInsightType.pocketAdjustment,
        priority: 90,
        badge: 'FRESH START',
        headline: 'New month, fresh balance',
        description:
            'Dining ran €92 above plan last month. We can adjust September around how you actually spend.',
        metric: '+€92',
        metricLabel: 'Above plan in August',
        sentiment: MonthlyInsightSentiment.supportive,
      ),
      currentMonth: DateTime(2026, 9, 1),
      previousMonth: DateTime(2026, 8, 1),
      currentMonthName: 'September',
      previousMonthName: 'August',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          latestPreviousPocketMonthProvider(scopeParams)
              .overrideWith((ref) async => null),
          monthlyIntroInsightsProvider(insightParams)
              .overrideWithValue(testState),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PocketsAiBudgetIntroSheet(
              scopeParams: scopeParams,
              currency: 'EUR',
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('FRESH START'), findsOneWidget);
    expect(find.text('New month, fresh balance'), findsOneWidget);
    expect(
      find.text(
        'Dining ran €92 above plan last month. We can adjust September around how you actually spend.',
      ),
      findsOneWidget,
    );
    expect(find.text('€92'), findsOneWidget);
    expect(find.byIcon(Icons.trending_up_rounded), findsOneWidget);
    expect(find.text('Above plan in August'), findsOneWidget);
  });

  testWidgets('PocketsAiBudgetIntroSheet plan button closes the sheet and requests a plan',
      (tester) async {
    final scopeParams = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      currency: 'USD',
      periodMonth: DateTime(2026, 9, 1),
    );

    final insightParams = MonthlyIntroInsightsParams(
      scopeParams: scopeParams,
      currency: 'USD',
    );

    final testState = MonthlyIntroState(
      primaryInsight: const MonthlyIntroInsight(
        type: MonthlyInsightType.freshStart,
        priority: 10,
        badge: 'WELCOME',
        headline: 'Hello, September ✨',
        description: 'A new month and a clean starting point.',
        sentiment: MonthlyInsightSentiment.positive,
      ),
      currentMonth: DateTime(2026, 9, 1),
      previousMonth: DateTime(2026, 8, 1),
      currentMonthName: 'September',
      previousMonthName: 'August',
    );

    bool? planRequested;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          latestPreviousPocketMonthProvider(scopeParams)
              .overrideWith((ref) async => null),
          monthlyIntroInsightsProvider(insightParams)
              .overrideWithValue(testState),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  planRequested = await showModalBottomSheet<bool>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => PocketsAiBudgetIntroSheet(
                      scopeParams: scopeParams,
                      currency: 'USD',
                    ),
                  );
                },
                child: const Text('Open Sheet'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Sheet'));
    await tester.pumpAndSettle();

    expect(find.byType(PocketsAiBudgetIntroSheet), findsOneWidget);

    final buildPlan = find.text('Build My September Plan');
    await tester.ensureVisible(buildPlan);
    await tester.tap(buildPlan);
    await tester.pumpAndSettle();

    expect(find.byType(PocketsAiBudgetIntroSheet), findsNothing);
    expect(planRequested, isTrue);
  });
}
