import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/constants/custom_category_style_overrides.dart';
import 'package:moneko/features/pockets/presentation/constants/budget_templates.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  tearDown(() => setUserCustomCategoryNames(const []));

  final templateCategories = {
    for (final template in BudgetTemplates.all)
      for (final pocket in template.pockets) ...pocket.suggestedCategories,
  };
  // Named only by the templates.
  final templateOnly = templateCategories
      .where((name) => resolveBuiltinCategoryKeyAcrossLocales(name) == null)
      .toSet();

  String titleCase(String name) => name
      .split(' ')
      .map((word) => word[0].toUpperCase() + word.substring(1))
      .join(' ');

  // The untranslated fallback shows the stored key, which no language in
  // another script does.
  test('every category of every template has a name in every language', () {
    expect(templateOnly, hasLength(24));
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = lookupAppLocalizations(locale);
      for (final name in templateCategories) {
        final shown = localizedCategoryName(l10n, name);
        expect(shown.trim(), isNotEmpty, reason: '$locale $name');
        if (templateOnly.contains(name) &&
            const {
              'ja',
              'ko',
              'ru',
              'th',
              'uk',
              'ur',
              'zh',
            }.contains(locale.languageCode)) {
          expect(
            shown.toLowerCase(),
            isNot(contains(name)),
            reason: '$locale $name',
          );
        }
      }
    }
  });

  test('a category of the user with the same name keeps its name', () {
    setUserCustomCategoryNames(templateOnly);
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = lookupAppLocalizations(locale);
      for (final name in templateOnly) {
        expect(
          localizedCategoryName(l10n, name),
          titleCase(name),
          reason: '$locale',
        );
      }
    }
  });

  test('the names are shown, never offered or matched as a category', () {
    final choices = {...getExpenseCategories(), ...getIncomeCategories()};
    for (final locale in AppLocalizations.supportedLocales) {
      final known = categoryTranslationsForLocale(locale.toString()).keys;
      for (final name in templateOnly) {
        expect(choices, isNot(contains(name)));
        expect(known, isNot(contains(name)));
      }
    }
  });
}
