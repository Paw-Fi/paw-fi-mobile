import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/utils/optimistic_split_group_builder.dart';

HouseholdMember _member(String userId, {String? name}) {
  final now = DateTime(2026, 5, 15);
  return HouseholdMember(
    id: 'member-$userId',
    householdId: 'household-1',
    userId: userId,
    role: HouseholdRole.member,
    joinedAt: now,
    createdAt: now,
    updatedAt: now,
    userName: name,
  );
}

void main() {
  group('preservedSplitGroup', () {
    /// A stored split of [totalCents]: cents, percentage and shares by user.
    ExpenseSplitGroup stored(
      SplitType type,
      int totalCents,
      Map<String, (int, double?, int?)> parts,
    ) {
      final now = DateTime(2026, 5, 15);
      return ExpenseSplitGroup(
        id: 'group',
        householdId: 'household-1',
        expenseId: 'expense',
        payerUserId: 'gone',
        splitType: type,
        currency: 'EUR',
        totalAmountCents: totalCents,
        createdAt: now,
        updatedAt: now,
        splitLines: [
          for (final MapEntry(:key, :value) in parts.entries)
            ExpenseSplitLine(
              id: 'line-$key',
              splitGroupId: 'group',
              userId: key,
              amountCents: value.$1,
              percentage: value.$2,
              shares: value.$3,
              isSettled: key == 'a',
              createdAt: now,
              updatedAt: now,
            ),
        ],
      );
    }

    Map<String, int?> cents(ExpenseSplitGroup split) =>
        {for (final line in split.splitLines!) line.userId: line.amountCents};

    // The results of `buildPreservedHistoricalSplitRecords` on the server.
    const thirds = {
      'c': (333, null, null),
      'a': (334, null, null),
      'b': (333, null, null),
    };
    for (final (type, total, parts, target, kept) in [
      (SplitType.equal, 1000, thirds, 100000, [33334, 33333, 33333]),
      (SplitType.equal, 1000, thirds, 2000, [667, 667, 666]),
      (
        SplitType.percentage,
        5,
        {'a': (3, 50.0, null), 'b': (1, 25.0, null), 'c': (1, 25.0, null)},
        1001,
        [501, 250, 250],
      ),
      // The rest are parts of people whose account was deleted.
      (
        SplitType.percentage,
        1000,
        {'a': (500, 50.0, null), 'b': (250, 25.0, null)},
        10000,
        [6667, 3333],
      ),
      (
        SplitType.shares,
        1000,
        {'a': (500, null, 2), 'b': (250, null, 1)},
        100,
        [67, 33],
      ),
      (
        SplitType.amount,
        9000,
        {'a': (1000, null, null), 'b': (2000, null, null)},
        12000,
        [4000, 8000],
      ),
      (
        SplitType.amount,
        9000,
        {'a': (0, null, null), 'b': (0, null, null)},
        10001,
        [5001, 5000],
      ),
    ]) {
      test('divides $target like the server (${type.name} of $total)', () {
        final split = preservedSplitGroup(
          stored(type, total, parts),
          totalCents: target,
          currency: 'USD',
          description: 'Dinner',
        );
        expect(cents(split), {
          for (final (index, cents) in kept.indexed) 'abc'[index]: cents,
        });
        expect(
          (split.totalAmountCents, split.currency, split.description),
          (target, 'USD', 'Dinner'),
        );
        expect((split.payerUserId, split.splitType), ('gone', type));
      });
    }

    test('leaves the parts alone when the total stays', () {
      final split = preservedSplitGroup(
        stored(SplitType.percentage, 1000, {
          'a': (500, 50.0, null),
          'b': (250, 25.0, null),
        }),
        totalCents: 1000,
        currency: 'EUR',
        description: 'Dinner',
      );
      expect(cents(split), {'a': 500, 'b': 250});
      expect(split.splitLines!.map((line) => line.isSettled), [true, false]);
    });
  });

  group('buildOptimisticHouseholdSplitGroup', () {
    test(
        'mobile matches shared backend fixtures regardless of member display order',
        () {
      final fixtures = jsonDecode(
          File('test/fixtures/household_split_allocation_cases.json')
              .readAsStringSync()) as List;
      for (final fixture in fixtures.cast<Map>()) {
        final ids = (fixture['members'] as List).cast<String>();
        final values = fixture['values'] as List;
        final type = fixture['type'] as String;
        final field = type == 'amount'
            ? 'amount'
            : type == 'percentage'
                ? 'percentage'
                : 'shares';
        for (final reversed in [false, true]) {
          final group = buildOptimisticHouseholdSplitGroup(
            householdId: 'household-1',
            expenseId: 'new-expense',
            payerUserId: 'user-a',
            totalAmount: (fixture['cents'] as int) / 100,
            currency: 'EUR',
            members: (reversed ? ids.reversed : ids).map(_member).toList(),
            autoSplitEnabled: type == 'equal',
            autoSplitConfig: null,
            keepSemanticallyEqualCustomSplits: true,
            rawCustomSplits: type == 'equal'
                ? null
                : {
                    'splitType': type,
                    'memberSplits': [
                      for (var i = 0; i < ids.length; i++)
                        {'userId': ids[i], field: values[i]},
                    ],
                  },
          )!;
          final actual = {
            for (final id in ids) id: 0,
            for (final line in group.splitLines!) line.userId: line.amountCents
          };
          expect(actual, fixture['expected'],
              reason: '$type ${fixture['cents']} reversed=$reversed');
        }
      }
    });
    // The backend's household-split-parity.test.mjs and Desktop's
    // household-split-projection.test.ts run their copies of these cases.
    test('a default split is allocated as the server saves it', () {
      final cases = (jsonDecode(
          File('test/fixtures/space_default_split_cases.json')
              .readAsStringSync()) as Map)['cases'] as List;
      for (final fixture in cases.cast<Map<String, dynamic>>()) {
        final group = buildOptimisticHouseholdSplitGroup(
          householdId: 'household-1',
          expenseId: 'moved',
          payerUserId: 'a',
          totalAmount: (fixture['cents'] as int) / 100,
          currency: 'EUR',
          members: (fixture['members'] as List)
              .map((id) => _member(id as String))
              .toList(),
          autoSplitEnabled: true,
          autoSplitConfig: fixture['config'] as Map<String, dynamic>?,
        );
        final reason = fixture['name'] as String;
        expect(group?.splitType.name, fixture['type'], reason: reason);
        if (group == null) continue;
        final lines = {
          for (final line in group.splitLines!) line.userId: line,
        };
        final expected = fixture['expected'] as Map<String, dynamic>;
        expect(
          {for (final id in expected.keys) id: lines[id]?.amountCents ?? 0},
          expected,
          reason: reason,
        );
      }
    });

    test('weighted custom and stored splits conserve 1 through 100 cents', () {
      final members =
          ['user-a', 'user-b', 'user-c', 'user-d'].map(_member).toList();
      for (final splitType in ['shares', 'percentage']) {
        final config = {
          'splitType': splitType,
          'memberSplits': [
            for (var index = 0; index < members.length; index++)
              {
                'userId': members[index].userId,
                'shares': index + 1,
                'percentage': (index + 1) * 10,
              },
          ],
        };
        for (final stored in [false, true]) {
          for (var cents = 1; cents <= 100; cents++) {
            final group = buildOptimisticHouseholdSplitGroup(
              householdId: 'household-1',
              expenseId: '$splitType-$stored-$cents',
              payerUserId: 'user-d',
              totalAmount: cents / 100,
              currency: 'EUR',
              members: members,
              autoSplitEnabled: stored,
              autoSplitConfig: stored ? config : null,
              rawCustomSplits: stored ? null : config,
              keepSemanticallyEqualCustomSplits: true,
            )!;
            expect(
              group.splitLines!
                  .fold<int>(0, (sum, line) => sum + line.amountCents!),
              cents,
              reason: '$splitType stored=$stored cents=$cents',
            );
            expect(group.splitLines!.map((line) => line.amountCents!),
                everyElement(greaterThan(0)));
          }
        }
      }
    });

    test('stored shares template keeps explicitly excluded members out', () {
      final members = ['user-a', 'user-b', 'user-c', 'user-d', 'user-e']
          .map(_member)
          .toList();
      final group = buildOptimisticHouseholdSplitGroup(
        householdId: 'household-1',
        expenseId: 'dinner',
        payerUserId: 'user-a',
        totalAmount: 30,
        currency: 'EUR',
        members: members,
        autoSplitEnabled: true,
        autoSplitConfig: {
          'splitType': 'shares',
          'templateTotalAmount': 3,
          'memberSplits': [
            for (final id in ['user-a', 'user-b', 'user-c', 'user-d', 'user-e'])
              {
                'userId': id,
                'amount': null,
                'percentage': null,
                'shares': (id == 'user-b' || id == 'user-c') ? null : 1,
                'includedInAmount': true,
                'includedInPercentage': true,
              },
          ],
        },
      )!;

      expect(group.splitType, SplitType.shares);
      expect(group.splitLines!.map((line) => line.userId).toSet(),
          {'user-a', 'user-d', 'user-e'});
      expect(group.splitLines!.map((line) => line.amountCents),
          [1000, 1000, 1000]);
    });

    for (final splitType in ['shares', 'percentage']) {
      test('$splitType allocates a two-cent expense without inventing cents',
          () {
        final group = buildOptimisticHouseholdSplitGroup(
          householdId: 'household-1',
          expenseId: 'tiny',
          payerUserId: 'user-d',
          totalAmount: 0.02,
          currency: 'EUR',
          members:
              ['user-a', 'user-b', 'user-c', 'user-d'].map(_member).toList(),
          autoSplitEnabled: false,
          autoSplitConfig: null,
          keepSemanticallyEqualCustomSplits: true,
          rawCustomSplits: {
            'splitType': splitType,
            'memberSplits': [
              for (final id in ['user-a', 'user-b', 'user-c', 'user-d'])
                {'userId': id, 'shares': 1, 'percentage': 25},
            ],
          },
        )!;
        final allocated = {
          for (final line in group.splitLines!) line.userId: line.amountCents,
        };
        expect(allocated, {'user-a': 1, 'user-b': 1});
        expect(
            group.splitLines!
                .fold<int>(0, (sum, line) => sum + line.amountCents!),
            group.totalAmountCents);
      });
    }

    test('percentage fractional cents match canonical largest remainders', () {
      final group = buildOptimisticHouseholdSplitGroup(
        householdId: 'household-1',
        expenseId: 'fractional',
        payerUserId: 'user-a',
        totalAmount: 10.01,
        currency: 'EUR',
        members: [_member('user-a'), _member('user-b'), _member('user-c')],
        autoSplitEnabled: false,
        autoSplitConfig: null,
        keepSemanticallyEqualCustomSplits: true,
        rawCustomSplits: {
          'splitType': 'percentage',
          'memberSplits': [
            {'userId': 'user-a', 'percentage': 33.33},
            {'userId': 'user-b', 'percentage': 33.33},
            {'userId': 'user-c', 'percentage': 33.34},
          ],
        },
      )!;
      // Exact shares are 333.6333, 333.6333, 333.7334 cents.
      // C gets the first remainder, A wins the stable tie for the second.
      expect(
          group.splitLines!.map((line) => line.amountCents), [334, 333, 334]);
    });

    test('builds equal auto-split lines when household config is default', () {
      final group = buildOptimisticHouseholdSplitGroup(
        householdId: 'household-1',
        expenseId: 'expense-1',
        payerUserId: 'user-a',
        totalAmount: 20,
        currency: 'EUR',
        members: [_member('user-a'), _member('user-b')],
        autoSplitEnabled: true,
        autoSplitConfig: null,
      );

      expect(group, isNotNull);
      expect(group!.splitType, SplitType.equal);
      expect(group.id, 'optimistic_split_expense-1');
      expect(group.splitLines!.map((line) => line.amountCents), [1000, 1000]);
      expect(
          group.splitLines!.map((line) => line.userId), ['user-a', 'user-b']);
    });

    test('explicit amount splits override household defaults', () {
      final group = buildOptimisticHouseholdSplitGroup(
        householdId: 'household-1',
        expenseId: 'expense-1',
        payerUserId: 'user-a',
        totalAmount: 20,
        currency: 'EUR',
        members: [_member('user-a'), _member('user-b')],
        autoSplitEnabled: true,
        autoSplitConfig: null,
        rawCustomSplits: {
          'splitType': 'amount',
          'memberSplits': [
            {'userId': 'user-a', 'amount': 5},
            {'userId': 'user-b', 'amount': 15},
          ],
        },
      );

      expect(group, isNotNull);
      expect(group!.splitType, SplitType.amount);
      expect(group.splitLines!.map((line) => line.amountCents), [500, 1500]);
    });

    test('does not create fallback split lines when auto-split is disabled',
        () {
      final group = buildOptimisticHouseholdSplitGroup(
        householdId: 'household-1',
        expenseId: 'expense-1',
        payerUserId: 'user-a',
        totalAmount: 20,
        currency: 'EUR',
        members: [_member('user-a'), _member('user-b')],
        autoSplitEnabled: false,
        autoSplitConfig: null,
      );

      expect(group, isNull);
    });

    test('percentage split conserves every cent after rounding', () {
      final group = buildOptimisticHouseholdSplitGroup(
        householdId: 'household-1',
        expenseId: 'expense-1',
        payerUserId: 'user-a',
        totalAmount: 10.01,
        currency: 'EUR',
        members: [_member('user-a'), _member('user-b'), _member('user-c')],
        autoSplitEnabled: true,
        autoSplitConfig: null,
        keepSemanticallyEqualCustomSplits: true,
        rawCustomSplits: {
          'splitType': 'percentage',
          'memberSplits': [
            {'userId': 'user-a', 'percentage': 33.33},
            {'userId': 'user-b', 'percentage': 33.33},
            {'userId': 'user-c', 'percentage': 33.34},
          ],
        },
      );

      final cents =
          group!.splitLines!.map((line) => line.amountCents!).toList();
      expect(cents.reduce((left, right) => left + right), 1001);
      expect(cents, everyElement(greaterThan(0)));
    });

    test('share split conserves every cent for an uneven total', () {
      final group = buildOptimisticHouseholdSplitGroup(
        householdId: 'household-1',
        expenseId: 'expense-1',
        payerUserId: 'user-a',
        totalAmount: 10,
        currency: 'EUR',
        members: [_member('user-a'), _member('user-b'), _member('user-c')],
        autoSplitEnabled: true,
        autoSplitConfig: null,
        keepSemanticallyEqualCustomSplits: true,
        rawCustomSplits: {
          'splitType': 'shares',
          'memberSplits': [
            {'userId': 'user-a', 'shares': 1},
            {'userId': 'user-b', 'shares': 1},
            {'userId': 'user-c', 'shares': 1},
          ],
        },
      );

      final cents =
          group!.splitLines!.map((line) => line.amountCents!).toList();
      expect(cents.reduce((left, right) => left + right), 1000);
      expect(cents, everyElement(greaterThan(0)));
    });

    test('preserves an explicit equal-valued custom amount split', () {
      final group = buildOptimisticHouseholdSplitGroup(
        householdId: 'household-1',
        expenseId: 'expense-1',
        payerUserId: 'user-a',
        totalAmount: 20,
        currency: 'EUR',
        members: [_member('user-a'), _member('user-b')],
        autoSplitEnabled: true,
        autoSplitConfig: {
          'splitType': 'shares',
          'memberSplits': [
            {'userId': 'user-a', 'shares': 3},
            {'userId': 'user-b', 'shares': 1},
          ],
        },
        keepSemanticallyEqualCustomSplits: true,
        rawCustomSplits: {
          'splitType': 'amount',
          'memberSplits': [
            {'userId': 'user-a', 'amount': 10},
            {'userId': 'user-b', 'amount': 10},
          ],
        },
      );

      expect(group!.splitType, SplitType.amount);
      expect(group.splitLines!.map((line) => line.amountCents), [1000, 1000]);
    });

    test('materializes an explicit equal split without household defaults', () {
      final group = buildOptimisticHouseholdSplitGroup(
        householdId: 'household-1',
        expenseId: 'expense-1',
        payerUserId: 'user-a',
        totalAmount: 10.01,
        currency: 'EUR',
        members: const [],
        autoSplitEnabled: false,
        autoSplitConfig: null,
        keepSemanticallyEqualCustomSplits: true,
        rawCustomSplits: {
          'splitType': 'equal',
          'memberSplits': [
            {'userId': 'user-a'},
            {'userId': 'user-b'},
          ],
        },
      );

      expect(group!.splitType, SplitType.equal);
      expect(group.splitLines!.map((line) => line.amountCents), [501, 500]);
    });
  });
}
