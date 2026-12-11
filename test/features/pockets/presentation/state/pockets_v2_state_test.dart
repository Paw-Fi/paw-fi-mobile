import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/pockets/data/pocket_assignment_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';

void main() {
  final month = DateTime(2026, 12, 1);
  ExpenseEntry expense(
    String id,
    int cents, {
    String category = 'groceries',
    String currency = 'USD',
    int multiplier = 1,
  }) => ExpenseEntry(
    id: id,
    date: DateTime(2026, 12, 10),
    createdAt: month,
    amountCents: cents,
    currency: currency,
    category: category,
    analyticsSpendingMultiplier: multiplier,
  );
  PocketAssignment decision(
    String expenseId,
    PocketAssignmentState state, {
    bool pending = false,
    String pocketId = 'lineage-g',
  }) => PocketAssignment(
    expenseId: expenseId,
    pocketId: pocketId,
    state: state,
    isPending: pending,
  );

  group('resolveV2PocketSpend', () {
    final baseRow = <String, dynamic>{
      'id': 'env-g',
      'rollover_group_id': 'lineage-g',
      'currency': 'USD',
      'currency_tracking': 'base',
      'calculation_mode': 'v2',
      'spent_cents': 99999,
    };
    final rows = [
      expense('a', 4000),
      expense('b', 2500, category: 'travel'),
      expense('c', 1500, multiplier: -1),
      expense('d', 7000, currency: 'EUR'),
    ];

    test(
      'without decisions equals category matching in the Pocket currency',
      () {
        final spent = resolveV2PocketSpend(
          envelopeRow: baseRow,
          categories: {'groceries'},
          nativeExpenses: rows,
          pendingLocalExpenseIds: const {},
          assignments: PocketAssignmentIndex.empty,
          serverAssignments: PocketAssignmentIndex.empty,
          rates: const {},
        );
        expect(spent, 4000 - 1500, reason: 'refunds reduce spending');
      },
    );

    test('pending include and exclude apply immediately, counted once', () {
      final index = PocketAssignmentIndex.from([
        decision('b', PocketAssignmentState.include, pending: true),
        decision('a', PocketAssignmentState.include, pending: true),
        decision('c', PocketAssignmentState.exclude, pending: true),
      ]);
      // With an inclusion the server value (groceries 40.00 - refund 15.00)
      // is the base and only pending decisions change it.
      final spent = resolveV2PocketSpend(
        envelopeRow: {...baseRow, 'spent_cents': 2500},
        categories: {'groceries'},
        nativeExpenses: rows,
        pendingLocalExpenseIds: const {},
        assignments: index,
        serverAssignments: PocketAssignmentIndex.empty,
        rates: const {},
      );
      expect(spent, 4000 + 2500);
    });

    test('a foreign inclusion in a base Pocket adds its estimate, never an '
        'invented value', () {
      final index = PocketAssignmentIndex.from([
        decision('d', PocketAssignmentState.include, pending: true),
      ]);
      int spentWith(Map<String, double> rates) => resolveV2PocketSpend(
        envelopeRow: {...baseRow, 'spent_cents': 2500},
        categories: {'groceries'},
        nativeExpenses: rows,
        pendingLocalExpenseIds: const {},
        assignments: index,
        serverAssignments: PocketAssignmentIndex.empty,
        rates: rates,
      );
      // EUR 70.00 at 1 / 0.8 = USD 87.50.
      expect(spentWith(const {'USD': 1.0, 'EUR': 0.8}), 2500 + 8750);
      expect(spentWith(const {}), 2500, reason: 'no rate, no estimate');
    });

    test('server forecasts count by category in base Pockets', () {
      final spent = resolveV2PocketSpend(
        envelopeRow: baseRow,
        categories: {'groceries'},
        nativeExpenses: const [],
        projectedRows: const [
          {
            'id': 'p1',
            'category': 'groceries',
            'currency': 'USD',
            'amount_cents': 800,
          },
          {
            'id': 'p2',
            'category': 'travel',
            'currency': 'USD',
            'amount_cents': 900,
          },
        ],
        pendingLocalExpenseIds: const {},
        assignments: PocketAssignmentIndex.empty,
        serverAssignments: PocketAssignmentIndex.empty,
        rates: const {},
      );
      expect(spent, 800);
    });

    test('all-currency Pockets keep the server conversion and estimate only '
        'pending changes', () {
      final allRow = {
        ...baseRow,
        'currency': 'EUR',
        'currency_tracking': 'all',
        'spent_cents': 5000,
        'rollover_group_id': 'lineage-t',
      };
      final server = PocketAssignmentIndex.from([
        decision('b', PocketAssignmentState.include, pocketId: 'lineage-t'),
      ]);
      final effective = PocketAssignmentIndex.from([
        decision('b', PocketAssignmentState.include, pocketId: 'lineage-t'),
        decision(
          'a',
          PocketAssignmentState.include,
          pocketId: 'lineage-t',
          pending: true,
        ),
      ]);
      final spent = resolveV2PocketSpend(
        envelopeRow: allRow,
        categories: {'holiday'},
        nativeExpenses: [
          ...rows,
          expense('optimistic_new', 1000, category: 'holiday', currency: 'MYR'),
        ],
        pendingLocalExpenseIds: const {'optimistic_new'},
        assignments: effective,
        serverAssignments: server,
        rates: const {'USD': 1.0, 'EUR': 0.8, 'MYR': 4.0},
      );
      // 5000 server + USD 40.00 pending include (3200) + MYR 10.00 offline
      // create (200). The confirmed USD 25.00 inclusion is already in 5000.
      expect(spent, 5000 + 3200 + 200);
    });

    test('a missing rate never adds a 1:1 or zero guess', () {
      final allRow = {
        ...baseRow,
        'currency': 'EUR',
        'currency_tracking': 'all',
        'spent_cents': 5000,
      };
      final spent = resolveV2PocketSpend(
        envelopeRow: allRow,
        categories: {'groceries'},
        nativeExpenses: [expense('optimistic_x', 1000, currency: 'XYZ')],
        pendingLocalExpenseIds: const {'optimistic_x'},
        assignments: PocketAssignmentIndex.empty,
        serverAssignments: PocketAssignmentIndex.empty,
        rates: const {'USD': 1.0, 'EUR': 0.8},
      );
      expect(spent, 5000);
    });
  });

  group('payloads and cache', () {
    test('old payloads parse as legacy Pockets', () {
      final pocket = PocketEnvelope.fromJson({
        'id': 'env',
        'name': 'Groceries',
        'budget_amount_cents': 1000,
        'currency': 'USD',
      });
      expect(pocket.currencyTracking, isNull);
      expect(pocket.usesV2Calculation, isFalse);
      expect(
        pocket.toJson().containsKey('currency_tracking'),
        isFalse,
        reason: 'legacy cache JSON stays byte-compatible',
      );
    });

    test('V2 envelope fields round-trip through the cache', () {
      final pocket = PocketEnvelope.fromJson({
        'id': 'env',
        'name': 'Travel',
        'budget_amount_cents': 1000,
        'currency': 'EUR',
        'currency_tracking': 'all',
        'calculation_mode': 'v2',
        'fx_missing_count': 1,
        'manual_member_count': 2,
      });
      final restored = PocketEnvelope.fromJson(pocket.toJson());
      expect(restored.tracksAllCurrencies, isTrue);
      expect(restored.usesV2Calculation, isTrue);
      expect(restored.hasIncompleteConversion, isTrue);
      expect(restored.manualMemberCount, 2);
      expect(restored.copyWith(spent: 1).currencyTracking, 'all');
    });

    test('state cache keeps features and decisions; older caches default', () {
      final state = PocketsState.initial().copyWith(
        features: const PocketFeatures(
          transactionAssignments: true,
          membersCapable: true,
        ),
        assignments: [decision('a', PocketAssignmentState.exclude)],
      );
      final restored = PocketsState.fromCacheJson(state.toCacheJson());
      expect(restored.features.canAssignTransactions, isTrue);
      expect(
        restored.assignmentIndex.stateFor('a', 'lineage-g'),
        PocketAssignmentState.exclude,
      );
      final legacy = state.toCacheJson()
        ..remove('pocket_features')
        ..remove('pocket_assignments');
      final legacyRestored = PocketsState.fromCacheJson(legacy);
      expect(legacyRestored.features.canAssignTransactions, isFalse);
      expect(legacyRestored.assignments, isEmpty);
    });

    test('snapshots only carry a currency policy the server supplied', () {
      PocketEnvelope pocket({String? tracking}) => PocketEnvelope(
        id: 'env',
        name: 'Travel',
        budgetAmountCents: 1000,
        spent: 0,
        currency: 'EUR',
        lastUpdated: month,
        currencyTracking: tracking,
      );
      Map<String, dynamic> payloadFor(PocketEnvelope value) =>
          (buildPocketsMonthMutationPayload(
                        userId: 'u',
                        scopeType: PocketsScopeType.personal,
                        householdId: null,
                        periodMonth: '2026-12-01',
                        currency: 'EUR',
                        budgetId: null,
                        totalBudgetCents: 1000,
                        pockets: [value],
                        envelopeCategories: const {},
                      )['pockets']
                      as List)
                  .single
              as Map<String, dynamic>;
      expect(payloadFor(pocket()).containsKey('currencyTracking'), isFalse);
      expect(payloadFor(pocket(tracking: 'all'))['currencyTracking'], 'all');
    });
  });

  group('rebuildPocketSpendingFromLocalFeed with V2 Pockets', () {
    test('never replaces a V2 value with category-only arithmetic', () {
      final v2 = PocketEnvelope(
        id: 'env-v2',
        name: 'Travel',
        budgetAmountCents: 10000,
        spent: 55,
        currency: 'USD',
        lastUpdated: month,
        calculationMode: 'v2',
      );
      final legacy = PocketEnvelope(
        id: 'env-legacy',
        name: 'Groceries',
        budgetAmountCents: 10000,
        spent: 0,
        currency: 'USD',
        lastUpdated: month,
      );
      final state = PocketsState.initial().copyWith(
        isLoading: false,
        periodMonth: month,
        currency: 'USD',
        saved: [v2, legacy],
        editing: [v2, legacy],
        envelopeCategories: const {
          'env-v2': ['groceries'],
          'env-legacy': ['groceries'],
        },
        aggregateSpentByEnvelopeId: const {'env-v2': 55},
        unallocatedSpend: 12,
      );
      final rebuilt = rebuildPocketSpendingFromLocalFeed(
        state: state,
        expenses: [expense('a', 4000)],
        isComplete: true,
      );
      final byId = {for (final pocket in rebuilt.saved) pocket.id: pocket};
      expect(byId['env-v2']!.spent, 55, reason: 'V2 value kept');
      expect(byId['env-legacy']!.spent, 40, reason: 'legacy path unchanged');
      expect(rebuilt.unallocatedSpend, 12, reason: 'server unassigned kept');
    });
  });

  group('assignment outbox', () {
    LocalMutationOutboxData row(String status, Map<String, dynamic> payload) =>
        LocalMutationOutboxData(
          id: 1,
          clientMutationId: 'slot',
          entityType: pocketAssignmentEntityType,
          entityId: 'e:p',
          operation: pocketAssignmentOperation,
          payloadJson: jsonEncode(payload),
          createdAt: month,
          updatedAt: month,
          attemptCount: 0,
          status: status,
          lastError: null,
          retryAfter: null,
        );
    final payload = buildPocketAssignmentPayload(
      userId: 'u1',
      expenseId: 'optimistic_1',
      clientSaveKey: 'mobile:optimistic_1',
      pocketId: 'lineage-g',
      state: PocketAssignmentState.include,
      previousState: PocketAssignmentState.automatic,
      localRevision: 7,
    );

    test('payload carries a unique request id per decision and a save key', () {
      expect(
        payload['requestMutationId'],
        'pocket-assignment:u1:optimistic_1:lineage-g:7',
      );
      expect(payload['clientSaveKey'], 'mobile:optimistic_1');
    });

    test('only unresolved rows of the same user are pending decisions', () {
      final pending = pendingPocketAssignmentsFromOutbox([
        row(localMutationStatusQueued, payload),
        row(localMutationStatusFailed, payload),
        row(localMutationStatusSynced, payload),
        row(localMutationStatusCancelled, payload),
        row(localMutationStatusQueued, {...payload, 'userId': 'u2'}),
      ], userId: 'u1');
      expect(pending, hasLength(2));
      expect(pending.first.isPending, isTrue);
      expect(pending.first.state, PocketAssignmentState.include);
    });

    test('dispatch maps server outcomes to outbox semantics', () async {
      Map<String, dynamic>? sent;
      await dispatchPocketAssignmentRequest((params) async {
        sent = params;
        return {'success': true};
      }, payload);
      final change = (sent!['p_changes'] as List).single as Map;
      expect(change['clientSaveKey'], 'mobile:optimistic_1');
      expect(change.containsKey('expenseId'), isFalse);

      await expectLater(
        dispatchPocketAssignmentRequest(
          (_) async => {
            'success': false,
            'code': 'TRANSACTION_PENDING',
            'retryable': true,
          },
          payload,
        ),
        throwsA(isA<DeferredLocalMutationException>()),
      );
      await expectLater(
        dispatchPocketAssignmentRequest(
          (_) async => {'success': false, 'code': 'CURRENCY_POLICY'},
          payload,
        ),
        throwsA(isA<NonRetryableLocalMutationException>()),
      );
      await expectLater(
        dispatchPocketAssignmentRequest(
          (_) async => throw StateError('offline'),
          payload,
        ),
        throwsA(isA<StateError>()),
        reason: 'transport failures stay retryable',
      );
    });
  });
}
