import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/models/transaction_update_projection.dart';

void main() {
  final expense = ExpenseEntry(
    id: 'expense',
    userId: 'owner',
    date: DateTime(2026, 12, 9),
    amountCents: 1200,
    currency: 'USD',
    createdAt: DateTime.utc(2026, 12, 9, 9),
    walletId: 'travel',
    accountName: 'Travel',
    accountIcon: 'plane',
    accountColor: '#111111',
  );

  for (final next in <String?>[null, 'everyday']) {
    test('a wallet changed to $next leaves no trace of the old one', () {
      final updated = applyTransactionUpdate(expense, {'account_id': next});

      expect(updated.walletId, next);
      expect(updated.accountName, isNull);
      expect(updated.accountIcon, isNull);
      expect(updated.accountColor, isNull);
    });
  }

  test('an edit that keeps the wallet keeps its name', () {
    for (final updates in [
      {'account_id': 'travel', 'category': 'food'},
      {'category': 'food'},
    ]) {
      final updated = applyTransactionUpdate(expense, updates);

      expect(updated.walletId, 'travel');
      expect(updated.accountName, 'Travel');
    }
  });

  // The server reads these four as what a bank row is, never on an entry a
  // person made (expense_class_from_category_v1). A fee is spending.
  for (final (category, bankClass, effect) in [
    ('transfers', 'transfer_out', 0),
    ('debt payments', 'debt_payment', 0),
    ('bank fees', 'bank_fee', 12),
    ('fees & charges', 'bank_fee', 12),
  ]) {
    test('changed to $category, an entry counts as the server will', () {
      final bankRow = applyTransactionUpdate(
        expense.copyWith(bankAccountId: 'bank-account'),
        {'category': category},
      );
      expect(bankRow.analyticsClass, bankClass);
      expect(bankRow.spendingEffect, effect);

      // As the server stores every entry of a person.
      final manual = applyTransactionUpdate(
        expense.copyWith(analyticsClass: 'consumer_spend'),
        {'category': category},
      );
      expect(manual.analyticsClass, 'consumer_spend');
      expect(manual.spendingEffect, 12);
    });
  }

  test('a refund keeps lowering spending in another category', () {
    final refund = ExpenseEntry(
      id: 'refund',
      userId: 'owner',
      date: DateTime(2026, 12, 9),
      amountCents: 4000,
      currency: 'EUR',
      createdAt: DateTime.utc(2026, 12, 9, 9),
      type: 'income',
      bankAccountId: 'bank-account',
      category: 'shopping',
      analyticsClass: 'refund_or_reversal',
      analyticsSpendingMultiplier: -1,
      analyticsCountsTowardIncome: false,
    );

    final updated = applyTransactionUpdate(refund, {'category': 'clothing'});

    expect(updated.analyticsClass, 'refund_or_reversal');
    expect(updated.spendingEffect, -40);
    expect(updated.countsTowardIncome, isFalse);

    // The categories that say what a bank row is still do.
    final transfer = applyTransactionUpdate(refund, {'category': 'transfers'});
    expect(transfer.analyticsClass, 'transfer_in');
    expect(transfer.spendingEffect, 0);
    expect(transfer.countsTowardIncome, isFalse);
  });

  group('a payment of the bank', () {
    ExpenseEntry payment({
      required bool isIncome,
      String analyticsClass = 'consumer_spend',
      String category = 'shopping',
      bool isFinal = true,
      bool isRecurring = false,
    }) => ExpenseEntry(
      id: 'payment',
      userId: 'owner',
      date: DateTime(2026, 12, 9),
      amountCents: 1200,
      currency: 'EUR',
      createdAt: DateTime.utc(2026, 12, 9, 9),
      type: isIncome ? 'income' : 'expense',
      bankAccountId: 'bank-account',
      category: category,
      analyticsClass: analyticsClass,
      classificationSource: 'plaid_pfc_v2',
      analyticsIsFinal: isFinal,
      analyticsSpendingMultiplier: isFinal ? 1 : 0,
      analyticsCountsTowardIncome: false,
      isRecurring: isRecurring,
    );

    // Read from the server for each answer: set_expense_analytics_
    // classification_v1 keeps what the user means and fits it to the way the
    // money went.
    for (final (isIncome, answer, stored, spending, income) in [
      (false, 'consumer_spend', 'consumer_spend', 12, false),
      (false, 'income', 'consumer_spend', 12, false),
      (false, 'transfer_out', 'transfer_out', 0, false),
      (false, 'transfer_in', 'transfer_out', 0, false),
      (false, 'debt_payment', 'debt_payment', 0, false),
      (false, 'loan_disbursement', 'debt_payment', 0, false),
      (false, 'refund_or_reversal', 'consumer_spend', 12, false),
      (false, 'bank_fee', 'bank_fee', 12, false),
      (false, 'cash_movement', 'cash_movement', 0, false),
      (false, 'unknown', 'unknown', 0, false),
      (true, 'consumer_spend', 'refund_or_reversal', -12, false),
      (true, 'income', 'income', 0, true),
      (true, 'transfer_out', 'transfer_in', 0, false),
      (true, 'transfer_in', 'transfer_in', 0, false),
      (true, 'debt_payment', 'debt_payment', 0, false),
      (true, 'loan_disbursement', 'loan_disbursement', 0, false),
      (true, 'refund_or_reversal', 'refund_or_reversal', -12, false),
      (true, 'bank_fee', 'refund_or_reversal', -12, false),
      (true, 'cash_movement', 'cash_movement', 0, false),
      (true, 'unknown', 'unknown', 0, false),
    ]) {
      test('${isIncome ? 'in' : 'out'}, answered $answer, is $stored', () {
        final updated = applyTransactionUpdate(payment(isIncome: isIncome), {
          'analytics_class': answer,
        });
        expect(updated.analyticsClass, stored);
        expect(updated.classificationSource, 'user_override');
        expect(updated.spendingEffect, spending);
        expect(updated.countsTowardIncome, income);
      });
    }

    for (final (isIncome, before, category, stored, spending, income) in [
      (false, 'consumer_spend', 'transfers', 'transfer_out', 0, false),
      (false, 'consumer_spend', 'refunds', 'consumer_spend', 12, false),
      (false, 'transfer_out', 'groceries', 'consumer_spend', 12, false),
      (false, 'transfer_out', 'savings', 'consumer_spend', 12, false),
      (false, 'transfer_out', 'investments', 'consumer_spend', 12, false),
      (
        true,
        'refund_or_reversal',
        'groceries',
        'refund_or_reversal',
        -12,
        false,
      ),
      (
        true,
        'refund_or_reversal',
        'bank fees',
        'refund_or_reversal',
        -12,
        false,
      ),
      (true, 'refund_or_reversal', 'debt payments', 'debt_payment', 0, false),
      (true, 'income', 'transfers', 'transfer_in', 0, false),
      (true, 'income', 'bank fees', 'refund_or_reversal', -12, false),
      (true, 'income', 'refunds', 'refund_or_reversal', -12, false),
      (true, 'income', 'groceries', 'income', 0, true),
      (true, 'transfer_in', ' Salary ', 'income', 0, true),
    ]) {
      test('$before filed under $category is $stored', () {
        final updated = applyTransactionUpdate(
          payment(isIncome: isIncome, analyticsClass: before),
          {'category': category},
        );
        expect(updated.analyticsClass, stored);
        expect(updated.classificationSource, 'user_category');
        expect(updated.spendingEffect, spending);
        expect(updated.countsTowardIncome, income);
      });
    }

    test('sent with the category it has says nothing new', () {
      for (final category in ['Shopping', 'uncategorized', '', null]) {
        final updated = applyTransactionUpdate(
          payment(isIncome: false, analyticsClass: 'transfer_out'),
          {'category': category, 'raw_text': 'Rent'},
        );
        expect(updated.analyticsClass, 'transfer_out');
        expect(updated.classificationSource, 'plaid_pfc_v2');
      }
    });

    test('an answer goes before the category of the same edit', () {
      final updated = applyTransactionUpdate(payment(isIncome: false), {
        'category': 'groceries',
        'analytics_class': 'transfer_out',
      });
      expect(updated.category, 'groceries');
      expect(updated.analyticsClass, 'transfer_out');
      expect(updated.spendingEffect, 0);
    });

    test('left to the bank again, it counts as before until it replies', () {
      final answered = applyTransactionUpdate(payment(isIncome: false), {
        'analytics_class': 'unknown',
      });
      final updated = applyTransactionUpdate(answered, {
        'analytics_class': null,
      });
      expect(updated.classificationSource, 'bank');
      expect(updated.spendingEffect, answered.spendingEffect);
    });

    test('counts nothing while it is pending, or a series', () {
      for (final waiting in [
        payment(isIncome: false, isFinal: false),
        payment(isIncome: false, isRecurring: true),
      ]) {
        final updated = applyTransactionUpdate(waiting, {
          'analytics_class': 'bank_fee',
        });
        expect(updated.analyticsClass, 'bank_fee');
        expect(updated.spendingEffect, 0);
      }
    });
  });
}
