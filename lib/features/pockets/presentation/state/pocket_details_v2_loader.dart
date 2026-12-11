import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/pockets/data/pocket_period_members_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_detail_membership.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';

/// Pockets V2 detail path applies to Pockets whose spending uses explicit
/// decisions or currency conversion. Every other Pocket keeps the legacy
/// category feed path unchanged.
bool isPocketDetailV2(
  PocketEnvelope pocket,
  PocketAssignmentIndex assignments,
) {
  final pocketId = pocket.rolloverGroupId;
  return pocket.usesV2Calculation ||
      pocket.tracksAllCurrencies ||
      (pocketId != null &&
          assignments.pocketIdsWithDecisions.contains(pocketId));
}

final pocketPeriodMembersServiceProvider = Provider<PocketPeriodMembersService>(
  (ref) => PocketPeriodMembersService(
    (function, params) => supabase.rpc(function, params: params),
  ),
);

/// Rows for the V2 detail list and its insights.
class PocketDetailsV2Rows {
  const PocketDetailsV2Rows({
    required this.membership,
    required this.transactions,
    required this.aggregateTransactions,
    required this.aggregateActualTransactions,
  });

  final PocketDetailMembership membership;

  /// Member rows in their native currency (actual and projected).
  final List<ExpenseEntry> transactions;

  /// Member rows expressed as their Pocket contribution (Pocket currency);
  /// rows without an exchange rate are not counted.
  final List<ExpenseEntry> aggregateTransactions;
  final List<ExpenseEntry> aggregateActualTransactions;
}

String pocketScopeName(PocketsScopeType scope) => switch (scope) {
  PocketsScopeType.personal => 'personal',
  PocketsScopeType.portfolio => 'portfolio',
  PocketsScopeType.household => 'household',
};

/// Every eligible expense of one cycle in the Pocket's scope, without the
/// category filter. [currency] null reads every currency.
Future<List<ExpenseEntry>> loadPocketCycleRows(
  Ref ref, {
  required PocketsScopeParams scopeParams,
  required DateTime monthStart,
  required DateTime monthEnd,
  required String? currency,
}) async {
  final userId = ref.read(authProvider).uid;
  final scope = scopeParams.scope;
  final householdId = scopeParams.householdId;
  if (userId.isEmpty ||
      (scope != PocketsScopeType.personal && householdId == null)) {
    return const <ExpenseEntry>[];
  }
  final rows = await ref
      .read(transactionsFeedServiceProvider)
      .fetchAllPages(
        TransactionsFeedQuery(
          userId: userId,
          householdId: scope == PocketsScopeType.personal ? null : householdId,
          selectedCurrency: currency,
          selectedCategory: null,
          selectedType: 'expense',
          searchQuery: '',
          startDate: monthStart,
          endDate: monthEnd.subtract(const Duration(days: 1)),
          pageSize: 200,
        ),
      );
  return rows
      .where(
        (row) =>
            row.effectiveSpendingMultiplier != 0 &&
            (scope != PocketsScopeType.portfolio || row.userId == userId),
      )
      .toList(growable: false);
}

Future<Set<String>> _locallyChangedExpenseIds(
  Ref ref,
  String userId,
  Iterable<ExpenseEntry> rows,
) async {
  final ids = <String>{
    for (final row in rows)
      if (row.id.startsWith('optimistic_')) row.id,
  };
  final database = ref.read(localDatabaseProvider).valueOrNull;
  if (database == null || userId.isEmpty) return ids;
  try {
    final mutations = await database.getActiveManualTransactionMutations(
      userId,
    );
    ids.addAll(transactionSyncStatesFor(mutations).keys);
  } catch (_) {
    // Without outbox state, rows follow the server read.
  }
  return ids;
}

Future<PocketDetailsV2Rows> loadPocketDetailsV2Rows(
  Ref ref, {
  required PocketsScopeParams scopeParams,
  required PocketEnvelope pocket,
  required List<String> categories,
  required PocketAssignmentIndex assignments,
  required DateTime monthStart,
  required DateTime monthEnd,
}) async {
  final userId = ref.read(authProvider).uid;
  final pocketCurrency = pocket.currency.trim().isNotEmpty
      ? pocket.currency.trim().toUpperCase()
      : (scopeParams.normalizedCurrency ?? 'USD');
  final tracksAll = pocket.tracksAllCurrencies;
  final rows = await loadPocketCycleRows(
    ref,
    scopeParams: scopeParams,
    monthStart: monthStart,
    monthEnd: monthEnd,
    currency: tracksAll ? null : pocketCurrency,
  );
  final projectedRows = scopeParams.includeUpcomingRecurring
      ? await loadProjectedPocketMonthExpenses(
          userId: userId,
          scope: scopeParams.scope,
          householdId: scopeParams.householdId,
          monthStart: monthStart,
          financialMonthStartDay: scopeParams.normalizedFinancialMonthStartDay,
          selectedCurrency: tracksAll ? '' : pocketCurrency,
          includeUpcomingRecurring: true,
          actualExpenses: rows,
          localDatabase: ref.read(localDatabaseProvider).valueOrNull,
        )
      : const <ExpenseEntry>[];
  final pocketId = pocket.rolloverGroupId;
  final read = pocketId == null || userId.isEmpty
      ? const PocketPeriodMembersRead(
          members: null,
          source: PocketDetailMembershipSource.local,
        )
      : await ref
            .read(pocketPeriodMembersServiceProvider)
            .read(
              userId: userId,
              scope: pocketScopeName(scopeParams.scope),
              householdId: scopeParams.scope == PocketsScopeType.personal
                  ? null
                  : scopeParams.householdId,
              periodMonth: monthStart,
              pocketId: pocketId,
              includeProjectedRecurring: scopeParams.includeUpcomingRecurring,
            );
  final rateTable =
      ref.read(currencyRateTableProvider).valueOrNull?.rates ??
      CurrencyRates.rates;
  final membership = resolvePocketDetailMembership(
    rows: rows,
    projectedRows: projectedRows,
    pocketId: pocketId,
    pocketCurrency: pocketCurrency,
    tracksAllCurrencies: tracksAll,
    categories: categories,
    assignments: assignments,
    server: read.members,
    serverSource: read.source,
    locallyChangedExpenseIds: await _locallyChangedExpenseIds(
      ref,
      userId,
      rows,
    ),
    rates: rateTable,
  );
  return pocketDetailsV2RowsFor(membership, pocketCurrency: pocketCurrency);
}

/// Splits a resolved membership into native rows and Pocket-currency
/// contribution rows used by the totals and insights.
PocketDetailsV2Rows pocketDetailsV2RowsFor(
  PocketDetailMembership membership, {
  required String pocketCurrency,
}) {
  final aggregate = <ExpenseEntry>[];
  final aggregateActual = <ExpenseEntry>[];
  for (final member in membership.members) {
    final cents = member.contributionCents;
    if (cents == null) continue;
    final row = member.expense.copyWith(
      amountCents: cents.abs(),
      currency: pocketCurrency,
      analyticsSpendingMultiplier: cents < 0 ? -1 : 1,
    );
    aggregate.add(row);
    if (!member.isProjected) aggregateActual.add(row);
  }
  return PocketDetailsV2Rows(
    membership: membership,
    transactions: [for (final member in membership.members) member.expense],
    aggregateTransactions: aggregate,
    aggregateActualTransactions: aggregateActual,
  );
}

/// Identity of one Pocket's "Add expenses" list.
class PocketCandidatesQuery {
  const PocketCandidatesQuery({
    required this.pocketId,
    required this.scopeParams,
  });

  /// Envelope id of the Pocket instance being viewed.
  final String pocketId;
  final PocketsScopeParams scopeParams;

  @override
  bool operator ==(Object other) =>
      other is PocketCandidatesQuery &&
      other.pocketId == pocketId &&
      other.scopeParams == scopeParams;

  @override
  int get hashCode => Object.hash(pocketId, scopeParams);
}

/// Eligible expenses of the viewed cycle that are not in the Pocket yet.
final pocketCandidateExpensesProvider = FutureProvider.autoDispose
    .family<List<ExpenseEntry>, PocketCandidatesQuery>((ref, query) async {
      final state = ref.read(pocketsProvider(query.scopeParams));
      PocketEnvelope? pocket;
      for (final candidate in [...state.editing, ...state.saved]) {
        if (candidate.id == query.pocketId) {
          pocket = candidate;
          break;
        }
      }
      if (pocket == null) return const <ExpenseEntry>[];
      final startDay = query.scopeParams.normalizedFinancialMonthStartDay;
      final monthStart = financialCycleStartForDate(
        query.scopeParams.periodMonth ?? ref.read(pocketWallClockProvider)(),
        startDay: startDay,
      );
      final pocketCurrency = pocket.currency.trim().isNotEmpty
          ? pocket.currency.trim().toUpperCase()
          : (query.scopeParams.normalizedCurrency ?? 'USD');
      final rows = await loadPocketCycleRows(
        ref,
        scopeParams: query.scopeParams,
        monthStart: monthStart,
        monthEnd: nextFinancialCycleStart(monthStart, startDay: startDay),
        currency: pocket.tracksAllCurrencies ? null : pocketCurrency,
      );
      return selectPocketCandidateExpenses(
        rows: rows,
        pocketId: pocket.rolloverGroupId,
        pocketCurrency: pocketCurrency,
        tracksAllCurrencies: pocket.tracksAllCurrencies,
        categories: state.envelopeCategories[pocket.id] ?? const <String>[],
        assignments: state.assignmentIndex,
      );
    });
