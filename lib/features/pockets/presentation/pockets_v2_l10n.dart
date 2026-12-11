import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// English fallback until the Pockets V2 strings in translations.json are
/// exported to the localization catalogs.
extension PocketsV2L10nX on AppLocalizations {
  String get pocketCategoriesOptionalHint =>
      'Tap to choose categories (optional)';
  String get pocketIncludeOtherCurrencies => 'Auto-add other currencies';
  String pocketIncludeOtherCurrenciesHint(String currency) =>
      'Category matches in other currencies are added automatically, '
      'converted to $currency at each expense date\'s rate. Expenses you '
      'add yourself count in any currency.';
  String get pocketFeatureNotActiveError =>
      "This option isn't available for this Space yet.";
  String get pocketClientUpgradeRequiredError =>
      'Everyone in this Space needs the latest Moneko version to use this.';
  String get pocketAddExpenses => 'Add expenses';
  String get pocketAddExpensesEmpty => 'No other expenses in this period';
  String get pocketRemoveFromPocket => 'Remove from Pocket';
  String pocketRemovedCount(int count) => 'Removed ($count)';
  String get pocketAddBack => 'Add back';
  String get pocketNoExchangeRate => 'Not included — no exchange rate';
  String pocketConversionMissing(int count) => count == 1
      ? "1 expense isn't counted — no exchange rate"
      : "$count expenses aren't counted — no exchange rate";
  String get pocketConversionEstimated =>
      'Includes estimated currency conversions';
  String pocketApproximateAmount(String amount) => 'About $amount';
  String pocketTrackCategoryInPocket(String category) =>
      'Track all $category in a Pocket';
  String get pocketAddToPocket => 'Add to a Pocket';
  String pocketAddedToPocket(String pocket) => 'Added to $pocket';
  String get transactionPocketsNone => 'None';
  String get transactionPocketsUnavailable => 'No Pockets for this currency';
}

/// Clear message for Pockets V2 admission errors; null for any other error.
String? pocketFeatureErrorMessage(AppLocalizations l10n, Object error) {
  final text = switch (error) {
    PocketMonthWriteRejected(:final message) => message,
    PostgrestException(:final message) => message,
    _ => error.toString(),
  };
  if (text.contains('POCKET_CLIENT_UPGRADE_REQUIRED') ||
      text.contains('CLIENT_UPGRADE_REQUIRED')) {
    return l10n.pocketClientUpgradeRequiredError;
  }
  if (text.contains('POCKET_FEATURE_NOT_ACTIVE') ||
      text.contains('FEATURE_NOT_ACTIVE')) {
    return l10n.pocketFeatureNotActiveError;
  }
  return null;
}
