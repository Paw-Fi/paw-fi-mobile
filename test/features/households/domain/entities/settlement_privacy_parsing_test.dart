import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';
import 'package:moneko/features/households/domain/entities/settlement_v2.dart';

// Rows and groups exactly as the backend sends them for another member's
// private transaction (supabase/migrations/20261212122000_settlement_privacy.sql).
Map<String, dynamic> _privateRow() => {
  'direction': 'you_owe',
  'expense_id': null,
  'split_group_id': 'group-private',
  'split_line_id': 'line-private',
  'expense_date': '2026-12-02T00:00:00+00:00',
  'expense_description': null,
  'expense_category': null,
  'expense_raw_text': null,
  'expense_type': null,
  'total_amount_cents': 4000,
  'remaining_amount_cents': 4000,
};

Map<String, dynamic> _visibleRow() => {
  'direction': 'you_owe',
  'expense_id': 'expense-full',
  'split_group_id': 'group-full',
  'split_line_id': 'line-full',
  'expense_date': '2026-12-01T18:30:00+00:00',
  'expense_description': 'Weekly groceries',
  'expense_category': 'groceries',
  'expense_raw_text': 'Weekly groceries',
  'expense_type': 'expense',
  'total_amount_cents': 9000,
  'remaining_amount_cents': 3000,
};

void main() {
  test(
    'a private breakdown row parses as a transaction row without metadata',
    () {
      final row = SettlementBreakdownRowV2.fromJson(_privateRow());

      expect(row.isPrivate, isTrue);
      expect(row.isSynthetic, isFalse);
      expect(row.kind, SettlementBreakdownKindV2.transaction);
      expect(row.expenseId, isNull);
      expect(row.expenseDescription, isNull);
      expect(row.expenseRawText, isNull);
      expect(row.totalAmountCents, 4000);
      expect(row.remainingAmountCents, 4000);
      expect(row.expenseDate, DateTime.utc(2026, 12, 2));
    },
  );

  test('visible and synthetic rows are not private', () {
    expect(SettlementBreakdownRowV2.fromJson(_visibleRow()).isPrivate, isFalse);
    final adjustment = SettlementBreakdownRowV2.fromJson({
      ..._privateRow(),
      'split_group_id': null,
      'split_line_id': null,
      'expense_description': 'Settlement adjustment',
      'expense_type': 'adjustment',
    });
    expect(adjustment.isAdjustment, isTrue);
    expect(adjustment.isPrivate, isFalse);
  });

  test(
    'a settlement snapshot with private rows parses and keeps its token',
    () {
      final calculation = SettlementCalculationV3.fromJson({
        'snapshot_version': 1,
        'snapshot_token': 'v1:${'a' * 64}',
        'household_id': 'household',
        'member_user_id': 'owner',
        'currency': 'EUR',
        'split_to_cents': 7000,
        'split_from_cents': 0,
        'paid_to_cents': 0,
        'paid_from_cents': 0,
        'net_cents': 7000,
        'rows': [_privateRow(), _visibleRow()],
      });

      expect(calculation.hasAuthoritativeSnapshotToken, isTrue);
      expect(calculation.rows.where((row) => row.isPrivate), hasLength(1));
      // Removing locally deleted transactions never touches a private row: it
      // has no transaction id the device could have deleted.
      final excluded = calculation.excludingExpenseIds({'expense-full'});
      expect(excluded.rows.single.isPrivate, isTrue);
      expect(excluded.rows.single.remainingAmountCents, 4000);
      // Only the 30.00 share of the deleted 90.00 transaction leaves the
      // balance; the private row's share is still owed.
      expect(excluded.netCents, 4000);
      expect(excluded.splitToCents, 4000);
      expect(excluded.hasAuthoritativeSnapshotToken, isFalse);
    },
  );

  test('a redacted split group parses with only the caller line', () {
    final group = ExpenseSplitGroup.fromJson({
      'id': 'group-private',
      'household_id': 'household',
      'expense_id': 'expense-private',
      'payer_user_id': 'owner',
      'split_type': 'amount',
      'currency': 'EUR',
      'total_amount_cents': 4000,
      'description': null,
      'created_at': '2026-12-02T00:00:00+00:00',
      'updated_at': '2026-12-02T00:00:00+00:00',
      'is_recurring_template': false,
      'recurring_occurrence_id': null,
      'expense_deleted': false,
      'expense_split_lines': [
        {
          'id': 'line-private',
          'split_group_id': 'group-private',
          'user_id': 'me',
          'amount_cents': 4000,
          'percentage': null,
          'shares': null,
          'is_settled': false,
          'settled_at': null,
          'settled_by_user_id': null,
          'settlement_note': null,
          'created_at': '2026-12-02T00:00:00+00:00',
          'updated_at': '2026-12-02T00:00:00+00:00',
        },
      ],
    });

    expect(group.description, isNull);
    expect(group.splitType, SplitType.amount);
    expect(group.totalAmountCents, 4000);
    expect(group.splitLines!.single.userId, 'me');
    expect(group.splitLines!.single.percentage, isNull);
    expect(
      group.splitLines!.fold<int>(0, (sum, line) => sum + line.amountCents!),
      group.totalAmountCents,
    );
  });
}
