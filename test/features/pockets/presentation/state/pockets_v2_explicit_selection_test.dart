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
  });
}
