import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/domain/preauth_budget_amounts.dart';
import 'package:moneko/features/onboarding/domain/preauth_budget_profile.dart';
import 'package:moneko/features/pockets/presentation/constants/budget_templates.dart';
import 'package:moneko/l10n/app_localizations.dart';

class OnboardingBudgetRecommendation {
  const OnboardingBudgetRecommendation({
    required this.recommendedTemplateId,
    required this.pockets,
    required this.fixedCostsExceedBudget,
    required this.blockingError,
    required this.totalBudget,
    required this.fixedCostsTotal,
    required this.leftoverAfterFixed,
  });

  final String recommendedTemplateId;
  final List<PocketTemplate> pockets;
  final bool fixedCostsExceedBudget;
  final String? blockingError;
  final double totalBudget;
  final double fixedCostsTotal;
  final double leftoverAfterFixed;

  bool get hasBlockingError => blockingError != null;
}

/// The Pockets a starter plan can contain, in display order. Housing and
/// Shared bills never appear together.
enum StarterPocket {
  housing('house', Color(0xFFEF4444)),
  sharedBills('people', Color(0xFF0EA5E9)),
  utilities('bolt', Color(0xFF3B82F6)),
  groceries('local_grocery_store', Color(0xFF14B8A6)),
  transport('directions_car', Color(0xFF6366F1)),
  diningOut('restaurant', Color(0xFFEC4899)),
  fun('celebration', Color(0xFFA855F7)),
  subscriptions('music_note', Color(0xFF8B5CF6)),
  everyday('shopping_bag', Color(0xFFEA580C)),
  kids('child_care', Color(0xFFF59E0B)),
  pets('pets', Color(0xFFEAB308)),
  debt('account_balance', Color(0xFFB91C1C)),
  taxes('receipt_long', Color(0xFF64748B)),
  travel('flight', Color(0xFF06B6D4)),
  savings('savings', Color(0xFF10B981)),
  buffer('shield', Color(0xFF334155));

  const StarterPocket(this.icon, this.color);

  final String icon;
  final Color color;

  String localizedName(AppLocalizations l10n) => switch (this) {
    housing => l10n.categoryHousing,
    sharedBills => l10n.categorySharedBills,
    utilities => l10n.categoryUtilities,
    groceries => l10n.categoryGroceries,
    transport => l10n.categoryTransport,
    diningOut => l10n.diningOut,
    fun => l10n.fun,
    subscriptions => l10n.categorySubscriptions,
    everyday => l10n.categoryEverydaySpending,
    kids => l10n.categoryKidsDependents,
    pets => l10n.categoryPets,
    debt => l10n.categoryDebtPayments,
    taxes => l10n.categoryTaxes,
    travel => l10n.categoryTravelEventFund,
    savings => l10n.categorySavingsFuture,
    buffer => l10n.categoryBuffer,
  };
}

class StarterPocketShare {
  const StarterPocketShare({
    required this.pocket,
    required this.amountCents,
    required this.categories,
  });

  final StarterPocket pocket;
  final int amountCents;

  /// Category keys the Pocket tracks; empty for Pockets filled by choice
  /// (Savings, Buffer).
  final List<String> categories;
}

class StarterBudget {
  const StarterBudget({
    required this.totalCents,
    required this.fixedCents,
    required this.pockets,
  });

  final int totalCents;
  final int fixedCents;
  final List<StarterPocketShare> pockets;

  bool get fixedCostsExceedTotal => fixedCents > totalCents;
}

/// A starter plan holds at most this many Pockets; beginners keep a plan
/// with a few clear Pockets.
const maxStarterPockets = 8;

/// Builds the starter Pockets for a set of onboarding answers.
///
/// Known commitments come first as shares of the monthly amount (housing,
/// utilities, savings, and a debt payment, tax reserve or travel fund when
/// the answers call for one); the rest is split between everyday Pockets
/// weighted by the answers. Every expense category key belongs to exactly
/// one Pocket, so all spending is counted somewhere. Amounts use the
/// currency's friendly step and add up exactly to the monthly amount.
/// Keep in sync with recommendPreauthPockets in moneko-desktop.
StarterBudget planStarterBudget(OnboardingPreauthDraft draft) {
  final totalCents = (draft.monthlyBudget * 100).round();
  final total = totalCents.toDouble();
  final amounts = <StarterPocket, double>{};
  // Amounts the user typed in keep their exact value.
  final exact = <StarterPocket>{};

  void addFixed(StarterPocket pocket, double cents, {bool isExact = false}) {
    if (cents <= 0 && !_corePockets.contains(pocket)) return;
    amounts[pocket] = (amounts[pocket] ?? 0) + math.max(0, cents);
    if (isExact) exact.add(pocket);
  }

  final housingPayment = _cents(draft.housingPayment);
  final hasHousingPayment =
      (draft.housingType == 'rent' || draft.housingType == 'mortgage') &&
      housingPayment > 0;
  addFixed(
    StarterPocket.housing,
    hasHousingPayment ? housingPayment : total * _housingShare(draft),
    isExact: hasHousingPayment,
  );
  final utilitiesAmount = _cents(draft.utilitiesAmount);
  final hasUtilitiesAmount = draft.utilitiesKnown && utilitiesAmount > 0;
  addFixed(
    StarterPocket.utilities,
    hasUtilitiesAmount ? utilitiesAmount : total * _utilitiesShare(draft),
    isExact: hasUtilitiesAmount,
  );

  final debtMinimum = _cents(draft.debtMinimumPayments);
  final debtTarget = total * starterDebtPaymentRate(draft);
  addFixed(
    StarterPocket.debt,
    math.max(debtMinimum, debtTarget),
    isExact: debtMinimum > 0 && debtMinimum >= debtTarget,
  );
  final typedSavings = _typedSavingsCents(draft, total);
  // Savings follow the answers' rate, so they round and fold like any
  // estimate.
  addFixed(
    StarterPocket.savings,
    typedSavings > 0 ? typedSavings : total * starterSavingsRate(draft),
  );
  addFixed(StarterPocket.taxes, total * starterTaxRate(draft));
  addFixed(StarterPocket.travel, total * starterTravelFundRate(draft));
  final dependentsAmount = _cents(draft.dependentsCostAmount);
  if (draft.hasDependents && dependentsAmount > 0) {
    addFixed(StarterPocket.kids, dependentsAmount, isExact: true);
  }

  final sharedBills = _hasSharedBills(draft);
  final sharedGroceries = sharedBills && draft.billSplitFrequency == 'often';
  if (sharedBills) {
    final shared =
        (amounts.remove(StarterPocket.housing) ?? 0) +
        (amounts.remove(StarterPocket.utilities) ?? 0);
    amounts[StarterPocket.sharedBills] = shared;
    if (exact.remove(StarterPocket.housing) |
        exact.remove(StarterPocket.utilities)) {
      exact.add(StarterPocket.sharedBills);
    }
  }

  final fixedCents = amounts.values
      .fold<double>(0, (sum, value) => sum + value)
      .round();
  if (fixedCents > totalCents) {
    // An essentials-first plan of the commitments. Everyday spending stays
    // so every other category keeps a Pocket.
    return StarterBudget(
      totalCents: totalCents,
      fixedCents: fixedCents,
      pockets: _shares({
        for (final entry in amounts.entries) entry.key: entry.value.round(),
        StarterPocket.everyday: 0,
      }, sharedGroceries: sharedGroceries),
    );
  }

  final points = _spendingPoints(draft);
  final pointTotal = points.values.fold<double>(0, (sum, p) => sum + p);
  final leftover = total - fixedCents;
  for (final entry in points.entries) {
    final target = sharedGroceries && entry.key == StarterPocket.groceries
        ? StarterPocket.sharedBills
        : entry.key;
    amounts[target] =
        (amounts[target] ?? 0) + leftover * entry.value / pointTotal;
  }

  _foldToMaximum(amounts, exact);

  return StarterBudget(
    totalCents: totalCents,
    fixedCents: fixedCents,
    pockets: _shares(
      _roundToStep(
        amounts,
        exact,
        totalCents: totalCents,
        stepCents: (preauthPocketStepForCurrency(draft.selectedCurrency) * 100)
            .round(),
      ),
      sharedGroceries: sharedGroceries,
    ),
  );
}

/// The Pockets offered as a one-category start. Bills are left out: they
/// depend on what the user pays, which a suggestion cannot know.
const starterCategoryChoices = [
  StarterPocket.groceries,
  StarterPocket.diningOut,
  StarterPocket.transport,
  StarterPocket.fun,
  StarterPocket.subscriptions,
  StarterPocket.everyday,
];

/// A plan of one Pocket. Without a typed amount it suggests what the full
/// plan would give that Pocket. Spending elsewhere stays unplanned.
/// Keep in sync with moneko-desktop.
StarterBudget planStarterCategory(
  OnboardingPreauthDraft draft,
  StarterPocket pocket,
) {
  final typed = _cents(draft.starterCategoryAmount).round();
  final suggested = planStarterBudget(
    draft,
  ).pockets.where((share) => share.pocket == pocket).firstOrNull?.amountCents;
  final amountCents = typed > 0
      ? typed
      : suggested != null && suggested > 0
      ? suggested
      : (roundBudgetForCurrency(
                  draft.monthlyBudget * 0.1,
                  draft.selectedCurrency,
                ) *
                100)
            .round();
  return StarterBudget(
    totalCents: amountCents,
    fixedCents: 0,
    pockets: [
      StarterPocketShare(
        pocket: pocket,
        amountCents: amountCents,
        categories: [
          for (final MapEntry(key: category, value: owners)
              in starterCategoryOwners.entries)
            if ((owners.firstOrNull ?? StarterPocket.everyday) == pocket)
              category,
        ],
      ),
    ],
  );
}

class BudgetRecommender {
  static OnboardingBudgetRecommendation recommend(
    BuildContext context,
    OnboardingPreauthDraft draft,
  ) {
    final l10n = context.l10n;
    final totalBudget = draft.monthlyBudget;
    if (totalBudget <= 0) {
      return OnboardingBudgetRecommendation(
        recommendedTemplateId: _selectTemplateId(draft),
        pockets: const [],
        fixedCostsExceedBudget: false,
        blockingError: l10n.addYourMonthlyAmountBeforeWeCanBuildYourPocketPlan,
        totalBudget: totalBudget,
        fixedCostsTotal: 0,
        leftoverAfterFixed: 0,
      );
    }

    final category = StarterPocket.values.asNameMap()[draft.starterCategory];
    final plan = category == null
        ? planStarterBudget(draft)
        : planStarterCategory(draft, category);
    return OnboardingBudgetRecommendation(
      recommendedTemplateId: _selectTemplateId(draft),
      pockets: [
        for (final share in plan.pockets)
          PocketTemplate(
            name: share.pocket.localizedName(l10n),
            weight: plan.totalCents > 0
                ? share.amountCents / plan.totalCents
                : 0,
            iconName: share.pocket.icon,
            suggestedCategories: share.categories,
            color: share.pocket.color,
          ),
      ],
      fixedCostsExceedBudget: plan.fixedCostsExceedTotal,
      blockingError: plan.fixedCostsExceedTotal
          ? l10n.yourFixedCostsAreHigherThanYourTotalIncreaseYourTotalOrLowerAFixedAmountToContinue
          : null,
      totalBudget: plan.totalCents / 100,
      fixedCostsTotal: plan.fixedCents / 100,
      leftoverAfterFixed: (plan.totalCents - plan.fixedCents) / 100,
    );
  }

  static String _selectTemplateId(OnboardingPreauthDraft draft) {
    if (draft.householdProfile == 'family' && draft.hasPets) {
      return 'family_pets';
    }
    if (draft.primaryGoal == 'travel') {
      return switch (draft.householdProfile) {
        'couple' => 'couple_travel',
        'mates' => 'mates_nomads',
        'family' => 'family_hosts',
        _ => 'personal_freelancer',
      };
    }
    if (draft.primaryGoal == 'debt') {
      return switch (draft.householdProfile) {
        'couple' => 'couple_debt_free',
        'family' => 'family_single_income',
        'mates' => 'mates_minimalist',
        _ => 'personal_student',
      };
    }
    if (draft.lifestyleFocus == 'foodies') {
      return switch (draft.householdProfile) {
        'couple' => 'couple_foodies',
        'family' => 'family_hosts',
        'mates' => 'mates_party',
        _ => 'personal_luxury',
      };
    }
    if (draft.lifestyleFocus == 'commuter') {
      return switch (draft.householdProfile) {
        'couple' => 'couple_dink',
        'family' => 'family_balanced',
        'mates' => 'mates_split',
        _ => 'personal_commuter',
      };
    }
    return switch (draft.householdProfile) {
      'couple' => 'couple_dink',
      'family' => 'family_balanced',
      'mates' => 'mates_split',
      _ => 'personal_freelancer',
    };
  }
}

/// Pockets every plan keeps, even when their amount rounds to zero, so the
/// spending they track always has a home.
const _corePockets = {
  StarterPocket.housing,
  StarterPocket.utilities,
  StarterPocket.groceries,
  StarterPocket.transport,
  StarterPocket.fun,
  StarterPocket.everyday,
  StarterPocket.savings,
};

/// Folding order when a plan has more than [maxStarterPockets] Pockets: the
/// first Pocket merges into the second, amount and categories. Pockets the
/// answers asked for explicitly (pets, kids) fold last.
const _folds = [
  (StarterPocket.buffer, StarterPocket.savings),
  (StarterPocket.subscriptions, StarterPocket.fun),
  (StarterPocket.utilities, StarterPocket.housing),
  (StarterPocket.diningOut, StarterPocket.fun),
  (StarterPocket.pets, StarterPocket.everyday),
  (StarterPocket.kids, StarterPocket.everyday),
  (StarterPocket.fun, StarterPocket.everyday),
  (StarterPocket.travel, StarterPocket.savings),
];

/// Which Pocket tracks each expense category of the catalog: the first one
/// present in the plan. Everyday spending is always present, so every key
/// has an owner. Covers every key in defaultExpenseCategoryGroups.
const starterCategoryOwners = <String, List<StarterPocket>>{
  'rent': [StarterPocket.sharedBills, StarterPocket.housing],
  'mortgage': [StarterPocket.sharedBills, StarterPocket.housing],
  'home maintenance': [StarterPocket.sharedBills, StarterPocket.housing],
  'furniture & appliances': [StarterPocket.sharedBills, StarterPocket.housing],
  'utilities': [
    StarterPocket.sharedBills,
    StarterPocket.utilities,
    StarterPocket.housing,
  ],
  'internet & phone': [
    StarterPocket.sharedBills,
    StarterPocket.utilities,
    StarterPocket.housing,
  ],
  'insurance': [
    StarterPocket.sharedBills,
    StarterPocket.utilities,
    StarterPocket.housing,
  ],
  'groceries': [StarterPocket.groceries, StarterPocket.sharedBills],
  'household': [StarterPocket.groceries, StarterPocket.sharedBills],
  'transportation': [StarterPocket.transport],
  'fuel gas': [StarterPocket.transport],
  'car maintenance': [StarterPocket.transport],
  'parking & tolls': [StarterPocket.transport],
  'dining out': [StarterPocket.diningOut, StarterPocket.fun],
  'coffee & snacks': [StarterPocket.diningOut, StarterPocket.fun],
  'entertainment': [StarterPocket.fun],
  'hobbies': [StarterPocket.fun],
  'fitness': [StarterPocket.fun],
  'gifts': [StarterPocket.fun],
  'charity': [StarterPocket.fun],
  'subscriptions': [StarterPocket.subscriptions, StarterPocket.fun],
  'travel': [StarterPocket.travel, StarterPocket.fun],
  'flights': [StarterPocket.travel, StarterPocket.fun],
  'hotels': [StarterPocket.travel, StarterPocket.fun],
  'kids': [StarterPocket.kids],
  'pets': [StarterPocket.pets],
  'debt payments': [StarterPocket.debt],
  'fees & charges': [StarterPocket.debt],
  'taxes': [StarterPocket.taxes],
  'shopping': [],
  'clothing & shoes': [],
  'electronics & tech': [],
  'personal care': [],
  'pharmacy': [],
  'healthcare': [],
  'education': [],
  'business expenses': [],
  'other': [],
};

double _cents(double amount) =>
    amount.isFinite && amount > 0 ? amount * 100 : 0;

/// Savings for an amount or percent answer. Without a typed value this is
/// the rate's amount rounded to the budget rounding, or the rate itself.
/// Keep in sync with typedSavingsCents in moneko-desktop.
double _typedSavingsCents(OnboardingPreauthDraft draft, double totalCents) {
  switch (draft.savingsMode) {
    case 'amount':
      final typed = _cents(draft.savingsAmount);
      if (typed > 0) return typed;
      final rounding = preauthBudgetRangeForCurrency(
        draft.selectedCurrency,
      ).rounding;
      final amount = draft.monthlyBudget * starterSavingsRate(draft);
      return amount > 0 ? (amount / rounding).round() * rounding * 100 : 0;
    case 'percent':
      final typed = draft.savingsPercent;
      final percent = typed.isFinite && typed > 0
          ? typed
          : starterSavingsRate(draft);
      return totalCents * percent.clamp(0.0, 1.0);
    default:
      return 0;
  }
}

bool _livesWithFamily(OnboardingPreauthDraft draft) =>
    draft.housingType == 'family_home' ||
    (draft.housingType == 'not_sure' && draft.livingSituation == 'family');

double _housingShare(OnboardingPreauthDraft draft) =>
    switch (draft.housingType) {
      'rent' => 0.28,
      'mortgage' => 0.30,
      'family_home' => 0.10,
      'paid_off' => 0.08,
      _ => switch (draft.livingSituation) {
        'roommates' => 0.22,
        'family' => 0.10,
        'owning' => 0.30,
        _ => 0.28,
      },
    };

double _utilitiesShare(OnboardingPreauthDraft draft) {
  if (_livesWithFamily(draft)) return 0.04;
  if (draft.livingSituation == 'roommates') return 0.05;
  return 0.07;
}

/// Bills are shared only by people who split often or sometimes; splitting
/// a bill now and then keeps rent and utilities in the user's own Pockets.
bool _hasSharedBills(OnboardingPreauthDraft draft) =>
    draft.billSplitFrequency == 'often' ||
    draft.billSplitFrequency == 'sometimes';

/// Relative weights of the everyday Pockets in what remains after the
/// commitments.
Map<StarterPocket, double> _spendingPoints(OnboardingPreauthDraft draft) {
  final student = draft.lifestyleFocus == 'student';
  final foodie = draft.lifestyleFocus == 'foodies';
  final points = <StarterPocket, double>{
    StarterPocket.groceries: math.max(
      0.4,
      1.0 -
          switch (draft.eatingOutFrequency) {
            'often' => 0.25,
            'sometimes' => 0.10,
            _ => 0.0,
          } +
          (student ? 0.15 : 0) -
          (_livesWithFamily(draft) ? 0.2 : 0),
    ),
    StarterPocket.transport: switch (draft.lifestyleFocus) {
      'commuter' => 1.2,
      'student' => 0.55,
      _ => 0.75,
    },
    StarterPocket.fun: math.max(
      0.25,
      0.55 -
          (draft.primaryGoal == 'save' ? 0.15 : 0) -
          (draft.primaryGoal == 'debt' ? 0.2 : 0) +
          (foodie ? 0.1 : 0) -
          (student ? 0.1 : 0) +
          (draft.subscriptionsLevel == 'few' ? 0.12 : 0),
    ),
    StarterPocket.everyday: 0.9,
  };
  final diningOut =
      switch (draft.eatingOutFrequency) {
        'often' => 0.8,
        'sometimes' => 0.45,
        _ => 0.0,
      } +
      (foodie ? 0.3 : 0);
  if (diningOut > 0) points[StarterPocket.diningOut] = diningOut;
  if (draft.subscriptionsLevel == 'many') {
    points[StarterPocket.subscriptions] = 0.35;
  }
  if (draft.lifestyleFocus == 'freelancer') {
    points[StarterPocket.buffer] = 0.45;
  }
  if (draft.hasPets) {
    points[StarterPocket.pets] = switch (draft.petSpendLevel) {
      'low' => 0.15,
      'high' => 0.4,
      _ => 0.25,
    };
  }
  if (draft.hasDependents && _cents(draft.dependentsCostAmount) <= 0) {
    points[StarterPocket.kids] = 0.75;
  }
  return points;
}

void _foldToMaximum(
  Map<StarterPocket, double> amounts,
  Set<StarterPocket> exact,
) {
  for (final (from, into) in _folds) {
    if (amounts.length <= maxStarterPockets) return;
    if (!amounts.containsKey(from) || !amounts.containsKey(into)) continue;
    // An amount the user typed stays recognizable in its own Pocket.
    if (exact.contains(from) || exact.contains(into)) continue;
    amounts[into] = amounts[into]! + amounts.remove(from)!;
  }
}

/// Rounds estimated amounts to the currency's step and gives the remainder
/// to Everyday spending, so the plan adds up exactly to the monthly amount.
Map<StarterPocket, int> _roundToStep(
  Map<StarterPocket, double> amounts,
  Set<StarterPocket> exact, {
  required int totalCents,
  required int stepCents,
}) {
  final step = math.max(1, stepCents);
  Map<StarterPocket, int> withRemainder(int Function(double, bool) round) {
    final rounded = {
      for (final entry in amounts.entries)
        entry.key: round(entry.value, exact.contains(entry.key)),
    };
    final remainder =
        totalCents - rounded.values.fold<int>(0, (sum, value) => sum + value);
    rounded[StarterPocket.everyday] =
        (rounded[StarterPocket.everyday] ?? 0) + remainder;
    return rounded;
  }

  final friendly = withRemainder(
    (value, isExact) => isExact ? value.round() : (value / step).round() * step,
  );
  if (friendly[StarterPocket.everyday]! >= 0) return friendly;
  final exactCents = withRemainder((value, _) => value.round());
  final deficit = exactCents[StarterPocket.everyday]!;
  if (deficit >= 0) return exactCents;
  // Cent rounding can overshoot by a cent or two when the commitments use
  // up the whole amount; the largest Pocket gives them back.
  final largest = exactCents.entries
      .reduce((a, b) => b.value > a.value ? b : a)
      .key;
  exactCents[largest] = exactCents[largest]! + deficit;
  exactCents[StarterPocket.everyday] = 0;
  return exactCents;
}

List<StarterPocketShare> _shares(
  Map<StarterPocket, int> amounts, {
  required bool sharedGroceries,
}) {
  final categories = <StarterPocket, List<String>>{
    for (final pocket in amounts.keys) pocket: <String>[],
  };
  for (final entry in starterCategoryOwners.entries) {
    final owner = [...entry.value, StarterPocket.everyday].firstWhere(
      (pocket) =>
          categories.containsKey(pocket) &&
          !(pocket == StarterPocket.sharedBills &&
              (entry.key == 'groceries' || entry.key == 'household') &&
              !sharedGroceries),
      orElse: () => StarterPocket.everyday,
    );
    categories[owner]?.add(entry.key);
  }
  final ordered = amounts.keys.toList()
    ..sort((a, b) => a.index.compareTo(b.index));
  return [
    for (final pocket in ordered)
      StarterPocketShare(
        pocket: pocket,
        amountCents: amounts[pocket]!,
        categories: List.unmodifiable(categories[pocket]!),
      ),
  ];
}
