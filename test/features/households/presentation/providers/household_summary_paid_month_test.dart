import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';
import 'package:moneko/features/households/domain/entities/household_summary.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_derived_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';

class _Recurring extends RecurringTransactionsNotifier {
  _Recurring(super.ref, super.householdId) {
    state = RecurringTransactionsState(
      data: const AsyncData([]),
      hasLoadedOnce: true,
    );
  }
}

class _Repository extends Fake implements HouseholdRepository {}

/// A Space with [rows], which the feed reads by paid date.
ProviderContainer _space(
  List<ExpenseEntry> rows, {
  List<ExpenseSplitGroup> splits = const [],
}) {
  final container = ProviderContainer(
    overrides: [
      currentUserIdProvider.overrideWithValue('user-1'),
      // Home counts until today, and these entries are in January.
      homeTodayProvider.overrideWithValue(DateTime(2027, 1, 31)),
      currencyRateTableProvider.overrideWith(
        (ref) async =>
            const CurrencyRateTable(baseCurrency: 'EUR', rates: {'EUR': 1}),
      ),
      dashboardCalendarTransactionsProvider.overrideWith(
        (ref, query) async => [
          for (final row in rows)
            if (!query.startDate!.isAfter(row.date) &&
                !query.endDate!.isBefore(row.date))
              row,
        ],
      ),
      dashboardLocalOverlayTransactionsProvider.overrideWith(
        (ref, query) => const <ExpenseEntry>[],
      ),
      householdDashboardSplitsProvider.overrideWith(
        (ref, query) => AsyncData(splits),
      ),
      // A made-up Space ID has no members to load.
      householdMembersProvider.overrideWith(
        (ref, id) => HouseholdMembersNotifier(_Repository(), id),
      ),
      recurringTransactionsProvider.overrideWith(
        (ref, id) => _Recurring(ref, id),
      ),
      recurringOccurrenceProjectionResolutionProvider.overrideWith(
        (ref, query) => const RecurringOccurrenceProjectionResolution(),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<HouseholdSummary> _summary(
  ProviderContainer container,
  String from,
  String to,
) async {
  final provider = householdDerivedSummaryWithoutBudgetsProvider(
    HouseholdSummaryParams(
      householdId: 'space-1',
      currency: 'EUR',
      startDate: from,
      endDate: to,
    ),
  );
  final subscription = container.listen(provider, (_, __) {});
  for (var i = 0; i < 20 && !subscription.read().hasValue; i++) {
    await container.pump();
    await Future<void>.delayed(Duration.zero);
  }
  return subscription.read().requireValue!;
}

void main() {
  test('a refund takes its parts off what the members spent', () async {
    ExpenseEntry entry(String id, int cents, {bool isRefund = false}) =>
        ExpenseEntry.fromJson({
          'id': id,
          'household_id': 'space-1',
          'user_id': 'user-1',
          'date': '2027-01-10',
          'created_at': '2027-01-10T09:00:00Z',
          'amount_cents': cents,
          'currency': 'EUR',
          // The bank sends a refund as a credit that lowers spending.
          'type': isRefund ? 'income' : 'expense',
          'category': 'shopping',
          'split_group_id': '$id-split',
          'analytics_class': isRefund ? 'refund_or_reversal' : 'consumer_spend',
          'analytics_is_final': true,
          'analytics_spending_multiplier': isRefund ? -1 : 1,
          'analytics_counts_toward_income': false,
        });
    ExpenseSplitGroup split(String id, Map<String, int> parts, bool isIncome) =>
        ExpenseSplitGroup(
          id: '$id-split',
          householdId: 'space-1',
          expenseId: id,
          payerUserId: 'user-1',
          splitType: SplitType.amount,
          currency: 'EUR',
          totalAmountCents: parts.values.fold(0, (sum, part) => sum + part),
          createdAt: DateTime(2027, 1, 10),
          updatedAt: DateTime(2027, 1, 10),
          isIncome: isIncome,
          splitLines: [
            for (final MapEntry(key: member, value: cents) in parts.entries)
              ExpenseSplitLine(
                id: '$id-$member',
                splitGroupId: '$id-split',
                userId: member,
                amountCents: cents,
                isSettled: false,
                createdAt: DateTime(2027, 1, 10),
                updatedAt: DateTime(2027, 1, 10),
              ),
          ],
        );

    final summary = await _summary(
      _space(
        [entry('shoes', 10001), entry('shoes-back', 3001, isRefund: true)],
        splits: [
          split('shoes', {'user-1': 5001, 'user-2': 5000}, false),
          split('shoes-back', {'user-1': 1500, 'user-2': 1501}, true),
        ],
      ),
      '2027-01-01',
      '2027-01-31',
    );

    final spent = {
      for (final member in summary.memberContributions)
        member.userId: member.totalSpentCents,
    };
    expect(summary.totals.totalExpensesCents, 7000);
    expect(spent, {'user-1': 3501, 'user-2': 3499});
    // A refund makes nobody owe more.
    expect(summary.balances, {'user-1': 5000, 'user-2': -5000});
  });

  test('a Space counts a recurring payment in the month it was paid', () async {
    // As the server sends it: due 28 December, paid 2 January.
    final rent = ExpenseEntry.fromJson({
      'id': 'rent-december',
      'household_id': 'space-1',
      'user_id': 'user-1',
      'date': '2027-01-02',
      'created_at': '2027-01-02T09:00:00Z',
      'amount_cents': 90000,
      'currency': 'EUR',
      'type': 'expense',
      'category': 'housing',
      'parent_recurring_id': 'rent',
      'scheduled_occurrence_date': '2026-12-28',
      'analytics_class': 'consumer_spend',
      'analytics_is_final': true,
      'analytics_spending_multiplier': 1,
      'analytics_counts_toward_income': false,
    });
    final container = _space([rent]);
    Future<int> spent(String from, String to) async =>
        (await _summary(container, from, to)).totals.totalExpensesCents;

    expect(await spent('2026-12-01', '2026-12-31'), 0);
    expect(await spent('2027-01-01', '2027-01-31'), 90000);
  });
}
