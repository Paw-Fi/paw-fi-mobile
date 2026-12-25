import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';

void main() {
  test('a correction can lift the merchant blocker', () {
    for (final isIncome in [true, false]) {
      final parsed = ParsedExpense(
        isIncome: isIncome,
        amount: 12.34,
        category: 'other',
        currency: 'JPY',
        currencySymbol: '¥',
        date: DateTime(2026, 10, 3),
        merchant: '原文の相手',
        merchantAutoResolutionBlocked: true,
      );
      expect(parsed.copyWith(amount: 20).merchantAutoResolutionBlocked, isTrue);
      final corrected = parsed.copyWith(
          merchant: '手動訂正', merchantAutoResolutionBlocked: false);
      expect(corrected.merchantAutoResolutionBlocked, isFalse);
      expect(corrected.isIncome, isIncome);
      expect(parsed.merchantAutoResolutionBlocked, isTrue);
    }
  });

  group('ParsedExpense - Model Creation', () {
    test('creates expense with all required fields', () {
      final date = DateTime(2024, 1, 1);
      final expense = ParsedExpense(
        amount: 50.0,
        category: 'Food',
        currency: 'USD',
        currencySymbol: '\$',
        date: date,
      );

      expect(expense.isIncome, false);
      expect(expense.amount, 50.0);
      expect(expense.category, 'Food');
      expect(expense.currency, 'USD');
      expect(expense.currencySymbol, '\$');
      expect(expense.date, date);
      expect(expense.description, null);
      expect(expense.localImagePath, null);
      expect(expense.payerUserId, null);
      expect(expense.payerHint, null);
    });

    test('creates income with all optional fields', () {
      final date = DateTime(2024, 1, 1);
      final expense = ParsedExpense(
        isIncome: true,
        amount: 1000.0,
        category: 'Salary',
        currency: 'EUR',
        currencySymbol: '€',
        date: date,
        description: 'Monthly salary',
        localImagePath: '/path/to/image.jpg',
      );

      expect(expense.isIncome, true);
      expect(expense.amount, 1000.0);
      expect(expense.category, 'Salary');
      expect(expense.currency, 'EUR');
      expect(expense.currencySymbol, '€');
      expect(expense.date, date);
      expect(expense.description, 'Monthly salary');
      expect(expense.localImagePath, '/path/to/image.jpg');
      expect(expense.payerUserId, null);
      expect(expense.payerHint, null);
    });
  });

  group('ParsedExpense - Time', () {
    ParsedExpense at(String? transactionTime) => ParsedExpense(
          amount: 30,
          category: 'Food',
          currency: 'USD',
          currencySymbol: '\$',
          date: DateTime(2026, 9, 2),
          transactionTime: transactionTime,
        );

    test('keeps the time an entry names, also in a copy', () {
      final expense = at('18:45:27');

      expect(expense.transactionTime, '18:45:27');
      expect(
        expense.explicitTransactionLocalDateTime,
        DateTime(2026, 9, 2, 18, 45, 27),
      );
      expect(expense.copyWith().transactionTime, '18:45:27');
    });

    test('rejects an invalid time without inferring one', () {
      for (final invalid in [null, '', '24:15:00', '18:60:00', '18:45']) {
        expect(at(invalid).transactionTime, isNull, reason: '$invalid');
        expect(at(invalid).explicitTransactionLocalDateTime, isNull);
      }
    });
  });

  group('ParsedExpense - CopyWith', () {
    test('copyWith creates new instance with updated fields', () {
      final date = DateTime(2024, 1, 1);
      final original = ParsedExpense(
        amount: 50.0,
        category: 'Food',
        currency: 'USD',
        currencySymbol: '\$',
        date: date,
      );

      final updated = original.copyWith(
        amount: 75.0,
        description: 'Dinner',
        payerUserId: 'user_bob',
        payerHint: 'Bob',
      );

      expect(updated.amount, 75.0);
      expect(updated.description, 'Dinner');
      expect(updated.category, 'Food');
      expect(updated.currency, 'USD');
      expect(updated.date, date);
      expect(updated.payerUserId, 'user_bob');
      expect(updated.payerHint, 'Bob');
    });

    test('copyWith without parameters returns identical values', () {
      final date = DateTime(2024, 1, 1);
      final original = ParsedExpense(
        isIncome: true,
        amount: 1000.0,
        category: 'Salary',
        currency: 'USD',
        currencySymbol: '\$',
        date: date,
        description: 'Monthly salary',
      );

      final copy = original.copyWith();

      expect(copy.isIncome, original.isIncome);
      expect(copy.amount, original.amount);
      expect(copy.category, original.category);
      expect(copy.description, original.description);
    });
  });

  group('ParsedExpense - Computed Properties', () {
    test('amountCents converts amount to cents correctly', () {
      final expense = ParsedExpense(
        amount: 50.0,
        category: 'Food',
        currency: 'USD',
        currencySymbol: '\$',
        date: DateTime(2024, 1, 1),
      );

      expect(expense.amountCents, 5000);
    });

    test('amountCents rounds fractional cents correctly', () {
      final expense = ParsedExpense(
        amount: 50.555,
        category: 'Food',
        currency: 'USD',
        currencySymbol: '\$',
        date: DateTime(2024, 1, 1),
      );

      expect(expense.amountCents, 5056);
    });

    test('amountCents handles zero amount', () {
      final expense = ParsedExpense(
        amount: 0.0,
        category: 'Food',
        currency: 'USD',
        currencySymbol: '\$',
        date: DateTime(2024, 1, 1),
      );

      expect(expense.amountCents, 0);
    });

  });

  group('ParsedExpense - Edge Cases', () {
    test('handles very large amount', () {
      final expense = ParsedExpense(
        amount: 999999.99,
        category: 'Investment',
        currency: 'USD',
        currencySymbol: '\$',
        date: DateTime(2024, 1, 1),
      );

      expect(expense.amount, 999999.99);
      expect(expense.amountCents, 99999999);
    });

    test('handles very small amount', () {
      final expense = ParsedExpense(
        amount: 0.01,
        category: 'Food',
        currency: 'USD',
        currencySymbol: '\$',
        date: DateTime(2024, 1, 1),
      );

      expect(expense.amount, 0.01);
      expect(expense.amountCents, 1);
    });

    test('handles negative amount', () {
      final expense = ParsedExpense(
        amount: -50.0,
        category: 'Refund',
        currency: 'USD',
        currencySymbol: '\$',
        date: DateTime(2024, 1, 1),
      );

      expect(expense.amount, -50.0);
      expect(expense.amountCents, -5000);
    });

    test('handles empty description', () {
      final expense = ParsedExpense(
        amount: 50.0,
        category: 'Food',
        currency: 'USD',
        currencySymbol: '\$',
        date: DateTime(2024, 1, 1),
        description: '',
      );

      expect(expense.description, '');
    });

    test('handles long description', () {
      final longDesc = 'A' * 500;
      final expense = ParsedExpense(
        amount: 50.0,
        category: 'Food',
        currency: 'USD',
        currencySymbol: '\$',
        date: DateTime(2024, 1, 1),
        description: longDesc,
      );

      expect(expense.description, longDesc);
    });

    test('handles various date formats', () {
      final dates = [
        DateTime(2024, 1, 1),
        DateTime(2024, 12, 31),
        DateTime(2000, 1, 1),
        DateTime(2099, 12, 31),
      ];

      for (final date in dates) {
        final expense = ParsedExpense(
          amount: 50.0,
          category: 'Food',
          currency: 'USD',
          currencySymbol: '\$',
          date: date,
        );

        expect(expense.date, date);
      }
    });

    test('handles income vs expense flag', () {
      final expense = ParsedExpense(
        isIncome: false,
        amount: 50.0,
        category: 'Food',
        currency: 'USD',
        currencySymbol: '\$',
        date: DateTime(2024, 1, 1),
      );

      final income = expense.copyWith(isIncome: true);

      expect(expense.isIncome, false);
      expect(income.isIncome, true);
    });
  });
}
