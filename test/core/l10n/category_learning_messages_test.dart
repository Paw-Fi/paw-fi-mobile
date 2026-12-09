import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// Category and merchant pairs in scripts other than Latin.
const List<({String category, String label})> _samples = [
  (category: '食料品', label: 'ジムの会費'),
  (category: 'بقالة', label: 'مطعم البيك'),
  (category: 'किराना', label: 'चाय की दुकान'),
];

/// Non-English strings that are correctly identical to the English text.
/// There are none: every locale has its own wording for every key.
const Map<String, Set<String>> _sameAsEnglish = {};

/// The two labels share one row of the alert dialog on a narrow phone.
const int _maxButtonLabelLength = 14;

Map<String, String> _plainMessages(AppLocalizations l10n) => {
  'rememberCategoryTitle': l10n.rememberCategoryTitle,
  'rememberCategoryJustThisOne': l10n.rememberCategoryJustThisOne,
  'rememberCategoryAlways': l10n.rememberCategoryAlways,
  'rememberedCategoriesTitle': l10n.rememberedCategoriesTitle,
  'rememberedCategoriesEmpty': l10n.rememberedCategoriesEmpty,
  'rememberedCategoryChange': l10n.rememberedCategoryChange,
  'rememberedDescriptionsTitle': l10n.rememberedDescriptionsTitle,
  'categoryRulesExplanation': l10n.categoryRulesExplanation,
  'categoryRulesAllSpaces': l10n.categoryRulesAllSpaces,
  'categoryRuleHeld': l10n.categoryRuleHeld,
  'categoryRuleActivate': l10n.categoryRuleActivate,
  'categoryLearningSaveFailed': l10n.categoryLearningSaveFailed,
};

double _glyphLeft(TextPainter painter, int index) => painter
    .getBoxesForSelection(
      TextSelection(baseOffset: index, extentOffset: index + 1),
    )
    .first
    .left;

void main() {
  final english = lookupAppLocalizations(const Locale('en'));
  final englishMessages = _plainMessages(english);

  test('every supported language is covered', () {
    expect(
      AppLocalizations.supportedLocales.map((locale) => locale.toString()),
      containsAll(<String>[
        'de',
        'en',
        'es',
        'fr',
        'it',
        'ja',
        'ko',
        'nl',
        'ru',
        'th',
        'uk',
        'ur',
        'vi',
        'zh',
        'zh_TW',
      ]),
    );
  });

  for (final locale in AppLocalizations.supportedLocales) {
    final isEnglish = locale.languageCode == 'en';
    final allowedSame = _sameAsEnglish['$locale'] ?? const <String>{};

    test('category learning messages are translated in $locale', () {
      final l10n = lookupAppLocalizations(locale);
      final messages = _plainMessages(l10n);

      for (final MapEntry(key: key, value: message) in messages.entries) {
        expect(message.trim(), isNotEmpty, reason: '$key in $locale');
        expect(message, isNot(key), reason: '$key in $locale');
        expect(message, isNot(contains('{')), reason: '$key in $locale');
        if (!isEnglish && !allowedSame.contains(key)) {
          expect(
            message,
            isNot(englishMessages[key]),
            reason: '$key in $locale is still the English text',
          );
        }
      }
    });

    test(
      'the prompt keeps a category and merchant of any script in $locale',
      () {
        final l10n = lookupAppLocalizations(locale);

        for (final (:category, :label) in _samples) {
          final body = l10n.rememberCategoryBody(category, label);
          expect(body.trim(), isNotEmpty);
          expect(body, isNot('rememberCategoryBody'));
          expect(body.split(category), hasLength(2));
          expect(body.split(label), hasLength(2));
          expect(body, isNot(contains('{category}')));
          expect(body, isNot(contains('{label}')));
          expect(
            body.replaceAll(category, '').replaceAll(label, '').trim(),
            hasLength(greaterThan(2)),
          );
          if (!isEnglish && !allowedSame.contains('rememberCategoryBody')) {
            expect(body, isNot(english.rememberCategoryBody(category, label)));
          }
        }
      },
    );

    test('the prompt buttons fit side by side in $locale', () {
      final l10n = lookupAppLocalizations(locale);

      for (final label in [
        l10n.rememberCategoryAlways,
        l10n.rememberCategoryJustThisOne,
      ]) {
        expect(
          label.characters.length,
          lessThanOrEqualTo(_maxButtonLabelLength),
          reason: '"$label" in $locale',
        );
      }
      expect(
        l10n.rememberCategoryAlways,
        isNot(l10n.rememberCategoryJustThisOne),
      );
    });

    test('the empty state names the Always button as shown in $locale', () {
      final l10n = lookupAppLocalizations(locale);

      expect(
        l10n.rememberedCategoriesEmpty,
        contains(l10n.rememberCategoryAlways),
      );
    });
  }

  test('Urdu keeps an embedded left-to-right merchant in reading order', () {
    final urdu = lookupAppLocalizations(const Locale('ur'));

    for (final label in ['7-Eleven', '99 Ranch', 'Starbucks']) {
      final body = urdu.rememberCategoryBody('Groceries', label);
      expect(body, contains('\u2068$label\u2069'));
      expect(body, contains('\u2068Groceries\u2069'));

      final painter = TextPainter(
        text: TextSpan(text: body, style: const TextStyle(fontSize: 14)),
        textDirection: TextDirection.rtl,
      )..layout();
      addTearDown(painter.dispose);
      final start = body.indexOf(label);
      expect(
        _glyphLeft(painter, start),
        lessThan(_glyphLeft(painter, start + label.length - 1)),
        reason: '"$label" must not be reordered inside the Urdu sentence',
      );
    }
  });
}
