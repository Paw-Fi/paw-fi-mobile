import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/constants/category_names.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/domain/budget_recommender.dart';
import 'package:moneko/features/onboarding/domain/onboarding_budget_sync_service.dart';
import 'package:moneko/features/pockets/presentation/constants/budget_templates.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// Drafts that together turn on every starter Pocket the recommender offers.
final _drafts = [
  OnboardingPreauthDraft.initial().copyWith(
    monthlyBudget: 9000,
    housingType: 'rent',
    housingPayment: 1500,
    utilitiesKnown: true,
    utilitiesAmount: 250,
    debtMinimumPayments: 200,
    savingsMode: 'amount',
    savingsAmount: 400,
    hasDependents: true,
    dependentsCostAmount: 300,
    hasPets: true,
    subscriptionsLevel: 'many',
    planAheadSelections: const ['travel', 'gifts', 'car', 'home'],
  ),
  OnboardingPreauthDraft.initial().copyWith(
    monthlyBudget: 9000,
    housingType: 'mortgage',
    housingPayment: 1500,
    householdProfile: 'couple',
    billSplitFrequency: 'often',
    wantsSharedSpace: true,
  ),
];

Future<List<PocketTemplate>> _recommendedPockets(
  WidgetTester tester,
  Locale locale,
) async {
  final pockets = <PocketTemplate>[];
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) {
          for (final draft in _drafts) {
            pockets.addAll(BudgetRecommender.recommend(context, draft).pockets);
          }
          return const SizedBox.shrink();
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  return pockets;
}

void main() {
  testWidgets(
    'every starter Pocket category resolves to a category key in every language',
    (tester) async {
      final unresolved = <String>[];
      for (final locale in AppLocalizations.supportedLocales) {
        final pockets = await _recommendedPockets(tester, locale);
        expect(pockets, isNotEmpty, reason: '$locale');
        for (final pocket in pockets) {
          for (final label in pocket.suggestedCategories) {
            if (resolveBuiltinCategoryKeyAcrossLocales(label) == null) {
              unresolved.add('$locale: $label');
            }
          }
        }
      }
      expect(unresolved, isEmpty);
    },
  );

  testWidgets('a plan in any language links only built-in category keys', (
    tester,
  ) async {
    for (final locale in AppLocalizations.supportedLocales) {
      final plan = buildStarterPocketPlan(
        totalBudgetCents: 900000,
        currency: 'EUR',
        pockets: await _recommendedPockets(tester, locale),
      );
      final keys = [
        for (final pocket in plan.pockets)
          ...List<String>.from(pocket['categories'] as List),
      ];
      // Localized labels such as "Lebensmittel" or "家賃" are stored as the
      // keys expenses carry, never as extra custom categories.
      expect(plan.customCategories, isEmpty, reason: '$locale');
      expect(
        keys.where((key) => resolveBuiltinCategoryKeyAcrossLocales(key) != key),
        isEmpty,
        reason: '$locale',
      );
      expect(keys, containsAll(['groceries', 'rent']), reason: '$locale');
      expect(keys.toSet(), hasLength(keys.length), reason: '$locale');
    }
  });

  test('amounts are whole cents that add up exactly to the budget', () {
    final plan = buildStarterPocketPlan(
      totalBudgetCents: 100000,
      currency: 'JPY',
      pockets: [
        for (var index = 0; index < 3; index++)
          PocketTemplate(name: 'Pocket $index', weight: 1 / 3, iconName: ''),
      ],
    );

    final amounts = plan.pockets.map((pocket) => pocket['budgetAmountCents']);
    expect(amounts, [33334, 33333, 33333]);
    expect(plan.totalBudgetCents, 100000);
    expect(plan.pockets.every((pocket) => pocket['currency'] == 'JPY'), true);
  });

  test('each category is linked to one Pocket and custom labels stay '
      'custom categories', () {
    final plan = buildStarterPocketPlan(
      totalBudgetCents: 50000,
      currency: 'EUR',
      pockets: [
        PocketTemplate(
          name: ' Essen ',
          weight: 0.5,
          iconName: 'restaurant',
          color: const Color(0xFF102030),
          suggestedCategories: const ['Groceries', ' Klettern ', ''],
        ),
        PocketTemplate(
          name: 'Haushalt',
          weight: 0.5,
          iconName: 'rocket',
          suggestedCategories: const ['GROCERIES', 'klettern', 'Rent'],
        ),
      ],
    );

    expect(plan.pockets.map((pocket) => pocket['name']), ['Essen', 'Haushalt']);
    expect(plan.pockets.map((pocket) => pocket['categories']), [
      ['groceries', 'klettern'],
      ['rent'],
    ]);
    expect(plan.pockets.map((pocket) => pocket['color']), ['#102030', null]);
    expect(
      plan.pockets.map((pocket) => pocket['id']),
      everyElement(startsWith('optimistic-')),
    );
    expect(plan.customCategories, [
      {
        'name': 'klettern',
        'transaction_type': 'expense',
        'color_argb': 0xFF102030,
        'icon_key': 'restaurant',
      },
    ]);
  });
}
