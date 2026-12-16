import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the strings in translations.json are exported to
/// the localization catalogs.
extension SpacePermissionsL10nX on AppLocalizations {
  String get spaceExpenseManageRestricted =>
      'Only the person who added this expense, the Space owner or a Space '
      'admin can change it.';
  String get formerSpaceBalancesTitle => 'Balances from Spaces you left';
  String get formerSpaceBalancesDescription =>
      'You can still settle these with each person. Nothing else from these '
      'Spaces is shared with you.';
  String formerSpaceBalanceYouOwe(String name, String amount) =>
      'You owe $name $amount';
  String formerSpaceBalanceOwesYou(String name, String amount) =>
      '$name owes you $amount';
  String get formerSpaceBalanceUnknownPerson => 'A former Space member';
  String get formerSpaceBalanceSettle => 'Mark as settled';
  String get formerSpaceBalanceSettleConfirmTitle =>
      'Mark this balance as settled?';
  String formerSpaceBalanceSettleConfirmBody(String amount, String name) =>
      'This records that $amount was paid between you and $name.';
  String get formerSpaceBalanceSettled => 'Balance settled';
  String get formerSpaceBalanceChanged =>
      'This balance changed. Check the new amount and try again.';
  String get formerSpaceBalanceSettleFailed =>
      "Couldn't record the settlement. Please try again.";
}
