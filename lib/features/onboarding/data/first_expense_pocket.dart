import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/features/home/presentation/constants/category_names.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';

/// What is left, in cents, in the one Pocket that tracks [expense], or null
/// when that cannot be said for certain.
int? pocketRemainingCents(PocketsState state, ParsedExpense expense) {
  if (state.isLoading || state.error != null || expense.isIncome) return null;
  final currency = expense.currency.trim().toUpperCase();
  final category = _categoryKey(expense.category);
  final matches = [
    for (final pocket in state.saved)
      if (pocket.currency.trim().toUpperCase() == currency &&
          (state.savedEnvelopeCategories[pocket.id] ?? const [])
              .map(_categoryKey)
              .contains(category))
        pocket,
  ];
  if (matches.length != 1) return null;
  final pocket = matches.single;
  // Until the new expense is counted, "left" would be too high.
  final spentCents = (pocket.spent * 100).round();
  if (spentCents < (expense.amount * 100).round()) return null;
  return pocket.remainingCents;
}

String _categoryKey(String category) =>
    resolveBuiltinCategoryKeyAcrossLocales(category) ??
    category.trim().toLowerCase();

/// Reads the current cycle again and looks up the Pocket of a saved expense.
final firstExpensePocketRemainingProvider =
    Provider<Future<int?> Function(ParsedExpense expense)>(
      (ref) => (expense) async {
        final startDay = ref.read(financialMonthStartDayProvider);
        final cycle = financialCycleStartForDate(
          ref.read(pocketWallClockProvider)(),
          startDay: startDay,
        );
        if (financialCycleStartForDate(expense.date, startDay: startDay) !=
            cycle) {
          return null;
        }
        final currency = expense.currency.trim().toUpperCase();
        final params = PocketsScopeParams(
          scope: PocketsScopeType.personal,
          periodMonth: cycle,
          currency: currency,
          selectedCurrencies: [currency],
          financialMonthStartDay: startDay,
        );
        await ref
            .read(pocketsProvider(params).notifier)
            .load(bypassCache: true, force: true);
        return pocketRemainingCents(ref.read(pocketsProvider(params)), expense);
      },
    );
