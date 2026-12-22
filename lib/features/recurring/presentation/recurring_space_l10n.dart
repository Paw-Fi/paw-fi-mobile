import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the string in translations.json is exported to the
/// localization catalogs.
extension RecurringSpaceL10nX on AppLocalizations {
  String get recurringSpaceManageRestricted =>
      'Only the person who added this recurring payment, the Space owner or '
      'a Space admin can change it.';
}

/// Copy for a refused change of another member's Shared-Space series (stop,
/// replacement, delete, edit or a new future amount), or null for any other
/// [code].
String? recurringSpaceRefusalMessage(AppLocalizations l10n, String? code) =>
    code == spaceRoleRequiredCode ||
        code == occurrenceSpaceRoleRequiredCode ||
        code == recurringSpaceRoleRequiredCode
    ? l10n.recurringSpaceManageRestricted
    : null;
