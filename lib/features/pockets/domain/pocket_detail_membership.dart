/// Pockets V2 detail membership: which rows of one financial cycle count in
/// one Pocket, what they contribute in the Pocket currency, and which rows
/// the user explicitly removed.
///
/// The server read (`get_pocket_period_members_v1`) is authoritative for
/// synced rows. Rows with unconfirmed local changes (offline creates, edits
/// or Pocket decisions) are resolved locally with the shared membership rules
/// so they show immediately; when no server read is available at all every
/// row falls back to the local rules.
library;

import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/domain/pocket_transaction_reference.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';

/// Server conversion status of one member row.
enum PocketContributionStatus {
  native,
  converted,
  provisional,
  estimated,
  missing,
}

PocketContributionStatus parsePocketContributionStatus(Object? raw) {
  switch (raw?.toString().trim().toLowerCase()) {
    case 'converted':
      return PocketContributionStatus.converted;
    case 'provisional':
      return PocketContributionStatus.provisional;
    case 'estimated':
      return PocketContributionStatus.estimated;
    case 'missing':
      return PocketContributionStatus.missing;
  }
  return PocketContributionStatus.native;
}

PocketMembership _parseMembership(Object? raw) =>
    raw?.toString().trim().toLowerCase() == 'manual'
    ? PocketMembership.manual
    : PocketMembership.category;

int? _cents(Object? raw) {
  if (raw is num) return raw.round();
  if (raw is String) return num.tryParse(raw)?.round();
  return null;
}

DateTime? _date(Object? raw) {
  final value = raw?.toString();
  if (value == null || value.isEmpty) return null;
  final parsed = DateTime.tryParse(value);
  return parsed == null
      ? null
      : DateTime(parsed.year, parsed.month, parsed.day);
}

/// One member row of the server read.
class PocketPeriodMember {
  const PocketPeriodMember({
    required this.expenseId,
    required this.recurringId,
    required this.isProjected,
    required this.date,
    required this.category,
    required this.currency,
    required this.amountCents,
    required this.contributionCents,
    required this.status,
    required this.membership,
  });

  final String? expenseId;
  final String? recurringId;
  final bool isProjected;
  final DateTime date;
  final String? category;
  final String currency;

  /// Signed native amount (refunds are negative).
  final int amountCents;

  /// Signed amount in the Pocket currency; null when no rate exists.
  final int? contributionCents;
  final PocketContributionStatus status;
  final PocketMembership membership;

  static PocketPeriodMember? fromJson(Map<String, dynamic> json) {
    final date = _date(json['date']);
    if (date == null) return null;
    final isProjected = json['is_projected'] == true;
    final expenseId = json['expense_id']?.toString();
    final recurringId = json['recurring_id']?.toString();
    if (!isProjected && (expenseId == null || expenseId.isEmpty)) return null;
    final status = parsePocketContributionStatus(json['fx_status']);
    return PocketPeriodMember(
      expenseId: expenseId,
      recurringId: recurringId,
      isProjected: isProjected,
      date: date,
      category: json['category']?.toString(),
      currency: (json['currency']?.toString() ?? '').trim().toUpperCase(),
      amountCents: _cents(json['amount_cents']) ?? 0,
      contributionCents: status == PocketContributionStatus.missing
          ? null
          : _cents(json['contribution_cents']),
      status: status,
      membership: _parseMembership(json['membership']),
    );
  }

  /// Local identity of a projected row, matching the local projection ids so
  /// a tap opens the recurring transaction.
  String? get projectedRowId {
    final id = recurringId;
    if (!isProjected || id == null || id.isEmpty) return null;
    return buildProjectedRecurringExpenseId(id, date);
  }
}

/// Parsed `get_pocket_period_members_v1` response.
class PocketPeriodMembers {
  const PocketPeriodMembers({
    required this.currency,
    required this.currencyTracking,
    required this.calculationMode,
    required this.spentCents,
    required this.members,
    required this.excludedExpenseIds,
  });

  final String? currency;
  final String? currencyTracking;
  final String calculationMode;
  final int spentCents;
  final List<PocketPeriodMember> members;
  final Set<String> excludedExpenseIds;

  factory PocketPeriodMembers.fromJson(Map<String, dynamic> json) {
    List<Map<String, dynamic>> rows(Object? raw) => ((raw as List?) ?? const [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
    return PocketPeriodMembers(
      currency: json['currency']?.toString().trim().toUpperCase(),
      currencyTracking: json['currency_tracking']?.toString(),
      calculationMode: json['calculation_mode'] == 'v2' ? 'v2' : 'legacy',
      spentCents: _cents(json['spent_cents']) ?? 0,
      members: rows(json['members'])
          .map(PocketPeriodMember.fromJson)
          .whereType<PocketPeriodMember>()
          .toList(growable: false),
      excludedExpenseIds: {
        for (final row in rows(json['excluded']))
          if (row['expense_id']?.toString().isNotEmpty == true)
            row['expense_id'].toString(),
      },
    );
  }

  Map<String, PocketPeriodMember> get actualMembersByExpenseId => {
    for (final member in members)
      if (!member.isProjected && member.expenseId != null)
        member.expenseId!: member,
  };
}

/// One row shown in a Pocket's detail list.
class PocketDetailMember {
  const PocketDetailMember({
    required this.expense,
    required this.membership,
    required this.contributionCents,
    required this.status,
    this.isPendingDecision = false,
  });

  /// The row in its native currency.
  final ExpenseEntry expense;
  final PocketMembership membership;

  /// Signed contribution in the Pocket currency; null when not counted.
  final int? contributionCents;
  final PocketContributionStatus status;
  final bool isPendingDecision;

  bool get isProjected =>
      extractRecurringTransactionIdFromProjectedExpenseId(expense.id) != null;

  bool get isApproximate =>
      status == PocketContributionStatus.estimated ||
      status == PocketContributionStatus.provisional;
}

/// A row the user explicitly removed from the Pocket.
class PocketRemovedRow {
  const PocketRemovedRow({
    required this.expense,
    required this.categoryMatches,
    this.isPendingDecision = false,
  });

  final ExpenseEntry expense;
  final bool categoryMatches;
  final bool isPendingDecision;
}

/// Where a detail membership came from.
enum PocketDetailMembershipSource { server, cached, local }

class PocketDetailMembership {
  const PocketDetailMembership({
    required this.members,
    required this.removed,
    required this.source,
  });

  /// Newest first; includes projected recurring rows.
  final List<PocketDetailMember> members;
  final List<PocketRemovedRow> removed;
  final PocketDetailMembershipSource source;

  Map<String, PocketDetailMember> get membersById => {
    for (final member in members) member.expense.id: member,
  };
}

int _signedCents(ExpenseEntry expense) =>
    expense.amountCents.abs() * expense.effectiveSpendingMultiplier;

/// Rows the Pocket total counts. A bank refund is stored as income but lowers
/// spending, so the counting fields decide, not the type.
bool _isEligibleActualRow(ExpenseEntry expense) =>
    expense.id.isNotEmpty &&
    !expense.isRecurring &&
    expense.effectiveSpendingMultiplier != 0 &&
    extractRecurringTransactionIdFromProjectedExpenseId(expense.id) == null;

/// Money back lowers the Pocket's spending; its row shows a plus, as in the
/// transaction lists.
bool isPocketMoneyBack(ExpenseEntry expense) =>
    expense.effectiveSpendingMultiplier < 0;

Set<String> _normalizedCategories(Iterable<String> categories) => {
  for (final category in categories)
    if (category.trim().isNotEmpty) category.trim().toLowerCase(),
};

/// Resolves the detail list of one Pocket for one cycle.
///
/// [rows] are the cycle's persisted and pending local rows of the Pocket's
/// scope in every currency the Pocket accepts. [locallyChangedExpenseIds]
/// lists rows with unconfirmed local writes. [rates] are USD-based rates used
/// only to estimate contributions the server has not seen yet.
PocketDetailMembership resolvePocketDetailMembership({
  required List<ExpenseEntry> rows,
  List<ExpenseEntry> projectedRows = const [],
  required String? pocketId,
  required String pocketCurrency,
  required bool tracksAllCurrencies,
  required Iterable<String> categories,
  required PocketAssignmentIndex assignments,
  PocketPeriodMembers? server,
  PocketDetailMembershipSource serverSource =
      PocketDetailMembershipSource.server,
  Set<String> locallyChangedExpenseIds = const {},
  Map<String, double> rates = const {},
}) {
  final currency = pocketCurrency.trim().toUpperCase();
  final normalizedCategories = _normalizedCategories(categories);
  final serverMembers = server?.actualMembersByExpenseId ?? const {};

  PocketMembership? localMembership(ExpenseEntry expense, bool isProjected) =>
      resolvePocketMembership(
        expenseId: expense.id,
        isProjected: isProjected,
        category: expense.category,
        expenseCurrency: expense.currency ?? currency,
        pocketId: pocketId,
        pocketCurrency: currency,
        tracksAllCurrencies: tracksAllCurrencies,
        pocketCategories: normalizedCategories,
        assignments: assignments,
        nullCategoryKey: 'uncategorized',
      );

  bool categoryMatches(ExpenseEntry expense) {
    final key = normalizePocketCategory(
      expense.category,
      nullKey: 'uncategorized',
    );
    return key.isNotEmpty && normalizedCategories.contains(key);
  }

  ({int? cents, PocketContributionStatus status}) estimate(
    ExpenseEntry expense,
  ) {
    final from = (expense.currency ?? currency).trim().toUpperCase();
    final signed = _signedCents(expense);
    if (from == currency) {
      return (cents: signed, status: PocketContributionStatus.native);
    }
    final cents = estimatePocketContributionCents(
      amountCents: signed,
      fromCurrency: from,
      toCurrency: currency,
      rates: rates,
    );
    return cents == null
        ? (cents: null, status: PocketContributionStatus.missing)
        : (cents: cents, status: PocketContributionStatus.estimated);
  }

  final members = <PocketDetailMember>[];
  final removed = <PocketRemovedRow>[];
  final seen = <String>{};

  for (final expense in rows) {
    if (!_isEligibleActualRow(expense) || !seen.add(expense.id)) continue;
    // Explicit inclusions count in any currency; other rows of a currency the
    // Pocket does not auto-add are neither members nor removed rows.
    final autoCurrency = pocketAcceptsCurrency(
      expenseCurrency: expense.currency ?? currency,
      pocketCurrency: currency,
      tracksAllCurrencies: tracksAllCurrencies,
    );
    final isPendingDecision =
        pocketId != null && assignments.isPending(expense.id, pocketId);
    final useLocal =
        server == null ||
        isPendingDecision ||
        locallyChangedExpenseIds.contains(expense.id);
    final serverMember = useLocal ? null : serverMembers[expense.id];
    final membership = useLocal
        ? localMembership(expense, false)
        : serverMember?.membership;
    if (membership != null) {
      final contribution = serverMember != null
          ? (cents: serverMember.contributionCents, status: serverMember.status)
          : estimate(expense);
      members.add(
        PocketDetailMember(
          expense: expense,
          membership: membership,
          contributionCents: contribution.cents,
          status: contribution.status,
          isPendingDecision: isPendingDecision,
        ),
      );
      continue;
    }
    // "Add back" is a decision: only rows the server can resolve are offered.
    if (!autoCurrency || !canReferencePocketTransaction(expense)) continue;
    final isExcluded = useLocal
        ? assignments.stateFor(expense.id, pocketId) ==
              PocketAssignmentState.exclude
        : server.excludedExpenseIds.contains(expense.id);
    if (isExcluded) {
      removed.add(
        PocketRemovedRow(
          expense: expense,
          categoryMatches: categoryMatches(expense),
          isPendingDecision: isPendingDecision,
        ),
      );
    }
  }

  // Projected recurring rows: category membership only, never decisions.
  final projectedIds = <String>{};
  for (final expense in projectedRows) {
    if (!seen.add(expense.id)) continue;
    if (localMembership(expense, true) == null) continue;
    final contribution = estimate(expense);
    projectedIds.add(expense.id);
    members.add(
      PocketDetailMember(
        expense: expense,
        membership: PocketMembership.category,
        contributionCents: contribution.cents,
        status: contribution.status,
      ),
    );
  }
  for (final member in server?.members ?? const <PocketPeriodMember>[]) {
    final id = member.projectedRowId;
    if (id == null || !seen.add(id)) continue;
    projectedIds.add(id);
    members.add(
      PocketDetailMember(
        expense: ExpenseEntry(
          id: id,
          date: member.date,
          createdAt: member.date,
          amountCents: member.amountCents.abs(),
          currency: member.currency,
          category: member.category,
          type: 'expense',
          analyticsSpendingMultiplier: member.amountCents < 0 ? -1 : 1,
        ),
        membership: PocketMembership.category,
        contributionCents: member.contributionCents,
        status: member.status,
      ),
    );
  }

  int compare(ExpenseEntry left, ExpenseEntry right) {
    final byDate = right.date.compareTo(left.date);
    if (byDate != 0) return byDate;
    final byCreated = right.createdAt.compareTo(left.createdAt);
    if (byCreated != 0) return byCreated;
    return right.id.compareTo(left.id);
  }

  members.sort((left, right) => compare(left.expense, right.expense));
  removed.sort((left, right) => compare(left.expense, right.expense));
  return PocketDetailMembership(
    members: List.unmodifiable(members),
    removed: List.unmodifiable(removed),
    source: server == null ? PocketDetailMembershipSource.local : serverSource,
  );
}

/// Rows that "Add expenses" can offer: eligible rows of the cycle, in any
/// currency (manual adds convert), that are neither members nor removed.
List<ExpenseEntry> selectPocketCandidateExpenses({
  required List<ExpenseEntry> rows,
  required String? pocketId,
  required String pocketCurrency,
  required bool tracksAllCurrencies,
  required Iterable<String> categories,
  required PocketAssignmentIndex assignments,
  Set<String> excludedIds = const {},
}) {
  final currency = pocketCurrency.trim().toUpperCase();
  final normalizedCategories = _normalizedCategories(categories);
  final seen = <String>{};
  final result = <ExpenseEntry>[];
  for (final expense in rows) {
    if (!_isEligibleActualRow(expense) || !seen.add(expense.id)) continue;
    // Adding is a decision: rows the server cannot resolve yet (such as an
    // unsynced recurring occurrence) are offered once they sync.
    if (!canReferencePocketTransaction(expense)) continue;
    if (excludedIds.contains(expense.id)) continue;
    if (assignments.stateFor(expense.id, pocketId) ==
        PocketAssignmentState.exclude) {
      continue;
    }
    final membership = resolvePocketMembership(
      expenseId: expense.id,
      isProjected: false,
      category: expense.category,
      expenseCurrency: expense.currency ?? currency,
      pocketId: pocketId,
      pocketCurrency: currency,
      tracksAllCurrencies: tracksAllCurrencies,
      pocketCategories: normalizedCategories,
      assignments: assignments,
      nullCategoryKey: 'uncategorized',
    );
    if (membership == null) result.add(expense);
  }
  result.sort((left, right) {
    final byDate = right.date.compareTo(left.date);
    return byDate != 0 ? byDate : right.createdAt.compareTo(left.createdAt);
  });
  return result;
}

/// Decisions that make [expense] a member of each selected Pocket and a
/// non-member of each deselected one. Pockets whose effective membership does
/// not change are omitted, so confirming an unchanged selection writes
/// nothing. Never touches the transaction's category.
Map<String, PocketAssignmentState> pocketMembershipChanges({
  required ExpenseEntry expense,
  required Map<String, PocketMembership?> currentByPocketId,
  required Map<String, bool> categoryMatchByPocketId,
  required Set<String> selectedPocketIds,
  required PocketAssignmentIndex assignments,
}) {
  final changes = <String, PocketAssignmentState>{};
  for (final entry in currentByPocketId.entries) {
    final pocketId = entry.key;
    final current = entry.value;
    final wantsMember = selectedPocketIds.contains(pocketId);
    if (wantsMember == (current != null)) continue;
    changes[pocketId] = wantsMember
        ? additionStateFor(
            categoryMatches: categoryMatchByPocketId[pocketId] ?? false,
            current: assignments.stateFor(expense.id, pocketId),
            isExplicitOnly: assignments.isExplicitOnly(expense.id),
          )
        : removalStateFor(current!);
  }
  return changes;
}
