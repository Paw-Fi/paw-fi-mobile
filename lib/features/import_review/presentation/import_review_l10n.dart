import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the import review strings in translations.json are
/// exported to the localization catalogs.
extension ImportReviewL10nX on AppLocalizations {
  String get importReviewDestinationTitle => 'Choose where to save';
  String get importReviewDestinationDescription =>
      'The Space this import was for is no longer available to you. Choose where to save these transactions, or skip them.';
  String get importReviewDestinationPersonal => 'Personal';
  String get importReviewDestinationSpace => 'Space';
  String get importReviewItemAlreadySaved => 'Already saved';
  String get importReviewItemSkipped => 'Skipped';
  String get importReviewItemNotSaved => 'Could not be saved';
}
