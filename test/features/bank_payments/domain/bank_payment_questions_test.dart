import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_kind.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_questions.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

import '../bank_payment_fixtures.dart';

ExpenseEntry _payment({
  String type = 'expense',
  String? analyticsClass,
  String? source,
  bool isFinal = true,
  bool counts = true,
}) => ExpenseEntry.fromJson({
  'id': 'payment',
  'user_id': 'owner',
  'date': '2026-12-20',
  'amount_cents': 1200,
  'currency': 'EUR',
  'type': type,
  'created_at': '2026-12-20T09:00:00Z',
  'bank_account_id': 'account_1',
  'analytics_class': analyticsClass,
  'classification_source': source,
  'analytics_is_final': isFinal,
  'analytics_spending_multiplier': counts && type == 'expense' ? 1 : 0,
  'analytics_counts_toward_income': counts && type == 'income',
});

void main() {
  group('a question', () {
    test('has every field of the reply', () {
      final question = BankPaymentQuestion.fromJson(
        questionJson(
          'rent',
          householdId: 'space_1',
          totals: const {'JPY': 120000, 'EUR': 50},
        ),
      );
      expect(question.key, 'rent');
      expect(question.expenseIds, ['rent', 'rent-1']);
      expect(question.householdId, 'space_1');
      expect(question.payee, 'PayPal');
      expect(question.details, 'PAYPAL *RENT 4711');
      expect(question.isIncome, isFalse);
      expect(question.analyticsClass, 'unknown');
      expect(question.paymentCount, 2);
      expect(question.totals, [
        (currency: 'JPY', amountCents: 120000),
        (currency: 'EUR', amountCents: 50),
      ]);
      expect(question.firstDate, DateTime(2026, 11, 27));
      expect(question.lastDate, DateTime(2026, 12, 27));
    });

    for (final (merchant, text, payee, details) in [
      // The text says no more than the name.
      ('REWE', 'rewe', 'REWE', null),
      ('东京电力', '东京电力', '东京电力', null),
      ('PayPal', 'PayPal', 'PayPal', null),
      ('PayPal', 'PAYPAL *سارا', 'PayPal', 'PAYPAL *سارا'),
      (null, 'ÜBERWEISUNG MÜLLER', 'ÜBERWEISUNG MÜLLER', null),
      ('  ', '\t振込 タナカ ', '振込 タナカ', null),
      ('Sam', null, 'Sam', null),
      (null, null, null, null),
      ('', ' ', null, null),
    ]) {
      test('named "$merchant" with the text "$text"', () {
        final question = BankPaymentQuestion.fromJson(
          questionJson('q', merchant: merchant, rawText: text),
        );
        expect(question.payee, payee);
        expect(question.details, details);
      });
    }
  });

  test('a pair has both sides', () {
    final pair = BankPaymentPair.fromJson(
      pairJson('dinner', 'kiro', entryName: null, entryWalletId: null),
    );
    expect(pair.key, 'dinner,kiro');
    expect(pair.expenseIds, ['dinner', 'kiro']);
    expect(pair.householdId, isNull);
    expect(
      (pair.amountCents, pair.currency, pair.isIncome),
      (4500, 'CAD', false),
    );
    expect(pair.entry, (
      expenseId: 'dinner',
      name: null,
      category: 'dining',
      date: DateTime(2026, 12, 19),
      walletId: null,
    ));
    expect(pair.payment, (
      expenseId: 'kiro',
      name: 'SQ *KIRO 88',
      category: 'dining out',
      date: DateTime(2026, 12, 20),
      walletId: 'wallet_bank',
    ));
  });

  group('what a payment is', () {
    test('has one class for each way the money can go', () {
      for (final isIncome in [true, false]) {
        final classes = [
          for (final kind in BankPaymentKind.optionsFor(isIncome: isIncome))
            kind.analyticsClass(isIncome: isIncome),
        ];
        expect(classes.toSet(), hasLength(classes.length));
        expect(classes.last, 'unknown');
        for (final kind in BankPaymentKind.optionsFor(isIncome: isIncome)) {
          final read = BankPaymentKind.forClass(
            kind.analyticsClass(isIncome: isIncome),
          );
          expect(read, kind == BankPaymentKind.other ? null : kind);
        }
      }
    });

    for (final (name, payment, kind) in [
      (
        'as it is stored',
        _payment(analyticsClass: 'transfer_out', source: 'plaid_pfc_v2'),
        BankPaymentKind.transfer,
      ),
      (
        'spending when nobody can explain money that left',
        _payment(analyticsClass: 'unknown', source: 'plaid_pfc_v2'),
        BankPaymentKind.spending,
      ),
      (
        'income when nobody can explain money that came',
        _payment(type: 'income', analyticsClass: 'unknown'),
        BankPaymentKind.income,
      ),
      (
        'spending while the bank has not booked it yet',
        _payment(analyticsClass: 'unknown', isFinal: false, counts: false),
        BankPaymentKind.spending,
      ),
      (
        'nothing when its bank is gone and it was never counted',
        _payment(analyticsClass: 'unknown', counts: false),
        BankPaymentKind.other,
      ),
      (
        'nothing when the user has left it out',
        _payment(analyticsClass: 'unknown', source: 'user_override'),
        BankPaymentKind.other,
      ),
      (
        'nothing when the user has left its payee out',
        _payment(analyticsClass: 'unknown', source: 'payee_answer'),
        BankPaymentKind.other,
      ),
    ]) {
      test(name, () => expect(BankPaymentKind.of(payment), kind));
    }
  });
}
