import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moneko/core/navigation/pending_space_link.dart';
import 'package:moneko/features/home/presentation/widgets/next_action_card.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_feedback.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/domain/budget_recommender.dart';

Future<SharedPreferences> _prefs([Map<String, Object> values = const {}]) {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

const _invite = PendingSpaceLink.invite('token');
const _space = PendingSpaceLink.space('space-1');

void main() {
  group('signed-in accounts', () {
    test('a waiting invitation comes before any setup', () async {
      final prefs = await _prefs();
      for (final link in const [_invite, _space, PendingSpaceLink.joined()]) {
        expect(
          signedInLocation(prefs, 'u1', spaceLink: link),
          spaceLinkLocation,
        );
      }
    });

    test(
      'an account in the app keeps its screen when an invitation arrives',
      () async {
        final prefs = await _prefs({'onboarding_completed:u1': true});
        expect(
          signedInLocation(prefs, 'u1', spaceLink: _invite),
          dashboardLocation,
        );
        expect(
          signedInLocation(prefs, 'u1', spaceLink: _space),
          spaceLinkLocation,
        );
      },
    );

    test('an unknown account is checked before it is set up', () async {
      expect(
        signedInLocation(await _prefs(), 'u1', spaceLink: null),
        accountCheckLocation,
      );
    });

    test('someone who opened a Space enters without personal setup', () async {
      final prefs = await _prefs({'onboarding_opened_space:u1': true});
      expect(signedInLocation(prefs, 'u1', spaceLink: null), dashboardLocation);
      expect(OnboardingAccountState(prefs, 'u1').isCompleted, isFalse);
    });

    test('a new account continues where its setup stopped', () async {
      final prefs = await _prefs({'onboarding_account_new:u1': true});
      expect(
        signedInLocation(prefs, 'u1', spaceLink: null),
        onboardingPostLocation,
      );
      final store = OnboardingPreauthDraftStore(prefs, uid: 'u1');
      await store.save(
        store.load().copyWith(intent: OnboardingIntent.makeBudget),
      );
      expect(
        signedInLocation(prefs, 'u1', spaceLink: null),
        onboardingBudgetLocation,
      );
      await store.markPreauthCompleted();
      expect(
        signedInLocation(prefs, 'u1', spaceLink: null),
        onboardingPrepareLocation,
      );
      await store.markSyncedForUser('u1', store.load());
      expect(
        signedInLocation(prefs, 'u1', spaceLink: null),
        onboardingPostLocation,
      );
    });

    test('one account never sees what another one did here', () async {
      final prefs = await _prefs({
        'onboarding_completed:u1': true,
        'onboarding_account_new:u1': true,
      });
      expect(
        signedInLocation(prefs, 'u2', spaceLink: null),
        accountCheckLocation,
      );
    });
  });

  group('guests', () {
    test('an invitation interrupts a draft and the draft is kept', () async {
      final prefs = await _prefs();
      final store = OnboardingPreauthDraftStore(prefs);
      await store.save(
        store.load().copyWith(
          intent: OnboardingIntent.makeBudget,
          selectedCurrency: 'EUR',
        ),
      );
      expect(guestLocation(prefs, spaceLink: _invite), spaceLinkLocation);
      expect(guestLocation(prefs, spaceLink: null), onboardingBudgetLocation);
      expect(store.load().selectedCurrency, 'EUR');
    });

    test('a finished choice leads to creating the account', () async {
      final prefs = await _prefs();
      expect(guestLocation(prefs, spaceLink: null), onboardingIntroLocation);
      await markOnboardingIntroSeen(prefs);
      expect(guestLocation(prefs, spaceLink: null), onboardingIntentLocation);
      await OnboardingPreauthDraftStore(prefs).markPreauthCompleted();
      expect(
        guestLocation(prefs, spaceLink: null),
        onboardingCreateAccountLocation,
      );
    });
  });

  group('the draft', () {
    test(
      'belongs to the first account that signs in, and to no other',
      () async {
        final prefs = await _prefs();
        final guest = OnboardingPreauthDraftStore(prefs);
        await guest.save(guest.load().copyWith(selectedCurrency: 'JPY'));
        await guest.markPreauthCompleted();

        final first = OnboardingPreauthDraftStore(prefs, uid: 'u1');
        await first.adopt();
        expect(first.load().selectedCurrency, 'JPY');
        expect(first.isPreauthCompleted(), isTrue);

        final second = OnboardingPreauthDraftStore(prefs, uid: 'u2');
        await second.adopt();
        expect(second.load().selectedCurrency, isEmpty);
        expect(second.isPreauthCompleted(), isFalse);
      },
    );

    test('of someone who signs in to an account this device knows is not left '
        'for the next account', () async {
      final prefs = await _prefs({'onboarding_completed:known': true});
      final guest = OnboardingPreauthDraftStore(prefs);
      await guest.save(
        guest.load().copyWith(
          intent: OnboardingIntent.makeBudget,
          selectedCurrency: 'JPY',
        ),
      );
      await guest.markPreauthCompleted();
      // Only known accounts: an unknown one is looked up first.
      claimGuestDraftForKnownAccount(prefs, 'new');
      expect(guest.hasDraft, isTrue);
      claimGuestDraftForKnownAccount(prefs, 'known');

      final known = OnboardingPreauthDraftStore(prefs, uid: 'known');
      expect(known.load().selectedCurrency, 'JPY');
      final next = OnboardingPreauthDraftStore(prefs, uid: 'new');
      await next.adopt();
      expect(next.hasDraft, isFalse);
      expect(next.isPreauthCompleted(), isFalse);
    });

    test('is not readable for an account before it takes it over', () async {
      final prefs = await _prefs();
      final guest = OnboardingPreauthDraftStore(prefs);
      await guest.save(guest.load().copyWith(selectedCurrency: 'JPY'));
      await guest.markPreauthCompleted();
      final account = OnboardingPreauthDraftStore(prefs, uid: 'u1');
      expect(account.load().selectedCurrency, isEmpty);
      expect(account.isPreauthCompleted(), isFalse);
    });

    test(
      'an earlier version applied to one account reaches no other',
      () async {
        final applied = jsonEncode({
          'currentStep': 6,
          'flowVersion': 6,
          'selectedCurrency': 'EUR',
          'monthlyBudget': 1800,
          'updatedAtIso': '2026-11-01T10:00:00.000',
        });
        final prefs = await _prefs({
          'onboarding_preauth_draft_v2': applied,
          'onboarding_preauth_completed': true,
          'onboarding_preauth_bound:old': applied,
          'onboarding_preauth_synced:old': true,
        });
        final next = OnboardingPreauthDraftStore(prefs, uid: 'new');
        await next.adopt();
        expect(next.hasDraft, isFalse);
        expect(next.isPreauthCompleted(), isFalse);
        expect(OnboardingPreauthDraftStore(prefs).hasDraft, isFalse);
      },
    );

    test('forgets its amounts when the currency changes', () {
      final draft = OnboardingPreauthDraft.initial()
          .withAnswer('monthly_spending_limit', 3000)
          .copyWith(monthlyBudget: 3000, selectedCurrency: 'EUR');
      expect(draft.withCurrency('EUR').monthlyBudget, 3000);
      final changed = draft.withCurrency('JPY');
      expect(changed.monthlyBudget, 0);
      expect(changed.hasTypedBudget, isFalse);
      expect(changed.answers, {'currency': 'JPY'});
    });

    test('from an earlier version counts as a budget', () async {
      final prefs = await _prefs({
        'onboarding_preauth_draft_v2': jsonEncode({
          'currentStep': 6,
          'flowVersion': 6,
          'selectedCurrency': 'EUR',
          'monthlyBudget': 1800,
        }),
      });
      final draft = OnboardingPreauthDraftStore(prefs).load();
      expect(draft.intent, OnboardingIntent.makeBudget);
      expect(draft.monthlyBudget, 1800);
      // Its amount could be the suggested one, so it is not called typed.
      expect(draft.hasTypedBudget, isFalse);
    });

    test('keeps every new field through storage', () async {
      final prefs = await _prefs();
      final store = OnboardingPreauthDraftStore(prefs);
      await store.save(
        OnboardingPreauthDraft.initial()
            .withAnswer('starter_category_limit', 120)
            .copyWith(
              intent: OnboardingIntent.makeBudget,
              firstAction: OnboardingFirstAction.addExpense,
              starterCategory: 'groceries',
              starterCategoryAmount: 120,
              planChoice: OnboardingPlanChoice.later,
            ),
      );
      final loaded = store.load();
      expect(loaded.starterCategory, 'groceries');
      expect(loaded.starterCategoryAmount, 120);
      expect(loaded.planChoice, OnboardingPlanChoice.later);
      expect(loaded.firstAction, OnboardingFirstAction.addExpense);
      expect(loaded.answers, {'starter_category_limit': 120});
    });
  });

  group('feedback', () {
    final budget = OnboardingPreauthDraft.initial()
        .withAnswer('intent', 'make_budget')
        .withAnswer('currency', 'EUR')
        .withAnswer('monthly_spending_limit', 1500)
        .copyWith(
          intent: OnboardingIntent.makeBudget,
          selectedCurrency: 'EUR',
          monthlyBudget: 1500,
        );

    test('is one object with the rating, the reason and the answers', () {
      expect(
        buildOnboardingFeedback(
          rating: 4,
          reasons: const {},
          reason: ' Too long ',
          draft: budget,
        ),
        {
          'rating': 4,
          'reasons': <String>[],
          'reason': 'Too long',
          'answers': {
            'intent': 'make_budget',
            'currency': 'EUR',
            'monthly_spending_limit': 1500,
          },
        },
      );
    });

    test('has no reason at five stars or when it is blank', () {
      expect(
        buildOnboardingFeedback(
          rating: 5,
          reasons: const {},
          reason: 'x',
          draft: budget,
        )['reason'],
        isNull,
      );
      expect(
        buildOnboardingFeedback(
          rating: 1,
          reasons: const {},
          reason: '  ',
          draft: budget,
        )['reason'],
        isNull,
      );
    });

    test('leaves out estimates and the answers of an abandoned path', () {
      expect(
        OnboardingPreauthDraft.initial()
            .withAnswer('currency', 'EUR')
            .copyWith(intent: OnboardingIntent.makeBudget, monthlyBudget: 2000)
            .finalAnswers,
        {'intent': 'make_budget', 'currency': 'EUR'},
      );
      expect(
        budget
            .withAnswer('housing', 'rent')
            .withAnswer('first_action', 'add_expense')
            .copyWith(intent: OnboardingIntent.trackSpending)
            .finalAnswers,
        {
          'intent': 'track_spending',
          'currency': 'EUR',
          'first_action': 'add_expense',
        },
      );
    });

    test('keeps one submission per account across retries', () async {
      final prefs = await _prefs();
      final id = onboardingFeedbackSubmissionId(prefs, 'u1');
      expect(onboardingFeedbackSubmissionId(prefs, 'u1'), id);
      expect(onboardingFeedbackSubmissionId(prefs, 'u2'), isNot(id));
    });
  });

  group('a one-category start', () {
    final draft = OnboardingPreauthDraft.initial().copyWith(
      selectedCurrency: 'EUR',
      monthlyBudget: 2000,
      housingType: 'rent',
    );

    test('suggests what the full plan gives that Pocket', () {
      final full = planStarterBudget(draft);
      final one = planStarterCategory(draft, StarterPocket.groceries);
      expect(one.pockets.single.pocket, StarterPocket.groceries);
      expect(
        one.totalCents,
        full.pockets
            .firstWhere((share) => share.pocket == StarterPocket.groceries)
            .amountCents,
      );
      expect(one.pockets.single.categories, ['groceries', 'household']);
    });

    test('keeps a typed amount exactly', () {
      final one = planStarterCategory(
        draft.copyWith(starterCategoryAmount: 137.5),
        StarterPocket.diningOut,
      );
      expect(one.totalCents, 13750);
      expect(one.pockets.single.amountCents, 13750);
    });

    test('every offered category has something to track', () {
      for (final pocket in starterCategoryChoices) {
        final one = planStarterCategory(draft, pocket);
        expect(one.totalCents, greaterThan(0), reason: pocket.name);
        expect(one.pockets.single.categories, isNotEmpty, reason: pocket.name);
      }
    });
  });

  group('the next action on Home', () {
    HomeNextAction? resolve({
      bool isSpace = false,
      bool isBudgetUnfinished = false,
      bool isBudgetSaved = false,
      bool? hasTransactions,
      bool canOfferNotifications = true,
    }) => resolveHomeNextAction(
      isSpace: isSpace,
      isBudgetUnfinished: isBudgetUnfinished,
      isBudgetSaved: isBudgetSaved,
      hasTransactions: hasTransactions,
      canOfferNotifications: canOfferNotifications,
    );

    test('is a single step, the unfinished budget first', () {
      expect(resolve(isBudgetUnfinished: true), HomeNextAction.finishBudget);
      expect(
        resolve(isBudgetSaved: true, hasTransactions: false),
        HomeNextAction.firstExpense,
      );
      expect(resolve(isBudgetSaved: true), isNull);
      expect(
        resolve(isBudgetSaved: true, hasTransactions: true),
        HomeNextAction.notifications,
      );
      expect(resolve(canOfferNotifications: false), isNull);
    });

    test('never talks about a personal budget inside a Space', () {
      expect(
        resolve(isSpace: true, isBudgetUnfinished: true),
        HomeNextAction.notifications,
      );
    });

    test(
      'does not offer a budget that an earlier version already saved',
      () async {
        final prefs = await _prefs({
          'onboarding_preauth_draft_v2': jsonEncode({
            'currentStep': 9,
            'flowVersion': 6,
            'selectedCurrency': 'EUR',
          }),
          'onboarding_preauth_synced:u1': true,
        });
        expect(
          isBudgetDraftUnfinished(
            OnboardingPreauthDraftStore(prefs, uid: 'u1'),
          ),
          isFalse,
        );
      },
    );
  });
}
