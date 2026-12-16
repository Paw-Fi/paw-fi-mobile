import 'dart:math' as math;

import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/domain/preauth_budget_amounts.dart';

OnboardingPreauthDraft derivePreauthBudgetProfile(
  OnboardingPreauthDraft draft,
) {
  final normalizedHousingType = _normalizedHousingType(draft);
  final householdProfile = _householdProfileFor(draft, normalizedHousingType);
  final wantsSharedSpace = draft.billSplitFrequency != 'none';
  final onboardingFocus = _onboardingFocusForDraft(draft);
  final transportMode = _transportModeFor(draft.lifestyleFocus);
  final bufferPreference = _bufferPreferenceFor(draft.lifestyleFocus);
  final planAheadSelections = _planAheadSelectionsFor(draft);

  var nextDraft = draft.copyWith(
    selectedCurrency: draft.selectedCurrency.trim().toUpperCase(),
    householdProfile: householdProfile,
    wantsSharedSpace: wantsSharedSpace,
    onboardingFocus: onboardingFocus,
    transportMode: transportMode,
    bufferPreference: bufferPreference,
    planAheadSelections: planAheadSelections,
    housingType: normalizedHousingType,
    // Mobile asks how the user saves, not how much. The starter plan derives
    // savings from the current monthly amount, so an amount an earlier
    // version pre-filled must not pin them when the user adjusts the total.
    savingsAmount: 0,
    savingsPercent: 0,
  );

  final monthlyBudget = draft.monthlyBudget > 0
      ? draft.monthlyBudget
      : estimateStarterMonthlyBudget(nextDraft);
  return nextDraft.copyWith(monthlyBudget: monthlyBudget);
}

double estimateStarterMonthlyBudget(OnboardingPreauthDraft draft) {
  final currency = draft.selectedCurrency.trim().toUpperCase();
  final range = preauthBudgetRangeForCurrency(currency);

  // The starting amount is take-home pay, so only answers that say
  // something about income move it: people living with family or studying
  // usually have less to plan with. Spending habits shape the Pockets.
  var multiplier = switch (_normalizedHousingType(draft)) {
    'mortgage' => 1.05,
    'family_home' => 0.85,
    'not_sure' => draft.livingSituation == 'family' ? 0.85 : 1.0,
    _ => 1.0,
  };
  if (draft.lifestyleFocus == 'student') {
    multiplier *= 0.6;
  }

  final estimated = (range.baseline * multiplier).clamp(range.min, range.max);

  return roundBudgetForCurrency(estimated.toDouble(), currency);
}

/// Share of the monthly amount a starter plan saves.
///
/// The goal sets the rate and "not sure yet" saves a quarter less.
/// Freelancers keep at least 10% for irregular income and students at most
/// 8%. Savings, debt, taxes and a travel fund together stay at or below 30%
/// so everyday needs remain covered, and a debt goal always pays more into
/// debt than into savings.
double starterSavingsRate(OnboardingPreauthDraft draft) {
  var rate = switch (draft.primaryGoal) {
    'save' => 0.20,
    'travel' => 0.08,
    'debt' => 0.05,
    _ => 0.10,
  };
  if (draft.savingsMode == 'not_sure' && draft.primaryGoal != 'debt') {
    rate *= 0.75;
  }
  if (draft.lifestyleFocus == 'student') {
    rate = math.min(rate, 0.08);
  }
  if (draft.lifestyleFocus == 'freelancer') {
    rate = math.max(rate, 0.10);
  }
  final otherCommitments =
      starterTaxRate(draft) +
      starterDebtPaymentRate(draft) +
      starterTravelFundRate(draft);
  rate = math.min(rate, math.max(0.05, 0.30 - otherCommitments));
  if (draft.primaryGoal == 'debt') {
    rate = math.min(rate, starterDebtPaymentRate(draft));
  }
  return rate;
}

/// Freelancers pay their own income tax, so their plan reserves a share.
double starterTaxRate(OnboardingPreauthDraft draft) =>
    draft.lifestyleFocus == 'freelancer' ? 0.15 : 0;

/// A debt goal pays beyond typical minimums.
double starterDebtPaymentRate(OnboardingPreauthDraft draft) =>
    draft.primaryGoal == 'debt' ? 0.12 : 0;

double starterTravelFundRate(OnboardingPreauthDraft draft) =>
    draft.primaryGoal == 'travel' ? 0.07 : 0;

String _normalizedHousingType(OnboardingPreauthDraft draft) {
  return switch (draft.housingType) {
    'mortgage' => 'mortgage',
    'rent' => 'rent',
    'family_home' => 'family_home',
    'paid_off' => 'paid_off',
    'not_sure' => 'not_sure',
    _ => switch (draft.livingSituation) {
      'owning' => 'mortgage',
      'family' => 'family_home',
      _ => 'rent',
    },
  };
}

String _householdProfileFor(
  OnboardingPreauthDraft draft,
  String normalizedHousingType,
) {
  if (draft.livingSituation == 'family' ||
      normalizedHousingType == 'family_home') {
    return 'family';
  }
  if (draft.billSplitFrequency != 'none') {
    return 'mates';
  }
  return 'personal';
}

String _onboardingFocusFor(String billSplitFrequency) {
  return switch (billSplitFrequency) {
    'often' => 'keep_shared_expenses',
    'sometimes' || 'rarely' => 'split_bills',
    _ => 'track_spending',
  };
}

String _onboardingFocusForDraft(OnboardingPreauthDraft draft) {
  if (draft.onboardingFocus == 'keep_shared_expenses' ||
      draft.onboardingFocus == 'split_bills') {
    return draft.onboardingFocus;
  }
  return _onboardingFocusFor(draft.billSplitFrequency);
}

String _transportModeFor(String lifestyleFocus) {
  return switch (lifestyleFocus) {
    'commuter' => 'car',
    'freelancer' => 'mixed',
    _ => 'mixed',
  };
}

String _bufferPreferenceFor(String lifestyleFocus) {
  return switch (lifestyleFocus) {
    'student' => 'small',
    'freelancer' => 'extra',
    _ => 'normal',
  };
}

List<String> _planAheadSelectionsFor(OnboardingPreauthDraft draft) {
  final selections = <String>{...draft.planAheadSelections};
  if (draft.primaryGoal == 'travel') {
    selections.add('travel');
  }
  if (draft.lifestyleFocus == 'freelancer') {
    selections
      ..add('taxes')
      ..add('insurance')
      ..add('income_gap');
  }
  return selections.toList(growable: false);
}
