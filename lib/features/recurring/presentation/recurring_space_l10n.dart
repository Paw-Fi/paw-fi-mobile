import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the string in translations.json is exported to the
/// localization catalogs.
extension RecurringSpaceL10nX on AppLocalizations {
  String get recurringSpaceManageRestricted =>
      'Only the person who added this recurring payment, the Space owner or '
      'a Space admin can change it.';

  String get recurringSharedSplitReviewRequired =>
      "This recurring payment's shared split needs a review in the series "
      'editor before its future amount can change. You can still record this '
      'payment without updating future payments.';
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
