import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_refusal.dart';
import 'package:moneko/features/wallets/presentation/widgets/wallet_transfer_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// The ids that leave [list] when [rows] are deleted: a transfer goes whole,
/// with its other leg and its fee.
Set<String> transactionRowIdsDeletedWith(
  Iterable<ExpenseEntry> rows, {
  required Iterable<ExpenseEntry> list,
}) {
  final transferIds = _transferIds(rows);
  return {
    for (final row in rows) row.id,
    for (final transferId in transferIds)
      ...walletTransferFeedEntryIds(transferId),
    for (final row in list)
      if (transferIds.contains(row.transferFeeTransferId)) row.id,
  };
}

/// Deletes rows of a transaction list, each through the write that owns it:
/// a transfer through the transfer delete (the expense delete refuses its
/// ids), anything else through the expense delete.
///
/// Returns the first refusal's message, or null, and the rows that stay.
Future<({List<ExpenseEntry> kept, String? error})> deleteTransactionRows(
  ProviderContainer container,
  AppLocalizations l10n,
  List<ExpenseEntry> rows,
) async {
  final transferIds = _transferIds(rows);
  final kept = <ExpenseEntry>[];
  String? firstError;

  Future<void> deleteTransfer(String transferId) async {
    String error;
    try {
      final transfer = await loadWalletTransfer(
        container,
        walletTransferFeedEntryIds(transferId).first,
        storedFirst: true,
      );
      if (transfer != null) {
        await container.read(walletActionsProvider).deleteTransfer(transfer);
        return;
      }
      error = l10n.failedToLoad;
    } catch (refusal) {
      error = walletTransferErrorMessage(l10n, refusal);
    }
    firstError ??= error;
    kept.addAll(
      rows.where(
        (row) =>
            extractWalletTransferIdFromExpenseId(row.id) == transferId ||
            row.transferFeeTransferId == transferId,
      ),
    );
  }

  Future<void> deleteExpenses(List<ExpenseEntry> expenses) async {
    if (await container
        .read(transactionEditProvider.notifier)
        .deleteExpensesOptimistically(expenses)) {
      return;
    }
    firstError ??= ErrorHandler.getUserFriendlyMessage(
      container.read(transactionEditProvider).error,
      context: BackendErrorContext.deleteExpense,
    );
    kept.addAll(expenses);
  }

  final expenses = [
    for (final row in rows)
      if (!isWalletTransferExpenseEntry(row) &&
          // A fee goes with its transfer.
          !transferIds.contains(row.transferFeeTransferId))
        row,
  ];
  // Together, so each is stored on the device before any answer arrives.
  await Future.wait([
    if (expenses.isNotEmpty) deleteExpenses(expenses),
    for (final transferId in transferIds) deleteTransfer(transferId),
  ]);
  return (kept: kept, error: firstError);
}

Set<String> _transferIds(Iterable<ExpenseEntry> rows) => {
  for (final row in rows) ?extractWalletTransferIdFromExpenseId(row.id),
};
