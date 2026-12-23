import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the strings in translations.json are exported to
/// the localization catalogs.
extension AiDocumentCurrencyL10nX on AppLocalizations {
  String get aiFileCurrencyMissing =>
      "This file doesn't say which currency these transactions are in. Your "
      'first choice also fills in similar transactions. Check each one before '
      'saving.';

  String get aiFileCurrencyMismatch => ErrorHandler.fileCurrencyMismatchMessage;
}
