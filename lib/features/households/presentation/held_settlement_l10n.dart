import 'package:moneko/core/sync/household_settlement_outbox_dispatcher.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the strings in translations.json are exported to
/// the localization catalogs.
extension HeldSettlementL10nX on AppLocalizations {

  /// Why the queue holds a payment, from the code stored with it.
  String heldSettlementReasonFor(String? code) => switch (code) {
    householdSettlementBalanceChangedCode => heldSettlementBalanceChanged,
    householdSettlementOwnerUnknownCode => heldSettlementOwnerUnknown,
    _ => heldSettlementReason,
  };
}
