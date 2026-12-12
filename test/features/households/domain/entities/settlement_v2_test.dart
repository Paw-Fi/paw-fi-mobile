import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/households/domain/entities/settlement_v2.dart';
import 'package:moneko/features/households/presentation/utils/settlement_breakdown_display.dart';

String _snapshotToken(String character) =>
    'v1:${List<String>.filled(64, character).join()}';

// A households_get_settlement_calculation_v3 response for the pair (me, alex).
Map<String, dynamic> _serverSnapshot({
  String currency = 'EUR',
  int splitToCents = 0,
  int splitFromCents = 0,
  int paidToCents = 0,
  int paidFromCents = 0,
  required int netCents,
  required List<Map<String, dynamic>> rows,
}) {
  return {
    'snapshot_version': 1,
    'snapshot_token': _snapshotToken('c'),
    'household_id': 'household-1',
    'member_user_id': 'alex',
    'currency': currency,
    'split_to_cents': splitToCents,
    'split_from_cents': splitFromCents,
    'paid_to_cents': paidToCents,
    'paid_from_cents': paidFromCents,
    'net_cents': netCents,
    'rows': rows,
  };
}

// A transaction row as the server sends it since
// 20260717100500_fix_settlement_breakdown_parent_metadata.sql: the parent
// transaction total, and the share its split adds to the pair's balance.
Map<String, dynamic> _transactionRow(
  String expenseId,
  String direction, {
  required int total,
  required int share,
}) {
  return {
    'direction': direction,
    'expense_id': expenseId,
    'split_group_id': 'group-$expenseId',
    'split_line_id': 'line-$expenseId',
    'expense_date': '2026-12-01T18:30:00+00:00',
    'expense_description': expenseId,
    'expense_category': 'Other',
    'expense_raw_text': expenseId,
    'expense_type': 'expense',
    'total_amount_cents': total,
    'remaining_amount_cents': share,
  };
}

// The source-free row with which the server reconciles payments with the
// transaction shares.
Map<String, dynamic> _adjustmentRow(String direction, int amountCents) {
  return {
    'direction': direction,
    'expense_id': null,
    'split_group_id': null,
    'split_line_id': null,
    'expense_date': '1970-01-01T00:00:00+00:00',
    'expense_description': 'Settlement adjustment',
    'expense_category': null,
    'expense_raw_text': null,
    'expense_type': 'adjustment',
    'total_amount_cents': amountCents,
    'remaining_amount_cents': amountCents,
  };
}

// Every server snapshot reconciles its components to the net, and its signed
// row shares add up to the net, so the breakdown page shows no unexplained
// adjustment.
void _expectServerConsistent(SettlementCalculationV3 calculation) {
  final splitCents = calculation.splitToCents - calculation.splitFromCents;
  final paidCents = calculation.paidToCents - calculation.paidFromCents;
  expect(splitCents - paidCents, calculation.netCents);
  expect(
    calculateSettlementBreakdownAdjustmentCents(
      fallbackNetCents: calculation.netCents,
      rows: calculation.rows,
    ),
    0,
  );
}

void main() {
  group('SettlementPairwiseBalance', () {
    test('fromJson parses signed pairwise balance values', () {
      final balance = SettlementPairwiseBalance.fromJson({
        'other_user_id': 'user_b',
        'currency': 'usd',
        'split_to_cents': 30000,
        'split_from_cents': 0,
        'paid_to_cents': 0,
        'paid_from_cents': 0,
        'net_cents': 30000,
      });

      expect(balance.otherUserId, 'user_b');
      expect(balance.currency, 'USD');
      expect(balance.splitToCents, 30000);
      expect(balance.splitFromCents, 0);
      expect(balance.paidToCents, 0);
      expect(balance.paidFromCents, 0);
      expect(balance.netCents, 30000);
      expect(balance.youOweCents, 30000);
      expect(balance.youAreOwedCents, 0);
    });

    test('rejects fractional and negative component cents', () {
      final valid = <String, dynamic>{
        'other_user_id': 'user_b',
        'currency': 'USD',
        'split_to_cents': 30000,
        'split_from_cents': 0,
        'paid_to_cents': 0,
        'paid_from_cents': 0,
        'net_cents': 30000,
      };

      expect(
        () => SettlementPairwiseBalance.fromJson({
          ...valid,
          'split_to_cents': 30000.5,
        }),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => SettlementPairwiseBalance.fromJson({
          ...valid,
          'paid_from_cents': -1,
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects a net that does not reconcile to its components', () {
      expect(
        () => SettlementPairwiseBalance.fromJson({
          'other_user_id': 'user_b',
          'currency': 'USD',
          'split_to_cents': 10000,
          'split_from_cents': 2500,
          'paid_to_cents': 1000,
          'paid_from_cents': 500,
          'net_cents': 6999,
        }),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('SettlementBreakdownRowV2', () {
    test('fromJson parses canonical breakdown row values', () {
      final row = SettlementBreakdownRowV2.fromJson({
        'direction': 'you_owe',
        'expense_id': 'expense_1',
        'split_group_id': 'group_1',
        'split_line_id': 'line_1',
        'expense_date': '2026-01-12T00:00:00.000Z',
        'expense_description': 'Dinner',
        'expense_category': 'Food',
        'expense_raw_text': 'Dinner at cafe',
        'expense_type': 'expense',
        'total_amount_cents': 5000,
        'remaining_amount_cents': 2500,
      });

      expect(row.direction, SettlementBreakdownDirectionV2.youOwe);
      expect(row.expenseId, 'expense_1');
      expect(row.splitGroupId, 'group_1');
      expect(row.splitLineId, 'line_1');
      expect(row.expenseDescription, 'Dinner');
      expect(row.expenseCategory, 'Food');
      expect(row.expenseRawText, 'Dinner at cafe');
      expect(row.expenseType, 'expense');
      expect(row.totalAmountCents, 5000);
      expect(row.remainingAmountCents, 2500);
      expect(row.isAdjustment, isFalse);
    });

    test('fromJson allows synthetic adjustment rows', () {
      final row = SettlementBreakdownRowV2.fromJson({
        'direction': 'you_owe',
        'expense_id': null,
        'split_group_id': null,
        'split_line_id': null,
        'expense_date': '2026-04-17T00:00:00.000Z',
        'expense_description': 'Settlement adjustment',
        'expense_category': null,
        'expense_raw_text': null,
        'expense_type': 'adjustment',
        'total_amount_cents': 1640415,
        'remaining_amount_cents': 1640415,
      });

      expect(row.expenseId, isNull);
      expect(row.splitGroupId, isNull);
      expect(row.splitLineId, isNull);
      expect(row.expenseType, 'adjustment');
      expect(row.isAdjustment, isTrue);
      expect(row.kind, SettlementBreakdownKindV2.adjustment);
      expect(row.isSynthetic, isTrue);
    });

    test('fromJson parses a source-free legacy carryover distinctly', () {
      final row = SettlementBreakdownRowV2.fromJson({
        'direction': 'they_owe_you',
        'expense_id': null,
        'split_group_id': null,
        'split_line_id': null,
        'expense_date': '2026-07-16T00:00:00.000Z',
        'expense_description': 'Balance carried forward',
        'expense_category': null,
        'expense_raw_text': null,
        'expense_type': 'legacy_carryover',
        'total_amount_cents': 3912,
        'remaining_amount_cents': 3912,
      });

      expect(row.kind, SettlementBreakdownKindV2.legacyCarryover);
      expect(row.isLegacyCarryover, isTrue);
      expect(row.isAdjustment, isFalse);
      expect(row.isSynthetic, isTrue);
      expect(row.expenseId, isNull);
    });

    test('fromJson rejects a carryover tied to a transaction source', () {
      expect(
        () => SettlementBreakdownRowV2.fromJson({
          'direction': 'you_owe',
          'expense_id': 'expense-1',
          'split_group_id': null,
          'split_line_id': null,
          'expense_date': '2026-07-16T00:00:00.000Z',
          'expense_type': 'legacy_carryover',
          'total_amount_cents': 100,
          'remaining_amount_cents': 100,
        }),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('SettlementCalculationV3', () {
    test('parses the atomic production net and both obligation directions', () {
      final calculation = SettlementCalculationV3.fromJson({
        'split_to_cents': 11223,
        'split_from_cents': 4612,
        'paid_to_cents': 0,
        'paid_from_cents': 0,
        'net_cents': 6611,
        'rows': [
          {
            'direction': 'you_owe',
            'expense_id': 'cat-food',
            'split_group_id': 'cat-food-group',
            'split_line_id': 'cat-food-line',
            'expense_date': '2026-07-16T00:54:59.202Z',
            'expense_description': 'Wet and dry catfood',
            'expense_category': 'Pets',
            'expense_raw_text': 'Wet and dry catfood',
            'expense_type': 'expense',
            'total_amount_cents': 11223,
            'remaining_amount_cents': 11223,
          },
          {
            'direction': 'they_owe_you',
            'expense_id': 'groceries',
            'split_group_id': 'groceries-group',
            'split_line_id': 'groceries-line',
            'expense_date': '2026-07-16T00:55:42.365Z',
            'expense_description': 'groceries',
            'expense_category': 'Groceries',
            'expense_raw_text': 'groceries',
            'expense_type': 'expense',
            'total_amount_cents': 4612,
            'remaining_amount_cents': 4612,
          },
        ],
      });

      expect(calculation.netCents, 6611);
      expect(calculation.rows, hasLength(2));
      expect(
        calculation.rows.map((row) => row.direction),
        [
          SettlementBreakdownDirectionV2.youOwe,
          SettlementBreakdownDirectionV2.theyOweYou,
        ],
      );
    });

    test('accepts only complete cryptographic snapshot metadata', () {
      final calculation = SettlementCalculationV3.fromJson({
        'snapshot_version': 1,
        'snapshot_token': _snapshotToken('a'),
        'household_id': 'household-1',
        'member_user_id': 'member-1',
        'currency': 'cad',
        'split_to_cents': 11223,
        'split_from_cents': 4612,
        'paid_to_cents': 0,
        'paid_from_cents': 0,
        'net_cents': 6611,
        'rows': const [],
      });

      expect(calculation.hasAuthoritativeSnapshotToken, isTrue);
      expect(calculation.snapshotToken, _snapshotToken('a'));
      expect(calculation.currency, 'CAD');

      expect(
        () => SettlementCalculationV3.fromJson({
          'snapshot_version': 1,
          'snapshot_token': 'v1:not-a-sha256',
          'household_id': 'household-1',
          'member_user_id': 'member-1',
          'currency': 'CAD',
          'net_cents': 0,
          'rows': const [],
        }),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => SettlementCalculationV3.fromJson({
          'snapshot_version': 1,
          'household_id': 'household-1',
          'member_user_id': 'member-1',
          'currency': 'CAD',
          'net_cents': 0,
          'rows': const [],
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects components that do not reconcile to the canonical net', () {
      expect(
        () => SettlementCalculationV3.fromJson({
          'split_to_cents': 11223,
          'split_from_cents': 4612,
          'paid_to_cents': 0,
          'paid_from_cents': 0,
          'net_cents': 6610,
          'rows': const [],
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('requires net_cents so malformed data cannot look settled', () {
      expect(
        () => SettlementCalculationV3.fromJson({'rows': const []}),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects fractional or non-finite canonical net cents', () {
      expect(
        () => SettlementCalculationV3.fromJson({
          'net_cents': 66.11,
          'rows': const [],
        }),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => SettlementCalculationV3.fromJson({
          'net_cents': double.infinity,
          'rows': const [],
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('filters deleted rows and removes their signed gross contribution',
        () {
      final calculation = SettlementCalculationV3(
        netCents: 6611,
        rows: [
          SettlementBreakdownRowV2(
            direction: SettlementBreakdownDirectionV2.youOwe,
            expenseId: 'deleted-expense',
            expenseDate: DateTime(2026, 7, 16),
            totalAmountCents: 11223,
            remainingAmountCents: 11223,
          ),
          SettlementBreakdownRowV2(
            direction: SettlementBreakdownDirectionV2.theyOweYou,
            expenseId: 'kept-expense',
            expenseDate: DateTime(2026, 7, 16),
            totalAmountCents: 4612,
            remainingAmountCents: 4612,
          ),
        ],
      );

      final filtered = calculation.excludingExpenseIds({'deleted-expense'});

      expect(filtered.netCents, -4612);
      expect(filtered.rows.single.expenseId, 'kept-expense');
    });

    test('deleting a partially paid row preserves the immutable payment', () {
      // Alex paid a 100.00 dinner split 50/50 and I paid 20.00 of my 50.00
      // share. The server never clips a share by payments: the payment is
      // the source-free adjustment row.
      final calculation = SettlementCalculationV3.fromJson(
        _serverSnapshot(
          splitToCents: 5000,
          paidToCents: 2000,
          netCents: 3000,
          rows: [
            _transactionRow('dinner', 'you_owe', total: 10000, share: 5000),
            _adjustmentRow('they_owe_you', 2000),
          ],
        ),
      );
      _expectServerConsistent(calculation);

      final filtered = calculation.excludingExpenseIds({'dinner'});

      // The 20.00 payment stays in the ledger and is now owed back to me.
      expect(filtered.netCents, -2000);
      expect(filtered.splitToCents, 0);
      expect(filtered.paidToCents, 2000);
      expect(filtered.rows.single.isAdjustment, isTrue);
      expect(filtered.rows.single.remainingAmountCents, 2000);
      _expectServerConsistent(filtered);
    });

    test('tombstone filtering preserves an unrelated backend adjustment', () {
      final calculation = SettlementCalculationV3(
        // Visible row net is 6,611 and the backend has a separate 100-cent
        // adjustment that must survive removing one deleted row.
        netCents: 6711,
        rows: [
          SettlementBreakdownRowV2(
            direction: SettlementBreakdownDirectionV2.youOwe,
            expenseId: 'deleted-expense',
            expenseDate: DateTime(2026, 7, 16),
            totalAmountCents: 11223,
            remainingAmountCents: 11223,
          ),
          SettlementBreakdownRowV2(
            direction: SettlementBreakdownDirectionV2.theyOweYou,
            expenseId: 'kept-expense',
            expenseDate: DateTime(2026, 7, 16),
            totalAmountCents: 4612,
            remainingAmountCents: 4612,
          ),
        ],
      );

      final filtered = calculation.excludingExpenseIds({'deleted-expense'});

      expect(filtered.netCents, -4512);
      expect(filtered.rows.single.remainingAmountCents, 4612);
    });

    test('a delete removes the pair share, not the parent total', () {
      // Three-way splits: Alex paid a 120.00 dinner (my share 40.00) and I
      // paid 90.00 of groceries (Alex's share 30.00).
      final calculation = SettlementCalculationV3.fromJson(
        _serverSnapshot(
          splitToCents: 4000,
          splitFromCents: 3000,
          netCents: 1000,
          rows: [
            _transactionRow('dinner', 'you_owe', total: 12000, share: 4000),
            _transactionRow(
              'groceries',
              'they_owe_you',
              total: 9000,
              share: 3000,
            ),
          ],
        ),
      );
      _expectServerConsistent(calculation);

      final withoutDinner = calculation.excludingExpenseIds({'dinner'});
      expect(withoutDinner.netCents, -3000);
      expect(withoutDinner.splitToCents, 0);
      expect(withoutDinner.splitFromCents, 3000);
      expect(withoutDinner.rows.single.expenseId, 'groceries');

      final withoutGroceries = calculation.excludingExpenseIds({'groceries'});
      expect(withoutGroceries.netCents, 4000);
      expect(withoutGroceries.splitToCents, 4000);
      expect(withoutGroceries.splitFromCents, 0);
      expect(withoutGroceries.rows.single.expenseId, 'dinner');

      // With both transactions deleted and nothing paid the pair is settled.
      const deletedIds = {'dinner', 'groceries'};
      final withoutBoth = calculation.excludingExpenseIds(deletedIds);
      expect(withoutBoth.netCents, 0);
      expect(withoutBoth.splitToCents, 0);
      expect(withoutBoth.splitFromCents, 0);
      expect(withoutBoth.rows, isEmpty);

      for (final projected in [withoutDinner, withoutGroceries, withoutBoth]) {
        _expectServerConsistent(projected);
        expect(projected.paidToCents, 0);
        expect(projected.paidFromCents, 0);
        expect(projected.householdId, 'household-1');
        expect(projected.memberUserId, 'alex');
        expect(projected.currency, 'EUR');
        // The server token hashes the rows from before the delete.
        expect(projected.hasAuthoritativeSnapshotToken, isFalse);
      }
    });

    test('a partial repayment to me is owed back after the delete', () {
      // I paid 90.00 of groceries split three ways and Alex repaid 10.00 of
      // the 30.00 share.
      final calculation = SettlementCalculationV3.fromJson(
        _serverSnapshot(
          splitFromCents: 3000,
          paidFromCents: 1000,
          netCents: -2000,
          rows: [
            _transactionRow(
              'groceries',
              'they_owe_you',
              total: 9000,
              share: 3000,
            ),
            _adjustmentRow('you_owe', 1000),
          ],
        ),
      );
      _expectServerConsistent(calculation);

      final filtered = calculation.excludingExpenseIds({'groceries'});

      expect(filtered.netCents, 1000);
      expect(filtered.splitFromCents, 0);
      expect(filtered.paidFromCents, 1000);
      expect(filtered.rows.single.isAdjustment, isTrue);
      expect(
        filtered.rows.single.direction,
        SettlementBreakdownDirectionV2.youOwe,
      );
      _expectServerConsistent(filtered);
    });

    test('each currency snapshot removes only its own deleted shares', () {
      final eur = SettlementCalculationV3.fromJson(
        _serverSnapshot(
          splitToCents: 54000,
          netCents: 54000,
          rows: [
            _transactionRow('dinner', 'you_owe', total: 8000, share: 4000),
            _transactionRow('rent', 'you_owe', total: 100000, share: 50000),
          ],
        ),
      );
      final usd = SettlementCalculationV3.fromJson(
        _serverSnapshot(
          currency: 'USD',
          splitFromCents: 30000,
          netCents: -30000,
          rows: [
            _transactionRow(
              'hotel',
              'they_owe_you',
              total: 30000,
              share: 10000,
            ),
            _transactionRow(
              'flight',
              'they_owe_you',
              total: 40000,
              share: 20000,
            ),
          ],
        ),
      );
      const deletedIds = {'dinner', 'hotel'};

      final projectedEur = eur.excludingExpenseIds(deletedIds);
      expect(projectedEur.currency, 'EUR');
      expect(projectedEur.netCents, 50000);
      expect(projectedEur.splitToCents, 50000);
      expect(projectedEur.rows.single.expenseId, 'rent');
      _expectServerConsistent(projectedEur);

      final projectedUsd = usd.excludingExpenseIds(deletedIds);
      expect(projectedUsd.currency, 'USD');
      expect(projectedUsd.netCents, -20000);
      expect(projectedUsd.splitFromCents, 20000);
      expect(projectedUsd.rows.single.expenseId, 'flight');
      _expectServerConsistent(projectedUsd);

      // Deleting another currency's transaction leaves this snapshot, and
      // its settlement token, untouched.
      expect(usd.excludingExpenseIds({'dinner'}), same(usd));
    });
  });

  group('SettlementWriteResultV2', () {
    Map<String, dynamic> appliedResult() => {
          'status': 'applied',
          'replayed': false,
          'client_mutation_id': 'mobile:settlement:1',
          'settlement_event_id': 'event-1',
          'requested_amount_cents': 2500,
          'applied_amount_cents': 2500,
          'pair_balance_before_cents': 6611,
          'pair_balance_after_cents': 4111,
          'current_net_cents': 4111,
          'cleared_pair_balance': false,
          'result_snapshot_token': _snapshotToken('b'),
        };

    test('parses an exact applied response', () {
      final result = SettlementWriteResultV2.fromJson(appliedResult());

      expect(result.status, SettlementWriteStatusV2.applied);
      expect(result.appliedAmountCents, 2500);
      expect(result.pairBalanceAfterCents, 4111);
      expect(result.settlementEventId, 'event-1');
    });

    test('parses terminal conflict without inventing an event', () {
      final result = SettlementWriteResultV2.fromJson({
        'status': 'snapshot_conflict',
        'reason': 'snapshot_changed',
        'replayed': true,
        'client_mutation_id': 'mobile:settlement:2',
        'settlement_event_id': null,
        'requested_amount_cents': 2500,
        'applied_amount_cents': 0,
        'pair_balance_before_cents': 6611,
        'pair_balance_after_cents': 6611,
        'current_net_cents': 6611,
        'cleared_pair_balance': false,
        'result_snapshot_token': _snapshotToken('a'),
      });

      expect(result.status, SettlementWriteStatusV2.snapshotConflict);
      expect(result.replayed, isTrue);
      expect(result.appliedAmountCents, 0);
      expect(result.settlementEventId, isNull);
    });

    test('rejects malformed or internally inconsistent terminal results', () {
      expect(
        () => SettlementWriteResultV2.fromJson({
          ...appliedResult(),
          'applied_amount_cents': 2000,
        }),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => SettlementWriteResultV2.fromJson({
          ...appliedResult(),
          'pair_balance_after_cents': -4111,
          'current_net_cents': -4111,
        }),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => SettlementWriteResultV2.fromJson({
          ...appliedResult(),
          'result_snapshot_token': 'v1:invalid',
        }),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
