import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the strings in translations.json are exported to
/// the localization catalogs.
extension ExpenseActivityL10nX on AppLocalizations {
  String get expenseActivityStillSaving =>
      "This expense is still being saved. It'll open once it's ready.";

  String get expenseActivityCouldNotOpen =>
      "We couldn't open this expense right now. Check your connection and "
      'try again.';
}
