import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the import strings in translations.json are
/// exported to the localization catalogs.
extension ImportL10nX on AppLocalizations {
  String get importCheckingDuplicates => 'Checking for duplicates…';

  String get importUnreadableExcelMessage =>
      "This Excel file can't be opened here. Save it as .xlsx or CSV and try "
      'again, or choose Import in background.';
  String get importAddedToExistingSeries =>
      'Added to your existing recurring payment';
  String get importAlreadyRecorded => 'Already recorded';
  String get importStillQueued =>
      'This import is saved on this device and will finish by itself.';
  String get importRowsNotSavedMessage =>
      "Some imported transactions couldn't be saved. Try again, or discard them.";
}
