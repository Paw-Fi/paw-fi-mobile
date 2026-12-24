import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  test('the English warnings are the ones translators are given', () {
    final translations =
        jsonDecode(File('translations.json').readAsStringSync()) as Map;
    final l10n = lookupAppLocalizations(const Locale('en'));
    for (final MapEntry(:key, :value) in {
      'deleteSpaceDescription': l10n.deleteSpaceDescription('{space}'),
      'deleteWalletWarning': l10n.deleteWalletWarning,
      'resetDataWarning': l10n.resetDataWarning,
      'deleteAccountWarning': l10n.deleteAccountWarning,
      'deleteAccountStoreSubscriptionWarning':
          l10n.deleteAccountStoreSubscriptionWarning,
      'deleteAccountSubscriptionEndsWarning':
          l10n.deleteAccountSubscriptionEndsWarning,
    }.entries) {
      expect(value, (translations[key] as Map)['en'], reason: key);
    }
  });
}
