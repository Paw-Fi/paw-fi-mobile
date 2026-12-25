import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/households/domain/entities/shared_budget.dart';

void main() {
  group('BudgetPeriod - Enum', () {
    test('toJson converts enum to string correctly', () {
      expect(BudgetPeriod.daily.toJson(), 'daily');
      expect(BudgetPeriod.weekly.toJson(), 'weekly');
      expect(BudgetPeriod.monthly.toJson(), 'monthly');
      expect(BudgetPeriod.yearly.toJson(), 'yearly');
    });

    test('fromJson parses string to enum correctly', () {
      expect(BudgetPeriod.fromJson('daily'), BudgetPeriod.daily);
      expect(BudgetPeriod.fromJson('weekly'), BudgetPeriod.weekly);
      expect(BudgetPeriod.fromJson('monthly'), BudgetPeriod.monthly);
      expect(BudgetPeriod.fromJson('yearly'), BudgetPeriod.yearly);
    });

    test('fromJson throws on invalid value', () {
      expect(() => BudgetPeriod.fromJson('invalid'), throwsArgumentError);
      expect(() => BudgetPeriod.fromJson(''), throwsArgumentError);
      expect(() => BudgetPeriod.fromJson('DAILY'), throwsArgumentError);
    });
  });

  group('BudgetType - Enum', () {
    test('toJson converts enum to string correctly', () {
      expect(BudgetType.household.toJson(), 'household');
      expect(BudgetType.personal.toJson(), 'personal');
    });

    test('fromJson parses string to enum correctly', () {
      expect(BudgetType.fromJson('household'), BudgetType.household);
      expect(BudgetType.fromJson('personal'), BudgetType.personal);
    });

    test('fromJson throws on invalid value', () {
      expect(() => BudgetType.fromJson('invalid'), throwsArgumentError);
      expect(() => BudgetType.fromJson(''), throwsArgumentError);
      expect(() => BudgetType.fromJson('HOUSEHOLD'), throwsArgumentError);
    });
  });

  group('SharedBudget - Model Creation', () {
    test('creates budget with all required fields', () {
      final now = DateTime(2024, 1, 1);
      final budget = SharedBudget(
        id: 'budget_1',
        householdId: 'hh_1',
        name: 'Monthly Budget',
        period: BudgetPeriod.monthly,
        currency: 'USD',
        amountCents: 100000,
        warnThreshold: 0.8,
        alertThreshold: 0.9,
        isActive: true,
        budgetType: BudgetType.household,
        countSplitPortionOnly: false,
        createdAt: now,
        updatedAt: now,
      );

      expect(budget.id, 'budget_1');
      expect(budget.householdId, 'hh_1');
      expect(budget.name, 'Monthly Budget');
      expect(budget.period, BudgetPeriod.monthly);
      expect(budget.currency, 'USD');
      expect(budget.amountCents, 100000);
      expect(budget.warnThreshold, 0.8);
      expect(budget.alertThreshold, 0.9);
      expect(budget.isActive, true);
      expect(budget.budgetType, BudgetType.household);
      expect(budget.countSplitPortionOnly, false);
    });

    test('creates budget with all optional fields', () {
      final now = DateTime(2024, 1, 1);
      final periodStart = DateTime(2024, 1, 1);
      final periodEnd = DateTime(2024, 1, 31);

      final budget = SharedBudget(
        id: 'budget_1',
        householdId: 'hh_1',
        name: 'Personal Budget',
        period: BudgetPeriod.monthly,
        currency: 'USD',
        amountCents: 50000,
        warnThreshold: 0.75,
        alertThreshold: 0.95,
        periodStart: periodStart,
        periodEnd: periodEnd,
        isActive: true,
        budgetType: BudgetType.personal,
        userId: 'user_1',
        countSplitPortionOnly: true,
        createdAt: now,
        updatedAt: now,
      );

      expect(budget.periodStart, periodStart);
      expect(budget.periodEnd, periodEnd);
      expect(budget.budgetType, BudgetType.personal);
      expect(budget.userId, 'user_1');
      expect(budget.countSplitPortionOnly, true);
    });
  });

  group('SharedBudget - JSON Serialization', () {
    test('fromJson parses budget correctly', () {
      final json = {
        'id': 'budget_1',
        'household_id': 'hh_1',
        'name': 'Monthly Budget',
        'period': 'monthly',
        'currency': 'USD',
        'amount_cents': 100000,
        'warn_threshold': 0.8,
        'alert_threshold': 0.9,
        'period_start': '2024-01-01T00:00:00.000Z',
        'period_end': '2024-01-31T23:59:59.000Z',
        'is_active': true,
        'budget_type': 'household',
        'user_id': 'user_1',
        'count_split_portion_only': true,
        'created_at': '2024-01-01T00:00:00.000Z',
        'updated_at': '2024-01-01T00:00:00.000Z',
      };

      final budget = SharedBudget.fromJson(json);

      expect(budget.id, 'budget_1');
      expect(budget.householdId, 'hh_1');
      expect(budget.name, 'Monthly Budget');
      expect(budget.period, BudgetPeriod.monthly);
      expect(budget.currency, 'USD');
      expect(budget.amountCents, 100000);
      expect(budget.warnThreshold, 0.8);
      expect(budget.alertThreshold, 0.9);
      expect(budget.periodStart, DateTime.utc(2024, 1, 1));
      expect(budget.periodEnd, DateTime.utc(2024, 1, 31, 23, 59, 59));
      expect(budget.isActive, true);
      expect(budget.budgetType, BudgetType.household);
      expect(budget.userId, 'user_1');
      expect(budget.countSplitPortionOnly, true);
      expect(budget.createdAt, DateTime.utc(2024, 1, 1));
      expect(budget.updatedAt, DateTime.utc(2024, 1, 1));
    });

    test('fromJson handles default values', () {
      final json = {
        'id': 'budget_1',
        'household_id': 'hh_1',
        'name': 'Budget',
        'period': 'monthly',
        'currency': 'USD',
        'amount_cents': 100000,
        'warn_threshold': 0.8,
        'alert_threshold': 0.9,
        'is_active': true,
        'created_at': '2024-01-01T00:00:00.000Z',
        'updated_at': '2024-01-01T00:00:00.000Z',
      };

      final budget = SharedBudget.fromJson(json);

      expect(budget.budgetType, BudgetType.household);
      expect(budget.countSplitPortionOnly, false);
    });

    test('fromJson handles null optional fields', () {
      final json = {
        'id': 'budget_1',
        'household_id': 'hh_1',
        'name': 'Budget',
        'period': 'weekly',
        'currency': 'USD',
        'amount_cents': 50000,
        'warn_threshold': 0.7,
        'alert_threshold': 0.85,
        'period_start': null,
        'period_end': null,
        'is_active': true,
        'budget_type': 'personal',
        'user_id': null,
        'count_split_portion_only': false,
        'created_at': '2024-01-01T00:00:00.000Z',
        'updated_at': '2024-01-01T00:00:00.000Z',
      };

      final budget = SharedBudget.fromJson(json);

      expect(budget.periodStart, null);
      expect(budget.periodEnd, null);
      expect(budget.userId, null);
    });

    test('toJson serializes budget correctly', () {
      final now = DateTime(2024, 1, 1);
      final periodStart = DateTime(2024, 1, 1);
      final periodEnd = DateTime(2024, 1, 31);

      final budget = SharedBudget(
        id: 'budget_1',
        householdId: 'hh_1',
        name: 'Monthly Budget',
        period: BudgetPeriod.monthly,
        currency: 'USD',
        amountCents: 100000,
        warnThreshold: 0.8,
        alertThreshold: 0.9,
        periodStart: periodStart,
        periodEnd: periodEnd,
        isActive: true,
        budgetType: BudgetType.household,
        userId: 'user_1',
        countSplitPortionOnly: true,
        createdAt: now,
        updatedAt: now,
      );

      final json = budget.toJson();

      expect(json['id'], 'budget_1');
      expect(json['household_id'], 'hh_1');
      expect(json['name'], 'Monthly Budget');
      expect(json['period'], 'monthly');
      expect(json['currency'], 'USD');
      expect(json['amount_cents'], 100000);
      expect(json['warn_threshold'], 0.8);
      expect(json['alert_threshold'], 0.9);
      expect(json['period_start'], '2024-01-01T00:00:00.000');
      expect(json['period_end'], '2024-01-31T00:00:00.000');
      expect(json['is_active'], true);
      expect(json['budget_type'], 'household');
      expect(json['user_id'], 'user_1');
      expect(json['count_split_portion_only'], true);
      expect(json['created_at'], '2024-01-01T00:00:00.000');
      expect(json['updated_at'], '2024-01-01T00:00:00.000');
    });
  });

  group('SharedBudget - CopyWith', () {
    test('copyWith creates new instance with updated fields', () {
      final now = DateTime(2024, 1, 1);
      final original = SharedBudget(
        id: 'budget_1',
        householdId: 'hh_1',
        name: 'Monthly Budget',
        period: BudgetPeriod.monthly,
        currency: 'USD',
        amountCents: 100000,
        warnThreshold: 0.8,
        alertThreshold: 0.9,
        isActive: true,
        budgetType: BudgetType.household,
        countSplitPortionOnly: false,
        createdAt: now,
        updatedAt: now,
      );

      final updated = original.copyWith(
        amountCents: 150000,
        warnThreshold: 0.75,
        isActive: false,
      );

      expect(updated.id, 'budget_1');
      expect(updated.amountCents, 150000);
      expect(updated.warnThreshold, 0.75);
      expect(updated.isActive, false);
      expect(updated.name, 'Monthly Budget');
      expect(updated.currency, 'USD');
    });
  });

  group('SharedBudget - Equality', () {
    test('two budgets with same values are equal', () {
      final now = DateTime(2024, 1, 1);
      final budget1 = SharedBudget(
        id: 'budget_1',
        householdId: 'hh_1',
        name: 'Budget',
        period: BudgetPeriod.monthly,
        currency: 'USD',
        amountCents: 100000,
        warnThreshold: 0.8,
        alertThreshold: 0.9,
        isActive: true,
        budgetType: BudgetType.household,
        countSplitPortionOnly: false,
        createdAt: now,
        updatedAt: now,
      );

      final budget2 = SharedBudget(
        id: 'budget_1',
        householdId: 'hh_1',
        name: 'Budget',
        period: BudgetPeriod.monthly,
        currency: 'USD',
        amountCents: 100000,
        warnThreshold: 0.8,
        alertThreshold: 0.9,
        isActive: true,
        budgetType: BudgetType.household,
        countSplitPortionOnly: false,
        createdAt: now,
        updatedAt: now,
      );

      expect(budget1, equals(budget2));
      expect(budget1.hashCode, equals(budget2.hashCode));
    });

    test('two budgets with different values are not equal', () {
      final now = DateTime(2024, 1, 1);
      final budget1 = SharedBudget(
        id: 'budget_1',
        householdId: 'hh_1',
        name: 'Budget',
        period: BudgetPeriod.monthly,
        currency: 'USD',
        amountCents: 100000,
        warnThreshold: 0.8,
        alertThreshold: 0.9,
        isActive: true,
        budgetType: BudgetType.household,
        countSplitPortionOnly: false,
        createdAt: now,
        updatedAt: now,
      );

      final budget2 = SharedBudget(
        id: 'budget_2',
        householdId: 'hh_1',
        name: 'Budget',
        period: BudgetPeriod.monthly,
        currency: 'USD',
        amountCents: 100000,
        warnThreshold: 0.8,
        alertThreshold: 0.9,
        isActive: true,
        budgetType: BudgetType.household,
        countSplitPortionOnly: false,
        createdAt: now,
        updatedAt: now,
      );

      expect(budget1, isNot(equals(budget2)));
    });
  });

  group('SharedBudget - Edge Cases', () {
    test('handles all budget periods', () {
      final now = DateTime(2024, 1, 1);

      final daily = SharedBudget(
        id: 'b1',
        householdId: 'hh_1',
        name: 'Daily',
        period: BudgetPeriod.daily,
        currency: 'USD',
        amountCents: 10000,
        warnThreshold: 0.8,
        alertThreshold: 0.9,
        isActive: true,
        budgetType: BudgetType.household,
        countSplitPortionOnly: false,
        createdAt: now,
        updatedAt: now,
      );

      final weekly = daily.copyWith(period: BudgetPeriod.weekly);
      final monthly = daily.copyWith(period: BudgetPeriod.monthly);
      final yearly = daily.copyWith(period: BudgetPeriod.yearly);

      expect(daily.period, BudgetPeriod.daily);
      expect(weekly.period, BudgetPeriod.weekly);
      expect(monthly.period, BudgetPeriod.monthly);
      expect(yearly.period, BudgetPeriod.yearly);
    });

    test('handles threshold edge values', () {
      final now = DateTime(2024, 1, 1);

      final budget = SharedBudget(
        id: 'budget_1',
        householdId: 'hh_1',
        name: 'Budget',
        period: BudgetPeriod.monthly,
        currency: 'USD',
        amountCents: 100000,
        warnThreshold: 0.0,
        alertThreshold: 1.0,
        isActive: true,
        budgetType: BudgetType.household,
        countSplitPortionOnly: false,
        createdAt: now,
        updatedAt: now,
      );

      expect(budget.warnThreshold, 0.0);
      expect(budget.alertThreshold, 1.0);
    });

    test('handles inactive budget', () {
      final now = DateTime(2024, 1, 1);

      final budget = SharedBudget(
        id: 'budget_1',
        householdId: 'hh_1',
        name: 'Inactive Budget',
        period: BudgetPeriod.monthly,
        currency: 'USD',
        amountCents: 100000,
        warnThreshold: 0.8,
        alertThreshold: 0.9,
        isActive: false,
        budgetType: BudgetType.household,
        countSplitPortionOnly: false,
        createdAt: now,
        updatedAt: now,
      );

      expect(budget.isActive, false);
    });

    test('handles personal budget with userId', () {
      final now = DateTime(2024, 1, 1);

      final budget = SharedBudget(
        id: 'budget_1',
        householdId: 'hh_1',
        name: 'Personal Budget',
        period: BudgetPeriod.monthly,
        currency: 'USD',
        amountCents: 50000,
        warnThreshold: 0.8,
        alertThreshold: 0.9,
        isActive: true,
        budgetType: BudgetType.personal,
        userId: 'user_1',
        countSplitPortionOnly: false,
        createdAt: now,
        updatedAt: now,
      );

      expect(budget.budgetType, BudgetType.personal);
      expect(budget.userId, 'user_1');
    });

    test('handles split portion only flag', () {
      final now = DateTime(2024, 1, 1);

      final budget = SharedBudget(
        id: 'budget_1',
        householdId: 'hh_1',
        name: 'Split Budget',
        period: BudgetPeriod.monthly,
        currency: 'USD',
        amountCents: 100000,
        warnThreshold: 0.8,
        alertThreshold: 0.9,
        isActive: true,
        budgetType: BudgetType.household,
        countSplitPortionOnly: true,
        createdAt: now,
        updatedAt: now,
      );

      expect(budget.countSplitPortionOnly, true);
    });
  });
}
