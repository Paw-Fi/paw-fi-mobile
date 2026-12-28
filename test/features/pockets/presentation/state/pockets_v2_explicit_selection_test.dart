import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/pockets/data/pocket_assignment_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';

void main() {
  final month = DateTime(2026, 12, 1);
  final nextMonth = DateTime(2027, 1, 1);

  ExpenseEntry expense(
    String id,
    int cents, {
    String category = 'groceries',
    String currency = 'EUR',
    String? householdId,
    String type = 'expense',
    DateTime? date,
  }) => ExpenseEntry(
    id: id,
    userId: 'u1',
    date: date ?? DateTime(2026, 12, 10),
    createdAt: month,
    amountCents: cents,
    currency: currency,
    category: category,
    householdId: householdId,
    type: type,
  );

  PocketAssignment include(
    String expenseId, {
    bool pending = true,
    String pocketId = 'lineage-g',
  }) => PocketAssignment(
    expenseId: expenseId,
    pocketId: pocketId,
    state: PocketAssignmentState.include,
    isPending: pending,
  );

  LocalMutationOutboxData createRow(
    String status,
    Map<String, dynamic> requestBody, {
    String functionName = 'save-expense',
    String entityId = 'optimistic_new',
  }) => LocalMutationOutboxData(
    id: 1,
    clientMutationId: 'create-1',
    entityType: 'transaction',
    entityId: entityId,
    operation: 'create',
    payloadJson: jsonEncode({
      'functionName': functionName,
      'requestBody': requestBody,
    }),
    createdAt: month,
    updatedAt: month,
    attemptCount: 0,
    status: status,
    lastError: null,
    retryAfter: null,
  );

  group('queued saves with a Pocket', () {
    final body = {'userId': 'u1', 'amount': 12.5, 'pocketId': 'lineage-g'};

    test('count as pending inclusions only while unresolved', () {
      for (final status in [
        localMutationStatusQueued,
        localMutationStatusFailed,
      ]) {
        final pending = pendingPocketAssignmentsFromOutbox([
          createRow(status, body),
        ], userId: 'u1');
        expect(pending, hasLength(1), reason: status);
        expect(pending.single.expenseId, 'optimistic_new');
        expect(pending.single.pocketId, 'lineage-g');
        expect(pending.single.state, PocketAssignmentState.include);
        expect(pending.single.isPending, isTrue);
      }
      for (final status in [
        localMutationStatusSynced,
        localMutationStatusCancelled,
      ]) {
        expect(
          pendingPocketAssignmentsFromOutbox([
            createRow(status, body),
          ], userId: 'u1'),
          isEmpty,
          reason: '$status: the server owns the decision, or it rolled back',
        );
      }
    });

    test('never for income, other users or saves without a Pocket', () {
      expect(
        pendingPocketAssignmentsFromOutbox([
          createRow(
            localMutationStatusQueued,
            body,
            functionName: 'save-income',
          ),
          createRow(localMutationStatusQueued, {...body, 'userId': 'u2'}),
          createRow(localMutationStatusQueued, {'userId': 'u1'}),
          createRow(localMutationStatusQueued, {...body, 'pocketId': ' '}),
        ], userId: 'u1'),
        isEmpty,
      );
    });
  });

  group('terminal Pocket rejections', () {
    test('cancel the save with their own code', () {
      for (final code in [
        'POCKET_FEATURE_NOT_ACTIVE',
        'POCKET_CLIENT_UPGRADE_REQUIRED',
        'POCKET_NOT_FOUND',
        'POCKET_INELIGIBLE',
        'POCKET_ASSIGNMENT_FAILED',
      ]) {
        expect(isPocketSaveRejectionCode(code), isTrue, reason: code);
        expect(
          isTerminalTransactionSaveRejection(409, {
            'success': false,
            'code': code,
          }),
          isTrue,
          reason: code,
        );
        expect(
          isTerminalTransactionSaveRejection(503, {
            'success': false,
            'code': code,
          }),
          isFalse,
          reason: 'only the authoritative 409 is terminal',
        );
      }
      expect(isPocketSaveRejectionCode('VALIDATION_ERROR'), isFalse);
      expect(isPocketSaveRejectionCode(null), isFalse);
    });
  });

  group('applyLocalV2PocketSpend', () {
    PocketEnvelope pocket({
      String id = 'env-g',
      String lineage = 'lineage-g',
      double spent = 25,
      int? serverSpentCents = 2500,
      String tracking = 'base',
      String calculationMode = 'v2',
    }) => PocketEnvelope(
      id: id,
      name: 'Groceries',
      budgetAmountCents: 10000,
      spent: spent,
      currency: 'EUR',
      rolloverGroupId: lineage,
      lastUpdated: month,
      currencyTracking: tracking,
      calculationMode: calculationMode,
      serverSpentCents: serverSpentCents,
    );

    PocketsState stateWith(
      List<PocketEnvelope> pockets, {
      List<PocketAssignment> assignments = const [],
      Map<String, double> aggregate = const {'env-g': 25},
      Map<String, List<Map<String, dynamic>>> unassigned = const {},
    }) => PocketsState.initial().copyWith(
      isLoading: false,
      periodMonth: month,
      currency: 'EUR',
      saved: pockets,
      editing: pockets,
      envelopeCategories: const {
        'env-g': ['groceries'],
      },
      aggregateSpentByEnvelopeId: aggregate,
      assignments: assignments,
      uncategorizedExpenses: unassigned,
    );

    const rates = {'EUR': 1.0, 'USD': 1.25};

    test(
      'a new offline expense with a Pocket counts in the monthly total once',
      () {
        final row = expense('optimistic_new', 1500);
        PocketsState project(PocketsState state) => applyLocalV2PocketSpend(
          state: state,
          expenses: [row],
          pendingAssignments: [include(row.id)],
          pendingPolicies: [
            PocketMembershipPolicy(
              expenseId: row.id,
              isExplicitOnly: true,
              isPending: true,
            ),
          ],
          rates: rates,
        );
        final updated = project(
          stateWith([pocket()]).copyWith(aggregateTotalSpent: 25),
        );
        expect(updated.totalSpent, 40);
        expect(updated.saved.single.spent, 40);
        expect(project(updated).totalSpent, 40);
      },
    );

    test(
      'moving to a legacy Pocket removes the same spend from the old Pocket',
      () {
        final row = expense('stored-groceries', 2500);
        final updated = applyLocalV2PocketSpend(
          state: stateWith([
            pocket(calculationMode: 'legacy'),
            pocket(
              id: 'env-travel',
              lineage: 'lineage-travel',
              spent: 0,
              serverSpentCents: 0,
              calculationMode: 'legacy',
            ),
          ]).copyWith(aggregateTotalSpent: 25),
          expenses: [row],
          pendingAssignments: [include(row.id, pocketId: 'lineage-travel')],
          rates: rates,
        );
        expect(updated.saved.map((pocket) => pocket.spent), [0, 25]);
        expect(updated.totalSpent, 25);
      },
    );

    test('a pending inclusion in another currency shows at once, converted '
        'into the Pocket currency, with remaining and aggregates', () {
      final updated = applyLocalV2PocketSpend(
        state: stateWith([pocket()]),
        expenses: [
          expense('optimistic_new', 1000, category: 'travel', currency: 'USD'),
        ],
        pendingAssignments: [include('optimistic_new')],
        rates: rates,
      );
      final result = updated.saved.single;
      // USD 10.00 at 1 / 1.25 = EUR 8.00 on top of the server EUR 25.00.
      expect(result.spent, 33);
      expect(result.remainingCents, 10000 - 3300);
      expect(updated.editing.single.spent, 33);
      expect(updated.aggregateSpentByEnvelopeId['env-g'], 33);
      expect(
        updated.assignmentIndex.stateFor('optimistic_new', 'lineage-g'),
        PocketAssignmentState.include,
      );
    });

    test('is idempotent: the server value stays the base', () {
      final once = applyLocalV2PocketSpend(
        state: stateWith([pocket()]),
        expenses: [expense('optimistic_new', 800)],
        pendingAssignments: [include('optimistic_new')],
        rates: rates,
      );
      final twice = applyLocalV2PocketSpend(
        state: once,
        expenses: [expense('optimistic_new', 800)],
        pendingAssignments: [include('optimistic_new')],
        rates: rates,
      );
      expect(once.saved.single.spent, 33);
      expect(twice.saved.single.spent, 33);
      expect(twice.aggregateSpentByEnvelopeId['env-g'], 33);
    });

    test('a missing rate adds nothing', () {
      final updated = applyLocalV2PocketSpend(
        state: stateWith([pocket()]),
        expenses: [expense('optimistic_new', 1000, currency: 'JPY')],
        pendingAssignments: [include('optimistic_new')],
        rates: rates,
      );
      expect(updated.saved.single.spent, 25);
    });

    test('Pockets without inclusions and legacy Pockets keep their value', () {
      final updated = applyLocalV2PocketSpend(
        state: stateWith([
          pocket(spent: 40),
          pocket(
            id: 'env-legacy',
            lineage: 'lineage-l',
            spent: 7,
            serverSpentCents: null,
            calculationMode: 'legacy',
          ),
        ]),
        expenses: [expense('optimistic_new', 1000)],
        pendingAssignments: const [],
        rates: rates,
      );
      expect(updated.saved.map((pocket) => pocket.spent), [40, 7]);
    });

    test('a decision that just settled keeps the value until the backend '
        'read reconciles it', () {
      final updated = applyLocalV2PocketSpend(
        state: stateWith(
          [pocket(spent: 33)],
          assignments: [include('optimistic_new')],
          aggregate: const {'env-g': 33},
        ),
        expenses: const [],
        pendingAssignments: const [],
        rates: rates,
      );
      expect(updated.saved.single.spent, 33);
      expect(
        updated.assignmentIndex.stateFor('optimistic_new', 'lineage-g'),
        PocketAssignmentState.include,
        reason: 'membership stays until the server confirms it',
      );
    });

    test('an included expense leaves the Unassigned list at once', () {
      final row = expense('e1', 1000, category: 'travel').toJson();
      final updated = applyLocalV2PocketSpend(
        state: stateWith(
          [pocket()],
          unassigned: {
            'travel': [row],
          },
        ),
        expenses: [expense('e1', 1000, category: 'travel')],
        pendingAssignments: [include('e1')],
        rates: rates,
      );
      expect(updated.uncategorizedExpenses['travel'] ?? const [], isEmpty);
      expect(updated.saved.single.spent, 35);
    });

    test('server spend survives the cache', () {
      final restored = PocketEnvelope.fromJson(pocket().toJson());
      expect(restored.serverSpentCents, 2500);
      expect(restored.copyWith(spent: 1).serverSpentCents, 2500);
      expect(
        pocket(
          serverSpentCents: null,
        ).toJson().containsKey('server_spent_cents'),
        isFalse,
      );
    });
  });

  test(
    'a deleted transaction never comes back from a decision snapshot',
    () async {
      final database = MonekoDatabase.inMemory();
      addTearDown(database.close);
      final row = expense('deleted', 1000);
      final rows = await loadPocketDecisionExpenses(
        database,
        pendingAssignments: [include(row.id)],
        knownExpenseIds: const {},
        householdId: null,
        monthStart: month,
        monthEnd: nextMonth,
        spendSnapshots: {row.id: row},
        tombstonedExpenseIds: {row.id},
      );
      expect(rows, isEmpty);
    },
  );

  group('loadPocketDecisionExpenses', () {
    late MonekoDatabase database;
    setUp(() => database = MonekoDatabase.inMemory());
    tearDown(() => database.close());

    test(
      'reads decided expenses of the cycle and scope in any currency',
      () async {
        await database.upsertTransactions([
          expense('usd', 1000, currency: 'USD'),
          expense('known', 500),
          expense('shared', 700, householdId: 'h1'),
          expense('income', 900, type: 'income'),
          expense('later', 300, date: DateTime(2027, 1, 2)),
        ]);
        final rows = await loadPocketDecisionExpenses(
          database,
          pendingAssignments: [
            include('usd'),
            include('known'),
            include('shared'),
            include('income'),
            include('later'),
            include('missing'),
          ],
          knownExpenseIds: {'known'},
          householdId: null,
          monthStart: month,
          monthEnd: nextMonth,
        );
        expect(rows.map((row) => row.id), ['usd']);
      },
    );

    test('reads a bank refund, which lowers the spending', () async {
      await database.upsertTransactions([
        expense(
          'refund',
          4000,
          type: 'income',
        ).copyWith(analyticsSpendingMultiplier: -1),
      ]);
      final rows = await loadPocketDecisionExpenses(
        database,
        pendingAssignments: [include('refund')],
        knownExpenseIds: const {},
        householdId: null,
        monthStart: month,
        monthEnd: nextMonth,
      );
      expect(rows.single.id, 'refund');
      expect(rows.single.spendingEffect, -40);
    });
  });

  group('exclusive membership (explicit-only policies)', () {
    PocketEnvelope legacy(String id, String lineage, {double spent = 0}) =>
        PocketEnvelope(
          id: id,
          name: id,
          budgetAmountCents: 10000,
          spent: spent,
          currency: 'EUR',
          rolloverGroupId: lineage,
          lastUpdated: month,
          serverSpentCents: (spent * 100).round(),
        );
    final policy = PocketMembershipPolicy(
      expenseId: 'optimistic_new',
      isExplicitOnly: true,
      isPending: true,
      date: DateTime(2026, 12, 10),
    );
    PocketsState foodState() => PocketsState.initial().copyWith(
      isLoading: false,
      periodMonth: month,
      currency: 'EUR',
      saved: [
        legacy('food', 'lineage-f', spent: 20),
        legacy('life', 'lineage-l', spent: 20),
        legacy('holiday', 'lineage-h'),
      ],
      envelopeCategories: const {
        'food': ['food'],
        'life': ['food', 'shopping'],
        'holiday': [],
      },
      aggregateSpentByEnvelopeId: const {'food': 20, 'life': 20, 'holiday': 0},
    );

    test('an explicit-only expense never matches by category', () {
      final index = PocketAssignmentIndex.from(
        [include('e1', pocketId: 'lineage-h')],
        policies: [
          const PocketMembershipPolicy(expenseId: 'e1', isExplicitOnly: true),
        ],
      );
      PocketMembership? member(String pocketId, Set<String> categories) =>
          resolvePocketMembership(
            expenseId: 'e1',
            isProjected: false,
            category: 'food',
            expenseCurrency: 'EUR',
            pocketId: pocketId,
            pocketCurrency: 'EUR',
            tracksAllCurrencies: true,
            pocketCategories: categories,
            assignments: index,
          );
      expect(member('lineage-f', {'food'}), isNull);
      expect(member('lineage-h', const {}), PocketMembership.manual);
      // A later restore (pending) brings automatic matching back.
      final restored = PocketAssignmentIndex.from(
        const [],
        policies: [
          const PocketMembershipPolicy(expenseId: 'e1', isExplicitOnly: true),
          const PocketMembershipPolicy(
            expenseId: 'e1',
            isExplicitOnly: false,
            isPending: true,
          ),
        ],
      );
      expect(restored.isExplicitOnly('e1'), isFalse);
      expect(
        additionStateFor(
          categoryMatches: true,
          current: PocketAssignmentState.exclude,
          isExplicitOnly: true,
        ),
        PocketAssignmentState.include,
        reason:
            'clearing an exclusion is not enough without automatic matching',
      );
    });

    test('queued saves with a Pocket are explicit-only; a queued restore '
        'ends it', () {
      final create = createRow(localMutationStatusQueued, {
        'userId': 'u1',
        'pocketId': 'lineage-h',
        'date': '2026-12-10',
        'householdId': 'space-1',
      });
      final restore = LocalMutationOutboxData(
        id: 2,
        clientMutationId: pocketPolicyOutboxId(userId: 'u1', expenseRef: 'e9'),
        entityType: pocketAssignmentEntityType,
        entityId: 'e9:policy',
        operation: pocketAssignmentOperation,
        payloadJson: jsonEncode(
          buildPocketPolicyRestorePayload(
            userId: 'u1',
            expenseId: 'e9',
            localRevision: 3,
          ),
        ),
        createdAt: month,
        updatedAt: month,
        attemptCount: 0,
        status: localMutationStatusQueued,
        lastError: null,
        retryAfter: null,
      );
      final policies = pendingPocketPoliciesFromOutbox([
        create,
        restore,
      ], userId: 'u1');
      expect(policies, hasLength(2));
      expect(policies.first.isExplicitOnly, isTrue);
      expect(
        policies.first.belongsTo(
          householdId: 'space-1',
          start: month,
          end: DateTime(2027, 1, 1),
        ),
        isTrue,
      );
      expect(policies.last.isExplicitOnly, isFalse);
      expect(
        pendingPocketAssignmentsFromOutbox([restore], userId: 'u1'),
        isEmpty,
        reason: 'a restore is not a Pocket decision',
      );
    });

    test('a restore is sent as a policy change', () async {
      Map<String, dynamic>? sent;
      await dispatchPocketAssignmentRequest(
        (params) async {
          sent = params;
          return {'success': true};
        },
        buildPocketPolicyRestorePayload(
          userId: 'u1',
          expenseId: 'e9',
          localRevision: 3,
        ),
      );
      expect((sent!['p_changes'] as List).single, {
        'expenseId': 'e9',
        'membershipPolicy': 'automatic',
      });
    });

    test('a pending save with a Pocket counts only there, at once', () {
      var state = foodState();
      for (var run = 0; run < 3; run++) {
        state = applyLocalV2PocketSpend(
          state: state,
          expenses: [expense('optimistic_new', 1500, category: 'food')],
          pendingAssignments: [
            include('optimistic_new', pocketId: 'lineage-h'),
          ],
          pendingPolicies: [policy],
          promoteEveryPocket: true,
          rates: const {'EUR': 1.0},
        );
      }
      final spent = {for (final p in state.saved) p.id: p.spent};
      expect(spent, {'food': 20, 'life': 20, 'holiday': 15});
      expect(
        state.assignments,
        hasLength(1),
        reason: 'repeated overlays never accumulate pending entries',
      );
      expect(state.membershipPolicies, hasLength(1));
    });

    test('a pending foreign expense without a rate stays a member and is '
        'reported, never counted', () {
      final state = applyLocalV2PocketSpend(
        state: foodState(),
        expenses: [
          expense('optimistic_new', 1500, currency: 'JPY', category: 'food'),
          expense('optimistic_myr', 4000, currency: 'MYR', category: 'travel'),
        ],
        pendingAssignments: [
          include('optimistic_new', pocketId: 'lineage-h'),
          include('optimistic_myr', pocketId: 'lineage-h'),
        ],
        pendingPolicies: [policy],
        promoteEveryPocket: true,
        rates: const {'EUR': 1.0, 'MYR': 4.0},
      );
      final holiday = state.saved.singleWhere((p) => p.id == 'holiday');
      expect(holiday.spent, 10, reason: 'MYR 40.00 at 1/4 only');
      expect(holiday.pendingFxMissingCount, 1);
      expect(holiday.pendingFxEstimatedCount, 1);
      expect(holiday.hasIncompleteConversion, isTrue);
      expect(holiday.missingConversionCount, 1);
    });

    test('policies survive the state cache', () {
      final restored = PocketsState.fromCacheJson(
        foodState().copyWith(membershipPolicies: [policy]).toCacheJson(),
      );
      expect(restored.assignmentIndex.isExplicitOnly('optimistic_new'), isTrue);
      expect(restored.membershipPolicies.single.isPending, isTrue);
    });
  });

  group('membership policy changes (review follow-up)', () {
    PocketEnvelope pocket(
      String id, {
      double spent = 0,
      int? serverCents,
      String mode = 'legacy',
    }) => PocketEnvelope(
      id: id,
      name: id,
      budgetAmountCents: 10000,
      spent: spent,
      currency: 'EUR',
      rolloverGroupId: 'lineage-$id',
      lastUpdated: month,
      serverSpentCents: serverCents ?? (spent * 100).round(),
      calculationMode: mode,
    );
    const explicitE1 = PocketMembershipPolicy(
      expenseId: 'e1',
      isExplicitOnly: true,
    );
    const restoreE1 = PocketMembershipPolicy(
      expenseId: 'e1',
      isExplicitOnly: false,
      isPending: true,
    );

    test('a pending restore counts the expense by category at once', () {
      int spend(List<PocketMembershipPolicy> local) => resolveV2PocketSpend(
        envelopeRow: const {
          'rollover_group_id': 'lineage-food',
          'currency': 'EUR',
          'spent_cents': 2000,
        },
        categories: const {'food'},
        nativeExpenses: [expense('e1', 1500, category: 'food')],
        pendingLocalExpenseIds: const {},
        assignments: PocketAssignmentIndex.from(const [], policies: local),
        serverAssignments: PocketAssignmentIndex.from(
          const [],
          policies: const [explicitE1],
        ),
        rates: const {'EUR': 1.0},
        deltaOnly: true,
      );
      expect(spend(const [explicitE1]), 2000);
      expect(spend(const [explicitE1, restoreE1]), 3500);
    });

    PocketAssignment pendingDecision(
      String pocketId,
      PocketAssignmentState state,
      int revision, {
      String expenseId = 'e1',
    }) => PocketAssignment(
      expenseId: expenseId,
      pocketId: pocketId,
      state: state,
      revision: revision,
      isPending: true,
    );
    PocketMembershipPolicy pendingRestore(int revision) =>
        PocketMembershipPolicy(
          expenseId: 'e1',
          isExplicitOnly: false,
          isPending: true,
          revision: revision,
        );

    test('a pending Track automatically clears earlier decisions only', () {
      final confirmed = [
        include('e1', pending: false, pocketId: 'lineage-holiday'),
        const PocketAssignment(
          expenseId: 'e1',
          pocketId: 'lineage-food',
          state: PocketAssignmentState.exclude,
        ),
        include('e10', pending: false, pocketId: 'lineage-holiday'),
      ];
      final later = PocketAssignmentIndex.from(
        [
          ...confirmed,
          pendingDecision('lineage-x', PocketAssignmentState.include, 7),
        ],
        policies: [explicitE1, pendingRestore(5)],
      );
      expect(
        later.stateFor('e1', 'lineage-holiday'),
        PocketAssignmentState.automatic,
      );
      expect(
        later.stateFor('e1', 'lineage-food'),
        PocketAssignmentState.automatic,
      );
      expect(
        later.stateFor('e1', 'lineage-x'),
        PocketAssignmentState.include,
        reason: 'chosen after the restore',
      );
      expect(later.isExplicitOnly('e1'), isTrue);
      expect(
        later.stateFor('e10', 'lineage-holiday'),
        PocketAssignmentState.include,
      );

      final earlier = PocketAssignmentIndex.from(
        [
          ...confirmed,
          pendingDecision('lineage-x', PocketAssignmentState.include, 3),
        ],
        policies: [explicitE1, pendingRestore(5)],
      );
      expect(
        earlier.stateFor('e1', 'lineage-x'),
        PocketAssignmentState.automatic,
      );
      expect(earlier.isExplicitOnly('e1'), isFalse);
    });

    test('a pending inclusion moves the expense to that Pocket only', () {
      final index = PocketAssignmentIndex.from(
        [
          include('e1', pending: false, pocketId: 'lineage-holiday'),
          include('e2', pending: false, pocketId: 'lineage-holiday'),
          pendingDecision('lineage-food', PocketAssignmentState.include, 4),
          pendingDecision(
            'lineage-gifts',
            PocketAssignmentState.include,
            6,
            expenseId: 'e3',
          ),
        ],
        policies: const [explicitE1],
      );
      expect(index.includedPocketIdsFor('e1'), {'lineage-food'});
      expect(index.isExplicitOnly('e1'), isTrue);
      expect(index.includedPocketIdsFor('e2'), {'lineage-holiday'});
      expect(index.isExplicitOnly('e2'), isFalse);
      expect(
        index.isExplicitOnly('e3'),
        isTrue,
        reason: 'an explicit add of an automatically tracked expense',
      );
    });

    test('a pending Track automatically moves the expense from its explicit '
        'Pocket to its category Pocket, counted once', () {
      final state = PocketsState.initial().copyWith(
        isLoading: false,
        periodMonth: month,
        currency: 'EUR',
        saved: [
          pocket('food', spent: 20, mode: 'v2'),
          pocket('holiday', spent: 15, mode: 'v2'),
        ],
        envelopeCategories: const {
          'food': ['food'],
          'holiday': [],
        },
        assignments: [
          include('e1', pending: false, pocketId: 'lineage-holiday'),
        ],
        membershipPolicies: const [explicitE1],
      );
      final updated = applyLocalV2PocketSpend(
        state: state,
        expenses: [expense('e1', 1500, category: 'food')],
        pendingAssignments: const [],
        pendingPolicies: [pendingRestore(5)],
        promoteEveryPocket: true,
        rates: const {'EUR': 1.0},
      );
      final spent = {for (final p in updated.saved) p.id: p.spent};
      expect(spent, {'food': 35, 'holiday': 0});
      expect(
        updated.assignmentIndex.stateFor('e1', 'lineage-holiday'),
        PocketAssignmentState.automatic,
      );
      expect(updated.assignmentIndex.isExplicitOnly('e1'), isFalse);
    });

    test('a pending explicit add moves an automatically tracked expense out '
        'of both category Pockets at once', () {
      final state = PocketsState.initial().copyWith(
        isLoading: false,
        periodMonth: month,
        currency: 'EUR',
        saved: [
          pocket('food', spent: 15, mode: 'v2'),
          pocket('home', spent: 15, mode: 'v2'),
          pocket('gifts', spent: 0, mode: 'v2'),
        ],
        envelopeCategories: const {
          'food': ['food'],
          'home': ['food'],
          'gifts': [],
        },
      );
      final updated = applyLocalV2PocketSpend(
        state: state,
        expenses: [expense('e1', 1500, category: 'food')],
        pendingAssignments: [
          pendingDecision('lineage-gifts', PocketAssignmentState.include, 5),
        ],
        rates: const {'EUR': 1.0},
      );
      final spent = {for (final p in updated.saved) p.id: p.spent};
      expect(spent, {'food': 0, 'home': 0, 'gifts': 15});
    });

    test('a pending switch moves an explicit expense between Pockets', () {
      final state = PocketsState.initial().copyWith(
        isLoading: false,
        periodMonth: month,
        currency: 'EUR',
        saved: [
          pocket('holiday', spent: 15, mode: 'v2'),
          pocket('gifts', spent: 0, mode: 'v2'),
        ],
        envelopeCategories: const {'holiday': [], 'gifts': []},
        assignments: [
          include('e1', pending: false, pocketId: 'lineage-holiday'),
        ],
        membershipPolicies: const [explicitE1],
      );
      final updated = applyLocalV2PocketSpend(
        state: state,
        expenses: [expense('e1', 1500, category: 'food')],
        pendingAssignments: [
          pendingDecision('lineage-gifts', PocketAssignmentState.include, 5),
        ],
        promoteEveryPocket: true,
        rates: const {'EUR': 1.0},
      );
      final spent = {for (final p in updated.saved) p.id: p.spent};
      expect(spent, {'holiday': 0, 'gifts': 15});
    });

    test('decisions of one expense merge in the order the user made them', () {
      final includeB = pocketDecisionChange('b', PocketAssignmentState.include);
      final includeC = pocketDecisionChange('c', PocketAssignmentState.include);
      final excludeA = pocketDecisionChange('a', PocketAssignmentState.exclude);
      final includeD = pocketDecisionChange('d', PocketAssignmentState.include);
      var batch = mergePocketMembershipChanges(const [], includeB);
      expect(batch, [includeB]);
      batch = mergePocketMembershipChanges(batch, includeC);
      expect(batch, [includeC], reason: 'one explicit Pocket');
      batch = mergePocketMembershipChanges(batch, excludeA);
      expect(batch, [includeC, excludeA]);
      batch = mergePocketMembershipChanges(batch, pocketRestoreChange);
      expect(batch, [pocketRestoreChange]);
      batch = mergePocketMembershipChanges(batch, includeD);
      expect(batch, [pocketRestoreChange, includeD]);
      batch = mergePocketMembershipChanges(
        batch,
        pocketDecisionChange('d', PocketAssignmentState.automatic),
      );
      expect(batch, [
        pocketRestoreChange,
        pocketDecisionChange('d', PocketAssignmentState.automatic),
      ]);
    });

    test(
      'a queued batch is one ordered request and survives a restart',
      () async {
        final payload = buildPocketMembershipPayload(
          userId: 'u1',
          expenseId: 'optimistic_e1',
          clientSaveKey: 'key-1',
          changes: [
            pocketRestoreChange,
            pocketDecisionChange(
              'lineage-gifts',
              PocketAssignmentState.include,
            ),
          ],
          localRevision: 9,
        );
        Map<String, dynamic>? sent;
        await dispatchPocketAssignmentRequest((params) async {
          sent = params;
          return {'success': true};
        }, payload);
        expect(sent!['p_mutation_id'], 'pocket-policy:u1:optimistic_e1:9');
        expect(sent!['p_changes'], [
          {'clientSaveKey': 'key-1', 'membershipPolicy': 'automatic'},
          {
            'clientSaveKey': 'key-1',
            'pocketId': 'lineage-gifts',
            'state': 'include',
          },
        ]);

        final row = LocalMutationOutboxData(
          id: 3,
          clientMutationId: pocketPolicyOutboxId(
            userId: 'u1',
            expenseRef: 'e1',
          ),
          entityType: pocketAssignmentEntityType,
          entityId: 'e1:policy',
          operation: pocketAssignmentOperation,
          payloadJson: jsonEncode(
            buildPocketMembershipPayload(
              userId: 'u1',
              expenseId: 'e1',
              changes: [
                pocketRestoreChange,
                pocketDecisionChange(
                  'lineage-gifts',
                  PocketAssignmentState.include,
                ),
              ],
              localRevision: 9,
            ),
          ),
          createdAt: month,
          updatedAt: month,
          attemptCount: 0,
          status: localMutationStatusQueued,
          lastError: null,
          retryAfter: null,
        );
        final index = PocketAssignmentIndex.from(
          [
            include('e1', pending: false, pocketId: 'lineage-holiday'),
            ...pendingPocketAssignmentsFromOutbox([row], userId: 'u1'),
          ],
          policies: [
            explicitE1,
            ...pendingPocketPoliciesFromOutbox([row], userId: 'u1'),
          ],
        );
        expect(index.includedPocketIdsFor('e1'), {'lineage-gifts'});
        expect(index.isExplicitOnly('e1'), isTrue);
      },
    );

    test('promotion leaves a locally legacy Pocket to the local feed', () {
      // The feed recomputation already counted a pending edit (25.00); the
      // server value (20.00) predates it.
      final state = PocketsState.initial().copyWith(
        isLoading: false,
        periodMonth: month,
        currency: 'EUR',
        saved: [
          pocket('food', spent: 25, serverCents: 2000),
          pocket('holiday', serverCents: 0),
        ],
        envelopeCategories: const {
          'food': ['food'],
          'holiday': [],
        },
      );
      final updated = applyLocalV2PocketSpend(
        state: state,
        expenses: [expense('optimistic_new', 1200, category: 'food')],
        pendingAssignments: [
          include('optimistic_new', pocketId: 'lineage-holiday'),
        ],
        pendingPolicies: [
          PocketMembershipPolicy(
            expenseId: 'optimistic_new',
            isExplicitOnly: true,
            isPending: true,
            date: DateTime(2026, 12, 10),
          ),
        ],
        promoteEveryPocket: true,
        rates: const {'EUR': 1.0},
      );
      final spent = {for (final p in updated.saved) p.id: p.spent};
      expect(spent, {'food': 25, 'holiday': 12});
    });

    test('a settling restore holds only the Pockets its expense can join', () {
      final state = PocketsState.initial().copyWith(
        isLoading: false,
        periodMonth: month,
        currency: 'EUR',
        saved: [
          pocket('food', spent: 20, mode: 'v2'),
          pocket('travel', spent: 10, mode: 'v2'),
        ],
        envelopeCategories: const {
          'food': ['food'],
          'travel': ['travel'],
        },
        // The restore just left the outbox; the next read confirms it.
        membershipPolicies: const [explicitE1, restoreE1],
      );
      final updated = applyLocalV2PocketSpend(
        state: state,
        expenses: [
          expense('e1', 1500, category: 'food'),
          expense('optimistic_trip', 1000, category: 'travel'),
        ],
        pendingAssignments: const [],
        promoteEveryPocket: true,
        rates: const {'EUR': 1.0},
      );
      final spent = {for (final p in updated.saved) p.id: p.spent};
      expect(spent, {'food': 20, 'travel': 20});
    });

    test('a held save stays explicit-only but is marked held', () {
      final policies = pendingPocketPoliciesFromOutbox([
        createRow(localMutationStatusNeedsReview, {
          'userId': 'u1',
          'pocketId': 'lineage-g',
          'date': '2026-12-10',
        }),
        createRow(localMutationStatusQueued, {
          'userId': 'u1',
          'pocketId': 'lineage-g',
          'date': '2026-12-11',
        }, entityId: 'optimistic_other'),
      ], userId: 'u1');
      expect(
        [for (final p in policies) (p.isExplicitOnly, p.isHeld)],
        [(true, true), (true, false)],
      );
      final cached = PocketMembershipPolicy.fromJson(policies.first.toJson())!;
      expect(cached.isHeld, isTrue);
      expect(cached.isPending, isTrue);
    });
  });
}
