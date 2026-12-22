import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the strings in translations.json are exported to
/// the localization catalogs.
extension HouseholdMembershipL10nX on AppLocalizations {
  String removeMemberConfirm(String name) => 'Remove $name from this Space?';
  String get spaceLeave => 'Leave Space';
  String spaceLeaveConfirmTitle(String name) => 'Leave $name?';
  String get spaceLeaveConfirmBody =>
      "You'll no longer see this Space or its shared entries. Balances you "
      'have with its members stay, and you can still settle them.';
  String get spaceLeaveUnsyncedWarning =>
      "Changes on this device that haven't synced yet may be refused after "
      'you leave. New entries are then kept for you to save to Personal or '
      'discard.';
  String spaceLeft(String name) => 'You left $name';
  String get spaceLeaveFailed => "Couldn't leave this Space. Please try again.";
}
