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

  group('single explicit Pocket picker', () {
    PocketMembershipPolicy explicit() =>
        const PocketMembershipPolicy(expenseId: 'e1', isExplicitOnly: true);
    PocketAssignment included(String pocketId) => PocketAssignment(
      expenseId: 'e1',
      pocketId: pocketId,
      state: PocketAssignmentState.include,
    );

    test('an automatically tracked expense has no explicit choice yet', () {
      final index = stateWith(const []).assignmentIndex;
      expect(explicitPocketSelection(index, 'e1'), isNull);
      // Choosing the Pocket it already matches is still an explicit choice.
      expect(pocketSelectionChanges(index, 'e1', 'g'), {
        'g': PocketAssignmentState.include,
      });
    });

    test('choosing another Pocket is one inclusion; the same one nothing', () {
      final index = PocketAssignmentIndex.from(
        [included('f')],
        policies: [explicit()],
      );
      expect(explicitPocketSelection(index, 'e1'), 'f');
      expect(pocketSelectionChanges(index, 'e1', 'f'), isEmpty);
      expect(pocketSelectionChanges(index, 'e1', 'r'), {
        'r': PocketAssignmentState.include,
      });
    });

    test('No Pocket removes the explicit inclusion', () {
      final index = PocketAssignmentIndex.from(
        [included('f')],
        policies: [explicit()],
      );
      expect(pocketSelectionChanges(index, 'e1', noPocketSelection), {
        'f': PocketAssignmentState.automatic,
      });
      final none = PocketAssignmentIndex.from(const [], policies: [explicit()]);
      expect(explicitPocketSelection(none, 'e1'), noPocketSelection);
    });

    test('data from before the rule (two Pockets) shows no single choice', () {
      final index = PocketAssignmentIndex.from(
        [included('f'), included('r')],
        policies: [explicit()],
      );
      expect(explicitPocketSelection(index, 'e1'), isNull);
      expect(pocketSelectionChanges(index, 'e1', 'f'), {
        'f': PocketAssignmentState.include,
      });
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
