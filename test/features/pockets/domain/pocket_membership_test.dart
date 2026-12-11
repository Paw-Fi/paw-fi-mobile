import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';

// Shared vectors with the SQL suite
// (moneko-web supabase/tests/pockets_v2_postgres_test.ts).
void main() {
  const pocket = 'pocket-groceries';
  PocketMembership? member({
    String? expenseId = 'e1',
    bool projected = false,
    String? category = 'groceries',
    String? currency = 'USD',
    String pocketCurrency = 'USD',
    bool tracksAll = false,
    Set<String> categories = const {'groceries'},
    List<PocketAssignment> assignments = const [],
    String nullKey = '',
  }) => resolvePocketMembership(
    expenseId: expenseId,
    isProjected: projected,
    category: category,
    expenseCurrency: currency,
    pocketId: pocket,
    pocketCurrency: pocketCurrency,
    tracksAllCurrencies: tracksAll,
    pocketCategories: categories,
    assignments: PocketAssignmentIndex.from(assignments),
    nullCategoryKey: nullKey,
  );
  PocketAssignment decision(
    PocketAssignmentState state, {
    String expense = 'e1',
    bool pending = false,
  }) => PocketAssignment(
    expenseId: expense,
    pocketId: pocket,
    state: state,
    isPending: pending,
  );

  group('precedence', () {
    test(
      'automatic category match with no decisions equals legacy matching',
      () {
        expect(member(), PocketMembership.category);
        expect(member(category: ' Groceries '), PocketMembership.category);
        expect(member(category: 'travel'), isNull);
      },
    );

    test('explicit include adds a non-matching row', () {
      expect(
        member(
          category: 'travel',
          assignments: [decision(PocketAssignmentState.include)],
        ),
        PocketMembership.manual,
      );
    });

    test(
      'a matched and included row is one category member (counted once)',
      () {
        expect(
          member(assignments: [decision(PocketAssignmentState.include)]),
          PocketMembership.category,
        );
      },
    );

    test('explicit exclusion beats category matching and inclusion', () {
      expect(
        member(assignments: [decision(PocketAssignmentState.exclude)]),
        isNull,
      );
    });

    test('automatic reset restores category behaviour', () {
      expect(
        member(
          assignments: [
            decision(PocketAssignmentState.exclude),
            decision(PocketAssignmentState.automatic, pending: true),
          ],
        ),
        PocketMembership.category,
      );
    });

    test('later pending decisions override confirmed ones', () {
      final index = PocketAssignmentIndex.from([
        decision(PocketAssignmentState.include),
        decision(PocketAssignmentState.exclude, pending: true),
      ]);
      expect(index.stateFor('e1', pocket), PocketAssignmentState.exclude);
      expect(index.isPending('e1', pocket), isTrue);
      expect(index.pocketIdsWithDecisions, {pocket});
    });

    test('projected occurrences follow category matching only', () {
      expect(
        member(
          projected: true,
          category: 'travel',
          assignments: [decision(PocketAssignmentState.include)],
        ),
        isNull,
      );
      expect(
        member(
          projected: true,
          assignments: [decision(PocketAssignmentState.exclude)],
        ),
        PocketMembership.category,
      );
    });

    test('null category keys follow each path', () {
      expect(
        member(category: null, categories: {'uncategorized'}),
        isNull,
        reason: 'legacy mobile matched a missing category as empty',
      );
      expect(
        member(
          category: null,
          categories: {'uncategorized'},
          nullKey: 'uncategorized',
        ),
        PocketMembership.category,
        reason: 'V2 Pockets follow the server coalesce',
      );
    });
  });

  group('currency policy', () {
    test('base Pockets do not auto-add other currencies', () {
      expect(member(currency: 'EUR'), isNull);
    });

    test('an explicit inclusion counts in any currency', () {
      expect(
        member(
          currency: 'EUR',
          category: 'travel',
          assignments: [decision(PocketAssignmentState.include)],
        ),
        PocketMembership.manual,
      );
      expect(
        member(
          currency: 'EUR',
          assignments: [decision(PocketAssignmentState.include)],
        ),
        PocketMembership.manual,
        reason: 'a matching category in another currency is still manual',
      );
    });

    test('an explicit exclusion still wins in any currency', () {
      expect(
        member(
          currency: 'EUR',
          assignments: [decision(PocketAssignmentState.exclude)],
        ),
        isNull,
      );
    });

    test('all-currency Pockets accept every currency', () {
      expect(
        member(currency: 'MYR', tracksAll: true),
        PocketMembership.category,
      );
    });
  });

  group('decision helpers', () {
    test('removing a member', () {
      expect(
        removalStateFor(PocketMembership.category),
        PocketAssignmentState.exclude,
      );
      expect(
        removalStateFor(PocketMembership.manual),
        PocketAssignmentState.automatic,
      );
    });

    test('adding a non-member', () {
      expect(
        additionStateFor(
          categoryMatches: true,
          current: PocketAssignmentState.exclude,
        ),
        PocketAssignmentState.automatic,
      );
      expect(
        additionStateFor(
          categoryMatches: false,
          current: PocketAssignmentState.automatic,
        ),
        PocketAssignmentState.include,
      );
    });
  });

  group('local conversion estimate', () {
    const rates = {'USD': 1.0, 'EUR': 0.8, 'MYR': 4.0, 'GBP': 0.5};
    test('converts once and rounds half away from zero', () {
      expect(
        estimatePocketContributionCents(
          amountCents: 10000,
          fromCurrency: 'MYR',
          toCurrency: 'EUR',
          rates: rates,
        ),
        2000,
      );
      expect(
        estimatePocketContributionCents(
          amountCents: 5,
          fromCurrency: 'USD',
          toCurrency: 'GBP',
          rates: rates,
        ),
        3,
      );
      expect(
        estimatePocketContributionCents(
          amountCents: -5,
          fromCurrency: 'USD',
          toCurrency: 'GBP',
          rates: rates,
        ),
        -3,
      );
    });

    test('a missing rate is unknown, never 1:1 or zero', () {
      expect(
        estimatePocketContributionCents(
          amountCents: 500,
          fromCurrency: 'XYZ',
          toCurrency: 'EUR',
          rates: rates,
        ),
        isNull,
      );
    });
  });

  group('features', () {
    test('missing feature payload means legacy', () {
      final features = PocketFeatures.fromJson(null);
      expect(features.canAssignTransactions, isFalse);
      expect(features.canTrackAllCurrencies, isFalse);
    });

    test('writes need activation and capable Space members', () {
      final notCapable = PocketFeatures.fromJson({
        'transaction_assignments': true,
        'multi_currency_pockets': true,
        'members_capable': false,
      });
      expect(notCapable.canAssignTransactions, isFalse);
      final capable = PocketFeatures.fromJson({
        'transaction_assignments': true,
        'multi_currency_pockets': true,
        'members_capable': true,
        'required_client_capability': 1,
      });
      expect(capable.canAssignTransactions, isTrue);
      expect(capable.canTrackAllCurrencies, isTrue);
      expect(
        PocketFeatures.fromJson(capable.toJson()).canAssignTransactions,
        isTrue,
      );
      // This client implements capability 2 (membership policies).
      expect(
        PocketFeatures.fromJson({
          'transaction_assignments': true,
          'members_capable': true,
          'required_client_capability': 2,
        }).canAssignTransactions,
        isTrue,
      );
      final future = PocketFeatures.fromJson({
        'transaction_assignments': true,
        'members_capable': true,
        'required_client_capability': 3,
      });
      expect(
        future.canAssignTransactions,
        isFalse,
        reason: 'a newer server contract is not offered to this client',
      );
    });
  });
}
