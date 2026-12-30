import 'package:moneko/features/home/presentation/models/expense_entry.dart';

/// What a payment of a bank can be, as the user would say it.
enum BankPaymentKind {
  spending,
  income,
  refund,
  transfer,
  debt,
  loan,
  bankFee,
  cash,

  /// None of these. It is left out of every total.
  other;

  /// What a payment can be that went this way, the usual first.
  static List<BankPaymentKind> optionsFor({required bool isIncome}) => isIncome
      ? const [income, transfer, refund, loan, cash, other]
      : const [spending, transfer, debt, bankFee, cash, other];

  /// What a stored payment is. One that nobody can explain counts by the way
  /// the money went, unless it is left out of the totals: by the user, or since
  /// its bank is gone.
  static BankPaymentKind of(ExpenseEntry payment) {
    final isLeftOut =
        isAnswered(payment) ||
        payment.analyticsIsFinal &&
            payment.analyticsSpendingMultiplier == 0 &&
            payment.analyticsCountsTowardIncome == false;
    return forClass(payment.analyticsClass) ??
        (isLeftOut
            ? other
            : payment.type?.toLowerCase() == 'income'
            ? income
            : spending);
  }

  /// Null for a class that says nothing.
  static BankPaymentKind? forClass(String? analyticsClass) =>
      switch (analyticsClass) {
        'consumer_spend' => spending,
        'income' => income,
        'refund_or_reversal' => refund,
        'transfer_in' || 'transfer_out' => transfer,
        'debt_payment' => debt,
        'loan_disbursement' => loan,
        'bank_fee' => bankFee,
        'cash_movement' => cash,
        _ => null,
      };

  /// Whether the user has said what [payment] is, for it or for its payee.
  static bool isAnswered(ExpenseEntry payment) => const {
    'user_override',
    'payee_answer',
  }.contains(payment.classificationSource);

  String analyticsClass({required bool isIncome}) => switch (this) {
    spending => 'consumer_spend',
    income => 'income',
    refund => 'refund_or_reversal',
    transfer => isIncome ? 'transfer_in' : 'transfer_out',
    debt => 'debt_payment',
    loan => 'loan_disbursement',
    bankFee => 'bank_fee',
    cash => 'cash_movement',
    other => 'unknown',
  };
}
