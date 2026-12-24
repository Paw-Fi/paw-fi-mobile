import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:moneko/core/app/locale_provider.dart';

/// Fallback localization delegate for unsupported locales
/// Provides English-based Material and Cupertino localizations
/// for locales that don't have built-in support (like ur)
class FallbackMaterialLocalizationDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const FallbackMaterialLocalizationDelegate();

  @override
  bool isSupported(Locale locale) {
    // Support all locales, providing English fallback
    return true;
  }

  @override
  Future<MaterialLocalizations> load(Locale locale) {
    // Always return English localizations as fallback
    return DefaultMaterialLocalizations.load(const Locale('en', 'US'));
  }

  @override
  bool shouldReload(LocalizationsDelegate<MaterialLocalizations> old) {
    return false;
  }
}

class FallbackCupertinoLocalizationDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const FallbackCupertinoLocalizationDelegate();

  @override
  bool isSupported(Locale locale) {
    // Support all locales, providing English fallback
    return true;
  }

  @override
  Future<CupertinoLocalizations> load(Locale locale) {
    // Always return English localizations as fallback
    return DefaultCupertinoLocalizations.load(const Locale('en', 'US'));
  }

  @override
  bool shouldReload(LocalizationsDelegate<CupertinoLocalizations> old) {
    return false;
  }
}

/// The same rule as every other place that needs the app language, so that
/// Traditional Chinese is not shown as Simplified.
Locale? _localeResolutionCallback(
        Locale? locale, Iterable<Locale> supportedLocales) =>
    resolveSupportedAppLocale(locale, supportedLocales: supportedLocales);

/// Get the locale resolution callback for the app
LocaleResolutionCallback get localeResolutionCallback =>
    _localeResolutionCallback;
