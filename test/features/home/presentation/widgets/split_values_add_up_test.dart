import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_sheet.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';

HouseholdMember _member(int index) {
  final now = DateTime(2026);
  return HouseholdMember(
    id: 'm$index',
    householdId: 'h1',
    userId: 'u$index',
    userName: 'Member $index',
    role: HouseholdRole.member,
    joinedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

List<MemberSplit> _percentages(List<double> values) => [
  for (final (index, value) in values.indexed)
    MemberSplit(member: _member(index), percentage: value),
];

List<MemberSplit> _amounts(List<double> values) => [
  for (final (index, value) in values.indexed)
    MemberSplit(member: _member(index), amount: value),
];

void main() {
  test('percentages may be 0.01 away from 100, as the server counts them', () {
    for (final (values, accepted) in [
      ([33.33, 33.33, 33.33], true),
      ([33.33, 33.33, 33.34], true),
      ([33.34, 33.34, 33.33], true),
      ([33.335, 33.335, 33.335], true),
      (List.filled(6, 16.6667), true),
      (List.filled(6, 16.67), false),
      (List.filled(7, 14.29), false),
      ([33.3, 33.3, 33.3], false),
      ([33.34, 33.34, 33.3], false),
    ]) {
      expect(
        splitValuesAddUp(
          type: SplitType.percentage,
          splits: _percentages(values),
          totalAmount: 50,
        ),
        accepted,
        reason: '$values',
      );
    }
  });

  test('amounts add up to the cent', () {
    for (final (values, total, accepted) in [
      ([33.33, 33.33, 33.34], 100.0, true),
      ([0.1, 0.2], 0.3, true),
      ([33.33, 33.33, 33.33], 100.0, false),
      ([33.34, 33.34, 33.33], 100.0, false),
      // Seven unrounded sevenths are 49.98 once each is rounded to cents.
      ([50.0, ...List.filled(7, 50 / 7)], 100.0, false),
      // Equal amounts are saved as an equal split.
      (List.filled(3, 100 / 3), 100.0, true),
    ]) {
      expect(
        splitValuesAddUp(
          type: SplitType.amount,
          splits: _amounts(values),
          totalAmount: total,
        ),
        accepted,
        reason: '$values',
      );
    }
  });

  Future<List<MemberSplit>? Function()> pumpEditor(
    WidgetTester tester, {
    required SplitType type,
    required List<MemberSplit> splits,
  }) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    List<MemberSplit>? latest;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CustomSplitEditor(
              members: [for (final split in splits) split.member],
              totalAmount: 100,
              currencySymbol: '€',
              initialSplitType: type,
              initialSplits: splits,
              notifyDebounceDuration: Duration.zero,
              onChanged: (_, splits) => latest = splits,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return () => latest;
  }

  testWidgets('typing one amount shares the rest in whole cents', (
    tester,
  ) async {
    final latest = await pumpEditor(
      tester,
      type: SplitType.amount,
      splits: _amounts(List.filled(8, 12.5)),
    );
    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();
    final keypad = find.byType(CalculatorKeypad);
    await tester.tap(find.descendant(of: keypad, matching: find.text('5')));
    await tester.tap(find.descendant(of: keypad, matching: find.text('0')));
    await tester.tap(
      find.descendant(of: keypad, matching: find.byIcon(Icons.check)),
    );
    await tester.pumpAndSettle();

    expect(latest()!.map((split) => split.amount), [
      50.0,
      7.15,
      7.15,
      ...List.filled(5, 7.14),
    ]);
    expect(find.text('Split amounts must equal €100.00'), findsNothing);
  });
}
