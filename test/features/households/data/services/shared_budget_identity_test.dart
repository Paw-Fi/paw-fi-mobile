import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/households/data/services/shared_budget_identity.dart';

void main() {
  group('sharedBudgetIdentityFilters', () {
    test('scopes household identity to Space and household budget type', () {
      expect(
        sharedBudgetIdentityFilters(
          householdId: 'space-1',
          budgetType: null,
          userId: null,
        ),
        {
          'household_id': 'space-1',
          'budget_type': 'household',
        },
      );
    });

    test('scopes personal identity to Space, user, and personal type', () {
      expect(
        sharedBudgetIdentityFilters(
          householdId: 'space-1',
          budgetType: 'personal',
          userId: 'user-1',
        ),
        {
          'household_id': 'space-1',
          'budget_type': 'personal',
          'user_id': 'user-1',
        },
      );
    });

    test('requires an owner for personal identity', () {
      expect(
        () => sharedBudgetIdentityFilters(
          householdId: 'space-1',
          budgetType: 'personal',
          userId: null,
        ),
        throwsArgumentError,
      );
    });
  });
}
