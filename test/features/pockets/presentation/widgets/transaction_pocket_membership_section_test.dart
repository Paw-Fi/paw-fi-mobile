import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/transaction_pocket_membership_section.dart';

void main() {
  final month = DateTime(2026, 12, 1);
  PocketEnvelope pocket(
    String id,
    String lineage, {
    String currency = 'USD',
    String? tracking,
  }) => PocketEnvelope(
    id: id,
    name: id,
    budgetAmountCents: 10000,
    spent: 0,
    currency: currency,
    rolloverGroupId: lineage,
    currencyTracking: tracking,
    lastUpdated: month,
  );
  final groceries = pocket('Groceries', 'g');
  final fun = pocket('Fun', 'f');
  final travelEur = pocket('Travel', 't', currency: 'EUR', tracking: 'all');
  final rentEur = pocket('Rent', 'r', currency: 'EUR');
  ExpenseEntry expense({
    String category = 'groceries',
    String currency = 'USD',
  }) => ExpenseEntry(
    id: 'e1',
    date: DateTime(2026, 12, 5),
    createdAt: month,
    amountCents: 2500,
    currency: currency,
    category: category,
  );
  PocketsState stateWith(List<PocketAssignment> assignments) =>
      PocketsState.initial().copyWith(
        saved: [groceries, fun, travelEur, rentEur],
        envelopeCategories: const {
          'Groceries': ['groceries'],
          'Fun': ['games'],
        },
        assignments: assignments,
      );

  group('transactionPocketMembershipChanges', () {
    test('adding a non-matching Pocket includes the transaction', () {
      final state = stateWith(const []);
      expect(
        transactionPocketMembershipChanges(
          state: state,
          pockets: [groceries, fun],
          expense: expense(),
          selectedPocketIds: {'g', 'f'},
        ),
        {'f': PocketAssignmentState.include},
        reason: 'Groceries already counts it automatically; no decision',
      );
    });

    test('removing a category member excludes it; a manual member resets', () {
      final state = stateWith(const [
        PocketAssignment(
          expenseId: 'e1',
          pocketId: 'f',
          state: PocketAssignmentState.include,
        ),
      ]);
      expect(
        transactionPocketMembershipChanges(
          state: state,
          pockets: [groceries, fun],
          expense: expense(),
          selectedPocketIds: const {},
        ),
        {
          'g': PocketAssignmentState.exclude,
          'f': PocketAssignmentState.automatic,
        },
      );
    });

    test('adding back an excluded category member clears the exclusion', () {
      final state = stateWith(const [
        PocketAssignment(
          expenseId: 'e1',
          pocketId: 'g',
          state: PocketAssignmentState.exclude,
        ),
      ]);
      expect(
        transactionPocketMembershipChanges(
          state: state,
          pockets: [groceries],
          expense: expense(),
          selectedPocketIds: {'g'},
        ),
        {'g': PocketAssignmentState.automatic},
      );
    });

    test('nothing changes when the selection matches the membership', () {
      final state = stateWith(const []);
      expect(
        transactionPocketMembershipChanges(
          state: state,
          pockets: [groceries, fun],
          expense: expense(),
          selectedPocketIds: {'g'},
        ),
        isEmpty,
      );
    });
  });

  test(
    'every Pocket of the cycle is offered; manual adds convert any currency',
    () {
      final offered = assignablePocketsFor(
        stateWith(const []),
        expense(),
      ).map((pocket) => pocket.id);
      expect(offered, ['Groceries', 'Fun', 'Travel', 'Rent']);
    },
  );

  test('adding a USD expense to a EUR-only Pocket includes it explicitly', () {
    final state = stateWith(const []);
    expect(
      transactionPocketMembershipChanges(
        state: state,
        pockets: [rentEur],
        expense: expense(),
        selectedPocketIds: {'r'},
      ),
      {'r': PocketAssignmentState.include},
    );
  });

  testWidgets('hidden without loading Pockets while decisions are inactive', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: TransactionPocketMembershipSection(expense: expense()),
          ),
        ),
      ),
    );
    expect(find.byType(InkWell), findsNothing);
    expect(find.text('Groceries'), findsNothing);
  });
}
