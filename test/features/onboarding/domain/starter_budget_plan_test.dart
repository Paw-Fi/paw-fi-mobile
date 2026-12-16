import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/constants/category_catalog.generated.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/domain/budget_recommender.dart';
import 'package:moneko/features/onboarding/domain/preauth_budget_amounts.dart';
import 'package:moneko/features/onboarding/domain/preauth_budget_profile.dart';
import 'package:moneko/features/utils/currency_codes.dart';

/// The answers exactly as the pre-auth questionnaire records them.
OnboardingPreauthDraft answers({
  String housing = 'rent',
  String split = 'none',
  String subscriptions = 'few',
  String eatingOut = 'sometimes',
  String lifestyle = 'commuter',
  String goal = 'balanced',
  String savings = 'not_sure',
  String currency = 'USD',
  double monthlyBudget = 0,
}) {
  final living = switch (housing) {
    'mortgage' || 'paid_off' => 'owning',
    'family_home' => 'family',
    _ => 'renting',
  };
  return derivePreauthBudgetProfile(
    OnboardingPreauthDraft.initial().copyWith(
      housingType: housing,
      livingSituation: living,
      householdProfile: housing == 'family_home' ? 'family' : null,
      billSplitFrequency: split,
      wantsSharedSpace: split != 'none',
      subscriptionsLevel: subscriptions,
      eatingOutFrequency: eatingOut,
      lifestyleFocus: lifestyle,
      primaryGoal: goal,
      savingsMode: savings,
      savingsAmount: 0,
      savingsPercent: 0,
      selectedCurrency: currency,
      monthlyBudget: monthlyBudget,
    ),
  );
}

StarterPocketShare? pocketOf(StarterBudget plan, StarterPocket pocket) =>
    plan.pockets.where((share) => share.pocket == pocket).firstOrNull;

double shareOf(StarterBudget plan, StarterPocket pocket) =>
    (pocketOf(plan, pocket)?.amountCents ?? 0) / plan.totalCents;

void main() {
  final catalogKeys = {
    for (final keys in defaultExpenseCategoryGroups.values) ...keys,
  };

  test('every catalog category has an owner rule', () {
    expect(starterCategoryOwners.keys.toSet(), catalogKeys);
  });

  test('every answer combination gives a complete, exact plan of at most '
      'eight pockets', () {
    var plans = 0;
    for (final currency in const ['USD', 'JPY', 'ARS']) {
      for (final housing in const [
        'mortgage',
        'rent',
        'family_home',
        'paid_off',
        'not_sure',
      ]) {
        for (final split in const ['often', 'sometimes', 'rarely', 'none']) {
          for (final subscriptions in const ['many', 'few', 'none']) {
            for (final eatingOut in const ['often', 'sometimes', 'rarely']) {
              for (final lifestyle in const [
                'student',
                'freelancer',
                'commuter',
                'foodies',
              ]) {
                for (final goal in const [
                  'balanced',
                  'save',
                  'debt',
                  'travel',
                ]) {
                  for (final savings in const [
                    'amount',
                    'percent',
                    'not_sure',
                  ]) {
                    final draft = answers(
                      housing: housing,
                      split: split,
                      subscriptions: subscriptions,
                      eatingOut: eatingOut,
                      lifestyle: lifestyle,
                      goal: goal,
                      savings: savings,
                      currency: currency,
                    );
                    final plan = planStarterBudget(draft);
                    final reason =
                        '$currency $housing $split $subscriptions '
                        '$eatingOut $lifestyle $goal $savings';
                    plans++;

                    expect(plan.fixedCostsExceedTotal, false, reason: reason);
                    expect(
                      plan.pockets.length,
                      lessThanOrEqualTo(maxStarterPockets),
                      reason: reason,
                    );
                    expect(
                      plan.pockets.fold<int>(
                        0,
                        (sum, p) => sum + p.amountCents,
                      ),
                      plan.totalCents,
                      reason: reason,
                    );
                    final linked = [
                      for (final share in plan.pockets) ...share.categories,
                    ];
                    expect(linked.toSet(), catalogKeys, reason: reason);
                    expect(
                      linked,
                      hasLength(catalogKeys.length),
                      reason: reason,
                    );
                    for (final share in plan.pockets) {
                      expect(
                        share.amountCents,
                        greaterThanOrEqualTo(0),
                        reason: reason,
                      );
                      final fillsByChoice =
                          share.pocket == StarterPocket.savings ||
                          share.pocket == StarterPocket.buffer;
                      expect(
                        share.categories.isEmpty,
                        fillsByChoice,
                        reason: '$reason ${share.pocket}',
                      );
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
    expect(plans, 3 * 5 * 4 * 3 * 3 * 4 * 4 * 3);
  });

  test('amounts use the currency step and add up to the monthly amount', () {
    final plan = planStarterBudget(answers(currency: 'JPY'));
    final step = (preauthPocketStepForCurrency('JPY') * 100).round();

    expect(plan.totalCents, 22000000);
    for (final share in plan.pockets) {
      expect(share.amountCents % step, 0, reason: '${share.pocket}');
    }
  });

  test('a debt goal pays more into debt than into savings', () {
    final plan = planStarterBudget(answers(goal: 'debt', savings: 'amount'));

    expect(shareOf(plan, StarterPocket.debt), closeTo(0.12, 0.002));
    expect(
      shareOf(plan, StarterPocket.debt),
      greaterThan(shareOf(plan, StarterPocket.savings)),
    );
    expect(pocketOf(plan, StarterPocket.debt)!.categories, [
      'debt payments',
      'fees & charges',
    ]);
  });

  test(
    'freelancers get a tax reserve and keep savings for irregular income',
    () {
      final plan = planStarterBudget(answers(lifestyle: 'freelancer'));

      expect(shareOf(plan, StarterPocket.taxes), closeTo(0.15, 0.002));
      expect(pocketOf(plan, StarterPocket.taxes)!.categories, ['taxes']);
      expect(shareOf(plan, StarterPocket.savings), greaterThanOrEqualTo(0.10));
    },
  );

  test('savings follow the goal, and not sure saves less', () {
    double savingsFor(String goal, String mode) => shareOf(
      planStarterBudget(answers(goal: goal, savings: mode)),
      StarterPocket.savings,
    );

    // A fixed amount is rounded to the currency's budget step (USD 50).
    expect(savingsFor('save', 'amount'), closeTo(0.20, 0.01));
    expect(savingsFor('save', 'not_sure'), closeTo(0.15, 0.002));
    expect(savingsFor('balanced', 'percent'), closeTo(0.10, 0.002));
    expect(savingsFor('balanced', 'not_sure'), lessThan(0.10));
  });

  test('savings follow the monthly amount the user picks', () {
    int savingsAt(double total, {double storedAmount = 0}) => pocketOf(
      planStarterBudget(
        derivePreauthBudgetProfile(
          answers(
            goal: 'save',
            savings: 'amount',
            currency: 'EUR',
          ).copyWith(monthlyBudget: total, savingsAmount: storedAmount),
        ),
      ),
      StarterPocket.savings,
    )!.amountCents;

    // 20% of the adjusted total, rounded to the EUR budget step of 50.
    expect(savingsAt(5000), 100000);
    expect(savingsAt(1000), 20000);
    // An amount an earlier version pre-filled from the first estimate does
    // not pin savings once the user moves the total.
    expect(savingsAt(5000, storedAmount: 400), 100000);
  });

  test('a plan whose commitments exceed the total keeps every category', () {
    final plan = planStarterBudget(answers().copyWith(housingPayment: 5000));

    expect(plan.fixedCostsExceedTotal, isTrue);
    expect(pocketOf(plan, StarterPocket.housing)!.amountCents, 500000);
    final everyday = pocketOf(plan, StarterPocket.everyday)!;
    expect(everyday.amountCents, 0);
    expect(everyday.categories, containsAll(['groceries', 'other']));
    final linked = [for (final share in plan.pockets) ...share.categories];
    expect(linked.toSet(), catalogKeys);
    expect(linked, hasLength(catalogKeys.length));
  });

  test('bills are shared only by people who split often or sometimes', () {
    final rarely = planStarterBudget(answers(split: 'rarely'));
    final sometimes = planStarterBudget(answers(split: 'sometimes'));
    final often = planStarterBudget(answers(split: 'often'));

    expect(pocketOf(rarely, StarterPocket.sharedBills), isNull);
    expect(
      pocketOf(rarely, StarterPocket.housing)!.categories,
      contains('rent'),
    );
    expect(
      pocketOf(sometimes, StarterPocket.sharedBills)!.categories,
      containsAll(['rent', 'utilities', 'internet & phone']),
    );
    expect(pocketOf(sometimes, StarterPocket.groceries), isNotNull);
    expect(
      pocketOf(often, StarterPocket.sharedBills)!.categories,
      containsAll(['rent', 'groceries', 'household']),
    );
    expect(pocketOf(often, StarterPocket.groceries), isNull);
    // Groceries follow the current answer, not a focus stored by an earlier
    // answer.
    final reanswered = planStarterBudget(
      answers(
        split: 'sometimes',
      ).copyWith(onboardingFocus: 'keep_shared_expenses'),
    );
    expect(
      pocketOf(reanswered, StarterPocket.groceries)!.categories,
      contains('groceries'),
    );
  });

  test('eating out habits decide the dining pocket', () {
    final rarely = planStarterBudget(answers(eatingOut: 'rarely'));
    final often = planStarterBudget(answers(eatingOut: 'often'));
    final foodie = planStarterBudget(
      answers(eatingOut: 'often', lifestyle: 'foodies'),
    );

    expect(pocketOf(rarely, StarterPocket.diningOut), isNull);
    expect(
      pocketOf(rarely, StarterPocket.fun)!.categories,
      contains('dining out'),
    );
    expect(pocketOf(often, StarterPocket.diningOut)!.categories, [
      'dining out',
      'coffee & snacks',
    ]);
    expect(
      shareOf(foodie, StarterPocket.diningOut),
      greaterThan(shareOf(often, StarterPocket.diningOut)),
    );
  });

  test('commuters budget more for transport than students', () {
    expect(
      shareOf(planStarterBudget(answers()), StarterPocket.transport),
      greaterThan(
        shareOf(
          planStarterBudget(answers(lifestyle: 'student')),
          StarterPocket.transport,
        ),
      ),
    );
  });

  test('a travel goal adds a travel fund that tracks trips', () {
    final plan = planStarterBudget(answers(goal: 'travel'));

    expect(shareOf(plan, StarterPocket.travel), closeTo(0.07, 0.002));
    expect(pocketOf(plan, StarterPocket.travel)!.categories, [
      'travel',
      'flights',
      'hotels',
    ]);
  });

  test('every supported currency starts from a round, realistic amount', () {
    for (final currency in currencyOptions.keys) {
      final range = preauthBudgetRangeForCurrency(currency);
      expect(range.baseline, isNot(10000), reason: currency);
      expect(range.baseline % range.rounding, 0, reason: currency);
      expect(range.min, lessThan(range.baseline), reason: currency);
    }
    // ARS previously fell back to 10,000 (about USD 10).
    expect(answers(currency: 'ARS').monthlyBudget, 1100000);
    expect(answers(currency: 'USD').monthlyBudget, 4650);
    expect(
      answers(lifestyle: 'student').monthlyBudget,
      lessThan(answers().monthlyBudget),
    );
  });

  // The same answers give the same plan, to the cent, on Desktop
  // (preauth-onboarding.test.ts "golden plans match Mobile").
  test('golden plans match Desktop', () {
    final golden = <(OnboardingPreauthDraft, double, Map<StarterPocket, int>)>[
      (
        answers(),
        4650,
        {
          StarterPocket.housing: 130000,
          StarterPocket.utilities: 32500,
          StarterPocket.groceries: 58500,
          StarterPocket.transport: 78000,
          StarterPocket.diningOut: 29000,
          StarterPocket.fun: 43500,
          StarterPocket.everyday: 58500,
          StarterPocket.savings: 35000,
        },
      ),
      (
        answers(
          split: 'rarely',
          subscriptions: 'many',
          eatingOut: 'often',
          lifestyle: 'freelancer',
          goal: 'debt',
          savings: 'amount',
          currency: 'JPY',
        ),
        220000,
        {
          StarterPocket.housing: 7700000,
          StarterPocket.groceries: 1250000,
          StarterPocket.transport: 1250000,
          StarterPocket.fun: 2550000,
          StarterPocket.everyday: 1550000,
          StarterPocket.debt: 2650000,
          StarterPocket.taxes: 3300000,
          StarterPocket.savings: 1750000,
        },
      ),
      (
        answers(
          housing: 'mortgage',
          split: 'often',
          subscriptions: 'none',
          eatingOut: 'often',
          lifestyle: 'foodies',
          goal: 'travel',
          savings: 'percent',
          currency: 'EUR',
        ),
        2100,
        {
          StarterPocket.sharedBills: 96000,
          StarterPocket.transport: 18000,
          StarterPocket.diningOut: 26500,
          StarterPocket.fun: 16000,
          StarterPocket.everyday: 22000,
          StarterPocket.travel: 14500,
          StarterPocket.savings: 17000,
        },
      ),
      (
        answers(
          housing: 'family_home',
          split: 'sometimes',
          subscriptions: 'many',
          eatingOut: 'rarely',
          lifestyle: 'student',
          goal: 'save',
          currency: 'ARS',
        ),
        550000,
        {
          StarterPocket.sharedBills: 7500000,
          StarterPocket.groceries: 13500000,
          StarterPocket.transport: 7500000,
          StarterPocket.fun: 4000000,
          StarterPocket.subscriptions: 5000000,
          StarterPocket.everyday: 13000000,
          StarterPocket.savings: 4500000,
        },
      ),
      (
        answers(
          housing: 'paid_off',
          subscriptions: 'none',
          eatingOut: 'rarely',
          goal: 'save',
          savings: 'amount',
        ),
        4650,
        {
          StarterPocket.housing: 37000,
          StarterPocket.utilities: 32500,
          StarterPocket.groceries: 86000,
          StarterPocket.transport: 103000,
          StarterPocket.fun: 34500,
          StarterPocket.everyday: 77000,
          StarterPocket.savings: 95000,
        },
      ),
    ];
    for (final (draft, total, cents) in golden) {
      expect(draft.monthlyBudget, total);
      expect({
        for (final share in planStarterBudget(draft).pockets)
          share.pocket: share.amountCents,
      }, cents);
    }
  });
}
