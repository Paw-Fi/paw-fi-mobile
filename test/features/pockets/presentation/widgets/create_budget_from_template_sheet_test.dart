import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/pockets/presentation/constants/budget_templates.dart';
import 'package:moneko/features/pockets/presentation/constants/pocket_style_constants.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/create_budget_from_template_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';

double _contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  return (math.max(first, second) + 0.05) / (math.min(first, second) + 0.05);
}

/// Opens the sheet and returns the icon colour of every pocket of every
/// template, in the order of [BudgetTemplates.all].
Future<List<Color?>> _shownPocketColors(
  WidgetTester tester,
  ThemeData theme,
) async {
  // Wide enough for all template cards at once.
  tester.view.physicalSize = const Size(4400, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: theme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          body: CreateBudgetFromTemplateSheet(
            scopeParams: PocketsScopeParams(
              scope: PocketsScopeType.personal,
              currency: 'EUR',
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final cards = find.byType(AnimatedContainer);
  expect(cards, findsNWidgets(BudgetTemplates.all.length));
  final colors = <Color?>[];
  for (var index = 0; index < BudgetTemplates.all.length; index++) {
    await tester.tap(cards.at(index));
    await tester.pumpAndSettle();
    final rows = find.ancestor(
      of: find.byIcon(Icons.remove_circle_outline),
      matching: find.byType(Row),
    );
    for (final row in rows.evaluate().toList()) {
      final icon = find.descendant(
        of: find.byElementPredicate((element) => element == row),
        matching: find.byType(Icon),
      );
      colors.add(tester.widget<Icon>(icon.first).color);
    }
  }
  return colors;
}

void main() {
  testWidgets('every template colour stands out from the card in dark mode', (
    tester,
  ) async {
    final theme = AppTheme.darkTheme();
    final shown = await _shownPocketColors(tester, theme);

    expect(
      shown,
      hasLength(BudgetTemplates.all.expand((entry) => entry.pockets).length),
    );
    for (final color in shown) {
      expect(
        _contrast(color!, theme.colorScheme.card),
        greaterThanOrEqualTo(3),
        reason: '$color',
      );
    }
  });

  testWidgets('light mode shows the template colours as they are', (
    tester,
  ) async {
    expect(await _shownPocketColors(tester, AppTheme.lightTheme()), [
      for (final template in BudgetTemplates.all)
        for (final pocket in template.pockets) pocket.color,
    ]);
  });

  test('a pocket icon keeps its colour in light mode and stands out in dark',
      () {
    final light = AppTheme.lightTheme().colorScheme;
    final dark = AppTheme.darkTheme().colorScheme;
    for (final hex in ['#1F2937', '#374151', '#1E3A8A', '#57534E']) {
      expect(getPocketIconColor(hex, light), getPocketColor(hex, light.primary));
      expect(
        _contrast(getPocketIconColor(hex, dark), dark.card),
        greaterThanOrEqualTo(3),
        reason: hex,
      );
    }
    expect(getPocketIconColor(null, dark), dark.primary);
  });

  test('the pockets of a template have different names in every language', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = lookupAppLocalizations(locale);
      for (final template in BudgetTemplates.all) {
        final names = [
          for (final pocket in template.pockets)
            templatePocketName(l10n, pocket.name).trim().toLowerCase(),
        ];
        expect(names.toSet().length, names.length,
            reason: '$locale ${template.id}: $names');
      }
    }
  });

  test('updatePocketEntryById returns same list when id missing', () {
    final entries = [
      PocketEntry(
        id: 'a',
        name: 'Alpha',
        color: Colors.red,
        categories: const ['c1'],
        amount: 10,
      ),
      PocketEntry(
        id: 'b',
        name: 'Beta',
        color: Colors.blue,
        categories: const ['c2'],
        amount: 20,
      ),
    ];

    final updated = updatePocketEntryById(
      entries,
      id: 'missing',
      update: (entry) => entry.copyWith(amount: 99),
    );

    expect(updated.length, entries.length);
    expect(updated[0].id, 'a');
    expect(updated[1].id, 'b');
    expect(updated[0].amount, 10);
    expect(updated[1].amount, 20);
  });

  test('updatePocketEntryById updates matching entry by id', () {
    final entries = [
      PocketEntry(
        id: 'a',
        name: 'Alpha',
        color: Colors.red,
        categories: const ['c1'],
        amount: 10,
      ),
      PocketEntry(
        id: 'b',
        name: 'Beta',
        color: Colors.blue,
        categories: const ['c2'],
        amount: 20,
      ),
    ];

    final updated = updatePocketEntryById(
      entries,
      id: 'b',
      update: (entry) => entry.copyWith(amount: 42),
    );

    expect(updated[0].amount, 10);
    expect(updated[1].amount, 42);
  });

  test('removePocketEntryById removes matching entry by id', () {
    final entries = [
      PocketEntry(
        id: 'a',
        name: 'Alpha',
        color: Colors.red,
        categories: const ['c1'],
        amount: 10,
      ),
      PocketEntry(
        id: 'b',
        name: 'Beta',
        color: Colors.blue,
        categories: const ['c2'],
        amount: 20,
      ),
    ];

    final updated = removePocketEntryById(entries, id: 'a');

    expect(updated.length, 1);
    expect(updated.first.id, 'b');
  });
}
