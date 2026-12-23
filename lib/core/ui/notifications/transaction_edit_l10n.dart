import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the string in translations.json is exported to the
/// localization catalogs.
extension TransactionEditL10nX on AppLocalizations {
  String get transactionEditKeptNewer =>
      'This transaction was changed elsewhere, so some of your changes '
      'were not applied.';

  String get recurringPaymentAlreadyRemoved =>
      'This payment was already removed. The latest details are shown.';

  String get transactionWalletArchived =>
      'This wallet is archived. Choose another wallet.';
}

/// English fallback until the strings in translations.json are exported to
/// the localization catalogs.
extension WalletSyncL10nX on AppLocalizations {
  String get walletChangeNotSaved =>
      "Your wallet change couldn't be saved, so it was undone.";

  String get transferChangeNotSaved =>
      "Your transfer change couldn't be saved, so it was undone.";
}
