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
  // person made (classifyUserCategoryOverride in update-expense).
  for (final (category, bankClass) in [
    ('transfers', 'transfer_out'),
    ('debt payments', 'debt_payment'),
    ('bank fees', 'bank_fee'),
    ('fees & charges', 'bank_fee'),
  ]) {
    test('changed to $category, an entry counts as the server will', () {
      final bankRow = applyTransactionUpdate(
        expense.copyWith(bankAccountId: 'bank-account'),
        {'category': category},
      );
      expect(bankRow.analyticsClass, bankClass);
      expect(bankRow.spendingEffect, 0);

      final manual = applyTransactionUpdate(expense, {'category': category});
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
}
