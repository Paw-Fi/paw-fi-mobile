import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/features/import/presentation/import_l10n.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// English fallback until the Pockets V2 strings in translations.json are
/// exported to the localization catalogs.
extension PocketsV2L10nX on AppLocalizations {
  String get pocketsPersistentAnnouncementTitle =>
      'Hooray! Your Pockets are here to stay.';
  String get pocketsPersistentAnnouncementBody =>
      'Set up once, budget effortlessly. Your Pockets and monthly budget amounts now carry forward automatically, every month.';
  String get pocketsPersistentAnnouncementCta => 'Got it!';
  String get pocketCategoriesOptionalHint =>
      'Tap to choose categories (optional)';
  String get pocketAutoAddOtherCurrencies => 'Auto-add other currencies';
  String pocketAutoAddOtherCurrenciesHint(String currency) =>
      'Category matches in other currencies are added automatically, '
      'converted to $currency at each expense date\'s rate. Expenses you '
      'add yourself count in any currency.';
  String get pocketFeatureNotActiveError =>
      "This option isn't available for this Space yet.";
  String get pocketClientUpgradeRequiredError =>
      'Everyone in this Space needs the latest Moneko version to use this.';
  String get pocketNameTakenError =>
      'You already have a Pocket with this name this month. Choose another '
      'name.';
  String get pocketPlanUpdateExisting => 'Update existing';
  String get pocketsCopyOfflineFailed =>
      "Couldn't copy your Pockets while offline. Try again when you're back "
      'online.';
  String get pocketsAiPlanOfflineFailed =>
      "Couldn't apply your plan while offline. Try again when you're back "
      'online.';
  String pocketsAiPlanNeedsReview(String reviewTitle) =>
      'Your plan is kept on this device but needs your review before it '
      'is saved. Open "$reviewTitle" on the Pockets page.';
  String pocketsAiCopyNeedsReview(String reviewTitle) =>
      "Last month's Pockets were copied but need your review before your "
      'plan can be applied. Open "$reviewTitle" on the Pockets page first.';
  String get pocketsAiCopiedApplyAgain =>
      "Last month's Pockets were copied. Tap Apply again.";
  String get pocketsAiStillSaving =>
      'Your Pockets are still being saved. Try again in a moment.';
  String get pocketsAiPlanApplyFailed =>
      "Couldn't apply your plan. Please try again.";
  String get pocketsEarlierChangeSyncing =>
      'An earlier Pockets change is still syncing. Try again in a moment.';
  String pocketsEarlierChangeNeedsReview(String reviewTitle) =>
      'An earlier Pockets change needs your review first. Open '
      '"$reviewTitle" on the Pockets page, then try again.';
  String get pocketsMonthAlreadyPlanned =>
      'This month already has a plan. Edit it on the Pockets page instead.';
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
  String pocketItemsNotAddedToPocket(int count, String pocket) => count == 1
      ? '1 item not added to $pocket'
      : '$count items not added to $pocket';
  String get transactionPocketsNone => 'None';
  String pocketSaveRejectedMessage(String? code) => switch (code) {
    'POCKET_FEATURE_NOT_ACTIVE' =>
      "Not saved yet: Pockets aren't available in this Space right now.",
    'POCKET_CLIENT_UPGRADE_REQUIRED' =>
      'Not saved yet: everyone in this Space needs the latest Moneko version.',
    'POCKET_NOT_FOUND' =>
      "Not saved yet: this Pocket doesn't exist for the expense's date.",
    'POCKET_INELIGIBLE' =>
      "Not saved yet: this transaction can't be added to a Pocket.",
    importRowsNotSavedCode => importRowsNotSavedMessage,
    saveRefusedCode => importReviewItemNotSaved,
    _ => "Not saved yet: the expense couldn't be added to the Pocket.",
  };
  String get pocketSaveReviewTitle => 'Not saved yet';
  String pocketSaveReviewMessage(String? code) => switch (code) {
    'POCKET_FEATURE_NOT_ACTIVE' =>
      "Adding expenses to a Pocket isn't available in this Space right now. Save it without a Pocket, or try again later.",
    'POCKET_CLIENT_UPGRADE_REQUIRED' =>
      'Everyone in this Space needs the latest Moneko version to add expenses to a Pocket. Save it without a Pocket, or try again later.',
    'POCKET_NOT_FOUND' =>
      "This Pocket doesn't exist for the expense's date. Change the date or the Pocket, then save.",
    'POCKET_INELIGIBLE' =>
      "This transaction can't be added to a Pocket. Save it without a Pocket.",
    importRowsNotSavedCode => importRowsNotSavedMessage,
    saveRefusedCode => importReviewItemNotSaved,
    _ =>
      "The expense couldn't be added to the Pocket. Change the Pocket, or save it without one.",
  };
  String get pocketSaveReviewFix => 'Fix';
  String get pocketSaveReviewDiscard => 'Discard';
  String get pocketSaveReviewStale =>
      'This expense was already changed. Open it again to review it.';
  String get aiPocketOptional => 'Pocket (optional)';
  String get pocketExplicitOnlyHint =>
      'Counts only in the Pockets you choose here.';
  String get pocketTrackAutomatically => 'Track automatically';
  String get pocketExplicitOnlySingleHint =>
      'Counts only in the Pocket you choose here.';
  String get pocketChooseSingleHint =>
      'Choose a Pocket to count this expense only there.';
  String get transactionPocketLabel => 'Pocket';
  String get aiNoPockets => 'No Pockets';
  String aiPocketChipSemantics(String pocket) => 'Pocket: $pocket';
  String get aiPocketNone => 'No Pocket';
  String aiDestinationConflictWallet(String selected, String requested) =>
      'You selected $selected, but your input mentions $requested. Which wallet should this use?';
  String aiDestinationConflictCurrency(String wallet, String currency) =>
      "$wallet can't hold $currency. Save without a wallet?";
  String get aiDestinationConflictUnavailable =>
      'The selected wallet is no longer available. Save without a wallet?';
  String get aiSaveWithoutWallet => 'Save without a wallet';
  String get transactionPocketsUnavailable => 'No Pockets for this currency';
}

/// Clear message for the coded refusals of a Pocket save; null for any other
/// error.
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
  if (text.contains(pocketNameTakenCode)) return l10n.pocketNameTakenError;
  return null;
}
