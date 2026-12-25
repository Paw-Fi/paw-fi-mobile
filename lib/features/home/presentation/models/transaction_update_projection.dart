import 'package:moneko/core/utils/calendar_date.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

/// Projects the same transaction patch when first queued and when rebased.
ExpenseEntry applyTransactionUpdate(
  ExpenseEntry expense,
  Map<String, dynamic> updates, {
  String? optimisticMerchantDomain,
}) {
  final dateValue = updates['date']?.toString();
  final parsedDate = dateValue == null
      ? null
      : tryParseDateOnlyYmd(dateValue) ?? DateTime.tryParse(dateValue);
  final createdAtValue = updates['created_at']?.toString();
  final recurrenceRule = updates['recurrence_rule'];
  // The stored wallet name, icon and colour describe the old wallet only.
  final changesWallet =
      updates.containsKey('account_id') &&
      updates['account_id'] != expense.walletId;
  final updatesCategory = updates.containsKey('category');
  final analyticsClass = updatesCategory
      ? _analyticsClassForCategory(expense, updates['category'])
      : expense.analyticsClass;

  return ExpenseEntry(
    id: expense.id,
    contactId: expense.contactId,
    userId: expense.userId,
    userName: expense.userName,
    userAvatarUrl: expense.userAvatarUrl,
    householdId: updates.containsKey('household_id')
        ? updates['household_id'] as String?
        : expense.householdId,
    date: parsedDate == null
        ? expense.date
        : DateTime(parsedDate.year, parsedDate.month, parsedDate.day),
    transferTime: expense.transferTime,
    amountCents: updates['amount_cents'] as int? ?? expense.amountCents,
    currency: updates['currency'] as String? ?? expense.currency,
    category: updatesCategory
        ? updates['category'] as String?
        : expense.category,
    categoryIconKey: updates.containsKey('category_icon_key')
        ? updates['category_icon_key'] as String?
        : updatesCategory && updates['category'] != expense.category
        ? null
        : expense.categoryIconKey,
    createdAt: createdAtValue == null
        ? expense.createdAt
        : DateTime.tryParse(createdAtValue) ?? expense.createdAt,
    updatedAt: expense.updatedAt,
    rawText: updates.containsKey('raw_text')
        ? updates['raw_text'] as String?
        : expense.rawText,
    merchant: updates.containsKey('merchant')
        ? updates['merchant'] as String?
        : expense.merchant,
    merchantId: updates.containsKey('merchant_id')
        ? updates['merchant_id'] as String?
        : expense.merchantId,
    merchantDomain: updates.containsKey('merchant_id')
        ? optimisticMerchantDomain
        : expense.merchantDomain,
    merchantLogoUrl: updates.containsKey('merchant_id')
        ? null
        : expense.merchantLogoUrl,
    merchantStructuredName: updates.containsKey('merchant_structured_name')
        ? updates['merchant_structured_name'] as String?
        : expense.merchantStructuredName,
    breakdown: expense.breakdown,
    receiptImageUrl: updates.containsKey('receipt_image_url')
        ? updates['receipt_image_url'] as String?
        : expense.receiptImageUrl,
    localReceiptImagePath: expense.localReceiptImagePath,
    sharedMemberIds: expense.sharedMemberIds,
    splitGroupId: updates.containsKey('split_group_id')
        ? updates['split_group_id'] as String?
        : expense.splitGroupId,
    parentRecurringId: expense.parentRecurringId,
    scheduledOccurrenceDate: expense.scheduledOccurrenceDate,
    recurringConfirmedAt: expense.recurringConfirmedAt,
    recurringConfirmationSource: expense.recurringConfirmationSource,
    bankAccountId: expense.bankAccountId,
    walletId: updates.containsKey('account_id')
        ? updates['account_id'] as String?
        : expense.walletId,
    accountName: changesWallet ? null : expense.accountName,
    accountIcon: changesWallet ? null : expense.accountIcon,
    accountColor: changesWallet ? null : expense.accountColor,
    type: expense.type,
    providerPending: expense.providerPending,
    providerRecurring: expense.providerRecurring,
    analyticsClass: analyticsClass,
    analyticsIsFinal: expense.analyticsIsFinal,
    analyticsSpendingMultiplier: updatesCategory
        ? switch (analyticsClass) {
            'consumer_spend' => 1,
            'refund_or_reversal' => -1,
            _ => 0,
          }
        : expense.analyticsSpendingMultiplier,
    analyticsCountsTowardIncome: updatesCategory
        ? analyticsClass == 'income'
        : expense.analyticsCountsTowardIncome,
    isRecurring: updates['is_recurring'] as bool? ?? expense.isRecurring,
    recurrenceRuleJson: updates.containsKey('recurrence_rule')
        ? (recurrenceRule is Map
              ? Map<String, dynamic>.from(recurrenceRule)
              : null)
        : expense.recurrenceRuleJson,
    clientRecordId: expense.clientRecordId,
    clientMutationId: expense.clientMutationId,
    idempotencyKey: expense.idempotencyKey,
  );
}

String _analyticsClassForCategory(ExpenseEntry expense, Object? category) {
  final normalizedCategory = category?.toString().trim().toLowerCase() ?? '';
  final isIncome = (expense.type ?? 'expense').toLowerCase() == 'income';
  // As on the server, only bank rows use the bank classification contract.
  if (expense.bankAccountId?.trim().isNotEmpty == true) {
    switch (normalizedCategory) {
      case 'transfers':
        return isIncome ? 'transfer_in' : 'transfer_out';
      case 'debt payments':
        return 'debt_payment';
      case 'bank fees' || 'fees & charges':
        return 'bank_fee';
    }
  }
  // A refund keeps being a refund in another category, as on the server.
  if (expense.analyticsClass == 'refund_or_reversal') {
    return 'refund_or_reversal';
  }
  return isIncome ? 'income' : 'consumer_spend';
}
