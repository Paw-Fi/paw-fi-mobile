import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';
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

void main() {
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
    final container = ProviderContainer(
      overrides: [
        currentUserIdProvider.overrideWithValue('user-1'),
        // Home counts until today, and this payment is in January.
        homeTodayProvider.overrideWithValue(DateTime(2027, 1, 31)),
        currencyRateTableProvider.overrideWith(
          (ref) async =>
              const CurrencyRateTable(baseCurrency: 'EUR', rates: {'EUR': 1}),
        ),
        // The feed reads by paid date.
        dashboardCalendarTransactionsProvider.overrideWith(
          (ref, query) async =>
              query.startDate!.isAfter(rent.date) ||
                  query.endDate!.isBefore(rent.date)
              ? const <ExpenseEntry>[]
              : [rent],
        ),
        dashboardLocalOverlayTransactionsProvider.overrideWith(
          (ref, query) => const <ExpenseEntry>[],
        ),
        householdDashboardSplitsProvider.overrideWith(
          (ref, query) => const AsyncData(<ExpenseSplitGroup>[]),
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

    Future<int> spent(String from, String to) async {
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
      return subscription.read().requireValue!.totals.totalExpensesCents;
    }

    expect(await spent('2026-12-01', '2026-12-31'), 0);
    expect(await spent('2027-01-01', '2027-01-31'), 90000);
  });
}
