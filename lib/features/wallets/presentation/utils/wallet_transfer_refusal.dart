import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// Copy for a final refusal of a wallet transfer write
/// (`shared/wallet-transfer-mutation.ts`), by code, or null.
String? walletTransferRefusalMessage(AppLocalizations l10n, String? code) {
  return switch (code?.trim().toUpperCase()) {
    'TRANSFER_CLIENT_UPDATE_REQUIRED' =>
      l10n.walletTransferClientUpdateRequired,
    'TRANSFER_FEE_CONFLICT' => l10n.walletTransferFeeConflict,
    'TRANSFER_DELETED' => l10n.walletTransferDeleted,
    'TRANSFER_FEE_SPLIT' => l10n.walletTransferFeeSplit,
    'TRANSFER_DATE_IN_FUTURE' => l10n.walletTransferDateInFuture,
    // For a transfer, the settled expense is its fee.
    'SETTLED_EXPENSE_LOCKED' => l10n.walletTransferFeeSettled,
    _ => null,
  };
}

/// What to show for a failed transfer write: its refusal copy, otherwise the
/// generic error message.
String walletTransferErrorMessage(AppLocalizations l10n, Object? error) =>
    walletTransferRefusalMessage(l10n, ErrorHandler.backendErrorCode(error)) ??
    ErrorHandler.getUserFriendlyMessage(error);
