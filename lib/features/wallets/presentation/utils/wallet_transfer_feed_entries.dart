import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/domain/entities/wallet_transfer.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// A transfer without a note is stored as 'Transfer in' or 'Transfer out'.
String transferText(AppLocalizations l10n, String? category, String text) =>
    category != 'transfers'
        ? text
        : switch (text) {
            'Transfer in' => l10n.plaidTransferIn,
            'Transfer out' => l10n.plaidTransferOut,
            _ => text,
          };

List<String> walletTransferFeedEntryIds(String transferId) => <String>[
      'transfer:$transferId:out',
      'transfer:$transferId:in',
    ];

/// The fee row of a transfer whose fee expense the server has not named yet.
String walletTransferFeeEntryId(String transferId) =>
    'transfer-fee:$transferId';

List<ExpenseEntry> buildWalletTransferFeedEntries({
  required Map<String, dynamic> transferJson,
  required String fallbackUserId,
  WalletEntity? fromWallet,
  WalletEntity? toWallet,
}) {
  final transfer = WalletTransfer.fromJson(transferJson);
  final createdAt = DateTime.tryParse(
        transferJson['created_at']?.toString() ?? '',
      ) ??
      DateTime.now().toUtc();
  final updatedAt = DateTime.tryParse(
    transferJson['updated_at']?.toString() ?? '',
  );
  final createdByUserId =
      _trimmedOrNull(transferJson['created_by_user_id']) ?? fallbackUserId;
  final householdId = _trimmedOrNull(transferJson['household_id']) ??
      fromWallet?.householdId ??
      toWallet?.householdId;
  final feeExpense = transferJson['fee_expense'];
  return buildWalletTransferFeedEntriesForTransfer(
    transfer: transfer,
    fallbackUserId: createdByUserId,
    fromWallet: fromWallet,
    toWallet: toWallet,
    householdId: householdId,
    createdAt: createdAt,
    updatedAt: updatedAt,
    storedFee: feeExpense is Map
        ? ExpenseEntry.fromJson(Map<String, dynamic>.from(feeExpense))
        : null,
  );
}

List<ExpenseEntry> buildWalletTransferFeedEntriesForTransfer({
  required WalletTransfer transfer,
  required String fallbackUserId,
  WalletEntity? fromWallet,
  WalletEntity? toWallet,
  String? householdId,
  DateTime? createdAt,
  DateTime? updatedAt,
  ExpenseEntry? storedFee,
}) {
  final resolvedHouseholdId =
      householdId ?? fromWallet?.householdId ?? toWallet?.householdId;
  final note = _trimmedOrNull(transfer.note);

  // Each row stays in its own wallet's currency: the source wallet sends the
  // source principal, the destination receives the received principal.
  ExpenseEntry buildEntry({
    required String direction,
    required String walletId,
    required WalletEntity? wallet,
    required String type,
  }) {
    final incoming = direction == 'in';
    return ExpenseEntry(
      id: 'transfer:${transfer.id}:$direction',
      userId: fallbackUserId,
      householdId: resolvedHouseholdId,
      date: transfer.date,
      transferTime: transfer.time,
      amountCents: (incoming
              ? transfer.receivedAmountCents
              : transfer.amountCents)
          .abs(),
      currency: incoming
          ? transfer.receivedCurrency
          : transfer.currency.trim().toUpperCase(),
      category: 'transfers',
      createdAt: createdAt ?? transfer.createdAt ?? DateTime.now().toUtc(),
      updatedAt: updatedAt ?? transfer.updatedAt,
      rawText: note ?? (direction == 'in' ? 'Transfer in' : 'Transfer out'),
      walletId: walletId,
      accountName: wallet?.name,
      accountIcon: wallet?.icon,
      accountColor: wallet?.color,
      type: type,
      analyticsClass: direction == 'in' ? 'transfer_in' : 'transfer_out',
      analyticsIsFinal: true,
      analyticsSpendingMultiplier: 0,
      analyticsCountsTowardIncome: false,
    );
  }

  return <ExpenseEntry>[
    buildEntry(
      direction: 'out',
      walletId: transfer.fromAccountId,
      wallet: fromWallet,
      type: 'expense',
    ),
    buildEntry(
      direction: 'in',
      walletId: transfer.toAccountId,
      wallet: toWallet,
      type: 'income',
    ),
    if (transfer.feeAmountCents > 0)
      _buildFeeEntry(
        transfer: transfer,
        fallbackUserId: fallbackUserId,
        fromWallet: fromWallet,
        householdId: resolvedHouseholdId,
        createdAt: createdAt,
        updatedAt: updatedAt,
        storedFee: storedFee,
      ),
  ];
}

/// The fee: one ordinary expense on the source wallet, in the source
/// currency, owned by the transfer. Its amount, currency, wallet and date are
/// the transfer's; a stored fee keeps its own description, category and
/// receipt.
ExpenseEntry _buildFeeEntry({
  required WalletTransfer transfer,
  required String fallbackUserId,
  required WalletEntity? fromWallet,
  required String? householdId,
  required DateTime? createdAt,
  required DateTime? updatedAt,
  required ExpenseEntry? storedFee,
}) {
  final id = storedFee?.id ??
      transfer.feeExpenseId ??
      walletTransferFeeEntryId(transfer.id);
  final base = storedFee ??
      ExpenseEntry(
        id: id,
        userId: fallbackUserId,
        date: transfer.date,
        amountCents: transfer.feeAmountCents,
        category: 'bank fees',
        createdAt: createdAt ?? transfer.createdAt ?? DateTime.now().toUtc(),
        type: 'expense',
        analyticsClass: 'consumer_spend',
        analyticsIsFinal: true,
        analyticsSpendingMultiplier: 1,
        analyticsCountsTowardIncome: false,
      );
  return base.copyWith(
    id: id,
    householdId: householdId,
    transferFeeTransferId: transfer.id,
    date: transfer.date,
    amountCents: transfer.feeAmountCents,
    currency: transfer.currency.trim().toUpperCase(),
    accountId: transfer.fromAccountId,
    accountName: fromWallet?.name,
    accountIcon: fromWallet?.icon,
    accountColor: fromWallet?.color,
    updatedAt: updatedAt ?? base.updatedAt,
  );
}

String? _trimmedOrNull(Object? value) {
  final normalized = value?.toString().trim();
  return normalized == null || normalized.isEmpty ? null : normalized;
}
