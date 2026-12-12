import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/dashboard_cache_store.dart';
import 'package:moneko/features/home/presentation/models/daily_budget_entry.dart';
import 'package:moneko/features/home/presentation/state/dashboard_user_context_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user-1', email: 'user@example.com');
}

ExpenseEntry _row(String id, int amountCents, String currency, {String? type}) =>
    ExpenseEntry.fromJson({
      'id': id,
      'user_id': 'user-1',
      'date': '2026-11-01',
      'amount_cents': amountCents,
      'currency': currency,
      'type': type ?? 'expense',
      'created_at': '2026-11-01T00:00:00Z',
      'analytics_spending_multiplier': type == 'income' ? 0 : 1,
      'analytics_counts_toward_income': type == 'income',
    });

void main() {
  group('a Space with a verified local copy is answered on the device', () {
    late MonekoDatabase database;

    // The server client is not initialised in tests: any request to it fails
    // the read, so a value proves the answer came from the device.
    ProviderContainer container() {
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          previewModeProvider.overrideWith(
            (ref) => PreviewModeNotifier(initiallyActive: false),
          ),
          localDatabaseProvider.overrideWith((ref) async => database),
          householdScopeProvider.overrideWithValue(
            const HouseholdScope(
              viewMode: ViewMode.personal,
              selected: SelectedHouseholdState(),
              portfolioHouseholdIds: {},
            ),
          ),
          dashboardPersonalBudgetsProvider.overrideWith(
            (ref) async => const <DailyBudgetEntry>[],
          ),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    void markComplete() {
      for (final kind in LocalSyncScopeKind.values) {
        database.markSyncScope(
          userId: 'user-1',
          scopeKey: localScopeKey(userId: 'user-1', householdId: null),
          kind: kind,
          isComplete: true,
        );
      }
    }

    setUp(() {
      clearDashboardSessionCache();
      database = MonekoDatabase.inMemory();
      database.bindTransactionSession('user-1');
    });
    tearDown(() => database.close());

    test('currency totals are summed from local rows', () async {
      await database.upsertTransactions([
        _row('00000000-0000-4000-8000-000000000001', 1250, 'EUR'),
        _row('00000000-0000-4000-8000-000000000002', 750, 'EUR'),
        _row('00000000-0000-4000-8000-000000000003', 9000, 'EUR', type: 'income'),
        _row('00000000-0000-4000-8000-000000000004', 400, 'USD'),
      ]);
      markComplete();

      final summaries = await container().read(
        dashboardCurrencySummariesProvider.future,
      );
      expect(
        {
          for (final summary in summaries)
            summary.currencyCode: (
              summary.totalExpenses,
              summary.totalIncome,
              summary.transactionCount,
            ),
        },
        {'EUR': (20.0, 90.0, 3), 'USD': (4.0, 0.0, 1)},
      );
    });

    test('an unverified Space still asks the server', () async {
      await database.upsertTransactions([
        _row('00000000-0000-4000-8000-000000000001', 1250, 'EUR'),
      ]);
      await expectLater(
        container().read(dashboardCurrencySummariesProvider.future),
        throwsA(anything),
      );
    });

    test('currency counts are taken from local rows', () async {
      await database.upsertTransactions([
        _row('00000000-0000-4000-8000-000000000001', 1250, 'EUR'),
        _row('00000000-0000-4000-8000-000000000002', 750, 'EUR'),
        // A currency used only by a recurring template still counts.
        _row('00000000-0000-4000-8000-000000000003', 900, 'GBP')
            .copyWith(isRecurring: true),
        // Transfers are not transactions.
        _row('transfer:00000000-0000-4000-8000-000000000004:out', 500, 'JPY'),
      ]);
      await database.upsertTransactions(
        [_row('00000000-0000-4000-8000-000000000005', 300, 'CHF')],
        syncStatus: localSyncStatusFailed,
      );
      markComplete();

      expect(
        await container().read(
          dashboardCurrencyTransactionCountsProvider.future,
        ),
        {'EUR': 2, 'GBP': 1},
      );
    });

    test('currency counts of an unverified Space still ask the server',
        () async {
      await database.upsertTransactions([
        _row('00000000-0000-4000-8000-000000000001', 1250, 'EUR'),
      ]);
      await expectLater(
        container().read(dashboardCurrencyTransactionCountsProvider.future),
        throwsA(anything),
      );
    });

    test('an account with no transactions is known to have none', () async {
      markComplete();
      expect(
        await container().read(dashboardHasLoggedTransactionsProvider.future),
        isFalse,
      );
      await database.upsertTransactions([
        _row('00000000-0000-4000-8000-000000000001', 1250, 'EUR'),
      ]);
      expect(
        await container().read(dashboardHasLoggedTransactionsProvider.future),
        isTrue,
      );
    });
  });

  test('private portfolio dashboard does not reuse personal-account budgets',
      () async {
    var personalBudgetsProviderWasRead = false;
    final container = ProviderContainer(
      overrides: [
        householdScopeProvider.overrideWithValue(
          const HouseholdScope(
            viewMode: ViewMode.household,
            selected: SelectedHouseholdState(householdId: 'private-space'),
            portfolioHouseholdIds: {'private-space'},
          ),
        ),
        dashboardPersonalBudgetsProvider.overrideWith((ref) async {
          personalBudgetsProviderWasRead = true;
          return <DailyBudgetEntry>[
            DailyBudgetEntry(
              id: 'budget-1',
              date: DateTime(2026, 7, 1),
              amountCents: 2500,
              currency: 'USD',
            ),
          ];
        }),
      ],
    );
    addTearDown(container.dispose);

    final budgets = await container.read(
      dashboardActiveScopeBudgetsProvider.future,
    );

    expect(budgets, isEmpty);
    expect(personalBudgetsProviderWasRead, isFalse);
  });
}
