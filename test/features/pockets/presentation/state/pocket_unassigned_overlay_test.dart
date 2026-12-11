import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';

void main() {
  Map<String, dynamic> row(String id, int cents, {double? displayCents}) => {
    'id': id,
    'amount_cents': cents,
    'currency': 'USD',
    'category': 'groceries',
    if (displayCents != null) pocketUnassignedDisplayCentsKey: displayCents,
  };

  PocketsState stateWith(
    List<PocketAssignment> assignments, {
    Map<String, List<Map<String, dynamic>>>? expenses,
    List<UncategorizedCategory>? totals,
  }) => PocketsState.initial().copyWith(
    assignments: assignments,
    unallocatedSpend: 60,
    uncategorized:
        totals ??
        const [
          UncategorizedCategory(category: 'groceries', amount: 40),
          UncategorizedCategory(category: 'taxi', amount: 20),
        ],
    uncategorizedExpenses:
        expenses ??
        {
          'groceries': [row('e1', 2500), row('e2', 1500)],
          'taxi': [row('t1', 2000)],
        },
  );

  PocketAssignment decision(
    String expenseId,
    PocketAssignmentState state, {
    bool isPending = true,
  }) => PocketAssignment(
    expenseId: expenseId,
    pocketId: 'food',
    state: state,
    isPending: isPending,
  );

  test('an included expense leaves the list, its total and the header', () {
    final updated = withoutIncludedUnassignedExpenses(
      stateWith([decision('e1', PocketAssignmentState.include)]),
    );
    expect(
      updated.uncategorizedExpenses['groceries']!.map((row) => row['id']),
      ['e2'],
    );
    final groceries = updated.uncategorized.singleWhere(
      (total) => total.category == 'groceries',
    );
    expect(groceries.amount, closeTo(15, 1e-9));
    expect(updated.unallocatedSpend, closeTo(35, 1e-9));
    expect(updated.uncategorizedExpenses['taxi']!.single['id'], 't1');
  });

  test('a category with nothing left disappears', () {
    final updated = withoutIncludedUnassignedExpenses(
      stateWith([decision('t1', PocketAssignmentState.include)]),
    );
    expect(updated.uncategorizedExpenses.containsKey('taxi'), isFalse);
    expect(updated.uncategorized.map((total) => total.category), ['groceries']);
    expect(updated.unallocatedSpend, closeTo(40, 1e-9));
  });

  test('confirmed includes not yet in the server list are removed too', () {
    final updated = withoutIncludedUnassignedExpenses(
      stateWith([
        decision('e2', PocketAssignmentState.include, isPending: false),
      ]),
    );
    expect(
      updated.uncategorizedExpenses['groceries']!.map((row) => row['id']),
      ['e1'],
    );
  });

  test('exclusions and a later reset leave the list unchanged', () {
    final original = stateWith([
      decision('e1', PocketAssignmentState.include, isPending: false),
      decision('e1', PocketAssignmentState.automatic),
      decision('e2', PocketAssignmentState.exclude),
    ]);
    final updated = withoutIncludedUnassignedExpenses(original);
    expect(updated, same(original));
  });

  test('multi-currency views subtract the converted display amount', () {
    final updated = withoutIncludedUnassignedExpenses(
      stateWith(
        [decision('eur', PocketAssignmentState.include)],
        totals: const [
          UncategorizedCategory(category: 'groceries', amount: 36.345),
        ],
        expenses: {
          'groceries': [
            row('eur', 2500, displayCents: 2134.5),
            row('usd', 1500, displayCents: 1500),
          ],
        },
      ),
    );
    expect(updated.uncategorized.single.amount, closeTo(15, 1e-9));
    expect(updated.unallocatedSpend, closeTo(60 - 21.345, 1e-9));
  });

  test('nothing changes without decisions', () {
    final original = stateWith(const []);
    expect(withoutIncludedUnassignedExpenses(original), same(original));
  });
}
