import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/app/fallback_localizations.dart';
import 'package:moneko/core/app/locale_provider.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/utils/currency_display_names.dart';
import 'package:moneko/features/utils/currency_display_names_localized.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('error messages follow the language chosen in the app', () async {
    SharedPreferences.setMockInitialValues({});
    final notifier = LocaleNotifier();
    addTearDown(notifier.dispose);
    final offline = Exception('SocketException: Failed host lookup');
    for (final locale in AppLocalizations.supportedLocales) {
      await notifier.setLocale(locale);
      expect(
        ErrorHandler.getUserFriendlyMessage(offline),
        lookupAppLocalizations(locale).errorNoInternet,
        reason: '$locale',
      );
    }
    await notifier.setLocale(const Locale('de'));
    expect(
      ErrorHandler.getUserFriendlyMessage(offline),
      isNot(contains('No internet')),
    );
    await notifier.setSystem();
    expect(
      ErrorHandler.getUserFriendlyMessage(offline),
      'No internet connection. Please check your network and try again.',
    );
  });

  testWidgets('screens and error messages use the same language', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final notifier = LocaleNotifier();
    addTearDown(notifier.dispose);
    for (final locale in AppLocalizations.supportedLocales) {
      await notifier.setLocale(locale);
      late AppLocalizations shown;
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(locale),
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localeResolutionCallback: localeResolutionCallback,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            FallbackMaterialLocalizationDelegate(),
            FallbackCupertinoLocalizationDelegate(),
          ],
          home: Builder(
            builder: (context) {
              shown = AppLocalizations.of(context)!;
              return Text(shown.save);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(shown.localeName, locale.toString());
      expect(currentAppLocalizations().localeName, shown.localeName);
    }
  });

  test('every currency has a name in every language', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final localeName = lookupAppLocalizations(locale).localeName;
      if (localeName == 'en') continue;
      for (final code in currencyDisplayNames.keys) {
        expect(
          localizedCurrencyDisplayNames[localeName]?[code],
          isNotEmpty,
          reason: '$localeName $code',
        );
      }
    }
    expect(resolveCurrencyDisplayName('USD', localeName: 'zh_TW'), '美元');
    expect(resolveCurrencyDisplayName('USD'), 'United States Dollar');
  });
}
