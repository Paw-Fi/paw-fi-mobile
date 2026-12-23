import 'package:moneko/core/sync/household_settlement_outbox_dispatcher.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the strings in translations.json are exported to
/// the localization catalogs.
extension HeldSettlementL10nX on AppLocalizations {
  String get heldSettlementsHeading => 'Payments not recorded';
  String heldSettlementTitle(String amount, String date) =>
      'Payment of $amount, $date';
  String get heldSettlementReason =>
      'This payment isn\'t recorded. You and this person no longer share the '
      'Space, or it was deleted.';
  String get heldSettlementBalanceChanged =>
      'The balance changed before this payment arrived, so it isn\'t recorded. '
      'Check the balance and record it again if it\'s still missing.';

  /// Why the queue holds a payment, from the code stored with it.
  String heldSettlementReasonFor(String? code) =>
      code == householdSettlementBalanceChangedCode
      ? heldSettlementBalanceChanged
      : heldSettlementReason;
}
