import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/plaid/models/synced_transaction.dart';
import 'package:moneko/core/plaid/plaid_sync_review_state.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';

void main() {
  group('Plaid sync review gate', () {
    test('fails closed when Plaid sync status is unavailable', () {
      expect(
        canFinishPlaidReview(
          isPlaid: true,
          syncStatus: null,
          isPreparing: false,
          isUpdatingWallet: false,
          isCompleting: false,
          hasError: false,
        ),
        isFalse,
      );
    });

    test('blocks completion until initial Plaid import is complete', () {
      const incomplete = PlaidSyncStatus(
        initialUpdateComplete: false,
        historicalUpdateComplete: false,
      );
      const completeEnough = PlaidSyncStatus(
        initialUpdateComplete: true,
        historicalUpdateComplete: false,
      );

      expect(
        canFinishPlaidReview(
          isPlaid: true,
          syncStatus: incomplete,
          isPreparing: false,
          isUpdatingWallet: false,
          isCompleting: false,
          hasError: false,
        ),
        isFalse,
      );
      expect(
        canFinishPlaidReview(
          isPlaid: true,
          syncStatus: completeEnough,
          isPreparing: false,
          isUpdatingWallet: false,
          isCompleting: false,
          hasError: false,
        ),
        isTrue,
      );
    });

    test('blocks every exit while work or errors remain', () {
      const complete = PlaidSyncStatus(
        initialUpdateComplete: true,
        historicalUpdateComplete: true,
      );

      for (final state in [
        (true, false, false, false),
        (false, true, false, false),
        (false, false, true, false),
        (false, false, false, true),
      ]) {
        expect(
          canFinishPlaidReview(
            isPlaid: true,
            syncStatus: complete,
            isPreparing: state.$1,
            isUpdatingWallet: state.$2,
            isCompleting: state.$3,
            hasError: state.$4,
          ),
          isFalse,
        );
      }
    });

    test('non-Plaid review does not require Plaid status metadata', () {
      expect(
        canFinishPlaidReview(
          isPlaid: false,
          syncStatus: null,
          isPreparing: false,
          isUpdatingWallet: false,
          isCompleting: false,
          hasError: false,
        ),
        isTrue,
      );
    });
  });

  group('Plaid review questions', () {
    var count = 0;
    SyncedTransaction payment(
      String? merchant,
      int cents, {
      String type = 'expense',
      String? rawText,
      String currency = 'CAD',
      String state = 'needs_review',
    }) => SyncedTransaction(
      expense: ExpenseEntry(
        id: 'payment-${count += 1}',
        date: DateTime(2026, 12, 20),
        amountCents: cents,
        currency: currency,
        merchant: merchant,
        rawText: rawText,
        type: type,
        createdAt: DateTime(2026, 12, 20),
      ),
      isRecurring: false,
      recurrenceRule: null,
      classificationReviewState: state,
    );

    test('ask once per payee and direction, the largest sum first', () {
      final small = payment('Friend', 100);
      final rent = payment('J. Landlord', 90000);
      final rentAgain = payment(' j. landlord ', 95000);
      final back = payment('J. Landlord', 500, type: 'income');
      final questions = plaidReviewQuestions([small, rent, rentAgain, back]);

      expect(questions.map((question) => question.transactions), [
        [rent, rentAgain],
        [back],
        [small],
      ]);
      expect(questions.map((question) => question.isMoneyIn), [
        false,
        true,
        false,
      ]);
      expect(questions.first.payee, 'J. Landlord');
      expect(questions.first.totalCents, 185000);
      expect(questions.map((question) => question.key).toSet(), hasLength(3));
    });

    test('tell people apart who are paid through the same app', () {
      final questions = plaidReviewQuestions([
        payment('Zelle', 200, rawText: 'Zelle payment to Ann'),
        payment('Zelle', 100, rawText: 'Zelle payment to Bob'),
      ]);
      expect(questions.map((question) => question.payee), [
        'Zelle payment to Ann',
        'Zelle payment to Bob',
      ]);
    });

    test('name the payee without saying the same twice', () {
      for (final (name, text, payee) in [
        ('J. Landlord', 'J. LANDLORD', 'J. LANDLORD'),
        ('J. Landlord', null, 'J. Landlord'),
        (null, 'Rent', 'Rent'),
        ('J. Landlord', 'Rent', 'J. Landlord · Rent'),
        (null, null, ''),
      ]) {
        final question = plaidReviewQuestions([
          payment(name, 90000, rawText: text),
        ]).single;
        expect(question.payee, payee);
      }
    });

    test('leave out what is settled or answered', () {
      expect(
        plaidReviewQuestions([
          for (final state in [
            'not_required',
            'user_override',
            'provider_restored',
          ])
            payment('J. Landlord', 90000, state: state),
        ]),
        isEmpty,
      );
    });

    test('have a sum only in one currency', () {
      final [cad, usd] = [
        for (final currency in ['CAD', 'USD'])
          payment('J. Landlord', 90000, currency: currency),
      ];
      expect(plaidReviewQuestions([cad]).single.currency, 'CAD');
      expect(plaidReviewQuestions([cad, usd]).single.currency, isNull);
    });

    test('offer only types that fit the direction', () {
      final [out, into] = plaidReviewQuestions([
        payment('J. Landlord', 90000),
        payment('J. Landlord', 500, type: 'income'),
      ]).map((question) => question.analyticsClasses).toList();
      expect(out.take(3), ['consumer_spend', 'transfer_out', 'debt_payment']);
      expect(into.take(3), ['income', 'transfer_in', 'refund_or_reversal']);
      expect(out.toSet().intersection(into.toSet()), {
        'cash_movement',
        'unknown',
      });
    });
  });
}
