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
}
