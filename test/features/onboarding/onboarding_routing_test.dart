import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moneko/core/navigation/pending_space_link.dart';
import 'package:moneko/features/home/presentation/widgets/next_action_card.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_feedback.dart';
import 'package:moneko/features/onboarding/data/onboarding_heard_about.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/domain/budget_recommender.dart';

Future<SharedPreferences> _prefs([Map<String, Object> values = const {}]) {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

const _invite = PendingSpaceLink.invite('token');
const _space = PendingSpaceLink.space('space-1');

extension on OnboardingPreauthDraft {
  /// Every budget question has an answer.
  OnboardingPreauthDraft get answered => budgetQuestionIds.fold(
    this,
    (draft, question) => draft.withAnswer(question, 'any'),
  );
}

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
      final prefs = await _prefs({
        'onboarding_account_new:u1': true,
        'onboarding_heard_about:u1': 'sent',
      });
      expect(
        signedInLocation(prefs, 'u1', spaceLink: null),
        onboardingPostLocation,
      );
      final store = OnboardingPreauthDraftStore(prefs, uid: 'u1');
      await store.save(
        store.load().answered.copyWith(intent: OnboardingIntent.makeBudget),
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

    test('a new account first says where it heard about Moneko', () async {
      final prefs = await _prefs({'onboarding_account_new:u1': true});
      final store = OnboardingPreauthDraftStore(prefs, uid: 'u1');
      await store.save(
        store.load().answered.copyWith(intent: OnboardingIntent.makeBudget),
      );
      await store.markPreauthCompleted();
      String location({PendingSpaceLink? spaceLink}) =>
          signedInLocation(prefs, 'u1', spaceLink: spaceLink);
      expect(location(), onboardingHeardAboutLocation);
      // An invitation is not held up by it.
      expect(location(spaceLink: _invite), spaceLinkLocation);
      final heardAbout = OnboardingHeardAbout(prefs, 'u1');
      await heardAbout.answer(HeardAboutSource.other, otherText: 'a podcast');
      expect(location(), onboardingPrepareLocation);
      expect(heardAbout.unsent, {
        'id': isNotEmpty,
        'source': 'other',
        'source_label': 'other',
        'other_text': 'a podcast',
        'platform': isNotEmpty,
      });
      await heardAbout.markSent();
      expect(heardAbout.unsent, isNull);
      expect(location(), onboardingPrepareLocation);
    });

    test('a plan without all its answers is asked for them first', () async {
      final prefs = await _prefs({
        'onboarding_account_new:u1': true,
        'onboarding_heard_about:u1': 'sent',
        'onboarding_intro_seen': true,
      });
      final plan = OnboardingPreauthDraft.initial().answered.copyWith(
        intent: OnboardingIntent.makeBudget,
      );
      for (final uid in ['', 'u1']) {
        final store = OnboardingPreauthDraftStore(prefs, uid: uid);
        await store.markPreauthCompleted();
        String location() => uid.isEmpty
            ? guestLocation(prefs, spaceLink: null)
            : signedInLocation(prefs, uid, spaceLink: null);
        await store.save(plan.withAnswer('goal', null));
        expect(location(), onboardingBudgetLocation);
        expect(store.isReadyToPrepare, isFalse);
        await store.save(plan);
        expect(
          location(),
          uid.isEmpty
              ? onboardingCreateAccountLocation
              : onboardingPrepareLocation,
        );
        // Already confirmed, possibly half saved: it is only sent again.
        await store.save(
          plan
              .withAnswer('goal', null)
              .copyWith(planChoice: OnboardingPlanChoice.save),
        );
        expect(store.isReadyToPrepare, isTrue);
        // Tracking without a plan has nothing to ask.
        await store.save(
          OnboardingPreauthDraft.initial().copyWith(
            intent: OnboardingIntent.trackSpending,
            wantsStarterPockets: false,
          ),
        );
        expect(store.isReadyToPrepare, isTrue);
      }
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

    test(
      'a budget of another path continues too, one left out does not',
      () async {
        final prefs = await _prefs();
        await markOnboardingIntroSeen(prefs);
        final store = OnboardingPreauthDraftStore(prefs);
        for (final intent in [
          OnboardingIntent.trackSpending,
          OnboardingIntent.splitExpenses,
        ]) {
          final draft = store.load().copyWith(
            intent: intent,
            wantsStarterPockets: true,
          );
          await store.save(draft);
          expect(
            guestLocation(prefs, spaceLink: null),
            onboardingBudgetLocation,
          );
          await store.save(draft.copyWith(wantsStarterPockets: false));
          expect(
            guestLocation(prefs, spaceLink: null),
            onboardingIntentLocation,
          );
        }
      },
    );

    test('a confirmed budget is saved after its save was cut off', () async {
      final prefs = await _prefs();
      await OnboardingAccountState(prefs, 'u1').markConfirmedNew();
      await OnboardingHeardAbout(prefs, 'u1').markSent();
      final store = OnboardingPreauthDraftStore(prefs, uid: 'u1');
      final draft = store.load().copyWith(
        intent: OnboardingIntent.trackSpending,
        wantsStarterPockets: true,
        planChoice: OnboardingPlanChoice.save,
      );
      await store.save(draft);
      await store.markPreauthCompleted();
      // An earlier choice was already prepared.
      await store.markSyncedForUser('u1', draft);
      String location() => signedInLocation(prefs, 'u1', spaceLink: null);
      expect(location(), onboardingPrepareLocation);
      for (final settled in [
        draft.copyWith(planChoice: OnboardingPlanChoice.saved),
        draft.copyWith(planChoice: OnboardingPlanChoice.later),
        draft.copyWith(intent: OnboardingIntent.splitExpenses),
      ]) {
        await store.save(settled);
        expect(location(), onboardingPostLocation);
      }
    });

    test('a budget started again is not finished yet', () async {
      final prefs = await _prefs();
      final store = OnboardingPreauthDraftStore(prefs);
      await store.markPreauthCompleted();
      await store.startBudget(
        store.load().copyWith(intent: OnboardingIntent.splitExpenses),
      );
      expect(store.isPreauthCompleted(), isFalse);
      expect(guestLocation(prefs, spaceLink: null), onboardingBudgetLocation);
    });

    test('a phone that is already used asks to sign in', () async {
      for (final enter in [
        (OnboardingAccountState account) => account.markCompleted(),
        (OnboardingAccountState account) => account.markOpenedSpace(),
      ]) {
        final prefs = await _prefs();
        final account = OnboardingAccountState(prefs, 'u1');
        // Signed up, but never got into the app.
        await account.markConfirmedNew();
        expect(guestLocation(prefs, spaceLink: null), onboardingIntroLocation);
        await enter(account);
        expect(guestLocation(prefs, spaceLink: null), loginLocation);
        // An invitation, and a plan someone else started here, come first.
        expect(guestLocation(prefs, spaceLink: _invite), spaceLinkLocation);
        final store = OnboardingPreauthDraftStore(prefs);
        await store.save(
          store.load().copyWith(intent: OnboardingIntent.makeBudget),
        );
        expect(guestLocation(prefs, spaceLink: null), onboardingBudgetLocation);
      }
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
            .copyWith(
              intent: OnboardingIntent.trackSpending,
              wantsStarterPockets: false,
            )
            .finalAnswers,
        {
          'intent': 'track_spending',
          'currency': 'EUR',
          'first_action': 'add_expense',
        },
      );
    });

    test('keeps the answers of an optional budget that was made', () {
      expect(
        budget
            .withAnswer('housing', 'rent')
            .copyWith(
              intent: OnboardingIntent.splitExpenses,
              wantsStarterPockets: true,
            )
            .finalAnswers,
        containsPair('housing', 'rent'),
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

    test('offers a waiting plan only when it is a personal one', () async {
      final prefs = await _prefs();
      final store = OnboardingPreauthDraftStore(prefs, uid: 'u1');
      Future<bool> isOffered(String intent, {bool hasPlan = true}) async {
        await store.save(
          OnboardingPreauthDraft.initial().copyWith(
            intent: intent,
            wantsStarterPockets: hasPlan,
          ),
        );
        return isBudgetDraftUnfinished(store);
      }

      expect(await isOffered(OnboardingIntent.makeBudget), isTrue);
      // Only offered so far; nobody made it.
      expect(await isOffered(OnboardingIntent.trackSpending), isFalse);
      await store.markPreauthCompleted();
      expect(await isOffered(OnboardingIntent.trackSpending), isTrue);
      expect(
        await isOffered(OnboardingIntent.trackSpending, hasPlan: false),
        isFalse,
      );
      // Home would save it to Personal.
      expect(await isOffered(OnboardingIntent.splitExpenses), isFalse);
    });

    test('offers a confirmed plan until it is saved', () async {
      final prefs = await _prefs();
      final store = OnboardingPreauthDraftStore(prefs, uid: 'u1');
      final plan = OnboardingPreauthDraft.initial().answered.copyWith(
        intent: OnboardingIntent.makeBudget,
      );
      // The account was prepared on this phone before.
      await store.markSyncedForUser('u1', plan);
      for (final (planChoice, isOffered) in [
        ('', true),
        (OnboardingPlanChoice.save, true),
        (OnboardingPlanChoice.later, true),
        (OnboardingPlanChoice.saved, false),
      ]) {
        await store.save(plan.copyWith(planChoice: planChoice));
        expect(isBudgetDraftUnfinished(store), isOffered, reason: planChoice);
      }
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
