import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/pockets/data/pocket_period_members_service.dart';
import 'package:moneko/features/pockets/domain/pocket_detail_membership.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_details_v2_loader.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:uuid/uuid.dart';

void main() {
  const pocketId = 'lineage-1';

  /// Stored transaction id (server ids are UUIDs) for a readable name.
  String stored(String name) => const Uuid().v5(Namespace.url.value, name);

  ExpenseEntry expense(
    String id, {
    int cents = 1000,
    String? category = 'groceries',
    String currency = 'USD',
    int multiplier = 1,
    String type = 'expense',
    int day = 10,
    String? idempotencyKey,
    String? parentRecurringId,
  }) => ExpenseEntry(
    id: id,
    date: DateTime(2026, 12, day),
    createdAt: DateTime(2026, 12, day),
    amountCents: cents,
    currency: currency,
    category: category,
    type: type,
    analyticsSpendingMultiplier: multiplier,
    idempotencyKey: idempotencyKey,
    parentRecurringId: parentRecurringId,
  );

  PocketAssignment decision(
    String expenseId,
    PocketAssignmentState state, {
    bool pending = false,
  }) => PocketAssignment(
    expenseId: expenseId,
    pocketId: pocketId,
    state: state,
    isPending: pending,
  );

  Map<String, dynamic> member(
    String expenseId, {
    String membership = 'category',
    String currency = 'USD',
    int amount = 1000,
    int? contribution,
    String status = 'native',
  }) => {
    'expense_id': expenseId,
    'is_projected': false,
    'date': '2026-12-10',
    'category': 'groceries',
    'currency': currency,
    'amount_cents': amount,
    'contribution_cents': contribution ?? amount,
    'fx_status': status,
    'membership': membership,
  };

  group('resolvePocketDetailMembership', () {
    test('server membership decides synced rows and excluded rows', () {
      final removed = stored('removed');
      final server = PocketPeriodMembers.fromJson({
        'members': [member('a'), member('manual', membership: 'manual')],
        'excluded': [
          {'expense_id': removed, 'date': '2026-12-10'},
        ],
      });
      final result = resolvePocketDetailMembership(
        rows: [
          expense('a'),
          expense('manual', category: 'travel'),
          expense(removed),
          expense('other', category: 'travel'),
        ],
        pocketId: pocketId,
        pocketCurrency: 'USD',
        tracksAllCurrencies: false,
        categories: const ['groceries'],
        assignments: PocketAssignmentIndex.from([
          decision('manual', PocketAssignmentState.include),
          decision(removed, PocketAssignmentState.exclude),
        ]),
        server: server,
      );
      expect(result.source, PocketDetailMembershipSource.server);
      expect(result.membersById.keys, unorderedEquals(['a', 'manual']));
      expect(result.membersById['manual']!.membership, PocketMembership.manual);
      expect(result.removed.map((row) => row.expense.id), [removed]);
      expect(result.removed.single.categoryMatches, isTrue);
    });

    test('pending decisions and local edits override the server read', () {
      final a = stored('a');
      final server = PocketPeriodMembers.fromJson({
        'members': [member(a), member('b')],
        'excluded': const [],
      });
      final result = resolvePocketDetailMembership(
        rows: [
          expense(a),
          expense('b'),
          expense('c', category: 'travel'),
          expense('optimistic_new'),
        ],
        pocketId: pocketId,
        pocketCurrency: 'USD',
        tracksAllCurrencies: false,
        categories: const ['groceries'],
        assignments: PocketAssignmentIndex.from([
          decision(a, PocketAssignmentState.exclude, pending: true),
          decision('c', PocketAssignmentState.include, pending: true),
        ]),
        server: server,
        locallyChangedExpenseIds: const {'optimistic_new'},
      );
      expect(
        result.membersById.keys,
        unorderedEquals(['b', 'c', 'optimistic_new']),
      );
      expect(result.membersById['c']!.isPendingDecision, isTrue);
      expect(result.membersById['c']!.membership, PocketMembership.manual);
      expect(result.removed.single.expense.id, a);
      expect(result.removed.single.isPendingDecision, isTrue);
    });

    test('rows the server cannot resolve are not offered for Add back', () {
      final occurrence = expense(
        'optimistic-recurring-occurrence-${stored('series')}-2026-12-17',
        parentRecurringId: stored('series'),
        idempotencyKey: 'recurring-occurrence-key',
      );
      final result = resolvePocketDetailMembership(
        rows: [occurrence],
        pocketId: pocketId,
        pocketCurrency: 'USD',
        tracksAllCurrencies: false,
        categories: const ['groceries'],
        assignments: PocketAssignmentIndex.from([
          decision(occurrence.id, PocketAssignmentState.exclude),
        ]),
      );
      expect(result.removed, isEmpty);
    });

    test('without a server read every row follows the local rules', () {
      final result = resolvePocketDetailMembership(
        rows: [
          expense('a'),
          expense('b', category: null),
          expense('c', category: 'travel'),
          expense('income', type: 'income', multiplier: 0),
          expense('transfer', multiplier: 0),
          expense('refund', multiplier: -1),
        ],
        pocketId: pocketId,
        pocketCurrency: 'USD',
        tracksAllCurrencies: false,
        categories: const ['groceries', 'uncategorized'],
        assignments: PocketAssignmentIndex.empty,
      );
      expect(result.source, PocketDetailMembershipSource.local);
      expect(result.membersById.keys, unorderedEquals(['a', 'b', 'refund']));
      expect(result.membersById['refund']!.contributionCents, -1000);
    });

    group('a bank refund (stored as income, lowers spending)', () {
      // As the backend sends them: positive cents, the counting fields decide.
      final rows = [
        expense('shoes', cents: 10000),
        expense('refund', cents: 4000, type: 'income', multiplier: -1),
        expense('salary', cents: 90000, type: 'income', multiplier: 0),
        expense('card-payment', cents: 5000, multiplier: 0),
        expense('transfer-in', cents: 7000, type: 'income', multiplier: 0),
      ];

      PocketDetailsV2Rows resolved({PocketPeriodMembers? server}) =>
          pocketDetailsV2RowsFor(
            resolvePocketDetailMembership(
              rows: rows,
              pocketId: pocketId,
              pocketCurrency: 'USD',
              tracksAllCurrencies: false,
              categories: const ['groceries'],
              assignments: PocketAssignmentIndex.empty,
              server: server,
            ),
            pocketCurrency: 'USD',
          );

      double total(PocketDetailsV2Rows rows) => rows.aggregateTransactions.fold(
        0,
        (sum, row) => sum + row.spendingEffect,
      );

      test('is listed, and the list adds up to the server total', () {
        final result = resolved(
          server: PocketPeriodMembers.fromJson({
            'spent_cents': 6000,
            'members': [
              member('shoes', amount: 10000),
              member('refund', amount: -4000),
            ],
          }),
        );
        expect(
          result.transactions.map((row) => row.id),
          unorderedEquals(['shoes', 'refund']),
        );
        expect(total(result), 60);
      });

      test('is listed offline too; salary, transfers and card payments are '
          'not', () {
        final result = resolved();
        expect(
          result.transactions.map((row) => row.id),
          unorderedEquals(['shoes', 'refund']),
        );
        expect(total(result), 60);
      });
    });

    test('base Pockets ignore other currencies', () {
      final result = resolvePocketDetailMembership(
        rows: [
          expense('eur', currency: 'EUR'),
          expense('usd'),
        ],
        pocketId: pocketId,
        pocketCurrency: 'USD',
        tracksAllCurrencies: false,
        categories: const ['groceries'],
        assignments: PocketAssignmentIndex.empty,
      );
      expect(result.membersById.keys, ['usd']);
    });

    test(
      'all-currency Pockets keep server conversion and estimate the rest',
      () {
        final server = PocketPeriodMembers.fromJson({
          'members': [
            member(
              'eur',
              currency: 'EUR',
              amount: 1000,
              contribution: 1170,
              status: 'converted',
            ),
            member(
              'old',
              currency: 'EUR',
              amount: 1000,
              contribution: 1100,
              status: 'estimated',
            ),
            member(
              'xyz',
              currency: 'XYZ',
              amount: 1000,
              contribution: null,
              status: 'missing',
            ),
          ],
          'excluded': const [],
        });
        final result = resolvePocketDetailMembership(
          rows: [
            expense('eur', currency: 'EUR'),
            expense('old', currency: 'EUR'),
            expense('xyz', currency: 'XYZ'),
            expense('optimistic_myr', currency: 'MYR'),
            expense('optimistic_abc', currency: 'ABC'),
          ],
          pocketId: pocketId,
          pocketCurrency: 'USD',
          tracksAllCurrencies: true,
          categories: const ['groceries'],
          assignments: PocketAssignmentIndex.empty,
          server: server,
          locallyChangedExpenseIds: const {'optimistic_myr', 'optimistic_abc'},
          rates: const {'USD': 1.0, 'MYR': 4.0},
        );
        final byId = result.membersById;
        expect(byId['eur']!.contributionCents, 1170);
        expect(byId['eur']!.status, PocketContributionStatus.converted);
        expect(byId['old']!.isApproximate, isTrue);
        expect(byId['xyz']!.contributionCents, isNull);
        expect(byId['xyz']!.status, PocketContributionStatus.missing);
        expect(byId['optimistic_myr']!.contributionCents, 250);
        expect(
          byId['optimistic_myr']!.status,
          PocketContributionStatus.estimated,
        );
        expect(
          byId['optimistic_abc']!.status,
          PocketContributionStatus.missing,
          reason: 'never 1:1, never zero',
        );

        final rows = pocketDetailsV2RowsFor(result, pocketCurrency: 'USD');
        expect(
          rows.aggregateTransactions.map((row) => row.id),
          isNot(contains('xyz')),
          reason: 'rows without a rate are not counted',
        );
        expect(
          rows.aggregateTransactions.every((row) => row.currency == 'USD'),
          isTrue,
        );
        expect(rows.transactions.map((row) => row.currency), contains('EUR'));
      },
    );

    test('keeps projected members from the server and dedupes local ones', () {
      final localProjected = expense(
        buildProjectedRecurringExpenseId('rec-1', DateTime(2026, 12, 20)),
        day: 20,
      );
      final server = PocketPeriodMembers.fromJson({
        'members': [
          {
            'row_id': 'p1',
            'recurring_id': 'rec-1',
            'is_projected': true,
            'date': '2026-12-20',
            'category': 'groceries',
            'currency': 'USD',
            'amount_cents': 1000,
            'contribution_cents': 1000,
            'fx_status': 'native',
            'membership': 'category',
          },
          {
            'row_id': 'p2',
            'recurring_id': 'rec-2',
            'is_projected': true,
            'date': '2026-12-25',
            'category': 'groceries',
            'currency': 'USD',
            'amount_cents': 500,
            'contribution_cents': 500,
            'fx_status': 'native',
            'membership': 'category',
          },
        ],
        'excluded': const [],
      });
      final result = resolvePocketDetailMembership(
        rows: const [],
        projectedRows: [localProjected],
        pocketId: pocketId,
        pocketCurrency: 'USD',
        tracksAllCurrencies: false,
        categories: const ['groceries'],
        assignments: PocketAssignmentIndex.from([
          PocketAssignment(
            expenseId: localProjected.id,
            pocketId: pocketId,
            state: PocketAssignmentState.exclude,
          ),
        ]),
        server: server,
      );
      expect(result.members, hasLength(2));
      expect(result.members.every((member) => member.isProjected), isTrue);
      expect(
        result.members.map((member) => member.expense.id),
        contains(
          buildProjectedRecurringExpenseId('rec-2', DateTime(2026, 12, 25)),
        ),
      );
    });
  });

  group('selectPocketCandidateExpenses', () {
    test(
      'offers eligible non-members in any currency (manual adds convert)',
      () {
        final candidates = selectPocketCandidateExpenses(
          rows: [
            expense(stored('member')),
            expense(stored('travel'), category: 'travel'),
            expense(stored('eur'), category: 'travel', currency: 'EUR'),
            expense(stored('removed')),
            expense(stored('listed'), category: 'travel'),
            expense(stored('transfer'), category: 'travel', multiplier: 0),
            expense(
              stored('income'),
              category: 'travel',
              type: 'income',
              multiplier: 0,
            ),
          ],
          pocketId: pocketId,
          pocketCurrency: 'USD',
          tracksAllCurrencies: false,
          categories: const ['groceries'],
          assignments: PocketAssignmentIndex.from([
            decision(stored('removed'), PocketAssignmentState.exclude),
          ]),
          excludedIds: {stored('listed')},
        );
        expect(
          candidates.map((row) => row.id),
          unorderedEquals([stored('travel'), stored('eur')]),
        );
      },
    );

    test('offers a bank refund, which other income is not', () {
      final candidates = selectPocketCandidateExpenses(
        rows: [
          expense(
            stored('refund'),
            category: 'travel',
            type: 'income',
            multiplier: -1,
          ),
          expense(
            stored('salary'),
            category: 'travel',
            type: 'income',
            multiplier: 0,
          ),
        ],
        pocketId: pocketId,
        pocketCurrency: 'USD',
        tracksAllCurrencies: false,
        categories: const ['groceries'],
        assignments: PocketAssignmentIndex.empty,
      );
      expect(candidates.map((row) => row.id), [stored('refund')]);
    });

    test('all-currency Pockets offer every currency', () {
      final candidates = selectPocketCandidateExpenses(
        rows: [expense(stored('eur'), category: 'travel', currency: 'EUR')],
        pocketId: pocketId,
        pocketCurrency: 'USD',
        tracksAllCurrencies: true,
        categories: const ['groceries'],
        assignments: PocketAssignmentIndex.empty,
      );
      expect(candidates.map((row) => row.id), [stored('eur')]);
    });

    test('offers stored rows and keyed pending saves, never rows the server '
        'cannot resolve', () {
      final series = stored('series');
      final candidates = selectPocketCandidateExpenses(
        rows: [
          expense(stored('synced'), category: 'travel'),
          // Offline save-expense create: resolved through its save key.
          expense(
            'optimistic_1',
            category: 'travel',
            idempotencyKey: 'mobile:optimistic_1',
          ),
          // Confirmed recurring occurrence that has not synced: no receipt.
          expense(
            'optimistic-recurring-occurrence-$series-2026-12-17',
            category: 'travel',
            parentRecurringId: series,
            idempotencyKey: 'recurring-occurrence-key',
          ),
          expense(
            buildProjectedRecurringExpenseId(series, DateTime(2026, 12, 18)),
            category: 'travel',
          ),
          expense('local-without-key', category: 'travel'),
        ],
        pocketId: pocketId,
        pocketCurrency: 'USD',
        tracksAllCurrencies: false,
        categories: const ['groceries'],
        assignments: PocketAssignmentIndex.empty,
      );
      expect(
        candidates.map((row) => row.id),
        unorderedEquals([stored('synced'), 'optimistic_1']),
      );
    });
  });

  group('pocketMembershipChanges', () {
    test('adds, removes and restores with the minimal decision', () {
      final row = expense('e');
      final assignments = PocketAssignmentIndex.from(const [
        PocketAssignment(
          expenseId: 'e',
          pocketId: 'excluded-category',
          state: PocketAssignmentState.exclude,
        ),
      ]);
      final changes = pocketMembershipChanges(
        expense: row,
        currentByPocketId: const {
          'category': PocketMembership.category,
          'manual': PocketMembership.manual,
          'excluded-category': null,
          'other': null,
          'unchanged': PocketMembership.category,
        },
        categoryMatchByPocketId: const {
          'category': true,
          'excluded-category': true,
          'other': false,
          'unchanged': true,
        },
        selectedPocketIds: const {'excluded-category', 'other', 'unchanged'},
        assignments: assignments,
      );
      expect(changes, {
        'category': PocketAssignmentState.exclude,
        'manual': PocketAssignmentState.automatic,
        'excluded-category': PocketAssignmentState.automatic,
        'other': PocketAssignmentState.include,
      });
    });
  });

  group('PocketPeriodMembersService', () {
    test('keeps the last good read when a later read fails', () async {
      var fail = false;
      Map<String, dynamic>? sentParams;
      final service = PocketPeriodMembersService((function, params) async {
        expect(function, 'get_pocket_period_members_v1');
        sentParams = params;
        if (fail) throw StateError('offline');
        return {
          'members': [member('a')],
          'excluded': const [],
        };
      });
      Future<PocketPeriodMembersRead> read() => service.read(
        userId: 'u1',
        scope: 'household',
        householdId: 'h1',
        periodMonth: DateTime(2026, 12, 25),
        pocketId: pocketId,
        includeProjectedRecurring: true,
      );

      final first = await read();
      expect(first.source, PocketDetailMembershipSource.server);
      expect(sentParams, {
        'p_user_id': 'u1',
        'p_scope': 'household',
        'p_household_id': 'h1',
        'p_budget_month': '2026-12-01',
        'p_pocket_id': pocketId,
        'p_include_projected_recurring': true,
      });

      fail = true;
      final offline = await read();
      expect(offline.source, PocketDetailMembershipSource.cached);
      expect(offline.members!.actualMembersByExpenseId.keys, ['a']);

      service.clear();
      final empty = await read();
      expect(empty.source, PocketDetailMembershipSource.local);
      expect(empty.members, isNull);
    });
  });
}
