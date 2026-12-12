import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/pockets/domain/pocket_detail_membership.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';

/// Pocket membership changes started from a Pocket's detail page. Each one
/// is a single explicit decision for one transaction and this Pocket; the
/// transaction itself (including its category) is never modified.
class PocketMembershipActions {
  const PocketMembershipActions({
    required this.notifier,
    required this.pocketId,
    required this.categories,
    required this.assignments,
  });

  final PocketsNotifier notifier;

  /// Stable Pocket identity (`rollover_group_id`).
  final String pocketId;
  final Iterable<String> categories;
  final PocketAssignmentIndex assignments;

  bool categoryMatches(ExpenseEntry expense) {
    final key = normalizePocketCategory(
      expense.category,
      nullKey: 'uncategorized',
    );
    if (key.isEmpty) return false;
    return categories.any((category) => category.trim().toLowerCase() == key);
  }

  Future<bool> remove(ExpenseEntry expense, PocketMembership membership) =>
      notifier.setTransactionPocketMembership(
        expense: expense,
        statesByPocketId: {pocketId: removalStateFor(membership)},
      );

  Future<bool> addBack(PocketRemovedRow row) =>
      notifier.setTransactionPocketMembership(
        expense: row.expense,
        statesByPocketId: {
          pocketId: additionStateFor(
            categoryMatches: row.categoryMatches,
            current: PocketAssignmentState.exclude,
            isExplicitOnly: assignments.isExplicitOnly(row.expense.id),
          ),
        },
      );

  Future<int> add(Iterable<ExpenseEntry> expenses) async {
    var added = 0;
    for (final expense in expenses) {
      final accepted = await notifier.setTransactionPocketMembership(
        expense: expense,
        statesByPocketId: {
          pocketId: additionStateFor(
            categoryMatches: categoryMatches(expense),
            current: assignments.stateFor(expense.id, pocketId),
            isExplicitOnly: assignments.isExplicitOnly(expense.id),
          ),
        },
      );
      if (accepted) added++;
    }
    return added;
  }
}
