import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/constants/budget_templates.dart';
import 'package:moneko/features/pockets/presentation/pages/pockets_ai_budget_suggestions_page.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_ai_budget_suggestions.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/shared/widgets/blocking_processing_dialog.dart';
import 'package:moneko/shared/widgets/preparation_loading_view.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

class _TestPocketsNotifier extends StateNotifier<PocketsState>
    implements PocketsNotifier {
  _TestPocketsNotifier(
    super.state, {
    this.saveCompleter,
    this.createFailure,
    this.copiedPockets = const {},
    this.copyFailure,
  });

  /// Thrown by every copy; a [PocketsCopiedApplyAgain] after the copies
  /// are on screen, as the notifier's reload puts them there.
  final Object? copyFailure;

  /// Whether a held copy is still waiting for its review.
  var heldForReview = true;

  /// What a reload from the server shows, and whether it succeeds.
  PocketsState? stateAfterReload;
  var reloadSucceeds = true;
  var reloads = 0;

  @override
  Future<bool> reloadFromServer() async {
    reloads++;
    if (stateAfterReload != null) state = stateAfterReload!;
    return reloadSucceeds;
  }

  @override
  Future<bool> isPocketsChangeHeldForReview(
    PocketsChangeNeedsReview held,
  ) async =>
      heldForReview;

  final Completer<void>? saveCompleter;
  final Object? createFailure;

  /// Source-to-copied Pocket IDs a copy returns; it also puts the copies on
  /// screen.
  final Map<String, String> copiedPockets;
  final appliedAmounts = <Map<String, int>>[];
  var saveCount = 0;
  final saveAllowsQueue = <bool>[];
  final copyAllowsQueue = <bool>[];

  /// Thrown by the next saves, in order.
  final saveFailures = <Object>[];
  final createdBudgets = <({
    double total,
    List<PocketTemplate> pockets,
    List<int>? amountsCents,
    bool allowQueue,
  })>[];

  @override
  void applySuggestedPocketAmounts(
    Map<String, int> suggestedAmountsCents, {
    int? suggestedTotalBudgetCents,
  }) =>
      appliedAmounts.add(suggestedAmountsCents);

  @override
  Future<void> saveChanges({bool allowQueue = true}) {
    saveCount++;
    saveAllowsQueue.add(allowQueue);
    if (saveFailures.isNotEmpty) return Future.error(saveFailures.removeAt(0));
    return saveCompleter?.future ?? Future.value();
  }

  @override
  Future<Map<String, String>> copyPocketsFromMonth(
    DateTime sourceMonth, {
    bool allowQueue = true,
  }) async {
    copyAllowsQueue.add(allowQueue);
    if (copyFailure != null && copyFailure is! PocketsCopiedApplyAgain) {
      throw copyFailure!;
    }
    state = state.copyWith(
      editing: [
        for (final id in copiedPockets.values)
          PocketEnvelope(
            id: id,
            name: 'Copied $id',
            budgetAmountCents: 1000,
            spent: 0,
            currency: 'EUR',
            lastUpdated: DateTime(2026, 12),
            rolloverGroupId: 'lineage-$id',
          ),
      ],
    );
    if (copyFailure != null) throw copyFailure!;
    return copiedPockets;
  }

  @override
  Future<void> createBudgetFromTemplate({
    required double totalBudget,
    required List<PocketTemplate> pockets,
    List<int>? budgetAmountsCents,
    bool allowQueue = true,
  }) async {
    createdBudgets.add((
      total: totalBudget,
      pockets: pockets,
      amountsCents: budgetAmountsCents,
      allowQueue: allowQueue,
    ));
    if (createFailure != null) throw createFailure!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
      'PocketsAiBudgetSuggestionsPage displays suggestions, celebration, and apply button',
      (tester) async {
    final saveCompleter = Completer<void>();
    // Only a month of another year is named with its year.
    final periodMonth = DateTime(DateTime.now().year, 9);
    final scopeParams = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      currency: 'USD',
      periodMonth: periodMonth,
    );

    final mockPocketsState = PocketsState.initial().copyWith(
      currency: 'USD',
      periodMonth: periodMonth,
      editing: [
        PocketEnvelope(
          id: 'e1',
          name: 'Groceries',
          color: 'green',
          icon: 'cart',
          budgetAmountCents: 28500,
          spent: 0,
          currency: 'USD',
          lastUpdated: DateTime.now(),
        ),
        PocketEnvelope(
          id: 'e2',
          name: 'Dining',
          color: 'orange',
          icon: 'utensils',
          budgetAmountCents: 15000,
          spent: 0,
          currency: 'USD',
          lastUpdated: DateTime.now(),
        ),
      ],
    );

    const mockSuggestions = PocketsAiBudgetSuggestions(
      headline: 'Your plan is covered with room left',
      summary: 'Tailored monthly budget plan based on past spending.',
      celebration: 'You kept Dining well within limits last month!',
      topSpendInsight: 'Groceries was your top expense. We added a 5% buffer.',
      pocketsHealthTip: 'Envelopes give you guilt-free permission to spend.',
      totalSuggestedCents: 45000,
      suggestedTotalBudgetCents: 50000,
      usesPreviousMonthPockets: false,
      cashFlow: PocketsAiKnownCashFlow(
        dataStatus: 'complete',
        incomeCoverageStatus: 'covered',
        monthFundingStatus: 'funded',
        recordedIncomeCents: 60000,
        projectedRecurringIncomeCents: 0,
        knownIncomeCents: 60000,
        actualExpenseCents: 35000,
        projectedRecurringExpenseCents: 10000,
        knownOutflowCents: 45000,
        incomeMarginCents: 15000,
        incomingCarryCents: 0,
        knownFundingCents: 60000,
        fundingMarginAfterCarryCents: 15000,
        knownCommitmentsCovered: true,
        safeToSpendStatus: 'unavailable',
      ),
      insights: [
        PocketsAiBudgetInsight(
          type: 'positive_progress',
          title: 'Dining stayed within your target',
          summary: 'You kept Dining within its limit last month.',
        ),
        PocketsAiBudgetInsight(
          type: 'spending_pattern',
          title: 'Groceries need a small buffer',
          summary: 'Groceries was your highest expense last month.',
          action: 'Use the added buffer for your next grocery trip.',
        ),
        PocketsAiBudgetInsight(
          type: 'rollover',
          title: 'Carry reduces what you need to add',
          summary: 'You already have money carried into Groceries.',
        ),
      ],
      suggestions: [
        PocketsAiBudgetSuggestion(
          envelopeId: 'e1',
          pocketName: 'Groceries',
          amountCents: 30000,
          reason: 'Adjusted up 5% to cover seasonal groceries.',
          tip: 'Buy pantry items in bulk.',
          changeType: 'increase',
          previousSpentCents: 28500,
          previousBudgetCents: 28500,
          incomingCarryCents: 5000,
          rolloverEnabled: true,
        ),
        PocketsAiBudgetSuggestion(
          envelopeId: 'e2',
          pocketName: 'Dining',
          amountCents: 15000,
          reason: 'Matches your healthy spending average.',
          tip: 'Enjoy guilt-free weekend dining.',
          changeType: 'same',
          previousSpentCents: 15000,
        ),
      ],
    );

    final request = PocketsAiBudgetSuggestionsRequest(
      scopeParams: scopeParams,
      currency: 'USD',
      locale: 'en-US',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pocketsProvider(scopeParams).overrideWith(
            (ref) => _TestPocketsNotifier(
              mockPocketsState,
              saveCompleter: saveCompleter,
            ),
          ),
          pocketsAiBudgetSuggestionsProvider(request).overrideWith(
            (ref) => Future.value(mockSuggestions),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en', 'US'),
          home: PocketsAiBudgetSuggestionsPage(
            scopeParams: scopeParams,
            currency: 'USD',
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Verify page elements
    expect(find.text('Plan for September'), findsOneWidget);
    expect(find.textContaining('AI BLUEPRINT'), findsNothing);
    expect(find.text('Your plan is covered with room left'), findsOneWidget);
    expect(find.text('Dining stayed within your target'), findsOneWidget);
    expect(
      find.text('You kept Dining within its limit last month.'),
      findsOneWidget,
    );

    // Swipe coaching carousel to card 2 (Strategy)
    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();

    expect(find.text('Groceries need a small buffer'), findsOneWidget);
    expect(
      find.text('Groceries was your highest expense last month.'),
      findsOneWidget,
    );
    expect(
      find.text('Use the added buffer for your next grocery trip.'),
      findsOneWidget,
    );

    // Swipe coaching carousel to card 3 (Mindset)
    await tester.drag(find.byType(PageView), const Offset(-400, 0));
    await tester.pumpAndSettle();

    expect(find.text('Carry reduces what you need to add'), findsOneWidget);

    expect(find.textContaining('SUGGESTED POCKET TARGETS'), findsOneWidget);
    expect(find.text('Groceries'), findsOneWidget);
    expect(find.text('Dining'), findsOneWidget);
    expect(find.byType(PrimaryAdaptiveButton), findsOneWidget);
    expect(find.text(r'$500'), findsOneWidget);
    expect(find.text('Total available this month'), findsOneWidget);
    expect(find.text(r'$450'), findsNWidgets(2));
    expect(find.text('Plan for this month'), findsOneWidget);
    expect(find.text(r'$50'), findsOneWidget);
    expect(find.text('Carried from last month'), findsOneWidget);
    final cashFlowLabel = find.text('CASH FLOW', skipOffstage: false);
    await tester.ensureVisible(cashFlowLabel);
    await tester.pumpAndSettle();
    expect(cashFlowLabel, findsOneWidget);
    expect(find.text('Income'), findsOneWidget);
    expect(find.text('Expenses'), findsOneWidget);
    expect(find.text('Remaining'), findsOneWidget);
    expect(find.text(r'$600'), findsOneWidget);
    expect(find.text(r'$150'), findsNWidgets(2));
    expect(find.text(r'$350'), findsOneWidget);
    expect(find.text(r'$300'), findsNothing);
    expect(find.text(r'+$50 carried in'), findsNothing);
    expect(find.byIcon(Icons.trending_up_rounded), findsNWidgets(2));
    expect(find.text('View more'), findsNWidgets(2));
    expect(find.text('Available after plan'), findsNothing);

    final groceriesDetailsButton =
        find.byKey(const ValueKey('pocket-suggestion-details-e1'));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
    await tester.pumpAndSettle();
    await tester.ensureVisible(groceriesDetailsButton);
    await tester.tap(groceriesDetailsButton);
    await tester.pumpAndSettle();

    expect(find.text('How this plan was made'), findsOneWidget);
    expect(find.text('Add this month'), findsWidgets);
    expect(find.text('Carried in'), findsOneWidget);
    expect(find.text('Available after plan'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(PrimaryAdaptiveButton));
    await tester.tap(find.byType(PrimaryAdaptiveButton));
    await tester.pump();

    expect(find.byType(BlockingProcessingDialog), findsOneWidget);

    saveCompleter.complete();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));

    expect(find.byType(BlockingProcessingDialog), findsNothing);
  });

  testWidgets(
      'PocketsAiBudgetSuggestionsPage displays preparation loading view while loading',
      (tester) async {
    final scopeParams = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      currency: 'USD',
      periodMonth: DateTime(2026, 9, 1),
    );

    final mockPocketsState = PocketsState.initial().copyWith(
      currency: 'USD',
      periodMonth: DateTime(2026, 9, 1),
    );

    final pendingCompleter = Completer<PocketsAiBudgetSuggestions>();

    final request = PocketsAiBudgetSuggestionsRequest(
      scopeParams: scopeParams,
      currency: 'USD',
      locale: 'en-US',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pocketsProvider(scopeParams).overrideWith(
            (ref) => _TestPocketsNotifier(mockPocketsState),
          ),
          pocketsAiBudgetSuggestionsProvider(request)
              .overrideWith((ref) => pendingCompleter.future),
        ],
        child: MaterialApp(
          locale: const Locale('en', 'US'),
          home: PocketsAiBudgetSuggestionsPage(
            scopeParams: scopeParams,
            currency: 'USD',
          ),
        ),
      ),
    );

    await tester.pump();

    expect(find.byType(PreparationLoadingView), findsOneWidget);
    expect(find.byType(PreparationProgressRing), findsOneWidget);
    expect(find.text('Personalizing your plan...'), findsOneWidget);
    expect(
      find.text(
        'Moneko AI is reviewing your past spending to build tailored pocket targets.',
      ),
      findsOneWidget,
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  group('first plan', () {
    final scopeParams = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      currency: 'EUR',
      periodMonth: DateTime(2026, 12, 1),
    );
    final request = PocketsAiBudgetSuggestionsRequest(
      scopeParams: scopeParams,
      currency: 'EUR',
      locale: 'en-US',
    );
    const plan = PocketsAiBudgetSuggestions(
      summary: 'A first plan from your spending.',
      totalSuggestedCents: 50000,
      suggestedTotalBudgetCents: 50000,
      usesPreviousMonthPockets: false,
      suggestions: [
        PocketsAiBudgetSuggestion(
          envelopeId: 'draft-1',
          pocketName: 'Lebensmittel',
          amountCents: 30000,
          reason: 'Based on groceries and dining.',
          categories: ['groceries', 'dining'],
        ),
        PocketsAiBudgetSuggestion(
          envelopeId: 'draft-2',
          pocketName: 'Transport',
          amountCents: 20000,
          reason: 'Based on your trips.',
          categories: ['transport'],
        ),
      ],
    );

    Future<_TestPocketsNotifier> pumpFirstPlan(
      WidgetTester tester, {
      Object? createFailure,
    }) async {
      final notifier = _TestPocketsNotifier(
        PocketsState.initial().copyWith(
          currency: 'EUR',
          periodMonth: DateTime(2026, 12, 1),
        ),
        createFailure: createFailure,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pocketsProvider(scopeParams).overrideWith((ref) => notifier),
            pocketsAiBudgetSuggestionsProvider(request).overrideWith(
              (ref) => Future.value(plan),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('en', 'US'),
            home: PocketsAiBudgetSuggestionsPage(
              scopeParams: scopeParams,
              currency: 'EUR',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Lebensmittel'), findsOneWidget);
      await tester.ensureVisible(find.byType(PrimaryAdaptiveButton));
      await tester.tap(find.byType(PrimaryAdaptiveButton));
      await tester.pumpAndSettle();
      return notifier;
    }

    testWidgets('Apply creates the suggested pockets with their categories',
        (tester) async {
      final notifier = await pumpFirstPlan(tester);

      expect(notifier.createdBudgets, hasLength(1));
      final created = notifier.createdBudgets.single;
      expect(created.total, 500.0);
      expect(
        created.pockets.map((pocket) => pocket.name),
        ['Lebensmittel', 'Transport'],
      );
      expect(created.pockets.map((pocket) => pocket.weight), [0.6, 0.4]);
      expect(created.amountsCents, [30000, 20000]);
      expect(
        created.pockets.map((pocket) => pocket.suggestedCategories),
        [
          ['groceries', 'dining'],
          ['transport'],
        ],
      );
      expect(notifier.appliedAmounts, isEmpty);
      expect(notifier.saveCount, 0);
      expect(find.text('AI budget plan applied successfully!'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a failed first-plan save reports no success', (tester) async {
      final notifier = await pumpFirstPlan(
        tester,
        createFailure: Exception('save rejected'),
      );

      expect(notifier.createdBudgets, hasLength(1));
      expect(find.text('AI budget plan applied successfully!'), findsNothing);
      expect(find.byType(BlockingProcessingDialog), findsNothing);
      expect(find.text('Lebensmittel'), findsOneWidget);
      // Let the error toast expire.
      await tester.pump(const Duration(seconds: 8));
    });

    testWidgets(
        'offline, a first plan queues nothing: one "could not apply" message '
        'and the plan stays to try again', (tester) async {
      final notifier = await pumpFirstPlan(
        tester,
        createFailure: PocketsOfflineUnavailable(TimeoutException('offline')),
      );

      // Online-only: the notifier is told not to queue it.
      expect(notifier.createdBudgets.single.allowQueue, isFalse);
      expect(
        find.text("Couldn't apply your plan while offline. Try again when "
            "you're back online."),
        findsOneWidget,
      );
      expect(
        find.text('You can keep logging expenses offline, and everything '
            "will sync once you're back online."),
        findsNothing,
      );
      expect(find.text('AI budget plan applied successfully!'), findsNothing);
      expect(find.byType(BlockingProcessingDialog), findsNothing);
      expect(find.text('Lebensmittel'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
    });

    for (final needsReview in [false, true]) {
      testWidgets(
          'an earlier change that has not synced '
          '(${needsReview ? 'held for review' : 'still syncing'}) is named '
          'as such, not as offline', (tester) async {
        await pumpFirstPlan(
          tester,
          createFailure: PocketsEarlierChangeWaiting(needsReview: needsReview),
        );

        expect(
          find.text(
            needsReview
                ? 'An earlier Pockets change needs your review first. Open '
                    '"Review saved Pocket plan" on the Pockets page, then try '
                    'again.'
                : 'An earlier Pockets change is still syncing. Try again in '
                    'a moment.',
          ),
          findsOneWidget,
        );
        expect(
          find.text("Couldn't apply your plan while offline. Try again when "
              "you're back online."),
          findsNothing,
        );
        expect(find.text('AI budget plan applied successfully!'), findsNothing);
        expect(find.text('Lebensmittel'), findsOneWidget);
        await tester.pump(const Duration(seconds: 8));
      });
    }

    testWidgets(
        'a plan the server could not confirm is held for review: the user is '
        'pointed to the review, never told it is offline', (tester) async {
      await pumpFirstPlan(
        tester,
        createFailure: const PocketsChangeNeedsReview(
          PocketMonthRevisionUnavailable(),
        ),
      );

      expect(
        find.text('Your plan is kept on this device but needs your review '
            'before it is saved. Open "Review saved Pocket plan" on the '
            'Pockets page.'),
        findsOneWidget,
      );
      expect(
        find.text("Couldn't apply your plan while offline. Try again when "
            "you're back online."),
        findsNothing,
      );
      expect(find.text('AI budget plan applied successfully!'), findsNothing);
      await tester.pump(const Duration(seconds: 8));
    });

    testWidgets('an unexpected failure shows a localized message, never raw '
        'exception text', (tester) async {
      await pumpFirstPlan(
        tester,
        createFailure: StateError('Raw English failure text'),
      );

      expect(
        find.text("Couldn't apply your plan. Please try again."),
        findsOneWidget,
      );
      expect(find.textContaining('Raw English failure text'), findsNothing);
      await tester.pump(const Duration(seconds: 8));
    });

    testWidgets(
        'a write deferred to the account that made it shows no offline, '
        'success or raw error message', (tester) async {
      await pumpFirstPlan(
        tester,
        createFailure: const PocketMonthWriteDeferred(),
      );

      expect(
        find.text("Couldn't apply your plan while offline. Try again when "
            "you're back online."),
        findsNothing,
      );
      expect(find.text('AI budget plan applied successfully!'), findsNothing);
      // Its raw English text is never shown.
      expect(
        find.text(const PocketMonthWriteDeferred().toString()),
        findsNothing,
      );
      expect(find.byType(BlockingProcessingDialog), findsNothing);
      await tester.pump(const Duration(seconds: 8));
    });

    testWidgets('pockets created on another device meanwhile are reported',
        (tester) async {
      await pumpFirstPlan(
        tester,
        createFailure: const PocketMonthRevisionConflict(
          expectedRevision: 0,
          currentRevision: 1,
        ),
      );

      expect(
        find.text(
          'Your pockets changed while your plan was being prepared. Please try again.',
        ),
        findsOneWidget,
      );
      expect(find.text('AI budget plan applied successfully!'), findsNothing);
      await tester.pump(const Duration(seconds: 8));
    });
  });

  testWidgets(
      'a plan for copied Pockets whose save fails offline applies to the same '
      'copies when tried again', (tester) async {
    final scopeParams = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      currency: 'EUR',
      periodMonth: DateTime(2026, 12, 1),
    );
    final request = PocketsAiBudgetSuggestionsRequest(
      scopeParams: scopeParams,
      currency: 'EUR',
      locale: 'en-US',
    );
    const plan = PocketsAiBudgetSuggestions(
      summary: 'Last month, adjusted.',
      totalSuggestedCents: 40000,
      suggestedTotalBudgetCents: 40000,
      usesPreviousMonthPockets: true,
      suggestions: [
        PocketsAiBudgetSuggestion(
          envelopeId: 'source-food',
          pocketName: 'Food',
          amountCents: 40000,
          reason: 'Based on last month.',
        ),
      ],
    );
    final notifier = _TestPocketsNotifier(
      PocketsState.initial().copyWith(
        isLoading: false,
        currency: 'EUR',
        periodMonth: DateTime(2026, 12, 1),
        hasPreviousMonthPockets: true,
      ),
      copiedPockets: const {'source-food': 'copied-food'},
    )..saveFailures.add(PocketsOfflineUnavailable(TimeoutException('x')));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pocketsProvider(scopeParams).overrideWith((ref) => notifier),
          pocketsAiBudgetSuggestionsProvider(request).overrideWith(
            (ref) => Future.value(plan),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en', 'US'),
          home: PocketsAiBudgetSuggestionsPage(
            scopeParams: scopeParams,
            currency: 'EUR',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> apply() async {
      await tester.ensureVisible(find.byType(PrimaryAdaptiveButton));
      await tester.tap(find.byType(PrimaryAdaptiveButton));
      await tester.pumpAndSettle();
    }

    await apply();
    expect(notifier.copyAllowsQueue, [false]);
    expect(notifier.saveAllowsQueue, [false]);
    expect(
      find.text("Couldn't apply your plan while offline. Try again when "
          "you're back online."),
      findsOneWidget,
    );
    expect(find.text('AI budget plan applied successfully!'), findsNothing);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();

    // Tried again: no second copy, and the amounts go to the copies.
    await apply();
    expect(notifier.copyAllowsQueue, [false]);
    expect(notifier.appliedAmounts.last, {'copied-food': 40000});
    expect(notifier.saveAllowsQueue, [false, false]);
    expect(find.text('AI budget plan applied successfully!'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
      'opened from a view of two currencies, a plan changes only its own '
      'currency\'s Pockets', (tester) async {
    final viewScope = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      currency: 'EUR',
      selectedCurrencies: const ['EUR', 'USD'],
      periodMonth: DateTime(2026, 12, 1),
    );
    final planScope = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      currency: 'EUR',
      periodMonth: DateTime(2026, 12, 1),
    );
    const plan = PocketsAiBudgetSuggestions(
      summary: 'Last month, adjusted.',
      totalSuggestedCents: 40000,
      suggestedTotalBudgetCents: 40000,
      usesPreviousMonthPockets: true,
      suggestions: [
        PocketsAiBudgetSuggestion(
          envelopeId: 'source-food',
          pocketName: 'Food',
          amountCents: 40000,
          reason: 'Based on last month.',
        ),
      ],
    );
    final emptyMonth = PocketsState.initial().copyWith(
      isLoading: false,
      currency: 'EUR',
      periodMonth: DateTime(2026, 12, 1),
      hasPreviousMonthPockets: true,
    );
    final view = _TestPocketsNotifier(emptyMonth);
    final eur = _TestPocketsNotifier(
      emptyMonth,
      copiedPockets: const {'source-food': 'copied-food'},
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pocketsProvider(viewScope).overrideWith((ref) => view),
          pocketsProvider(planScope).overrideWith((ref) => eur),
          for (final scope in [viewScope, planScope])
            pocketsAiBudgetSuggestionsProvider(
              PocketsAiBudgetSuggestionsRequest(
                scopeParams: scope,
                currency: 'EUR',
                locale: 'en-US',
              ),
            ).overrideWith((ref) => Future.value(plan)),
        ],
        child: MaterialApp(
          locale: const Locale('en', 'US'),
          home: PocketsAiBudgetSuggestionsPage(
            scopeParams: viewScope,
            currency: 'EUR',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(PrimaryAdaptiveButton));
    await tester.tap(find.byType(PrimaryAdaptiveButton));
    await tester.pumpAndSettle();

    expect(eur.copyAllowsQueue, [false]);
    expect(eur.appliedAmounts, [
      {'copied-food': 40000},
    ]);
    expect(eur.saveCount, 1);
    expect(view.copyAllowsQueue, isEmpty);
    expect(view.saveCount, 0);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
      'a held copy of last month\'s Pockets keeps the plan here, unapplied, '
      'and says so; trying again does not copy again', (tester) async {
    final scopeParams = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      currency: 'EUR',
      periodMonth: DateTime(2026, 12, 1),
    );
    final request = PocketsAiBudgetSuggestionsRequest(
      scopeParams: scopeParams,
      currency: 'EUR',
      locale: 'en-US',
    );
    const plan = PocketsAiBudgetSuggestions(
      summary: 'Last month, adjusted.',
      totalSuggestedCents: 40000,
      suggestedTotalBudgetCents: 40000,
      usesPreviousMonthPockets: true,
      suggestions: [
        PocketsAiBudgetSuggestion(
          envelopeId: 'source-food',
          pocketName: 'Food',
          amountCents: 40000,
          reason: 'Based on last month.',
        ),
      ],
    );
    final notifier = _TestPocketsNotifier(
      PocketsState.initial().copyWith(
        isLoading: false,
        currency: 'EUR',
        periodMonth: DateTime(2026, 12, 1),
        hasPreviousMonthPockets: true,
      ),
      copyFailure: const PocketsChangeNeedsReview(
        PocketMonthRevisionUnavailable(),
        isCopy: true,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pocketsProvider(scopeParams).overrideWith((ref) => notifier),
          pocketsAiBudgetSuggestionsProvider(request).overrideWith(
            (ref) => Future.value(plan),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en', 'US'),
          home: PocketsAiBudgetSuggestionsPage(
            scopeParams: scopeParams,
            currency: 'EUR',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    const heldCopy = "Last month's Pockets were copied but need your review "
        'before your plan can be applied. Open "Review saved Pocket plan" on '
        'the Pockets page first.';
    Future<void> apply() async {
      await tester.ensureVisible(find.byType(PrimaryAdaptiveButton));
      await tester.tap(find.byType(PrimaryAdaptiveButton));
      await tester.pumpAndSettle();
    }

    await apply();
    expect(find.text(heldCopy), findsOneWidget);
    expect(
      find.text('Your plan is kept on this device but needs your review '
          'before it is saved. Open "Review saved Pocket plan" on the '
          'Pockets page.'),
      findsNothing,
    );
    expect(notifier.appliedAmounts, isEmpty);
    expect(notifier.saveCount, 0);
    // The plan stays here.
    expect(find.text('Food'), findsWidgets);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();

    await apply();
    expect(find.text(heldCopy), findsOneWidget);
    expect(notifier.copyAllowsQueue, [false]);
    expect(notifier.saveCount, 0);
    expect(find.text('AI budget plan applied successfully!'), findsNothing);
    await tester.pump(const Duration(seconds: 8));
  });

  group('a plan for last month\'s Pockets', () {
    final scopeParams = PocketsScopeParams(
      scope: PocketsScopeType.personal,
      currency: 'EUR',
      periodMonth: DateTime(2026, 12, 1),
    );
    final request = PocketsAiBudgetSuggestionsRequest(
      scopeParams: scopeParams,
      currency: 'EUR',
      locale: 'en-US',
    );
    const plan = PocketsAiBudgetSuggestions(
      summary: 'Last month, adjusted.',
      totalSuggestedCents: 40000,
      suggestedTotalBudgetCents: 40000,
      usesPreviousMonthPockets: true,
      suggestions: [
        PocketsAiBudgetSuggestion(
          envelopeId: 'source-food',
          pocketName: 'Food',
          amountCents: 40000,
          reason: 'Based on last month.',
        ),
      ],
    );
    const lineage = {'source-food': 'lineage-copied-food'};
    PocketEnvelope copiedFood({String? rolloverGroupId}) => PocketEnvelope(
          id: 'copied-food',
          name: 'Food',
          budgetAmountCents: 1000,
          spent: 0,
          currency: 'EUR',
          lastUpdated: DateTime(2026, 12),
          rolloverGroupId: rolloverGroupId,
        );
    PocketsState month({List<PocketEnvelope> pockets = const []}) =>
        PocketsState.initial().copyWith(
          isLoading: false,
          currency: 'EUR',
          periodMonth: DateTime(2026, 12, 1),
          hasPreviousMonthPockets: true,
          saved: pockets,
          editing: pockets,
        );
    const applied = 'AI budget plan applied successfully!';

    Future<void> pumpPage(
      WidgetTester tester,
      _TestPocketsNotifier notifier,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pocketsProvider(scopeParams).overrideWith((ref) => notifier),
            pocketsAiBudgetSuggestionsProvider(request).overrideWith(
              (ref) => Future.value(plan),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('en', 'US'),
            home: PocketsAiBudgetSuggestionsPage(
              scopeParams: scopeParams,
              currency: 'EUR',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> apply(WidgetTester tester) async {
      await tester.ensureVisible(find.byType(PrimaryAdaptiveButton));
      await tester.tap(find.byType(PrimaryAdaptiveButton));
      await tester.pumpAndSettle();
    }

    Future<void> clearToast(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    }

    testWidgets(
        'a held copy, once reviewed, lets the plan apply to the copies',
        (tester) async {
      final notifier = _TestPocketsNotifier(
        month(),
        copyFailure: const PocketsChangeNeedsReview(
          PocketMonthRevisionUnavailable(),
          isCopy: true,
          sourceRolloverGroupIds: lineage,
        ),
      );
      await pumpPage(tester, notifier);
      await apply(tester);
      await clearToast(tester);

      // Reviewed and kept: the copies are now the month's Pockets.
      notifier.heldForReview = false;
      notifier.state = month(
        pockets: [copiedFood(rolloverGroupId: 'lineage-copied-food')],
      );
      await tester.pumpAndSettle();
      await apply(tester);

      expect(notifier.copyAllowsQueue, [false]);
      expect(notifier.appliedAmounts, [
        {'copied-food': 40000},
      ]);
      expect(notifier.saveCount, 1);
      expect(find.text(applied), findsOneWidget);
      await clearToast(tester);
    });

    testWidgets(
        'a copy applied while its step failed asks to apply again; applying '
        'again binds the plan to the copies, without copying again',
        (tester) async {
      final notifier = _TestPocketsNotifier(
        month(),
        copiedPockets: const {'source-food': 'copied-food'},
        copyFailure: const PocketsCopiedApplyAgain(
          copiedPocketIds: {},
          sourceRolloverGroupIds: lineage,
        ),
      );
      await pumpPage(tester, notifier);

      await apply(tester);
      expect(
        find.text("Last month's Pockets were copied. Tap Apply again."),
        findsOneWidget,
      );
      expect(notifier.appliedAmounts, isEmpty);
      expect(notifier.saveCount, 0);
      expect(find.text(applied), findsNothing);
      await clearToast(tester);

      await apply(tester);
      expect(notifier.copyAllowsQueue, [false]);
      expect(notifier.appliedAmounts, [
        {'copied-food': 40000},
      ]);
      expect(notifier.saveCount, 1);
      expect(find.text(applied), findsOneWidget);
      await clearToast(tester);
    });

    testWidgets(
        'Pockets in the month but no known copies: never applied by last '
        'month\'s IDs', (tester) async {
      final notifier = _TestPocketsNotifier(
        month(pockets: [copiedFood()]),
      );
      await pumpPage(tester, notifier);

      await apply(tester);

      expect(notifier.appliedAmounts, isEmpty);
      expect(notifier.saveCount, 0);
      expect(
        find.text('Your pockets changed while your plan was being prepared. '
            'Please try again.'),
        findsOneWidget,
      );
      expect(find.text(applied), findsNothing);
      await clearToast(tester);
    });

    testWidgets('a copy still being sent by the outbox: the plan stays, '
        'nothing is applied', (tester) async {
      final notifier = _TestPocketsNotifier(
        month(),
        copyFailure: const PocketsChangeStillSyncing(
          isCopy: true,
          sourceRolloverGroupIds: lineage,
        ),
      );
      await pumpPage(tester, notifier);

      await apply(tester);

      expect(
        find.text('Your Pockets are still being saved. Try again in a moment.'),
        findsOneWidget,
      );
      expect(notifier.appliedAmounts, isEmpty);
      expect(notifier.saveCount, 0);
      expect(find.text(applied), findsNothing);
      expect(find.text('Food'), findsWidgets);
      await clearToast(tester);
    });

    // A copy whose Pockets still have their temporary IDs on screen.
    const tempLineage = {'source-food': 'lineage-optimistic-pocket-1'};
    _TestPocketsNotifier copiedWithTemporaryIds() => _TestPocketsNotifier(
          month(),
          copiedPockets: const {'source-food': 'optimistic-pocket-1'},
          copyFailure: const PocketsCopiedApplyAgain(
            copiedPocketIds: {},
            sourceRolloverGroupIds: tempLineage,
          ),
        );

    testWidgets(
        'copies shown by temporary IDs are read again first; the plan is '
        'applied to their saved IDs', (tester) async {
      final notifier = copiedWithTemporaryIds();
      notifier.stateAfterReload = month(
        pockets: [copiedFood(rolloverGroupId: 'lineage-optimistic-pocket-1')],
      );
      await pumpPage(tester, notifier);
      await apply(tester);
      await clearToast(tester);

      await apply(tester);

      expect(notifier.reloads, 1);
      expect(notifier.appliedAmounts, [
        {'copied-food': 40000},
      ]);
      expect(notifier.saveCount, 1);
      expect(find.text(applied), findsOneWidget);
      await clearToast(tester);
    });

    for (final (name, reloadSucceeds) in [
      ('still temporary after reading again', true),
      ('reading again failed', false),
    ]) {
      testWidgets('copies shown by temporary IDs, $name: asks to apply again '
          'and saves nothing', (tester) async {
        final notifier = copiedWithTemporaryIds()
          ..reloadSucceeds = reloadSucceeds;
        await pumpPage(tester, notifier);
        await apply(tester);
        await clearToast(tester);

        await apply(tester);

        expect(notifier.reloads, 1);
        expect(
          find.text("Last month's Pockets were copied. Tap Apply again."),
          findsOneWidget,
        );
        expect(notifier.appliedAmounts, isEmpty);
        expect(notifier.saveCount, 0);
        expect(find.text(applied), findsNothing);
        await clearToast(tester);
      });
    }

    testWidgets('a known copy that is no longer in the month: refused, '
        'nothing applied', (tester) async {
      final notifier = _TestPocketsNotifier(
        month(),
        copiedPockets: const {'source-food': 'copied-food'},
        copyFailure: const PocketsCopiedApplyAgain(
          copiedPocketIds: {'source-food': 'removed-food'},
          sourceRolloverGroupIds: {},
        ),
      );
      await pumpPage(tester, notifier);
      await apply(tester);
      await clearToast(tester);

      await apply(tester);

      expect(notifier.appliedAmounts, isEmpty);
      expect(notifier.saveCount, 0);
      expect(
        find.text('Your pockets changed while your plan was being prepared. '
            'Please try again.'),
        findsOneWidget,
      );
      await clearToast(tester);
    });

    testWidgets('a copy replaced by a newer change shows nothing',
        (tester) async {
      final notifier = _TestPocketsNotifier(
        month(),
        copyFailure: const PocketsChangeSuperseded('replaced'),
      );
      await pumpPage(tester, notifier);

      await apply(tester);

      expect(find.text(applied), findsNothing);
      expect(
        find.text("Couldn't apply your plan. Please try again."),
        findsNothing,
      );
      expect(notifier.saveCount, 0);
      await clearToast(tester);
    });
  });
}
