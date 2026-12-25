import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_sheet.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart'
    as household_split;
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';

HouseholdMember _member(String userId, String name) {
  final now = DateTime(2025, 1, 1);
  return HouseholdMember(
    id: 'm_$userId',
    householdId: 'h1',
    userId: userId,
    role: HouseholdRole.member,
    joinedAt: now,
    createdAt: now,
    updatedAt: now,
    userEmail: '$name@example.com',
    userName: name,
    avatarUrl: null,
  );
}

/// Types [digits] into the field of the member at [index] and confirms.
Future<void> _typeSplitValue(
  WidgetTester tester,
  int index,
  String digits,
) async {
  await tester.tapAt(tester.getCenter(find.byType(TextField).at(index)));
  await tester.pumpAndSettle();
  for (final digit in digits.split('')) {
    await tester.tap(
      find.descendant(
        of: find.byType(CalculatorKeypad),
        matching: find.text(digit),
      ),
    );
  }
  await tester.tap(
    find.descendant(
      of: find.byType(CalculatorKeypad),
      matching: find.byIcon(Icons.check),
    ),
  );
  await tester.pumpAndSettle();
}

Future<List<MemberSplit> Function()> _pumpThreeMemberEditor(
  WidgetTester tester, {
  required SplitType type,
  required double totalAmount,
}) async {
  final members = [
    _member('u1', 'Alice'),
    _member('u2', 'Bob'),
    _member('u3', 'Cara'),
  ];
  List<MemberSplit>? latest;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: CustomSplitEditor(
            members: members,
            totalAmount: totalAmount,
            currencySymbol: '\$',
            initialSplitType: type,
            onChanged: (_, splits) => latest = splits,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return () => latest!;
}

void main() {
  test('a stored split without percentages or shares is still complete', () {
    List<MemberSplit> read(household_split.SplitType type) {
      final date = DateTime(2026);
      return storedMemberSplits(
        household_split.ExpenseSplitGroup(
          id: 'split',
          expenseId: 'expense',
          householdId: 'space',
          payerUserId: 'u1',
          splitType: type,
          totalAmountCents: 5000,
          currency: 'USD',
          createdAt: date,
          updatedAt: date,
          splitLines: [
            for (final (user, cents) in [('u1', 3000), ('u2', 2000)])
              household_split.ExpenseSplitLine(
                id: user,
                splitGroupId: 'split',
                userId: user,
                amountCents: cents,
                isSettled: false,
                createdAt: date,
                updatedAt: date,
              ),
          ],
        ),
        [_member('u1', 'Alice'), _member('u2', 'Bob'), _member('u3', 'Cara')],
      );
    }

    final percentages = read(household_split.SplitType.percentage);
    expect(percentages.map((split) => split.percentage), [60, 40, 0]);
    expect(
      percentages.map((split) => split.includedInPercentage),
      [true, true, false],
    );
    expect(
      read(household_split.SplitType.shares).map((split) => split.shares),
      [1, 1, null],
    );
  });

  testWidgets('the form knows a changed split with the same tap',
      (tester) async {
    SplitType? type;
    List<MemberSplit>? splits;
    Widget form(double totalAmount) => MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => CustomSplitEditor(
                members: [_member('u1', 'Alice'), _member('u2', 'Bob')],
                totalAmount: totalAmount,
                currencySymbol: '\$',
                initialSplitType: SplitType.amount,
                initialSplits: splits,
                onChanged: (nextType, nextSplits) => setState(() {
                  type = nextType;
                  splits = nextSplits;
                }),
              ),
            ),
          ),
        );
    await tester.pumpWidget(form(100));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(type, SplitType.amount);

    await tester.tap(find.text('Percent'));
    expect(type, SplitType.percentage);
    await tester.tap(find.text('Amount'));
    expect(type, SplitType.amount);

    // Another amount changes the parts while the form is being built.
    await tester.pumpWidget(form(60));
    expect([for (final split in splits!) split.amount], [30, 30]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'a typed amount is kept when another member is typed, with three members',
      (tester) async {
    final latest = await _pumpThreeMemberEditor(
      tester,
      type: SplitType.amount,
      totalAmount: 100,
    );
    List<double?> amounts() => [for (final split in latest()) split.amount];
    const message = 'Split amounts must equal \$100.00';

    // Nobody typed yet: both others share the rest.
    await _typeSplitValue(tester, 0, '50');
    expect(amounts(), [50.0, 25.0, 25.0]);

    // Alice was typed, so only Cara follows.
    await _typeSplitValue(tester, 1, '30');
    expect(amounts(), [50.0, 30.0, 20.0]);
    expect(find.textContaining(message), findsNothing);

    // Everyone was typed: nobody is changed, the message says why it fails.
    await _typeSplitValue(tester, 2, '10');
    expect(amounts(), [50.0, 30.0, 10.0]);
    expect(find.textContaining(message), findsOneWidget);

    await _typeSplitValue(tester, 2, '20');
    expect(amounts(), [50.0, 30.0, 20.0]);
    expect(find.textContaining(message), findsNothing);
  });

  testWidgets(
      'a typed percentage is kept when another member is typed, with three members',
      (tester) async {
    final latest = await _pumpThreeMemberEditor(
      tester,
      type: SplitType.percentage,
      totalAmount: 100,
    );
    List<double?> percentages() =>
        [for (final split in latest()) split.percentage];
    const message = 'Percentages must total 100%';

    await _typeSplitValue(tester, 0, '50');
    expect(percentages(), [50.0, 25.0, 25.0]);

    await _typeSplitValue(tester, 1, '30');
    expect(percentages(), [50.0, 30.0, 20.0]);
    expect(find.text(message), findsNothing);

    await _typeSplitValue(tester, 2, '10');
    expect(percentages(), [50.0, 30.0, 10.0]);
    expect(find.text(message), findsOneWidget);
  });

  testWidgets(
      'members not typed yet get nothing when the typed amounts are too much',
      (tester) async {
    final latest = await _pumpThreeMemberEditor(
      tester,
      type: SplitType.amount,
      totalAmount: 100,
    );
    List<double?> amounts() => [for (final split in latest()) split.amount];

    await _typeSplitValue(tester, 0, '70');
    await _typeSplitValue(tester, 1, '60');
    expect(amounts(), [70.0, 60.0, 0.0]);
    expect(
      find.textContaining('Split amounts must equal \$100.00'),
      findsOneWidget,
    );
  });

  testWidgets('typed members are forgotten when the members are split again',
      (tester) async {
    final latest = await _pumpThreeMemberEditor(
      tester,
      type: SplitType.amount,
      totalAmount: 90,
    );
    List<double?> amounts() => [for (final split in latest()) split.amount];

    await _typeSplitValue(tester, 0, '50');
    await _typeSplitValue(tester, 1, '30');
    expect(amounts(), [50.0, 30.0, 10.0]);

    // Leaving Cara out and taking her in again splits evenly among all.
    final cara = find.byType(AdaptiveCheckbox).at(2);
    await tester.tap(cara);
    await tester.pumpAndSettle();
    expect(amounts(), [45.0, 45.0, 0.0]);
    await tester.tap(cara);
    await tester.pumpAndSettle();
    expect(amounts(), [30.0, 30.0, 30.0]);

    // The values typed before no longer count as typed.
    await _typeSplitValue(tester, 2, '10');
    expect(amounts(), [40.0, 40.0, 10.0]);
  });

  testWidgets('long payer names leave space for the label on narrow screens',
      (tester) async {
    const longName = 'mpvzhgtm7m@privaterelay.appleid.com';
    final members = [_member('u1', longName), _member('u2', 'Alice')];
    await tester.binding.setSurfaceSize(const Size(320, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    for (final scale in [1.0, 2.0]) {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: GroupSplitEditorSection(
                members: members,
                selectedPayerUserId: 'u1',
                onPayerChanged: (_) {},
                totalAmount: 10,
                currencySymbol: '\$',
                initialSplitType: SplitType.equal,
                initialSplits: null,
                showEqualOption: true,
                onSplitChanged: (_, __) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final label = find.text('Who paid?');
      final dropdown = find.byType(DropdownButton<String>);
      expect(tester.getSize(label).width, greaterThan(60));
      expect(
          tester.getRect(label).right, lessThan(tester.getRect(dropdown).left));
      expect(tester.getRect(dropdown).right, lessThanOrEqualTo(300));
      expect(tester.takeException(), isNull);

      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alice').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
      'historical payer remains selected until the user chooses a current member',
      (tester) async {
    final members = <HouseholdMember>[
      _member('u1', 'Alice'),
      _member('u2', 'Bob'),
    ];
    String? selectedPayer;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GroupSplitEditorSection(
            members: members,
            selectedPayerUserId: 'departed-user',
            onPayerChanged: (value) => selectedPayer = value,
            totalAmount: 10,
            currencySymbol: '\$',
            initialSplitType: SplitType.amount,
            initialSplits: members
                .map((member) => MemberSplit(member: member, amount: 5))
                .toList(),
            onSplitChanged: (_, __) {},
          ),
        ),
      ),
    );

    expect(find.text('Unknown Member'), findsOneWidget);
    expect(selectedPayer, isNull);

    await tester.tap(find.text('Unknown Member'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alice').last);
    await tester.pumpAndSettle();

    expect(selectedPayer, 'u1');
  });

  testWidgets('the shares of an income are not shown as owed', (tester) async {
    final members = [_member('u1', 'Alice'), _member('u2', 'Bob')];
    Future<void> show({required bool isIncome}) => tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GroupSplitEditorSection(
                members: members,
                selectedPayerUserId: 'u1',
                onPayerChanged: (_) {},
                totalAmount: 100,
                currencySymbol: '\$',
                initialSplitType: SplitType.percentage,
                initialSplits: members
                    .map((member) => MemberSplit(member: member, percentage: 50))
                    .toList(),
                onSplitChanged: (_, __) {},
                isIncome: isIncome,
              ),
            ),
          ),
        );

    await show(isIncome: true);
    expect(find.textContaining('Owes'), findsNothing);
    expect(find.text('\$50'), findsNWidgets(2));

    await show(isIncome: false);
    expect(find.text('Owes \$50'), findsNWidgets(2));
  });

  testWidgets('hides defaults until an unsplit expense is deliberately split',
      (tester) async {
    final members = <HouseholdMember>[
      _member('u1', 'Alice'),
      _member('u2', 'Bob'),
    ];
    var showEditor = false;

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) => MaterialApp(
          home: Scaffold(
            body: GroupSplitEditorSection(
              members: members,
              selectedPayerUserId: 'u1',
              onPayerChanged: (_) {},
              totalAmount: 100,
              currencySymbol: '\$',
              initialSplitType: null,
              initialSplits: null,
              showNotYetSplitBanner: true,
              notYetSplitMessage: 'This expense is not yet split.',
              showSplitEditor: showEditor,
              onCreateSplit: () => setState(() => showEditor = true),
              onSplitChanged: (_, __) {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('This expense is not yet split.'), findsOneWidget);
    expect(find.text('Create Split'), findsOneWidget);
    expect(find.text('50.00'), findsNothing);

    await tester.tap(find.text('Create Split'));
    await tester.pumpAndSettle();

    expect(find.byType(DropdownButton<String>), findsOneWidget);
    expect(find.text('50.00'), findsNWidgets(2));
  });

  testWidgets('Switching to percent initializes percentages when missing',
      (tester) async {
    final members = <HouseholdMember>[
      _member('u1', 'Alice'),
      _member('u2', 'Bob'),
      _member('u3', 'Cara'),
    ];

    final initialSplits = members
        .map(
          (m) => MemberSplit(
            member: m,
            amount: 10,
            percentage: null,
            shares: null,
            includedInAmount: true,
            includedInPercentage: true,
          ),
        )
        .toList();

    SplitType? latestType;
    List<MemberSplit>? latestSplits;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomSplitEditor(
            members: members,
            totalAmount: 30,
            currencySymbol: '\$',
            initialSplitType: SplitType.amount,
            initialSplits: initialSplits,
            onChanged: (type, splits) {
              latestType = type;
              latestSplits = splits;
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Percent'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(latestType, SplitType.percentage);
    expect(latestSplits, isNotNull);

    final sum = latestSplits!
        .map((s) => s.percentage ?? 0)
        .fold<double>(0, (a, b) => a + b);
    expect(sum, closeTo(100.0, 0.01));
    expect(latestSplits!.every((s) => (s.percentage ?? 0) >= 0), isTrue);
  });

  testWidgets('Immediate notifications keep settings percentage config current',
      (tester) async {
    final members = <HouseholdMember>[
      _member('u1', 'Alice'),
      _member('u2', 'Bob'),
    ];

    SplitType? latestType;
    List<MemberSplit>? latestSplits;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomSplitEditor(
            members: members,
            totalAmount: 2,
            currencySymbol: '',
            initialSplitType: SplitType.equal,
            showEqualOption: true,
            availableSplitTypes: const <SplitType>[
              SplitType.equal,
              SplitType.percentage,
              SplitType.shares,
            ],
            onChanged: (type, splits) {
              latestType = type;
              latestSplits = splits;
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Percent'));
    await tester.pump();

    expect(latestType, SplitType.percentage);
    expect(latestSplits, isNotNull);

    await tester.tapAt(tester.getCenter(find.byType(TextField).first));
    await tester.pumpAndSettle();
    await tester.tap(find.text('4'));
    await tester.tap(find.text('0'));
    await tester.tap(
      find.descendant(
        of: find.byType(CalculatorKeypad),
        matching: find.byIcon(Icons.check),
      ),
    );
    await tester.pumpAndSettle();

    expect(latestType, SplitType.percentage);
    expect(latestSplits!.map((split) => split.percentage), [40.0, 60.0]);
  });

  testWidgets('Shares: initializes to 1 and uses null for excluded',
      (tester) async {
    final members = <HouseholdMember>[
      _member('u1', 'Alice'),
      _member('u2', 'Bob'),
    ];

    final initialSplits = members
        .map(
          (m) => MemberSplit(
            member: m,
            amount: 5,
            percentage: null,
            shares: null,
            includedInAmount: true,
            includedInPercentage: true,
          ),
        )
        .toList();

    SplitType? latestType;
    List<MemberSplit>? latestSplits;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomSplitEditor(
            members: members,
            totalAmount: 10,
            currencySymbol: '\$',
            initialSplitType: SplitType.amount,
            initialSplits: initialSplits,
            onChanged: (type, splits) {
              latestType = type;
              latestSplits = splits;
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Share'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(latestType, SplitType.shares);
    expect(latestSplits, isNotNull);
    expect(latestSplits!.every((s) => s.shares == 1), isTrue);

    final checkboxes = find.byType(AdaptiveCheckbox);
    expect(checkboxes, findsWidgets);

    await tester.tap(checkboxes.first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(latestType, SplitType.shares);
    expect(latestSplits, isNotNull);
    expect(latestSplits!.first.shares, isNull);
  });

  testWidgets('Rescales amount splits when total changes', (tester) async {
    final members = <HouseholdMember>[
      _member('u1', 'Alice'),
      _member('u2', 'Bob'),
    ];

    final initialSplits = <MemberSplit>[
      MemberSplit(
        member: members[0],
        amount: 30,
        percentage: 60,
        shares: 1,
        includedInAmount: true,
        includedInPercentage: true,
      ),
      MemberSplit(
        member: members[1],
        amount: 20,
        percentage: 40,
        shares: 1,
        includedInAmount: true,
        includedInPercentage: true,
      ),
    ];

    SplitType? latestType;
    List<MemberSplit>? latestSplits;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomSplitEditor(
            members: members,
            totalAmount: 50,
            currencySymbol: '\$',
            initialSplitType: SplitType.amount,
            initialSplits: initialSplits,
            onChanged: (type, splits) {
              latestType = type;
              latestSplits = splits;
            },
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomSplitEditor(
            members: members,
            totalAmount: 100,
            currencySymbol: '\$',
            initialSplitType: SplitType.amount,
            initialSplits: initialSplits,
            onChanged: (type, splits) {
              latestType = type;
              latestSplits = splits;
            },
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(latestType, SplitType.amount);
    expect(latestSplits, isNotNull);
    final amounts = latestSplits!.map((s) => s.amount ?? 0).toList();
    expect(amounts[0], closeTo(60, 0.01));
    expect(amounts[1], closeTo(40, 0.01));
  });
}
