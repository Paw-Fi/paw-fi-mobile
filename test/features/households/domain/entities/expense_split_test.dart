import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';

void main() {
  group('SplitType - Enum', () {
    test('toJson returns correct string values', () {
      expect(SplitType.equal.toJson(), 'equal');
      expect(SplitType.percentage.toJson(), 'percentage');
      expect(SplitType.amount.toJson(), 'amount');
      expect(SplitType.shares.toJson(), 'shares');
    });

    test('fromJson parses correct enum values', () {
      expect(SplitType.fromJson('equal'), SplitType.equal);
      expect(SplitType.fromJson('percentage'), SplitType.percentage);
      expect(SplitType.fromJson('amount'), SplitType.amount);
      expect(SplitType.fromJson('shares'), SplitType.shares);
    });

    test('fromJson throws on invalid value', () {
      expect(
        () => SplitType.fromJson('invalid'),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('ExpenseSplitGroup - Model Creation', () {
    test('creates split group with required fields', () {
      final now = DateTime(2024, 1, 1);
      final group = ExpenseSplitGroup(
        id: 'split_1',
        householdId: 'hh_1',
        expenseId: 'exp_1',
        payerUserId: 'user_1',
        splitType: SplitType.equal,
        currency: 'USD',
        totalAmountCents: 10000,
        createdAt: now,
        updatedAt: now,
      );

      expect(group.id, 'split_1');
      expect(group.householdId, 'hh_1');
      expect(group.expenseId, 'exp_1');
      expect(group.payerUserId, 'user_1');
      expect(group.splitType, SplitType.equal);
      expect(group.currency, 'USD');
      expect(group.totalAmountCents, 10000);
      expect(group.description, null);
      expect(group.splitLines, null);
    });

    test('creates split group with optional fields', () {
      final now = DateTime(2024, 1, 1);
      final lines = [
        ExpenseSplitLine(
          id: 'line_1',
          splitGroupId: 'split_1',
          userId: 'user_1',
          amountCents: 5000,
          isSettled: false,
          createdAt: now,
          updatedAt: now,
        ),
      ];

      final group = ExpenseSplitGroup(
        id: 'split_1',
        householdId: 'hh_1',
        expenseId: 'exp_1',
        payerUserId: 'user_1',
        splitType: SplitType.amount,
        currency: 'USD',
        totalAmountCents: 10000,
        description: 'Dinner split',
        createdAt: now,
        updatedAt: now,
        payerEmail: 'payer@example.com',
        splitLines: lines,
      );

      expect(group.description, 'Dinner split');
      expect(group.payerEmail, 'payer@example.com');
      expect(group.splitLines, lines);
    });
  });

  group('ExpenseSplitGroup - JSON Serialization', () {
    test('fromJson parses split group correctly', () {
      final json = {
        'id': 'split_1',
        'household_id': 'hh_1',
        'expense_id': 'exp_1',
        'payer_user_id': 'user_1',
        'split_type': 'percentage',
        'currency': 'USD',
        'total_amount_cents': 10000,
        'description': 'Dinner',
        'created_at': '2024-01-01T00:00:00.000Z',
        'updated_at': '2024-01-01T00:00:00.000Z',
        'payer_email': 'payer@example.com',
      };

      final group = ExpenseSplitGroup.fromJson(json);

      expect(group.id, 'split_1');
      expect(group.expenseId, 'exp_1');
      expect(group.splitType, SplitType.percentage);
      expect(group.totalAmountCents, 10000);
      expect(group.description, 'Dinner');
    });

    test('fromJson parses nested split lines from expense_split_lines', () {
      final json = {
        'id': 'split_1',
        'household_id': 'hh_1',
        'expense_id': 'exp_1',
        'payer_user_id': 'user_1',
        'split_type': 'equal',
        'currency': 'USD',
        'total_amount_cents': 10000,
        'created_at': '2024-01-01T00:00:00.000Z',
        'updated_at': '2024-01-01T00:00:00.000Z',
        'expense_split_lines': [
          {
            'id': 'line_1',
            'split_group_id': 'split_1',
            'user_id': 'user_1',
            'amount_cents': 5000,
            'is_settled': false,
            'created_at': '2024-01-01T00:00:00.000Z',
            'updated_at': '2024-01-01T00:00:00.000Z',
          },
        ],
      };

      final group = ExpenseSplitGroup.fromJson(json);

      expect(group.splitLines, isNotNull);
      expect(group.splitLines!.length, 1);
      expect(group.splitLines![0].id, 'line_1');
    });

    test('fromJson parses nested split lines from split_lines', () {
      final json = {
        'id': 'split_1',
        'household_id': 'hh_1',
        'expense_id': 'exp_1',
        'payer_user_id': 'user_1',
        'split_type': 'equal',
        'currency': 'USD',
        'total_amount_cents': 10000,
        'created_at': '2024-01-01T00:00:00.000Z',
        'updated_at': '2024-01-01T00:00:00.000Z',
        'split_lines': [
          {
            'id': 'line_1',
            'split_group_id': 'split_1',
            'user_id': 'user_1',
            'amount_cents': 5000,
            'is_settled': true,
            'created_at': '2024-01-01T00:00:00.000Z',
            'updated_at': '2024-01-01T00:00:00.000Z',
          },
        ],
      };

      final group = ExpenseSplitGroup.fromJson(json);

      expect(group.splitLines, isNotNull);
      expect(group.splitLines!.length, 1);
      expect(group.splitLines![0].isSettled, true);
    });

    test('toJson serializes split group correctly', () {
      final now = DateTime(2024, 1, 1);
      final lines = [
        ExpenseSplitLine(
          id: 'line_1',
          splitGroupId: 'split_1',
          userId: 'user_1',
          amountCents: 5000,
          isSettled: false,
          createdAt: now,
          updatedAt: now,
        ),
      ];

      final group = ExpenseSplitGroup(
        id: 'split_1',
        householdId: 'hh_1',
        expenseId: 'exp_1',
        payerUserId: 'user_1',
        splitType: SplitType.shares,
        currency: 'USD',
        totalAmountCents: 10000,
        description: 'Dinner',
        createdAt: now,
        updatedAt: now,
        splitLines: lines,
      );

      final json = group.toJson();

      expect(json['id'], 'split_1');
      expect(json['expense_id'], 'exp_1');
      expect(json['split_type'], 'shares');
      expect(json['total_amount_cents'], 10000);
      expect(json['split_lines'], isA<List>());
      expect((json['split_lines'] as List).length, 1);
    });
  });

  group('ExpenseSplitLine - Model Creation', () {
    test('creates split line with amount', () {
      final now = DateTime(2024, 1, 1);
      final line = ExpenseSplitLine(
        id: 'line_1',
        splitGroupId: 'split_1',
        userId: 'user_1',
        amountCents: 5000,
        isSettled: false,
        createdAt: now,
        updatedAt: now,
      );

      expect(line.id, 'line_1');
      expect(line.splitGroupId, 'split_1');
      expect(line.userId, 'user_1');
      expect(line.amountCents, 5000);
      expect(line.percentage, null);
      expect(line.shares, null);
      expect(line.isSettled, false);
      expect(line.settledAt, null);
    });

    test('creates split line with percentage', () {
      final now = DateTime(2024, 1, 1);
      final line = ExpenseSplitLine(
        id: 'line_1',
        splitGroupId: 'split_1',
        userId: 'user_1',
        percentage: 50.0,
        isSettled: true,
        settledAt: now,
        createdAt: now,
        updatedAt: now,
      );

      expect(line.percentage, 50.0);
      expect(line.isSettled, true);
      expect(line.settledAt, now);
    });

    test('creates split line with shares', () {
      final now = DateTime(2024, 1, 1);
      final line = ExpenseSplitLine(
        id: 'line_1',
        splitGroupId: 'split_1',
        userId: 'user_1',
        shares: 2,
        isSettled: false,
        createdAt: now,
        updatedAt: now,
        userEmail: 'user@example.com',
        userName: 'John Doe',
      );

      expect(line.shares, 2);
      expect(line.userEmail, 'user@example.com');
      expect(line.userName, 'John Doe');
    });
  });

  group('ExpenseSplitLine - JSON Serialization', () {
    test('fromJson parses split line with amount', () {
      final json = {
        'id': 'line_1',
        'split_group_id': 'split_1',
        'user_id': 'user_1',
        'amount_cents': 5000,
        'is_settled': false,
        'created_at': '2024-01-01T00:00:00.000Z',
        'updated_at': '2024-01-01T00:00:00.000Z',
        'user_email': 'user@example.com',
        'user_name': 'John Doe',
      };

      final line = ExpenseSplitLine.fromJson(json);

      expect(line.id, 'line_1');
      expect(line.amountCents, 5000);
      expect(line.isSettled, false);
      expect(line.userEmail, 'user@example.com');
      expect(line.userName, 'John Doe');
    });

    test('fromJson parses split line with percentage', () {
      final json = {
        'id': 'line_1',
        'split_group_id': 'split_1',
        'user_id': 'user_1',
        'percentage': 33.33,
        'is_settled': true,
        'settled_at': '2024-01-02T00:00:00.000Z',
        'created_at': '2024-01-01T00:00:00.000Z',
        'updated_at': '2024-01-01T00:00:00.000Z',
        'settled_by_user_id': 'user_2',
      };

      final line = ExpenseSplitLine.fromJson(json);

      expect(line.percentage, closeTo(33.33, 0.01));
      expect(line.isSettled, true);
      expect(line.settledAt, DateTime.utc(2024, 1, 2));
      expect(line.settledByUserId, 'user_2');
    });

    test('fromJson handles integer percentage', () {
      final json = {
        'id': 'line_1',
        'split_group_id': 'split_1',
        'user_id': 'user_1',
        'percentage': 50,
        'is_settled': false,
        'created_at': '2024-01-01T00:00:00.000Z',
        'updated_at': '2024-01-01T00:00:00.000Z',
      };

      final line = ExpenseSplitLine.fromJson(json);

      expect(line.percentage, 50.0);
    });

    test('toJson serializes split line correctly', () {
      final now = DateTime(2024, 1, 1);
      final settledAt = DateTime(2024, 1, 2);

      final line = ExpenseSplitLine(
        id: 'line_1',
        splitGroupId: 'split_1',
        userId: 'user_1',
        amountCents: 5000,
        percentage: 50.0,
        shares: 2,
        isSettled: true,
        settledAt: settledAt,
        createdAt: now,
        updatedAt: now,
        userEmail: 'user@example.com',
        userName: 'John Doe',
        settledByUserId: 'user_2',
      );

      final json = line.toJson();

      expect(json['id'], 'line_1');
      expect(json['amount_cents'], 5000);
      expect(json['percentage'], 50.0);
      expect(json['shares'], 2);
      expect(json['is_settled'], true);
      expect(json['settled_at'], '2024-01-02T00:00:00.000');
      expect(json['user_email'], 'user@example.com');
      expect(json['settled_by_user_id'], 'user_2');
    });
  });
}
