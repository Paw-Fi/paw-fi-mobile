import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the string in translations.json is exported to the
/// localization catalogs.
extension TransactionEditL10nX on AppLocalizations {
  String get transactionEditKeptNewer =>
      'This transaction was changed elsewhere, so some of your changes '
      'were not applied.';
}
