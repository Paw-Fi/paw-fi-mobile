// ignore_for_file: unused_element

import 'dart:async';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/home/presentation/widgets/currency_selector_modal.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/domain/preauth_budget_amounts.dart';
import 'package:moneko/features/onboarding/domain/budget_recommender.dart';
import 'package:moneko/features/onboarding/domain/preauth_budget_profile.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_intent_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_question_steps.dart';
import 'package:moneko/features/onboarding/presentation/widgets/moneko_guide.dart';
import 'package:moneko/features/onboarding/presentation/widgets/onboarding_backdrop.dart';
import 'package:moneko/features/onboarding/presentation/widgets/onboarding_page_frame.dart';
import 'package:moneko/features/onboarding/presentation/widgets/starter_plan_list.dart';
import 'package:moneko/features/pockets/presentation/constants/budget_templates.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/currency_flags.dart';
import 'package:moneko/shared/widgets/moneko_action_sheet.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:moneko/shared/widgets/plain_adaptive_button.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

import 'package:moneko/shared/widgets/status_bar_overlay_region.dart';

// The plan comes last: its amount and its Pockets follow from the answers, so
// it is only shown once every question has one.
const _kStepCurrency = 0;
const _kStepHousingSituation = 1;
const _kStepBillSplit = 2;
const _kStepSubscriptions = 3;
const _kStepEatingOut = 4;
const _kStepLifestyle = 5;
const _kStepGoal = 6;
const _kStepSavingsTarget = 7;
const _kStepStarter = 8;
const _kFirstQuestionStep = _kStepHousingSituation;
const _kQuestionStepCount = 7;

/// What Moneko says about each step.
class _StepGuide extends StatelessWidget {
  const _StepGuide({required this.step, required this.intent});

  final int step;
  final String intent;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (mood, message) = switch (step) {
      _kStepStarter => (MonekoMood.plan, l10n.onboardingGuidePlan),
      _kStepHousingSituation => (MonekoMood.home, l10n.onboardingGuideHome),
      _kStepBillSplit => (
        MonekoMood.sharedBills,
        l10n.onboardingGuideSharedBills,
      ),
      _kStepSubscriptions => (
        MonekoMood.subscriptions,
        l10n.onboardingGuideSubscriptions,
      ),
      _kStepEatingOut => (MonekoMood.eatingOut, l10n.onboardingGuideEatingOut),
      _kStepLifestyle => (MonekoMood.lifestyle, l10n.onboardingGuideLifestyle),
      _kStepGoal => (MonekoMood.goal, l10n.onboardingGuideGoal),
      _kStepSavingsTarget => (MonekoMood.savings, l10n.onboardingGuideSavings),
      _ => (
        MonekoMood.budget,
        switch (intent) {
          OnboardingIntent.trackSpending => l10n.onboardingGuideTrackBudget,
          OnboardingIntent.splitExpenses => l10n.onboardingGuideSplitBudget,
          _ => l10n.onboardingGuideBudget,
        },
      ),
    };
    // Large type must leave room for the step itself.
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.3,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: MonekoGuide(mood: mood, message: message),
      ),
    );
  }
}

/// The first question without an answer, or the plan once all have one.
int _nextOpenStep(OnboardingPreauthDraft draft) {
  final question = draft.openQuestion;
  return question == null
      ? _kStepStarter
      : _kFirstQuestionStep + budgetQuestionIds.indexOf(question);
}

String _questionId(int step) => budgetQuestionIds[step - _kFirstQuestionStep];

Set<int> _answeredSteps(OnboardingPreauthDraft draft) => {
  for (var step = _kFirstQuestionStep; step < _kStepStarter; step++)
    if (draft.answers.containsKey(_questionId(step))) step,
};

class OnboardingPreAuthFlowPage extends HookConsumerWidget {
  const OnboardingPreAuthFlowPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final pageController = usePageController();
    final currentPage = useState(0);
    final isLoaded = useState(false);
    final draftState = useState(OnboardingPreauthDraft.initial());
    final answeredOptionSteps = useState<Set<int>>(<int>{});
    final isAutoAdvancing = useState(false);
    final isMakingPlan = useState(false);
    final making = useAnimationController(
      duration: MonekoMakingPlan.duration,
      // Otherwise it would only flash by without animations.
      animationBehavior: AnimationBehavior.preserve,
    );

    useEffect(() {
      final store = ref.read(onboardingPreauthDraftStoreProvider);
      var draft = store.load();
      if (draft.flowVersion < kOnboardingPreauthFlowVersion) {
        // Before version 5 the currency question came late and USD was only
        // its default.
        final shouldResetCurrency =
            draft.flowVersion < 5 &&
            draft.currentStep <= 5 &&
            draft.selectedCurrency.trim().toUpperCase() == 'USD';
        if (shouldResetCurrency) draft = draft.copyWith(selectedCurrency: '');
        draft = draft.copyWith(
          flowVersion: kOnboardingPreauthFlowVersion,
          currentStep: _nextOpenStep(draft),
          wantsStarterPockets: true,
        );
        unawaited(store.save(draft));
      }
      draftState.value = draft;
      final normalizedStep = draft.selectedCurrency.trim().isEmpty
          ? _kStepCurrency
          : draft.currentStep.clamp(0, _nextOpenStep(draft));
      currentPage.value = normalizedStep;
      answeredOptionSteps.value = _answeredSteps(draft);
      if (normalizedStep != draft.currentStep) {
        unawaited(store.save(draft.copyWith(currentStep: normalizedStep)));
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted || !pageController.hasClients) return;
        pageController.jumpToPage(currentPage.value);
      });
      isLoaded.value = true;
      return null;
    }, const []);

    // Read after the effect above, which loads the draft.
    final isPartOfPath = draftState.value.isBudgetPartOfPath;

    Future<void> persistDraft(OnboardingPreauthDraft draft) async {
      if (!context.mounted) return;
      draftState.value = draft;
      await ref.read(onboardingPreauthDraftStoreProvider).save(draft);
    }

    void markAnswered(int stepIndex) {
      if (!context.mounted) return;
      answeredOptionSteps.value = {...answeredOptionSteps.value, stepIndex};
    }

    Future<void> goToPage(int index) async {
      final nextDraft = draftState.value.copyWith(currentStep: index);
      await persistDraft(nextDraft);
      if (!pageController.hasClients) return;
      final isNeighbour = (index - currentPage.value).abs() <= 1;
      if (isNeighbour &&
          context.mounted &&
          !MediaQuery.disableAnimationsOf(context)) {
        await pageController.animateToPage(
          index,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeInOut,
        );
      } else {
        // Sliding past the questions in between would show them.
        pageController.jumpToPage(index);
      }
    }

    void goBack() {
      switch (currentPage.value) {
        case _kStepCurrency:
          context.go(onboardingIntentLocation);
        default:
          unawaited(goToPage(currentPage.value - 1));
      }
    }

    /// Shows the plan, or the first question it still needs.
    Future<void> showPlan() async {
      final preparedDraft = derivePreauthBudgetProfile(draftState.value);
      final recommendation = BudgetRecommender.recommend(
        context,
        preparedDraft,
      );
      // The estimate is recalculated from the answers each time, so only an
      // amount the user entered is stored as the budget.
      await persistDraft(
        draftState.value.copyWith(
          recommendedTemplateId: recommendation.recommendedTemplateId,
        ),
      );
      await goToPage(_nextOpenStep(draftState.value));
    }

    /// The last answer was given: Moneko makes the plan before it is shown.
    Future<void> makePlan() async {
      final step = _nextOpenStep(draftState.value);
      try {
        if (step == _kStepStarter) {
          isMakingPlan.value = true;
          // Someone who leaves meanwhile comes back to the plan.
          await persistDraft(draftState.value.copyWith(currentStep: step));
          await making.forward(from: 0);
          if (!context.mounted) return;
        }
        await showPlan();
      } finally {
        if (context.mounted) isMakingPlan.value = false;
      }
    }

    Future<void> next() async {
      switch (currentPage.value) {
        case _kStepCurrency:
          await showPlan();
        case _kStepSavingsTarget:
          await makePlan();
        case _kStepStarter:
          final isSignedIn = !ref.read(authProvider).isEmpty;
          final draft = draftState.value;
          await finishOnboardingChoice(
            context,
            ref,
            draft.copyWith(
              intent: isPartOfPath ? draft.intent : OnboardingIntent.makeBudget,
              wantsStarterPockets: true,
              // A guest's plan is saved right after signing up, and a plan
              // for a Space once that Space exists.
              planChoice:
                  isSignedIn && draft.intent != OnboardingIntent.splitExpenses
                  ? OnboardingPlanChoice.save
                  : '',
            ),
          );
        default:
          await goToPage(currentPage.value + 1);
      }
    }

    Future<void> trackInstead() => finishOnboardingChoice(
      context,
      ref,
      draftState.value
          .withAnswer('intent', OnboardingIntent.trackSpending)
          .withAnswer('first_action', OnboardingFirstAction.addExpense)
          .copyWith(
            intent: OnboardingIntent.trackSpending,
            firstAction: OnboardingFirstAction.addExpense,
            wantsStarterPockets: false,
          ),
    );

    Future<void> answerAndAdvance({
      required int stepIndex,
      required OnboardingPreauthDraft nextDraft,
      String? selectedValue,
      VoidCallback? afterPersist,
    }) async {
      if (!context.mounted || isAutoAdvancing.value) return;
      isAutoAdvancing.value = true;
      try {
        HapticFeedback.lightImpact();
        markAnswered(stepIndex);
        await persistDraft(
          nextDraft.withAnswer(_questionId(stepIndex), selectedValue),
        );
        afterPersist?.call();
        if (!context.mounted) return;
        await next();
      } finally {
        if (context.mounted) {
          isAutoAdvancing.value = false;
        }
      }
    }

    final isQuestionStep =
        currentPage.value != _kStepCurrency &&
        currentPage.value != _kStepStarter;
    final hasAllAnswers = _nextOpenStep(draftState.value) == _kStepStarter;
    final plan = derivePreauthBudgetProfile(draftState.value);
    final hasBlockingRecommendation =
        currentPage.value == _kStepStarter &&
        BudgetRecommender.recommend(context, plan).hasBlockingError;

    if (!isLoaded.value) {
      return StatusBarOverlayRegion(
        child: AdaptiveScaffold(
          body: OnboardingBackdrop(
            child: Center(
              child: CircularProgressIndicator(color: colorScheme.primary),
            ),
          ),
        ),
      );
    }

    return StatusBarOverlayRegion(
      child: AdaptiveScaffold(
        appBar: null,
        body: _MakingPlanOver(
          making: isMakingPlan.value ? making : null,
          child: OnboardingBackdrop(
            child: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                    child: Row(
                      children: [
                        IconButton(
                          onPressed: goBack,
                          tooltip: context.l10n.back,
                          style: IconButton.styleFrom(
                            backgroundColor: colorScheme.cardSurface,
                          ),
                          icon: Icon(
                            Icons.arrow_back_rounded,
                            size: 20,
                            color: colorScheme.mutedForeground,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: isQuestionStep
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(999),
                                  child: LinearProgressIndicator(
                                    value:
                                        (currentPage.value -
                                            _kFirstQuestionStep +
                                            1) /
                                        _kQuestionStepCount,
                                    minHeight: 10,
                                    backgroundColor: colorScheme.mutedForeground
                                        .withValues(alpha: 0.25),
                                    color: colorScheme.primary,
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        _StepGuide(
                          step: currentPage.value,
                          intent: draftState.value.intent,
                        ),
                        Expanded(
                          child: PageView(
                            controller: pageController,
                            physics: const NeverScrollableScrollPhysics(),
                            onPageChanged: (i) => currentPage.value = i,
                            children: [
                              _PreAuthCurrencyStep(
                                selectedCurrency:
                                    draftState.value.selectedCurrency,
                                monthlyAmount: draftState.value.hasTypedBudget
                                    ? draftState.value.monthlyBudget
                                    : 0,
                                onChanged: (value) {
                                  unawaited(
                                    persistDraft(
                                      draftState.value.withCurrency(value),
                                    ),
                                  );
                                },
                                onAmountChanged: (value) => unawaited(
                                  persistDraft(
                                    draftState.value
                                        .withAnswer(
                                          'monthly_spending_limit',
                                          budgetAnswerAmount(value),
                                        )
                                        .copyWith(monthlyBudget: value ?? 0),
                                  ),
                                ),
                              ),
                              _PreAuthLivingSituationStep(
                                selectedLiving: draftState.value.housingType,
                                hasAnswered: answeredOptionSteps.value.contains(
                                  _kStepHousingSituation,
                                ),
                                onChanged: (living) {
                                  final nextDraft = switch (living) {
                                    'mortgage' => draftState.value.copyWith(
                                      livingSituation: 'owning',
                                      housingType: 'mortgage',
                                    ),
                                    'family_home' => draftState.value.copyWith(
                                      livingSituation: 'family',
                                      housingType: 'family_home',
                                      householdProfile: 'family',
                                    ),
                                    'paid_off' => draftState.value.copyWith(
                                      livingSituation: 'owning',
                                      housingType: 'paid_off',
                                    ),
                                    _ => draftState.value.copyWith(
                                      livingSituation: 'renting',
                                      housingType: 'rent',
                                    ),
                                  };
                                  unawaited(
                                    answerAndAdvance(
                                      stepIndex: _kStepHousingSituation,
                                      nextDraft: nextDraft,
                                      selectedValue: living,
                                    ),
                                  );
                                },
                              ),
                              _PreAuthBillSplitStep(
                                selectedFrequency:
                                    draftState.value.billSplitFrequency,
                                hasAnswered: answeredOptionSteps.value.contains(
                                  _kStepBillSplit,
                                ),
                                onChanged: (value) {
                                  final nextDraft = draftState.value.copyWith(
                                    billSplitFrequency: value,
                                    wantsSharedSpace: value != 'none',
                                  );
                                  unawaited(
                                    answerAndAdvance(
                                      stepIndex: _kStepBillSplit,
                                      nextDraft: nextDraft,
                                      selectedValue: value,
                                    ),
                                  );
                                },
                              ),
                              _PreAuthSubscriptionsStep(
                                selectedLevel:
                                    draftState.value.subscriptionsLevel,
                                hasAnswered: answeredOptionSteps.value.contains(
                                  _kStepSubscriptions,
                                ),
                                onChanged: (value) {
                                  final nextDraft = draftState.value.copyWith(
                                    subscriptionsLevel: value,
                                  );
                                  unawaited(
                                    answerAndAdvance(
                                      stepIndex: _kStepSubscriptions,
                                      nextDraft: nextDraft,
                                      selectedValue: value,
                                    ),
                                  );
                                },
                              ),
                              _PreAuthEatingOutStep(
                                selectedFrequency:
                                    draftState.value.eatingOutFrequency,
                                hasAnswered: answeredOptionSteps.value.contains(
                                  _kStepEatingOut,
                                ),
                                onChanged: (value) {
                                  final nextDraft = draftState.value.copyWith(
                                    eatingOutFrequency: value,
                                  );
                                  unawaited(
                                    answerAndAdvance(
                                      stepIndex: _kStepEatingOut,
                                      nextDraft: nextDraft,
                                      selectedValue: value,
                                    ),
                                  );
                                },
                              ),
                              _PreAuthLifestyleStep(
                                selectedLifestyle:
                                    draftState.value.lifestyleFocus,
                                hasAnswered: answeredOptionSteps.value.contains(
                                  _kStepLifestyle,
                                ),
                                onLifestyleChanged: (value) {
                                  final nextDraft = draftState.value.copyWith(
                                    lifestyleFocus: value,
                                  );
                                  unawaited(
                                    answerAndAdvance(
                                      stepIndex: _kStepLifestyle,
                                      nextDraft: nextDraft,
                                      selectedValue: value,
                                    ),
                                  );
                                },
                              ),
                              _PreAuthGoalStep(
                                selectedGoal: draftState.value.primaryGoal,
                                hasAnswered: answeredOptionSteps.value.contains(
                                  _kStepGoal,
                                ),
                                onGoalChanged: (value) {
                                  final nextDraft = draftState.value.copyWith(
                                    primaryGoal: value,
                                  );
                                  unawaited(
                                    answerAndAdvance(
                                      stepIndex: _kStepGoal,
                                      nextDraft: nextDraft,
                                      selectedValue: value,
                                    ),
                                  );
                                },
                              ),
                              _PreAuthSavingsTargetStep(
                                selectedMode: draftState.value.savingsMode,
                                hasAnswered: answeredOptionSteps.value.contains(
                                  _kStepSavingsTarget,
                                ),
                                onChanged: (value) {
                                  final nextDraft = draftState.value.copyWith(
                                    savingsMode: value,
                                    savingsAmount: 0,
                                    savingsPercent: 0,
                                  );
                                  unawaited(
                                    answerAndAdvance(
                                      stepIndex: _kStepSavingsTarget,
                                      nextDraft: nextDraft,
                                      selectedValue: value,
                                    ),
                                  );
                                },
                              ),
                              _PreAuthStarterStep(
                                draft: draftState.value,
                                onDraftChanged: (draft) =>
                                    unawaited(persistDraft(draft)),
                                onChangeAnswers: () =>
                                    unawaited(goToPage(_kFirstQuestionStep)),
                                onTrackInstead: isPartOfPath
                                    ? null
                                    : () => unawaited(trackInstead()),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (isQuestionStep) ...[
                          // Only when changing the answers of a finished plan.
                          if (hasAllAnswers && !isAutoAdvancing.value)
                            PlainAdaptiveButton(
                              onPressed: () => unawaited(showPlan()),
                              child: Text(
                                context.l10n.onboardingBudgetBackToPlan,
                              ),
                            ),
                        ] else
                          SizedBox(
                            width: double.infinity,
                            height:
                                MediaQuery.textScalerOf(context).scale(16) > 20
                                ? null
                                : 52,
                            child: PrimaryAdaptiveButton(
                              onPressed:
                                  draftState.value.selectedCurrency
                                          .trim()
                                          .isEmpty ||
                                      hasBlockingRecommendation
                                  ? null
                                  : () => unawaited(next()),
                              child: Text(
                                currentPage.value == _kStepCurrency
                                    ? hasAllAnswers
                                          ? context.l10n.onboardingBudgetSeePlan
                                          : context.l10n.continueAction
                                    : ref.watch(authProvider).isEmpty ||
                                          draftState.value.intent ==
                                              OnboardingIntent.splitExpenses
                                    ? context.l10n.continueAction
                                    : context.l10n.onboardingConfirmPlanSave,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(height: 8),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Covers [child] while the plan is being made, and fades out over the plan.
class _MakingPlanOver extends StatelessWidget {
  const _MakingPlanOver({required this.making, required this.child});

  /// Null when no plan is being made.
  final Animation<double>? making;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final making = this.making;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 300),
          child: making == null
              ? const SizedBox.shrink()
              : MonekoMakingPlan(progress: making),
        ),
      ],
    );
  }
}

OnboardingQuestionStep _sharedQuestionStep(int index) =>
    onboardingSharedQuestionSteps[index];

List<(String label, String value)> _sharedQuestionOptions(
  BuildContext context,
  int index,
) => _sharedQuestionStep(index).options
    .map((option) => (option.getLabel(context), option.value))
    .toList(growable: false);

class _PreAuthHelpFocusStep extends StatelessWidget {
  const _PreAuthHelpFocusStep({
    required this.selectedFocus,
    required this.hasAnswered,
    required this.onChanged,
  });

  final String selectedFocus;
  final bool hasAnswered;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final step = _sharedQuestionStep(0);
    return _PreAuthQuestionOptionsStep(
      title: step.getTitle(context),
      options: _sharedQuestionOptions(context, 0),
      selectedValue: hasAnswered ? selectedFocus : '',
      onChanged: onChanged,
    );
  }
}

class _PreAuthLivingSituationStep extends StatelessWidget {
  const _PreAuthLivingSituationStep({
    required this.selectedLiving,
    required this.hasAnswered,
    required this.onChanged,
  });

  final String selectedLiving;
  final bool hasAnswered;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final step = _sharedQuestionStep(0);
    return _PreAuthQuestionOptionsStep(
      title: step.getTitle(context),
      options: _sharedQuestionOptions(context, 0),
      selectedValue: hasAnswered ? selectedLiving : '',
      onChanged: onChanged,
    );
  }
}

class _PreAuthEatingOutStep extends StatelessWidget {
  const _PreAuthEatingOutStep({
    required this.selectedFrequency,
    required this.hasAnswered,
    required this.onChanged,
  });

  final String selectedFrequency;
  final bool hasAnswered;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final step = _sharedQuestionStep(3);
    return _PreAuthQuestionOptionsStep(
      title: step.getTitle(context),
      options: _sharedQuestionOptions(context, 3),
      selectedValue: hasAnswered ? selectedFrequency : '',
      onChanged: onChanged,
    );
  }
}

class _PreAuthSubscriptionsStep extends StatelessWidget {
  const _PreAuthSubscriptionsStep({
    required this.selectedLevel,
    required this.hasAnswered,
    required this.onChanged,
  });

  final String selectedLevel;
  final bool hasAnswered;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final step = _sharedQuestionStep(2);
    return _PreAuthQuestionOptionsStep(
      title: step.getTitle(context),
      options: _sharedQuestionOptions(context, 2),
      selectedValue: hasAnswered ? selectedLevel : '',
      onChanged: onChanged,
    );
  }
}

class _PreAuthPetsStep extends StatelessWidget {
  const _PreAuthPetsStep({
    required this.hasPets,
    required this.hasAnswered,
    required this.onChanged,
  });

  final bool hasPets;
  final bool hasAnswered;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final step = _sharedQuestionStep(4);
    return _PreAuthQuestionOptionsStep(
      title: step.getTitle(context),
      options: _sharedQuestionOptions(context, 4),
      selectedValue: hasAnswered ? (hasPets ? 'yes' : 'no') : '',
      onChanged: (value) => onChanged(value == 'yes'),
    );
  }
}

class _PreAuthQuestionOptionsStep extends StatelessWidget {
  const _PreAuthQuestionOptionsStep({
    required this.title,
    required this.options,
    required this.selectedValue,
    required this.onChanged,
  });

  final String title;
  final List<(String label, String value)> options;
  final String selectedValue;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                height: 1.05,
                color: colorScheme.foreground,
              ),
            ),
            const SizedBox(height: 20),
            ...options.map(
              (item) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _PreAuthOptionTile(
                  label: item.$1,
                  selected: selectedValue == item.$2,
                  onTap: () => onChanged(item.$2),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PreAuthOptionTile extends StatelessWidget {
  const _PreAuthOptionTile({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.surface.withValues(alpha: 0.0),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            color: selected
                ? colorScheme.primary.withValues(alpha: 0.2)
                : colorScheme.card,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? colorScheme.primary
                  : colorScheme.border.withValues(alpha: 0.35),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w500,
              height: 1.5,
              color: colorScheme.foreground,
            ),
          ),
        ),
      ),
    );
  }
}

class _PreAuthBudgetStep extends HookWidget {
  const _PreAuthBudgetStep({
    required this.monthlyBudget,
    required this.onBudgetChanged,
  });

  final double monthlyBudget;
  final ValueChanged<double> onBudgetChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final controller = useTextEditingController(
      text: monthlyBudget > 0 ? monthlyBudget.toStringAsFixed(0) : '',
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.l10n.onboardingPreAuthBudgetTitle,
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w700,
              color: colorScheme.foreground,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            context.l10n.onboardingPreAuthBudgetSubtitle,
            style: TextStyle(fontSize: 14, color: colorScheme.mutedForeground),
          ),
          const SizedBox(height: 24),
          GestureDetector(
            onTap: () async {
              final symbol = resolveCurrencySymbol('USD');
              final header = Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.brightness == Brightness.dark
                      ? Colors.white.withValues(alpha: 0.05)
                      : Colors.black.withValues(alpha: 0.03),
                  borderRadius: BorderRadius.circular(100),
                  border: Border.all(
                    color: colorScheme.outline.withValues(alpha: 0.08),
                    width: 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.trending_up_rounded,
                      size: 14,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      context.l10n.monthlyBudgetHint,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: colorScheme.foreground,
                      ),
                    ),
                  ],
                ),
              );

              final value = await showCalculatorKeypadSheet(
                context: context,
                initialValue: controller.text,
                prefix: symbol,
                header: header,
              );
              if (value != null) {
                controller.text = value;
                final parsed = double.tryParse(value.trim());
                if (parsed != null && parsed > 0) {
                  onBudgetChanged(parsed);
                }
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              decoration: BoxDecoration(
                color: colorScheme.card,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colorScheme.border),
              ),
              child: Text(
                controller.text.isNotEmpty
                    ? controller.text
                    : context.l10n.monthlyBudgetHint,
                style: TextStyle(
                  color: controller.text.isNotEmpty
                      ? colorScheme.foreground
                      : colorScheme.mutedForeground.withValues(alpha: 0.5),
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PreAuthBillSplitStep extends StatelessWidget {
  const _PreAuthBillSplitStep({
    required this.selectedFrequency,
    required this.hasAnswered,
    required this.onChanged,
  });

  final String selectedFrequency;
  final bool hasAnswered;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return _PreAuthQuestionOptionsStep(
      title: _sharedQuestionStep(1).getTitle(context),
      options: _sharedQuestionOptions(context, 1),
      selectedValue: hasAnswered ? selectedFrequency : '',
      onChanged: onChanged,
    );
  }
}

class _PreAuthHousingStep extends HookWidget {
  const _PreAuthHousingStep({
    required this.housingType,
    required this.housingPayment,
    required this.onHousingTypeChanged,
    required this.onHousingPaymentChanged,
  });

  final String housingType;
  final double housingPayment;
  final ValueChanged<String> onHousingTypeChanged;
  final ValueChanged<double> onHousingPaymentChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final controller = useTextEditingController(
      text: housingPayment > 0 ? housingPayment.toStringAsFixed(0) : '',
    );

    useEffect(() {
      void listener() {
        final parsed = double.tryParse(controller.text.trim());
        if (parsed != null && parsed >= 0) {
          onHousingPaymentChanged(parsed);
        }
      }

      controller.addListener(listener);
      return () => controller.removeListener(listener);
    }, [controller]);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.l10n.onboardingPreAuthHousingTitle,
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Text(
              context.l10n.onboardingPreAuthHousingSubtitle,
              style: TextStyle(color: colorScheme.mutedForeground),
            ),
            const SizedBox(height: 20),
            _PreAuthOptionTile(
              label: context.l10n.rent,
              selected: housingType == 'rent',
              onTap: () => onHousingTypeChanged('rent'),
            ),
            const SizedBox(height: 10),
            _PreAuthOptionTile(
              label: context.l10n.mortgage,
              selected: housingType == 'mortgage',
              onTap: () => onHousingTypeChanged('mortgage'),
            ),
            const SizedBox(height: 10),
            _PreAuthOptionTile(
              label: context.l10n.onboardingPreAuthNotSureEstimate,
              selected: housingType == 'not_sure',
              onTap: () => onHousingTypeChanged('not_sure'),
            ),
            const SizedBox(height: 16),
            if (housingType != 'not_sure')
              TextField(
                controller: controller,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: context.l10n.monthlyHousingAmount,
                  hintText: context.l10n.monthlyHousingAmountHint,
                  filled: true,
                  fillColor: colorScheme.card,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: colorScheme.border),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PreAuthUtilitiesStep extends HookWidget {
  const _PreAuthUtilitiesStep({
    required this.utilitiesKnown,
    required this.utilitiesAmount,
    required this.onUtilitiesKnownChanged,
    required this.onUtilitiesAmountChanged,
  });

  final bool utilitiesKnown;
  final double utilitiesAmount;
  final ValueChanged<bool> onUtilitiesKnownChanged;
  final ValueChanged<double> onUtilitiesAmountChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final controller = useTextEditingController(
      text: utilitiesAmount > 0 ? utilitiesAmount.toStringAsFixed(0) : '',
    );

    useEffect(() {
      void listener() {
        final parsed = double.tryParse(controller.text.trim());
        if (parsed != null && parsed >= 0) {
          onUtilitiesAmountChanged(parsed);
        }
      }

      controller.addListener(listener);
      return () => controller.removeListener(listener);
    }, [controller]);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.l10n.onboardingPreAuthUtilitiesTitle,
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 20),
            _PreAuthOptionTile(
              label: context.l10n.onboardingPreAuthUtilitiesKnown,
              selected: utilitiesKnown,
              onTap: () => onUtilitiesKnownChanged(true),
            ),
            const SizedBox(height: 10),
            _PreAuthOptionTile(
              label: context.l10n.onboardingPreAuthUtilitiesUnknown,
              selected: !utilitiesKnown,
              onTap: () => onUtilitiesKnownChanged(false),
            ),
            const SizedBox(height: 16),
            if (utilitiesKnown)
              TextField(
                controller: controller,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: context.l10n.monthlyUtilitiesAmount,
                  hintText: context.l10n.monthlyUtilitiesAmountHint,
                  filled: true,
                  fillColor: colorScheme.card,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: colorScheme.border),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PreAuthDebtStep extends HookWidget {
  const _PreAuthDebtStep({
    required this.debtMinimumPayments,
    required this.onDebtChanged,
  });

  final double debtMinimumPayments;
  final ValueChanged<double> onDebtChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final controller = useTextEditingController(
      text: debtMinimumPayments > 0
          ? debtMinimumPayments.toStringAsFixed(0)
          : '',
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.l10n.onboardingPreAuthDebtTitle,
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          Text(
            context.l10n.onboardingPreAuthDebtSubtitle,
            style: TextStyle(color: colorScheme.mutedForeground),
          ),
          const SizedBox(height: 16),
          GestureDetector(
            onTap: () async {
              final symbol = resolveCurrencySymbol('USD');
              final header = Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.brightness == Brightness.dark
                      ? Colors.white.withValues(alpha: 0.05)
                      : Colors.black.withValues(alpha: 0.03),
                  borderRadius: BorderRadius.circular(100),
                  border: Border.all(
                    color: colorScheme.outline.withValues(alpha: 0.08),
                    width: 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.credit_card_rounded,
                      size: 14,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      context.l10n.debtMinimumPaymentsHint,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: colorScheme.foreground,
                      ),
                    ),
                  ],
                ),
              );

              final value = await showCalculatorKeypadSheet(
                context: context,
                initialValue: controller.text,
                prefix: symbol,
                header: header,
              );
              if (value != null) {
                controller.text = value;
                final parsed = double.tryParse(value.trim());
                if (parsed != null && parsed >= 0) {
                  onDebtChanged(parsed);
                }
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              decoration: BoxDecoration(
                color: colorScheme.card,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colorScheme.border),
              ),
              child: Text(
                controller.text.isNotEmpty
                    ? controller.text
                    : context.l10n.debtMinimumPaymentsHint,
                style: TextStyle(
                  color: controller.text.isNotEmpty
                      ? colorScheme.foreground
                      : colorScheme.mutedForeground.withValues(alpha: 0.5),
                  fontSize: 16,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PreAuthSavingsStep extends HookWidget {
  const _PreAuthSavingsStep({
    required this.savingsMode,
    required this.savingsAmount,
    required this.savingsPercent,
    required this.onSavingsModeChanged,
    required this.onSavingsAmountChanged,
    required this.onSavingsPercentChanged,
  });

  final String savingsMode;
  final double savingsAmount;
  final double savingsPercent;
  final ValueChanged<String> onSavingsModeChanged;
  final ValueChanged<double> onSavingsAmountChanged;
  final ValueChanged<double> onSavingsPercentChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final amountController = useTextEditingController(
      text: savingsAmount > 0 ? savingsAmount.toStringAsFixed(0) : '',
    );
    final percentController = useTextEditingController(
      text: savingsPercent > 0 ? (savingsPercent * 100).toStringAsFixed(0) : '',
    );

    useEffect(() {
      void amountListener() {
        final parsed = double.tryParse(amountController.text.trim());
        if (parsed != null && parsed >= 0) {
          onSavingsAmountChanged(parsed);
        }
      }

      amountController.addListener(amountListener);
      return () => amountController.removeListener(amountListener);
    }, [amountController]);

    useEffect(() {
      void percentListener() {
        final parsed = double.tryParse(percentController.text.trim());
        if (parsed != null && parsed >= 0) {
          onSavingsPercentChanged(parsed / 100);
        }
      }

      percentController.addListener(percentListener);
      return () => percentController.removeListener(percentListener);
    }, [percentController]);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.l10n.onboardingPreAuthSavingsTitle,
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 20),
            _PreAuthOptionTile(
              label: context.l10n.onboardingQuestionSavingsFixed,
              selected: savingsMode == 'amount',
              onTap: () => onSavingsModeChanged('amount'),
            ),
            const SizedBox(height: 10),
            _PreAuthOptionTile(
              label: context.l10n.onboardingQuestionSavingsPercent,
              selected: savingsMode == 'percent',
              onTap: () => onSavingsModeChanged('percent'),
            ),
            const SizedBox(height: 10),
            _PreAuthOptionTile(
              label: context.l10n.onboardingQuestionSavingsNotSure,
              selected: savingsMode == 'not_sure',
              onTap: () => onSavingsModeChanged('not_sure'),
            ),
            const SizedBox(height: 16),
            if (savingsMode == 'amount')
              TextField(
                controller: amountController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: context.l10n.amount,
                  hintText: '300',
                  filled: true,
                  fillColor: colorScheme.card,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: colorScheme.border),
                  ),
                ),
              ),
            if (savingsMode == 'percent')
              TextField(
                controller: percentController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: context.l10n.onboardingQuestionSavingsPercent,
                  hintText: '10',
                  suffixText: '%',
                  filled: true,
                  fillColor: colorScheme.card,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: colorScheme.border),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PreAuthGoalStep extends StatelessWidget {
  const _PreAuthGoalStep({
    required this.selectedGoal,
    required this.hasAnswered,
    required this.onGoalChanged,
  });

  final String selectedGoal;
  final bool hasAnswered;
  final ValueChanged<String> onGoalChanged;

  @override
  Widget build(BuildContext context) {
    return _PreAuthQuestionOptionsStep(
      title: _sharedQuestionStep(5).getTitle(context),
      options: _sharedQuestionOptions(context, 5),
      selectedValue: hasAnswered ? selectedGoal : '',
      onChanged: onGoalChanged,
    );
  }
}

class _PreAuthLifestyleStep extends StatelessWidget {
  const _PreAuthLifestyleStep({
    required this.selectedLifestyle,
    required this.hasAnswered,
    required this.onLifestyleChanged,
  });

  final String selectedLifestyle;
  final bool hasAnswered;
  final ValueChanged<String> onLifestyleChanged;

  @override
  Widget build(BuildContext context) {
    return _PreAuthQuestionOptionsStep(
      title: _sharedQuestionStep(4).getTitle(context),
      options: _sharedQuestionOptions(context, 4),
      selectedValue: hasAnswered ? selectedLifestyle : '',
      onChanged: onLifestyleChanged,
    );
  }
}

class _PreAuthSavingsTargetStep extends StatelessWidget {
  const _PreAuthSavingsTargetStep({
    required this.selectedMode,
    required this.hasAnswered,
    required this.onChanged,
  });

  final String selectedMode;
  final bool hasAnswered;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return _PreAuthQuestionOptionsStep(
      title: _sharedQuestionStep(6).getTitle(context),
      options: _sharedQuestionOptions(context, 6),
      selectedValue: hasAnswered ? selectedMode : '',
      onChanged: onChanged,
    );
  }
}

class _PreAuthCurrencyStep extends HookConsumerWidget {
  const _PreAuthCurrencyStep({
    required this.selectedCurrency,
    required this.monthlyAmount,
    required this.onChanged,
    required this.onAmountChanged,
  });

  final String selectedCurrency;

  /// 0 until the user enters one.
  final double monthlyAmount;
  final ValueChanged<String> onChanged;
  final ValueChanged<double?> onAmountChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final currency = selectedCurrency.trim().toUpperCase();
    final hasSelectedCurrency = currency.isNotEmpty;
    final flagPath = hasSelectedCurrency ? getCurrencyFlagPath(currency) : null;

    Future<void> handleSelectCurrency() async {
      final selected = await showCurrencySelectorModal(
        context,
        ref,
        showAllByDefault: true,
        preselectPrimary: false,
        isOnboardingFlow: true,
      );
      if (selected == null || selected.isEmpty) {
        return;
      }
      onChanged(selected.toUpperCase());
    }

    Future<void> editAmount() async {
      final amount = await showBudgetAmountDialog(
        context,
        initialAmount: monthlyAmount,
      );
      if (amount != null) onAmountChanged(amount);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
      children: [
        Semantics(
          header: true,
          child: Text(
            context.l10n.onboardingBudgetSetupTitle,
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w700,
              height: 1.15,
              color: colorScheme.foreground,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          context.l10n.onboardingBudgetSetupBody,
          style: TextStyle(
            fontSize: 15,
            height: 1.4,
            color: colorScheme.mutedForeground,
          ),
        ),
        const SizedBox(height: 20),
        OnboardingValueRow(
          label: context.l10n.currency,
          value: hasSelectedCurrency
              ? currency
              : context.l10n.onboardingPreAuthCurrencySelect,
          leading: flagPath == null
              ? null
              : ClipOval(
                  child: Image.asset(
                    flagPath,
                    width: 22,
                    height: 22,
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                  ),
                ),
          onTap: () => unawaited(handleSelectCurrency()),
        ),
        // The amount follows the currency, so it appears once there is one.
        AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !hasSelectedCurrency
              ? const SizedBox(width: double.infinity)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 10),
                    OnboardingValueRow(
                      label: context.l10n.onboardingBudgetAmountLabel,
                      value: monthlyAmount > 0
                          ? formatPlanAmount(context, monthlyAmount, currency)
                          : context.l10n.optional,
                      onTap: () => unawaited(editAmount()),
                    ),
                    const SizedBox(height: 10),
                    if (monthlyAmount > 0)
                      PlainAdaptiveButton(
                        onPressed: () => onAmountChanged(null),
                        child: Text(context.l10n.clear),
                      )
                    else
                      Text(
                        context.l10n.onboardingBudgetAmountUnknown,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.35,
                          color: colorScheme.mutedForeground,
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _AdvisorChoiceChip extends StatelessWidget {
  const _AdvisorChoiceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? colorScheme.primary.withValues(alpha: 0.16)
              : colorScheme.card,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? colorScheme.primary
                : colorScheme.border.withValues(alpha: 0.4),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: selected ? colorScheme.primary : colorScheme.foreground,
          ),
        ),
      ),
    );
  }
}

class _PreAuthStarterStep extends StatelessWidget {
  const _PreAuthStarterStep({
    required this.draft,
    required this.onDraftChanged,
    required this.onChangeAnswers,
    required this.onTrackInstead,
  });

  /// The user's answers, without anything derived from them.
  final OnboardingPreauthDraft draft;
  final ValueChanged<OnboardingPreauthDraft> onDraftChanged;
  final VoidCallback onChangeAnswers;

  /// Null when the budget belongs to a path that was already chosen.
  final VoidCallback? onTrackInstead;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final currency = draft.selectedCurrency.toUpperCase();
    final plan = BudgetRecommender.recommend(
      context,
      derivePreauthBudgetProfile(draft),
    );
    final isOneCategory = draft.starterCategory.isNotEmpty;

    Future<void> editAmount() async {
      final edited = await editPlanAmount(
        context,
        draft: draft,
        currentAmount: plan.totalBudget,
      );
      if (edited != null) onDraftChanged(edited);
    }

    Future<void> pickCategory() async {
      final category = await MonekoActionSheet.show<String>(
        context: context,
        title: l10n.onboardingBudgetPickCategory,
        actions: [
          for (final pocket in starterCategoryChoices)
            MonekoActionSheetAction(
              label: pocket.localizedName(l10n),
              value: pocket.name,
            ),
        ],
      );
      if (category == null) return;
      // Another category starts from its own suggestion.
      onDraftChanged(
        draft
            .withAnswer('starter_category', category)
            .withAnswer('starter_category_limit', null)
            .copyWith(starterCategory: category, starterCategoryAmount: 0),
      );
    }

    void useFullPlan() => onDraftChanged(
      draft
          .withAnswer('starter_category', null)
          .withAnswer('starter_category_limit', null)
          .copyWith(starterCategory: '', starterCategoryAmount: 0),
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      children: [
        Semantics(
          header: true,
          child: Text(
            l10n.onboardingBudgetPlanTitle,
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w700,
              height: 1.15,
              color: colorScheme.foreground,
            ),
          ),
        ),
        const SizedBox(height: 16),
        StarterPlanList(
          plan: plan,
          currency: currency,
          isEstimate: !draft.hasTypedPlanAmount,
          onEditAmount: () => unawaited(editAmount()),
        ),
        OnboardingInlineError(
          message: plan.hasBlockingError ? l10n.onboardingBudgetTooLow : null,
        ),
        const SizedBox(height: 12),
        if (plan.hasBlockingError) ...[
          PrimaryAdaptiveButton.outlined(
            onPressed: () => unawaited(editAmount()),
            child: Text(l10n.onboardingBudgetChangeAmount),
          ),
          if (onTrackInstead != null)
            PlainAdaptiveButton(
              onPressed: onTrackInstead,
              child: Text(l10n.onboardingBudgetTrackInstead),
            ),
          const SizedBox(height: 12),
        ] else ...[
          if (!isOneCategory)
            Text(
              l10n.onboardingBudgetPocketsNote,
              style: TextStyle(
                fontSize: 14,
                height: 1.35,
                color: colorScheme.mutedForeground,
              ),
            ),
          const SizedBox(height: 20),
        ],
        if (!isOneCategory)
          OnboardingChoiceTile(
            icon: Icons.tune_rounded,
            label: l10n.onboardingBudgetChangeAnswers,
            onTap: onChangeAnswers,
          ),
        OnboardingChoiceTile(
          icon: isOneCategory
              ? Icons.swap_horiz_rounded
              : Icons.looks_one_outlined,
          label: isOneCategory
              ? l10n.onboardingBudgetPickCategory
              : l10n.onboardingBudgetOneCategory,
          hint: isOneCategory ? null : l10n.onboardingBudgetOneCategoryHint,
          onTap: () => unawaited(pickCategory()),
        ),
        if (isOneCategory)
          OnboardingChoiceTile(
            icon: Icons.format_list_bulleted_rounded,
            label: l10n.onboardingBudgetFullPlan,
            onTap: useFullPlan,
          ),
      ],
    );
  }
}

BudgetTemplate _recommendTemplate(OnboardingPreauthDraft draft) {
  final profilePrefix = switch (draft.householdProfile) {
    'couple' => 'couple_',
    'family' => 'family_',
    'mates' => 'mates_',
    _ => 'personal_',
  };

  final candidates = BudgetTemplates.all
      .where((template) => template.id.startsWith(profilePrefix))
      .toList(growable: false);

  if (candidates.isEmpty) {
    return BudgetTemplates.all.first;
  }

  BudgetTemplate? byGoal() {
    if (draft.primaryGoal == 'debt') {
      return candidates.firstWhere(
        (t) => t.id.contains('debt') || t.id.contains('single_income'),
        orElse: () => candidates.first,
      );
    }
    if (draft.primaryGoal == 'save') {
      return candidates.firstWhere(
        (t) => t.id.contains('fire') || t.id.contains('freelancer'),
        orElse: () => candidates.first,
      );
    }
    if (draft.primaryGoal == 'travel') {
      return candidates.firstWhere(
        (t) => t.id.contains('travel') || t.id.contains('nomads'),
        orElse: () => candidates.first,
      );
    }
    return null;
  }

  BudgetTemplate? byLifestyle() {
    switch (draft.lifestyleFocus) {
      case 'student':
        return _firstMatching(candidates, (t) => t.id.contains('student'));
      case 'freelancer':
        return _firstMatching(
          candidates,
          (t) => t.id.contains('freelancer') || t.id.contains('nomads'),
        );
      case 'commuter':
        return _firstMatching(
          candidates,
          (t) => t.id.contains('commuter') || t.id.contains('active'),
        );
      case 'foodies':
        return _firstMatching(
          candidates,
          (t) => t.id.contains('foodies') || t.id.contains('party'),
        );
      default:
        return null;
    }
  }

  return byLifestyle() ?? byGoal() ?? candidates.first;
}

BudgetTemplate? _firstMatching(
  List<BudgetTemplate> templates,
  bool Function(BudgetTemplate item) test,
) {
  for (final item in templates) {
    if (test(item)) return item;
  }
  return null;
}
