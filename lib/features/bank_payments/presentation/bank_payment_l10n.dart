import 'package:moneko/features/bank_payments/domain/bank_payment_kind.dart';
import 'package:moneko/l10n/app_localizations.dart';

extension BankPaymentL10n on AppLocalizations {
  String bankPaymentKindLabel(BankPaymentKind kind, {required bool isIncome}) =>
      switch (kind) {
        BankPaymentKind.spending => spending,
        BankPaymentKind.income => income,
        BankPaymentKind.refund => incomeRefund,
        BankPaymentKind.transfer => transfer,
        BankPaymentKind.debt => bankPaymentDebt,
        BankPaymentKind.loan => bankPaymentLoan,
        BankPaymentKind.bankFee => plaidBankFee,
        BankPaymentKind.cash =>
          isIncome ? bankPaymentCashIn : bankPaymentCashOut,
        BankPaymentKind.other => bankPaymentOther,
      };

  /// What it does to the user's numbers.
  String bankPaymentEffect(BankPaymentKind kind) => switch (kind) {
    BankPaymentKind.spending ||
    BankPaymentKind.bankFee => bankPaymentCountsAsSpending,
    BankPaymentKind.income => bankPaymentCountsAsIncome,
    BankPaymentKind.refund => bankPaymentLowersSpending,
    _ => bankPaymentDoesNotCount,
  };
}
