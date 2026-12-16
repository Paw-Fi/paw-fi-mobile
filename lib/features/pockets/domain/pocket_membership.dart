/// Pockets V2 membership rules shared by every mobile Pocket calculation.
///
/// Mirrors the authoritative SQL definition (`pocket_envelope_members_v1`):
///   1. eligibility (scope, cycle, final spending effect) is decided by the
///      caller's row source;
///   2. an explicit exclusion removes the row;
///   3. an automatic category match includes it (counted once) when the
///      Pocket's currency policy accepts the row's currency;
///   4. an explicit inclusion includes it in any currency, converted into the
///      Pocket's base currency (projected rows never use it);
///   5. otherwise the row is not a member.
library;

enum PocketAssignmentState { include, exclude, automatic }

PocketAssignmentState? parsePocketAssignmentState(Object? raw) {
  switch (raw?.toString().trim().toLowerCase()) {
    case 'include':
      return PocketAssignmentState.include;
    case 'exclude':
      return PocketAssignmentState.exclude;
    case 'automatic':
      return PocketAssignmentState.automatic;
  }
  return null;
}

/// An explicit user decision for one transaction and one stable Pocket
/// identity (`pocket_id` = `rollover_group_id`).
class PocketAssignment {
  const PocketAssignment({
    required this.expenseId,
    required this.pocketId,
    required this.state,
    this.revision = 0,
    this.isPending = false,
  });

  final String expenseId;
  final String pocketId;
  final PocketAssignmentState state;
  final int revision;

  /// True while the decision is queued locally and not yet confirmed.
  final bool isPending;

  String get key => pocketAssignmentKey(expenseId, pocketId);

  static PocketAssignment? fromJson(Map<String, dynamic> json) {
    final expenseId = (json['expense_id'] ?? json['expenseId'])?.toString();
    final pocketId = (json['pocket_id'] ?? json['pocketId'])?.toString();
    final state = parsePocketAssignmentState(json['state']);
    if (expenseId == null ||
        expenseId.isEmpty ||
        pocketId == null ||
        pocketId.isEmpty ||
        state == null) {
      return null;
    }
    return PocketAssignment(
      expenseId: expenseId,
      pocketId: pocketId,
      state: state,
      revision: (json['revision'] as num?)?.toInt() ?? 0,
      isPending: json['is_pending'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'expense_id': expenseId,
    'pocket_id': pocketId,
    'state': state.name,
    'revision': revision,
    if (isPending) 'is_pending': true,
  };
}

String pocketAssignmentKey(String expenseId, String pocketId) =>
    '$expenseId|$pocketId';

/// Effective decisions. Later entries win, so pass confirmed server rows
/// first and pending local decisions last.
/// Transaction-level membership policy (Pockets V2). An explicit-only
/// expense (saved with a Pocket, or explicitly added to one later) counts only
/// in its one chosen Pocket: automatic category matching never applies to it,
/// whatever Pockets or rules exist later, until the user restores automatic
/// tracking.
class PocketMembershipPolicy {
  const PocketMembershipPolicy({
    required this.expenseId,
    required this.isExplicitOnly,
    this.isPending = false,
    this.isHeld = false,
    this.date,
    this.householdId,
    this.revision = 0,
  });

  final String expenseId;

  /// Local revision of a pending change (its outbox `localRevision`), which
  /// orders it against pending Pocket decisions of the same expense.
  final int revision;

  /// A save held for review (its Pocket refused it): explicit-only here, but
  /// unknown to the server, so it never makes a cycle compute every Pocket
  /// with the membership rules.
  final bool isHeld;

  /// False for a pending "track automatically again" change.
  final bool isExplicitOnly;
  final bool isPending;

  /// Pending creates only: the expense's own date and Space, so a cycle can
  /// tell whether the expense belongs to it before the server knows it.
  final DateTime? date;
  final String? householdId;

  /// True when a pending create belongs to the cycle [start, end) of the
  /// Space [householdId] (null = personal).
  bool belongsTo({
    required String? householdId,
    required DateTime start,
    required DateTime end,
  }) {
    final date = this.date;
    return date != null &&
        this.householdId == householdId &&
        !date.isBefore(start) &&
        date.isBefore(end);
  }

  static PocketMembershipPolicy? fromJson(Map<String, dynamic> json) {
    final expenseId = json['expense_id']?.toString();
    final mode = json['mode'];
    if (expenseId == null || expenseId.isEmpty) return null;
    if (mode != 'explicit' && mode != 'automatic') return null;
    return PocketMembershipPolicy(
      expenseId: expenseId,
      isExplicitOnly: mode == 'explicit',
      isPending: json['pending'] == true,
      isHeld: json['held'] == true,
      date: DateTime.tryParse(json['date']?.toString() ?? ''),
      householdId: json['household_id']?.toString(),
      revision: (json['revision'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'expense_id': expenseId,
    'mode': isExplicitOnly ? 'explicit' : 'automatic',
    if (isPending) 'pending': true,
    if (isHeld) 'held': true,
    if (date != null) 'date': date!.toIso8601String(),
    if (householdId != null) 'household_id': householdId,
    if (revision != 0) 'revision': revision,
  };
}

/// Confirmed policies from a month payload (`pocket_membership_policies`).
List<PocketMembershipPolicy> parsePocketMembershipPolicies(Object? raw) {
  if (raw is! List) return const [];
  return raw
      .whereType<Map>()
      .map(
        (row) =>
            PocketMembershipPolicy.fromJson(Map<String, dynamic>.from(row)),
      )
      .whereType<PocketMembershipPolicy>()
      .toList(growable: false);
}

class PocketAssignmentIndex {
  PocketAssignmentIndex._(this._states, this._pending, this._explicitOnly);

  /// Confirmed rows first, pending local changes last; later entries win.
  /// Pending changes of one expense are ordered by their local revision,
  /// like the server applies them:
  ///   * a pending restore ("Track automatically", a non-explicit pending
  ///     policy) clears every earlier decision of its expense;
  ///   * a pending inclusion makes the expense explicit-only and clears its
  ///     earlier inclusions in other Pockets (one explicit Pocket).
  factory PocketAssignmentIndex.from(
    Iterable<PocketAssignment> assignments, {
    Iterable<PocketMembershipPolicy> policies = const [],
  }) {
    final states = <String, PocketAssignmentState>{};
    final pending = <String>{};
    final revisions = <String, int>{};
    for (final assignment in assignments) {
      states[assignment.key] = assignment.state;
      if (assignment.isPending) {
        pending.add(assignment.key);
        revisions[assignment.key] = assignment.revision;
      } else {
        pending.remove(assignment.key);
        revisions.remove(assignment.key);
      }
    }
    void clearEarlier(
      String expenseId,
      int revision, {
      required bool inclusionsOnly,
      String? keepKey,
    }) {
      final prefix = pocketAssignmentKey(expenseId, '');
      states.removeWhere(
        (key, state) =>
            key != keepKey &&
            key.startsWith(prefix) &&
            (!inclusionsOnly || state == PocketAssignmentState.include) &&
            (!pending.contains(key) || (revisions[key] ?? 0) < revision),
      );
    }

    final explicitOnly = <String>{};
    final latestPending = <String, ({int revision, bool isExplicitOnly})>{};
    void notePending(String expenseId, int revision, bool isExplicitOnly) {
      final previous = latestPending[expenseId];
      if (previous == null || revision >= previous.revision) {
        latestPending[expenseId] = (
          revision: revision,
          isExplicitOnly: isExplicitOnly,
        );
      }
    }

    for (final policy in policies) {
      if (!policy.isPending) {
        if (policy.isExplicitOnly) {
          explicitOnly.add(policy.expenseId);
        } else {
          explicitOnly.remove(policy.expenseId);
        }
        continue;
      }
      notePending(policy.expenseId, policy.revision, policy.isExplicitOnly);
      if (!policy.isExplicitOnly) {
        clearEarlier(policy.expenseId, policy.revision, inclusionsOnly: false);
      }
    }
    for (final assignment in assignments) {
      if (!assignment.isPending ||
          assignment.state != PocketAssignmentState.include ||
          states[assignment.key] != PocketAssignmentState.include ||
          revisions[assignment.key] != assignment.revision) {
        continue;
      }
      notePending(assignment.expenseId, assignment.revision, true);
      clearEarlier(
        assignment.expenseId,
        assignment.revision,
        inclusionsOnly: true,
        keepKey: assignment.key,
      );
    }
    for (final entry in latestPending.entries) {
      if (entry.value.isExplicitOnly) {
        explicitOnly.add(entry.key);
      } else {
        explicitOnly.remove(entry.key);
      }
    }
    return PocketAssignmentIndex._(states, pending, explicitOnly);
  }

  static final PocketAssignmentIndex empty = PocketAssignmentIndex._(
    const {},
    const {},
    const {},
  );

  final Map<String, PocketAssignmentState> _states;
  final Set<String> _pending;
  final Set<String> _explicitOnly;

  /// The expense counts only where it was explicitly added.
  bool isExplicitOnly(String? expenseId) =>
      expenseId != null && _explicitOnly.contains(expenseId);

  Set<String> get explicitOnlyExpenseIds => Set.unmodifiable(_explicitOnly);

  bool get isEmpty =>
      !_states.values.any((state) => state != PocketAssignmentState.automatic);

  PocketAssignmentState stateFor(String? expenseId, String? pocketId) {
    if (expenseId == null || pocketId == null) {
      return PocketAssignmentState.automatic;
    }
    return _states[pocketAssignmentKey(expenseId, pocketId)] ??
        PocketAssignmentState.automatic;
  }

  bool isPending(String expenseId, String pocketId) =>
      _pending.contains(pocketAssignmentKey(expenseId, pocketId));

  /// Pocket identities with at least one explicit (non-automatic) decision.
  Set<String> get pocketIdsWithDecisions => {
    for (final entry in _states.entries)
      if (entry.value != PocketAssignmentState.automatic)
        entry.key.split('|').last,
  };

  /// Pockets [expenseId] is explicitly included in.
  Set<String> includedPocketIdsFor(String expenseId) => {
    for (final entry in _states.entries)
      if (entry.value == PocketAssignmentState.include &&
          entry.key.startsWith(pocketAssignmentKey(expenseId, '')))
        entry.key.substring(pocketAssignmentKey(expenseId, '').length),
  };

  /// Pocket identities with at least one explicit inclusion.
  Set<String> get pocketIdsWithInclusions => {
    for (final entry in _states.entries)
      if (entry.value == PocketAssignmentState.include)
        entry.key.split('|').last,
  };
}

enum PocketMembership { category, manual }

String normalizePocketCategory(String? category, {String nullKey = ''}) {
  final normalized = (category ?? '').trim().toLowerCase();
  return normalized.isEmpty && category == null ? nullKey : normalized;
}

/// Automatic currency policy: base Pockets automatically take only their own
/// currency; Pockets that auto-add other currencies take every currency
/// (converted for spending). Explicit inclusions ignore this policy.
bool pocketAcceptsCurrency({
  required String? expenseCurrency,
  required String pocketCurrency,
  required bool tracksAllCurrencies,
}) {
  if (tracksAllCurrencies) return true;
  final normalized = (expenseCurrency ?? '').trim().toUpperCase();
  return normalized == pocketCurrency.trim().toUpperCase();
}

/// Membership of one eligible row in one Pocket instance.
///
/// [nullCategoryKey] reproduces each path's existing rule for a missing
/// category: legacy mobile matching used `''`, the server uses
/// `'uncategorized'`. Legacy Pockets keep `''`; V2 Pockets follow the server.
PocketMembership? resolvePocketMembership({
  required String? expenseId,
  required bool isProjected,
  required String? category,
  required String? expenseCurrency,
  required String? pocketId,
  required String pocketCurrency,
  required bool tracksAllCurrencies,
  required Set<String> pocketCategories,
  required PocketAssignmentIndex assignments,
  String nullCategoryKey = '',
}) {
  final state = isProjected
      ? PocketAssignmentState.automatic
      : assignments.stateFor(expenseId, pocketId);
  if (state == PocketAssignmentState.exclude) return null;
  final key = normalizePocketCategory(category, nullKey: nullCategoryKey);
  // An explicit-only expense never matches automatically.
  if (!(!isProjected && assignments.isExplicitOnly(expenseId)) &&
      key.isNotEmpty &&
      pocketCategories.contains(key) &&
      pocketAcceptsCurrency(
        expenseCurrency: expenseCurrency,
        pocketCurrency: pocketCurrency,
        tracksAllCurrencies: tracksAllCurrencies,
      )) {
    return PocketMembership.category;
  }
  if (state == PocketAssignmentState.include) return PocketMembership.manual;
  return null;
}

/// Picker value for "No Pocket" (an explicit-only expense in no Pocket).
const String noPocketSelection = '';

/// The expense's explicit Pocket for the single-select picker: its one
/// explicit Pocket, [noPocketSelection] for an explicit-only expense in no
/// Pocket, null while it is tracked automatically (or, for data kept from
/// before the single-Pocket rule, explicitly in several Pockets).
String? explicitPocketSelection(PocketAssignmentIndex index, String expenseId) {
  if (!index.isExplicitOnly(expenseId)) return null;
  final included = index.includedPocketIdsFor(expenseId);
  if (included.isEmpty) return noPocketSelection;
  return included.length == 1 ? included.single : null;
}

/// Decisions for choosing one explicit Pocket ([noPocketSelection]: none).
/// Choosing a Pocket is one inclusion, which moves the expense there only;
/// choosing no Pocket removes its inclusions. An unchanged choice needs
/// nothing.
Map<String, PocketAssignmentState> pocketSelectionChanges(
  PocketAssignmentIndex index,
  String expenseId,
  String selected,
) {
  if (explicitPocketSelection(index, expenseId) == selected) return const {};
  if (selected != noPocketSelection) {
    return {selected: PocketAssignmentState.include};
  }
  return {
    for (final pocketId in index.includedPocketIdsFor(expenseId))
      pocketId: PocketAssignmentState.automatic,
  };
}

/// Decision that removes a member from a Pocket.
PocketAssignmentState removalStateFor(PocketMembership membership) =>
    membership == PocketMembership.category
    ? PocketAssignmentState.exclude
    : PocketAssignmentState.automatic;

/// Decision that adds a non-member to a Pocket. Clearing an exclusion is
/// enough when the category already matches, except for an explicit-only
/// expense, which only ever counts through an explicit inclusion.
PocketAssignmentState additionStateFor({
  required bool categoryMatches,
  required PocketAssignmentState current,
  bool isExplicitOnly = false,
}) =>
    current == PocketAssignmentState.exclude &&
        categoryMatches &&
        !isExplicitOnly
    ? PocketAssignmentState.automatic
    : PocketAssignmentState.include;

/// Local estimate of a foreign contribution using the latest cached USD-based
/// rates (`rates[code]` units per USD). Returns null when a rate is missing:
/// never 1:1, never zero. Server values (transaction-date rates) replace
/// estimates on the next read.
int? estimatePocketContributionCents({
  required int amountCents,
  required String fromCurrency,
  required String toCurrency,
  required Map<String, double> rates,
}) {
  final from = fromCurrency.trim().toUpperCase();
  final to = toCurrency.trim().toUpperCase();
  if (from == to) return amountCents;
  final fromRate = rates[from];
  final toRate = rates[to];
  if (fromRate == null || toRate == null || fromRate <= 0 || toRate <= 0) {
    return null;
  }
  // double.round() is half away from zero, symmetric for refunds.
  return (amountCents * toRate / fromRate).round();
}

/// Server rollout state for a scope (`pocket_features` in the month read).
class PocketFeatures {
  const PocketFeatures({
    this.persistentPockets = false,
    this.transactionAssignments = false,
    this.multiCurrencyPockets = false,
    this.membersCapable = false,
    this.requiredClientCapability = 1,
  });

  static const PocketFeatures none = PocketFeatures();

  /// Capability this client implements. 2: membership policies (expenses
  /// saved with an explicit Pocket count only where they were added).
  static const int clientCapability = 2;

  final bool persistentPockets;
  final bool transactionAssignments;
  final bool multiCurrencyPockets;
  final bool membersCapable;
  final int requiredClientCapability;

  bool get isClientSupported => clientCapability >= requiredClientCapability;

  bool get canAssignTransactions =>
      transactionAssignments && membersCapable && isClientSupported;

  bool get canTrackAllCurrencies =>
      multiCurrencyPockets && membersCapable && isClientSupported;

  factory PocketFeatures.fromJson(Object? raw) {
    if (raw is! Map) return none;
    return PocketFeatures(
      persistentPockets: raw['persistent_pockets'] == true,
      transactionAssignments: raw['transaction_assignments'] == true,
      multiCurrencyPockets: raw['multi_currency_pockets'] == true,
      membersCapable: raw['members_capable'] == true,
      requiredClientCapability:
          (raw['required_client_capability'] as num?)?.toInt() ?? 1,
    );
  }

  Map<String, dynamic> toJson() => {
    'persistent_pockets': persistentPockets,
    'transaction_assignments': transactionAssignments,
    'multi_currency_pockets': multiCurrencyPockets,
    'members_capable': membersCapable,
    'required_client_capability': requiredClientCapability,
  };
}
