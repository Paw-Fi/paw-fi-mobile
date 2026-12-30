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
  final decision = _decisionOf(expense, updates);
  final counting = decision?.counting;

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
    analyticsClass:
        decision?.analyticsClass ??
        expense.analyticsClass ??
        // What the server stores for an entry it has not answered yet.
        (updatesCategory
            ? (expense.type == 'income' ? 'income' : 'consumer_spend')
            : null),
    classificationSource: decision?.source ?? expense.classificationSource,
    hasBankMatch: expense.hasBankMatch,
    analyticsIsFinal: expense.analyticsIsFinal,
    analyticsSpendingMultiplier:
        counting?.spendingMultiplier ?? expense.analyticsSpendingMultiplier,
    analyticsCountsTowardIncome:
        counting?.countsTowardIncome ?? expense.analyticsCountsTowardIncome,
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

typedef _Counting = ({int spendingMultiplier, bool countsTowardIncome});
typedef _Decision = ({
  String analyticsClass,
  String source,
  _Counting? counting,
});

/// What an edit says the payment is, null when it says nothing. The server
/// decides the same (set_expense_analytics_classification_v1), so totals are
/// right before it replies.
_Decision? _decisionOf(ExpenseEntry expense, Map<String, dynamic> updates) {
  final isIncome = (expense.type ?? 'expense').toLowerCase() == 'income';
  final isFinal =
      expense.analyticsIsFinal &&
      !(expense.isBankPayment && expense.isRecurring);

  if (updates['analytics_class'] case final String answer) {
    final analyticsClass = analyticsClassForDirection(
      answer,
      isIncome: isIncome,
    );
    return (
      analyticsClass: analyticsClass,
      source: 'user_override',
      counting: _countingOf(analyticsClass, isFinal: isFinal),
    );
  }

  final category = _normalized(updates['category']);
  if (expense.isBankPayment &&
      updates.containsKey('category') &&
      category != _normalized(expense.category) &&
      category.isNotEmpty &&
      category != 'uncategorized') {
    final analyticsClass = _analyticsClassForCategory(
      category,
      isIncome: isIncome,
      isRefund: expense.analyticsClass == 'refund_or_reversal',
    );
    return (
      analyticsClass: analyticsClass,
      source: 'user_category',
      counting: _countingOf(analyticsClass, isFinal: isFinal),
    );
  }

  // Left to the bank again. Only the server knows what it says.
  return updates.containsKey('analytics_class')
      ? (
          analyticsClass: expense.analyticsClass ?? 'unknown',
          source: 'bank',
          counting: null,
        )
      : null;
}

String _normalized(Object? category) =>
    category?.toString().trim().toLowerCase() ?? '';

/// [analyticsClass] fitted to the way the money went, like the server's
/// expense_class_for_direction_v1: a purchase that comes back is a refund.
String analyticsClassForDirection(
  String analyticsClass, {
  required bool isIncome,
}) => switch ((analyticsClass, isIncome)) {
  ('consumer_spend' || 'bank_fee', true) => 'refund_or_reversal',
  ('transfer_out', true) => 'transfer_in',
  ('income' || 'refund_or_reversal', false) => 'consumer_spend',
  ('transfer_in', false) => 'transfer_out',
  ('loan_disbursement', false) => 'debt_payment',
  _ => analyticsClass,
};

String _analyticsClassForCategory(
  String category, {
  required bool isIncome,
  required bool isRefund,
}) => switch (category) {
  'transfers' => isIncome ? 'transfer_in' : 'transfer_out',
  'debt payments' => 'debt_payment',
  'bank fees' ||
  'fees & charges' => isIncome ? 'refund_or_reversal' : 'bank_fee',
  // A refund stays one in another category.
  'refunds' when isIncome => 'refund_or_reversal',
  _ when isIncome && isRefund => 'refund_or_reversal',
  _ => isIncome ? 'income' : 'consumer_spend',
};

/// The server's expense_counting_v1. Only an answer can say 'unknown' here: it
/// leaves the payment out of every total.
_Counting _countingOf(String analyticsClass, {required bool isFinal}) => (
  spendingMultiplier: !isFinal
      ? 0
      : switch (analyticsClass) {
          'consumer_spend' || 'bank_fee' => 1,
          'refund_or_reversal' => -1,
          _ => 0,
        },
  countsTowardIncome: isFinal && analyticsClass == 'income',
);
