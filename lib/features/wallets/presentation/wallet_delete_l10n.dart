import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the strings in translations.json are exported to
/// the localization catalogs.
extension WalletDeleteL10nX on AppLocalizations {
  String get walletDeleteProtected =>
      'This wallet is protected and can\'t be deleted.';
  String get walletDeletePendingChanges =>
      'This wallet has changes on this device that haven\'t synced yet. Try '
      'again once they have synced.';
  String get walletSpaceManageRestricted =>
      'Only the person who added this wallet, the Space owner or a Space '
      'admin can archive or delete it.';
}

/// Copy for a final delete-wallet refusal that tells the user what blocks the
/// delete, or null when [error] is not such a refusal.
String? walletDeleteRefusalMessage(AppLocalizations l10n, Object? error) {
  if (error is WalletDeletePendingChangesException) {
    return l10n.walletDeletePendingChanges;
  }
  switch (ErrorHandler.backendErrorCode(error)) {
    case 'SYSTEM_WALLET_PROTECTED':
      return l10n.walletDeleteProtected;
    case spaceRoleRequiredCode:
      return l10n.walletSpaceManageRestricted;
  }
  return null;
}

/// Copy for a final archive-wallet refusal, or null when [error] is not one.
String? walletArchiveRefusalMessage(AppLocalizations l10n, Object? error) =>
    ErrorHandler.backendErrorCode(error) == spaceRoleRequiredCode
    ? l10n.walletSpaceManageRestricted
    : null;
