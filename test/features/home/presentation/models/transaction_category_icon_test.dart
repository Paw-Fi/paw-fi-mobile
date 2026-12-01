import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

void main() {
  test('transaction icon round trips and survives an unrelated edit', () {
    final expense = ExpenseEntry.fromJson({
      'id': 'shared-expense',
      'household_id': 'space',
      'category': 'fuel for car',
      'category_icon_key': 'gas',
    });
    expect(expense.categoryIconKey, 'gas');
    expect(expense.copyWith(amountCents: 500).toJson()['category_icon_key'],
        'gas');
    expect(expense.copyWith(category: 'groceries').categoryIconKey, isNull);
    expect(
        expense
            .copyWith(category: 'fuel for moto', categoryIconKey: 'gas')
            .categoryIconKey,
        'gas');
  });
}
