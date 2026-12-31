import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  final languages = {
    for (final locale in AppLocalizations.supportedLocales)
      locale.toString(): lookupAppLocalizations(locale),
  };

  test('an invitation shows its date in every language', () {
    for (final MapEntry(key: language, value: l10n) in languages.entries) {
      expect(
        l10n.invitationValidUntil('DATE'),
        contains('DATE'),
        reason: language,
      );
    }
  });

  test('a reminder names its time and unit in every language', () {
    for (final MapEntry(key: language, value: l10n) in languages.entries) {
      for (final value in [1, 2, 5, 21]) {
        final days = l10n.youWillBeNotifiedBeforeEachOccurrence(value, 'days');
        final hours = l10n.youWillBeNotifiedBeforeEachOccurrence(
          value,
          'hours',
        );
        expect(days, contains('$value'), reason: language);
        expect(hours, contains('$value'), reason: language);
        expect(days, isNot(hours), reason: language);
        // The stored code of the unit is no word for the user.
        if (language != 'en') {
          expect(days, isNot(contains('days')), reason: language);
          expect(hours, isNot(contains('hours')), reason: language);
        }
      }
    }
  });

  test('the unit of a reminder agrees with its number', () {
    void expectUnit(String language, String unit, Map<int, String> words) {
      for (final MapEntry(key: value, value: word) in words.entries) {
        expect(
          languages[language]!.youWillBeNotifiedBeforeEachOccurrence(
            value,
            unit,
          ),
          matches(RegExp('(^|\\s)$value $word(\\s|\$)')),
          reason: '$language $value $unit',
        );
      }
    }

    expectUnit('en', 'days', {1: 'day', 2: 'days', 21: 'days'});
    expectUnit('en', 'hours', {1: 'hour', 2: 'hours'});
    expectUnit('de', 'days', {1: 'Tag', 2: 'Tage'});
    expectUnit('fr', 'hours', {1: 'heure', 3: 'heures'});
    expectUnit('ru', 'days', {1: 'день', 3: 'дня', 5: 'дней', 21: 'день'});
    expectUnit('ru', 'hours', {1: 'час', 3: 'часа', 5: 'часов', 11: 'часов'});
    expectUnit('uk', 'days', {1: 'день', 3: 'дні', 5: 'днів', 21: 'день'});
    expectUnit('uk', 'hours', {1: 'годину', 3: 'години', 5: 'годин'});
    expectUnit('ur', 'hours', {1: 'گھنٹہ', 2: 'گھنٹے'});
  });

  test('deleting asks about transactions, also for income', () {
    for (final MapEntry(key: language, value: l10n) in languages.entries) {
      expect(
        l10n.deleteTransactionsTitle(1),
        isNot(l10n.deleteExpense),
        reason: language,
      );
      expect(l10n.deleteTransactionsTitle(3), contains('3'), reason: language);
    }
  });
}
