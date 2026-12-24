import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the import strings in translations.json are
/// exported to the localization catalogs.
extension ImportL10nX on AppLocalizations {
  String get importCheckingDuplicates => 'Checking for duplicates…';

  String get importUnreadableExcelMessage =>
      "This Excel file can't be opened here. Save it as .xlsx or CSV and try "
      'again, or choose Import in background.';
  String importDateOrderQuestion(String date) => 'Which date is $date?';
  String get importDateOrderHint =>
      "This file doesn't show if the day or the month comes first. Your "
      'answer applies to all its dates.';
  String get importTypeQuestion => 'Are these expenses or income?';
  String importTypeHint(String type) =>
      'This file doesn\'t show what "$type" is, and no amount has a minus. '
      'Your answer applies to every row without a known type.';
  String get importNoTypeHint =>
      "This file doesn't show if its amounts are expenses or income. Your "
      'answer applies to all of them, except amounts written with a plus.';
  String get importAddedToExistingSeries =>
      'Added to your existing recurring payment';
  String get importAlreadyRecorded => 'Already recorded';
  String get importStillQueued =>
      'This import is saved on this device and will finish by itself.';
  String get importRowsNotSavedMessage =>
      "Some imported transactions couldn't be saved. Try again, or discard them.";
}
