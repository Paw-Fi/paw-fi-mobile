import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';

void main() {
  test('an answer without a symbol shows the currency of the entry', () {
    String shown(String currency) => ParsedExpense.fromJson({
          'amount': 45.5,
          'category': 'food',
          'currency': currency,
          'date': '2026-12-01',
        }).formattedAmount;

    expect(shown('EUR'), '€45.50');
    expect(shown('ISK'), 'ISK45.50');
    expect(shown('USD'), '\$45.50');
  });

  group('merchant auto-resolution blocker', () {
    for (final type in ['expense', 'income']) {
      for (final marker in [true, false, null, 'true', 1]) {
        test('$type preserves only a boolean true blocker ($marker)', () {
          final parsed = ParsedExpense.fromJson({
            'type': type,
            'amount': 12.34,
            'category': 'other',
            'currency': 'JPY',
            'date': '2026-10-03',
            'transactionTime': '18:30:27',
            'merchant': '原文の相手',
            'description': '送金の記録',
            if (marker != null) 'merchant_auto_resolution_blocked': marker,
          });
          expect(parsed.merchantAutoResolutionBlocked, marker == true);
          final json = parsed.toJson();
          expect(json.containsKey('merchant_auto_resolution_blocked'),
              marker == true);
          final restored = ParsedExpense.fromJson(json);
          expect(restored.merchantAutoResolutionBlocked, marker == true);
          expect(restored.merchant, '原文の相手');
          expect(restored.description, '送金の記録');
          expect(restored.amount, 12.34);
          expect(restored.currency, 'JPY');
          expect(restored.date, DateTime(2026, 10, 3));
          expect(restored.transactionTime, '18:30:27');
          expect(restored.isIncome, type == 'income');
          expect(parsed.copyWith(amount: 20).merchantAutoResolutionBlocked,
              marker == true);
          final corrected = parsed.copyWith(
              merchant: '手動訂正', merchantAutoResolutionBlocked: false);
          expect(corrected.merchantAutoResolutionBlocked, isFalse);
          expect(
              corrected
                  .toJson()
                  .containsKey('merchant_auto_resolution_blocked'),
              isFalse);
          expect(parsed.merchantAutoResolutionBlocked, marker == true);
        });
      }
    }
  });
  test('preserves analyzed merchant identity and candidates through JSON', () {
    final expense = ParsedExpense.fromJson({
      'type': 'expense',
      'amount': 4.5,
      'category': 'dining',
      'currency': 'EUR',
      'currencySymbol': '€',
      'date': '2026-09-15',
      'merchant': 'Starbucks',
      'merchant_id': 'merchant-1',
      'merchant_domain': 'starbucks.com',
      'merchant_candidates': [
        {'name': 'Starbucks', 'domain': 'starbucks.com'}
      ],
    });

    expect(expense.merchant, 'Starbucks');
    expect(expense.merchantId, 'merchant-1');
    expect(expense.merchantDomain, 'starbucks.com');
    expect(expense.merchantCandidates.single.domain, 'starbucks.com');
    expect(expense.toJson()['merchant_id'], 'merchant-1');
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

  group('ParsedExpense - JSON Serialization', () {
    test('preserves explicit transaction time through JSON and copyWith', () {
      final expense = ParsedExpense.fromJson({
        'type': 'expense',
        'amount': 30,
        'category': 'Food',
        'currency': 'USD',
        'date': '2026-09-02',
        'transactionTime': '18:45:27',
      });

      expect(expense.transactionTime, '18:45:27');
      expect(
        expense.explicitTransactionLocalDateTime,
        DateTime(2026, 9, 2, 18, 45, 27),
      );
      expect(expense.toJson()['transactionTime'], '18:45:27');
      expect(expense.copyWith().transactionTime, '18:45:27');
    });

    test('rejects invalid transaction time without inferring one', () {
      final expense = ParsedExpense.fromJson({
        'type': 'expense',
        'amount': 30,
        'category': 'Food',
        'currency': 'USD',
        'date': '2026-09-02',
        'transactionTime': '24:15:00',
      });

      expect(expense.transactionTime, isNull);
      expect(expense.explicitTransactionLocalDateTime, isNull);
      expect(expense.toJson().containsKey('transactionTime'), isFalse);
    });

    test('fromJson parses expense correctly with type field', () {
      final json = {
        'type': 'expense',
        'amount': 50.0,
        'category': 'Food',
        'currency': 'USD',
        'currencySymbol': '\$',
        'date': '2024-01-01',
        'description': 'Lunch',
        'localImagePath': '/path/to/image.jpg',
        'payerUserId': 'user_bob',
        'payerHint': 'Bob',
      };

      final expense = ParsedExpense.fromJson(json);

      expect(expense.isIncome, false);
      expect(expense.amount, 50.0);
      // normalizeCategory converts 'Food' to 'food & drinks'
      expect(expense.category, 'food & drinks');
      expect(expense.currency, 'USD');
      expect(expense.currencySymbol, '\$');
      expect(expense.date, DateTime(2024, 1, 1));
      expect(expense.description, 'Lunch');
      expect(expense.localImagePath, '/path/to/image.jpg');
      expect(expense.payerUserId, 'user_bob');
      expect(expense.payerHint, 'Bob');
    });

    test('fromJson parses income correctly with type field', () {
      final json = {
        'type': 'income',
        'amount': 1000.0,
        'category': 'Salary',
        'currency': 'USD',
        'currencySymbol': '\$',
        'date': '2024-01-01',
      };

      final expense = ParsedExpense.fromJson(json);

      expect(expense.isIncome, true);
    });

    test('fromJson parses income with uppercase TYPE', () {
      final json = {
        'type': 'INCOME',
        'amount': 1000.0,
        'category': 'Salary',
        'currency': 'USD',
        'date': '2024-01-01',
      };

      final expense = ParsedExpense.fromJson(json);

      expect(expense.isIncome, true);
    });

    test('fromJson parses income with isIncome field', () {
      final json = {
        'isIncome': true,
        'amount': 1000.0,
        'category': 'Salary',
        'currency': 'USD',
        'currencySymbol': '\$',
        'date': '2024-01-01',
      };

      final expense = ParsedExpense.fromJson(json);

      expect(expense.isIncome, true);
    });

    test('fromJson handles default currencySymbol', () {
      final json = {
        'amount': 50.0,
        'category': 'Food',
        'currency': 'USD',
        'date': '2024-01-01',
      };

      final expense = ParsedExpense.fromJson(json);

      expect(expense.currencySymbol, '\$');
    });

    test('fromJson handles null optional fields', () {
      final json = {
        'amount': 50.0,
        'category': 'Food',
        'currency': 'USD',
        'currencySymbol': '\$',
        'date': '2024-01-01',
        'description': null,
        'localImagePath': null,
        'payerUserId': null,
        'payerHint': null,
      };

      final expense = ParsedExpense.fromJson(json);

      expect(expense.description, null);
      expect(expense.localImagePath, null);
      expect(expense.payerUserId, null);
      expect(expense.payerHint, null);
    });

    test('fromJson supports legacy payer keys', () {
      final json = {
        'amount': 50.0,
        'category': 'Food',
        'currency': 'USD',
        'currencySymbol': '\$',
        'date': '2024-01-01',
        'payer_user_id': 'user_alice',
        'payerName': 'Alice',
      };

      final expense = ParsedExpense.fromJson(json);

      expect(expense.payerUserId, 'user_alice');
      expect(expense.payerHint, 'Alice');
    });

    test('fromJson parses amount as int', () {
      final json = {
        'amount': 50,
        'category': 'Food',
        'currency': 'USD',
        'currencySymbol': '\$',
        'date': '2024-01-01',
      };

      final expense = ParsedExpense.fromJson(json);

      expect(expense.amount, 50.0);
    });

    test('toJson serializes expense correctly', () {
      final date = DateTime(2024, 1, 15);
      final expense = ParsedExpense(
        isIncome: false,
        amount: 50.0,
        category: 'Food',
        currency: 'USD',
        currencySymbol: '\$',
        date: date,
        description: 'Lunch',
        localImagePath: '/path/to/image.jpg',
        payerUserId: 'user_bob',
        payerHint: 'Bob',
      );

      final json = expense.toJson();

      expect(json['isIncome'], false);
      expect(json['amount'], 50.0);
      expect(json['category'], 'Food');
      expect(json['currency'], 'USD');
      expect(json['currencySymbol'], '\$');
      expect(json['date'], '2024-01-15');
      expect(json['description'], 'Lunch');
      expect(json['localImagePath'], '/path/to/image.jpg');
      expect(json['payerUserId'], 'user_bob');
      expect(json['payerHint'], 'Bob');
    });

    test('toJson formats date correctly without time', () {
      final date = DateTime(2024, 12, 31, 23, 59, 59);
      final expense = ParsedExpense(
        amount: 50.0,
        category: 'Food',
        currency: 'USD',
        currencySymbol: '\$',
        date: date,
      );

      final json = expense.toJson();

      expect(json['date'], '2024-12-31');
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

    test('formattedAmount formats with currency symbol', () {
      final expense = ParsedExpense(
        amount: 50.0,
        category: 'Food',
        currency: 'USD',
        currencySymbol: '\$',
        date: DateTime(2024, 1, 1),
      );

      expect(expense.formattedAmount, '\$50');
    });

    test('formattedAmount formats with euro symbol', () {
      final expense = ParsedExpense(
        amount: 123.45,
        category: 'Food',
        currency: 'EUR',
        currencySymbol: '€',
        date: DateTime(2024, 1, 1),
      );

      expect(expense.formattedAmount, '€123.45');
    });

    test('formattedAmount omits unnecessary decimal places', () {
      final expense = ParsedExpense(
        amount: 100.0,
        category: 'Food',
        currency: 'USD',
        currencySymbol: '\$',
        date: DateTime(2024, 1, 1),
      );

      expect(expense.formattedAmount, '\$100');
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
      expect(expense.formattedAmount, '\$-50');
    });

    test('handles different currency symbols', () {
      final symbols = ['\$', '€', '£', '¥', '₹', 'R\$', 'kr'];

      for (final symbol in symbols) {
        final expense = ParsedExpense(
          amount: 100.0,
          category: 'Food',
          currency: 'XXX',
          currencySymbol: symbol,
          date: DateTime(2024, 1, 1),
        );

        expect(expense.currencySymbol, symbol);
        expect(expense.formattedAmount, '${symbol}100');
      }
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
