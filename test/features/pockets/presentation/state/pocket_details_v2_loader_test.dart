import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/pockets/data/pocket_period_members_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_details_v2_loader.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';

class _Pockets extends StateNotifier<PocketsState> implements PocketsNotifier {
  _Pockets(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user-1', email: 'user@example.com');
}

/// Honours the currency filter as the local-first feed does.
class _Feed extends EmptyTransactionsFeedService {
  const _Feed(this.rows);
  final List<ExpenseEntry> rows;

  @override
  Future<List<ExpenseEntry>> fetchAllPages(TransactionsFeedQuery query) async =>
      [
        for (final row in rows)
          if (query.selectedCurrency == null ||
              row.currency == query.selectedCurrency)
            row,
      ];
}

// Stored transactions have UUID ids; only those can take Pocket decisions.
const _eurGroceriesId = '7a0c2f4e-1b3d-4c5e-8f60-000000000001';
const _usdAddedId = '7a0c2f4e-1b3d-4c5e-8f60-000000000002';
const _usdGroceriesId = '7a0c2f4e-1b3d-4c5e-8f60-000000000003';

ExpenseEntry _expense(String id, String currency, int cents, String category) =>
    ExpenseEntry(
      id: id,
      userId: 'user-1',
      amountCents: cents,
      currency: currency,
      category: category,
      date: DateTime(2026, 9, 10),
      createdAt: DateTime.utc(2026, 9, 10),
      type: 'expense',
    );

void main() {
  final monthStart = DateTime(2026, 9, 1);
  final monthEnd = DateTime(2026, 10, 1);
  final scopeParams = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    currency: 'EUR',
    periodMonth: monthStart,
  );
  final pocket = PocketEnvelope(
    id: 'envelope-1',
    name: 'Groceries',
    budgetAmountCents: 100000,
    spent: 0,
    currency: 'EUR',
    rolloverGroupId: 'pocket-1',
    lastUpdated: DateTime(2026, 9, 1),
  );
  final eurGroceries = _expense(_eurGroceriesId, 'EUR', 4000, 'groceries');
  final usdAdded = _expense(_usdAddedId, 'USD', 20000, 'travel');
  final usdGroceries = _expense(_usdGroceriesId, 'USD', 3000, 'groceries');

  ProviderContainer container() {
    final pockets = PocketsState.initial().copyWith(
      currency: 'EUR',
      periodMonth: monthStart,
      saved: [pocket],
      envelopeCategories: const {
        'envelope-1': ['groceries'],
      },
    );
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final result = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        pocketsProvider(scopeParams).overrideWith((ref) => _Pockets(pockets)),
        localDatabaseProvider.overrideWith((ref) async => database),
        transactionsFeedServiceProvider.overrideWithValue(
          _Feed([eurGroceries, usdAdded, usdGroceries]),
        ),
        currencyRateTableProvider.overrideWith(
          (ref) async => CurrencyRateTable(
            baseCurrency: 'USD',
            rates: const {'USD': 1, 'EUR': 0.85},
            fetchedAt: DateTime(2026, 9, 1),
          ),
        ),
        // The server counts the USD expense the user added to this EUR
        // Pocket, converted into EUR.
        pocketPeriodMembersServiceProvider.overrideWithValue(
          PocketPeriodMembersService(
            (function, params) async => {
              'currency': 'EUR',
              'calculation_mode': 'v2',
              'spent_cents': 21000,
              'members': [
                {
                  'expense_id': _eurGroceriesId,
                  'date': '2026-09-10',
                  'category': 'groceries',
                  'currency': 'EUR',
                  'amount_cents': 4000,
                  'contribution_cents': 4000,
                  'fx_status': 'native',
                  'membership': 'category',
                },
                {
                  'expense_id': _usdAddedId,
                  'date': '2026-09-10',
                  'category': 'travel',
                  'currency': 'USD',
                  'amount_cents': 20000,
                  'contribution_cents': 17000,
                  'fx_status': 'converted',
                  'membership': 'manual',
                },
              ],
              'excluded': const [],
            },
          ),
        ),
      ],
    );
    addTearDown(result.dispose);
    return result;
  }

  test('an expense added in another currency is listed natively', () async {
    final assignments = PocketAssignmentIndex.from(const [
      PocketAssignment(
        expenseId: _usdAddedId,
        pocketId: 'pocket-1',
        state: PocketAssignmentState.include,
      ),
    ]);
    final provider = FutureProvider(
      (ref) => loadPocketDetailsV2Rows(
        ref,
        scopeParams: scopeParams,
        pocket: pocket,
        categories: const ['groceries'],
        assignments: assignments,
        monthStart: monthStart,
        monthEnd: monthEnd,
      ),
    );

    final rows = await container().read(provider.future);

    // Rows stay in their own currency; a USD expense of a Pocket category
    // that nobody added is still not a member of a EUR Pocket.
    expect(
      {for (final row in rows.transactions) row.id: row.currency},
      {_eurGroceriesId: 'EUR', _usdAddedId: 'USD'},
    );
    expect(
      rows.transactions.singleWhere((row) => row.id == _usdAddedId).amountCents,
      20000,
    );
    // Totals use the Pocket contribution in EUR.
    expect(
      {for (final row in rows.aggregateTransactions) row.id: row.amountCents},
      {_eurGroceriesId: 4000, _usdAddedId: 17000},
    );
    expect(rows.aggregateTransactions.map((row) => row.currency).toSet(), {
      'EUR',
    });
  });

  test('Add expenses offers expenses in every currency', () async {
    final candidates = await container().read(
      pocketCandidateExpensesProvider(
        PocketCandidatesQuery(pocketId: 'envelope-1', scopeParams: scopeParams),
      ).future,
    );

    expect(candidates.map((row) => row.id).toSet(), {
      _usdAddedId,
      _usdGroceriesId,
    });
  });
}
