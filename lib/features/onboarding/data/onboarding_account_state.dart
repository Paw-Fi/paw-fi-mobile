import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moneko/core/navigation/pending_space_link.dart';
import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/features/onboarding/data/onboarding_heard_about.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';

const _completedPrefix = 'onboarding_completed:';
const _openedSpacePrefix = 'onboarding_opened_space:';
const _checkedNewPrefix = 'onboarding_account_new:';
const _firstActionPrefix = 'onboarding_first_action_done:';

/// What this device knows about an account's first run. Every key is per user.
class OnboardingAccountState {
  const OnboardingAccountState(this._prefs, this.uid);

  final SharedPreferences _prefs;
  final String uid;

  /// Personal setup was finished, or the account already had data.
  bool get isCompleted => _prefs.getBool('$_completedPrefix$uid') ?? false;

  /// The account went straight into a Space. Personal setup was skipped, not
  /// done, so it can still be offered later.
  bool get openedSpace => _prefs.getBool('$_openedSpacePrefix$uid') ?? false;

  bool get hasEntered => isCompleted || openedSpace;

  /// The backend confirmed that this account has no data and no Space yet.
  bool get isConfirmedNew => _prefs.getBool('$_checkedNewPrefix$uid') ?? false;

  Future<void> markCompleted() => _prefs.setBool('$_completedPrefix$uid', true);

  Future<void> markOpenedSpace() =>
      _prefs.setBool('$_openedSpacePrefix$uid', true);

  Future<void> markConfirmedNew() =>
      _prefs.setBool('$_checkedNewPrefix$uid', true);

  /// The first action was finished or put off; only the feedback is left.
  bool get isFirstActionDone =>
      _prefs.getBool('$_firstActionPrefix$uid') ?? false;

  Future<void> setFirstActionDone(bool isDone) =>
      _prefs.setBool('$_firstActionPrefix$uid', isDone);
}

/// Someone already uses the app on this phone, so a guest here most likely signs
/// in again. Deleting an account removes its keys and with them this.
bool _isKnownPhone(SharedPreferences prefs) => prefs.getKeys().any(
  (key) =>
      key.startsWith(_completedPrefix) || key.startsWith(_openedSpacePrefix),
);

/// Settles what a guest prepared when an account this device knows signs in.
/// Otherwise it would wait for the next new account, which is someone else.
/// Unknown accounts take it over once they could be looked up.
void claimGuestDraftForKnownAccount(SharedPreferences prefs, String uid) {
  if (uid.isEmpty) return;
  final account = OnboardingAccountState(prefs, uid);
  if (!account.hasEntered && !account.isConfirmedNew) return;
  unawaited(OnboardingPreauthDraftStore(prefs, uid: uid).adopt());
}

/// What the backend holds for an account that this device does not know yet.
enum AccountContents { personalData, sharedSpacesOnly, empty }

/// Reads [AccountContents] for a user id. A failed read throws: an account
/// that could not be read must never be treated as a new one.
final accountContentsReaderProvider =
    Provider<Future<AccountContents> Function(String uid)>(
      (ref) => (uid) async {
        Future<bool> hasRow(String table) async =>
            await supabase
                .from(table)
                .select('id')
                .eq('user_id', uid)
                .limit(1)
                .maybeSingle() !=
            null;

        final (
          hasExpenses,
          hasBudgets,
          hasPockets,
          wallet,
          memberships,
        ) = await (
          supabase
              .from('expenses')
              .select('id')
              .eq('user_id', uid)
              .isFilter('deleted_at', null)
              .limit(1)
              .maybeSingle()
              .then((row) => row != null),
          hasRow('budgets'),
          hasRow('budget_envelopes'),
          supabase
              .from('accounts')
              .select('id')
              .eq('user_id', uid)
              .eq('is_system', false)
              .limit(1)
              .maybeSingle(),
          supabase
              .from('household_members')
              .select('household_id, households(is_portfolio)')
              .eq('user_id', uid),
        ).wait;

        final hasPortfolio = memberships.any(
          (row) =>
              row['households'] is Map &&
              (row['households'] as Map)['is_portfolio'] == true,
        );
        if (hasExpenses ||
            hasBudgets ||
            hasPockets ||
            hasPortfolio ||
            wallet != null) {
          return AccountContents.personalData;
        }
        return memberships.isEmpty
            ? AccountContents.empty
            : AccountContents.sharedSpacesOnly;
      },
    );

const loginLocation = '/login';
const accountCheckLocation = '/account-check';
const onboardingIntroLocation = '/onboarding?stage=intro';
const onboardingIntentLocation = '/onboarding';
const onboardingBudgetLocation = '/onboarding?stage=pre';
const onboardingCreateAccountLocation = '/onboarding?stage=save_budget';
const onboardingHeardAboutLocation = '/onboarding?stage=heard_about';
const onboardingPrepareLocation = '/onboarding?stage=prepare';
const onboardingPostLocation = '/onboarding?stage=post';
const dashboardLocation = '/dashboard';

/// Where a signed-in account belongs, in this order: a Space link it is still
/// waiting for, the data it already has, then first-run setup.
///
/// An account that has entered the app takes an invitation as a sheet over its
/// current screen, so only a direct Space link moves it.
String signedInLocation(
  SharedPreferences prefs,
  String uid, {
  required PendingSpaceLink? spaceLink,
}) {
  final account = OnboardingAccountState(prefs, uid);
  if (spaceLink != null &&
      (!account.hasEntered || spaceLink.kind != PendingSpaceLinkKind.invite)) {
    return spaceLinkLocation;
  }
  if (account.hasEntered) return dashboardLocation;
  if (!account.isConfirmedNew) return accountCheckLocation;
  if (!OnboardingHeardAbout(prefs, uid).isAnswered) {
    return onboardingHeardAboutLocation;
  }
  final draft = OnboardingPreauthDraftStore(prefs, uid: uid);
  // A budget the user confirmed is still written when its save was cut off.
  if (draft.isPreauthCompleted() &&
      (!draft.isSyncedForUser(uid) || draft.load().isPlanToBeSaved)) {
    return draft.isReadyToPrepare
        ? onboardingPrepareLocation
        : onboardingBudgetLocation;
  }
  // A guest who signed in halfway through the budget continues there.
  return !draft.isPreauthCompleted() && draft.load().isMakingBudget
      ? onboardingBudgetLocation
      : onboardingPostLocation;
}

/// Where a guest belongs: a Space link, then the setup they left unfinished,
/// then sign-in on a phone that is already used, also right after signing out.
/// Anyone else gets the introduction, once, and the choice of what to do first.
String guestLocation(
  SharedPreferences prefs, {
  required PendingSpaceLink? spaceLink,
}) {
  if (spaceLink != null) return spaceLinkLocation;
  final store = OnboardingPreauthDraftStore(prefs);
  if (store.isReadyToPrepare) return onboardingCreateAccountLocation;
  if (store.load().isMakingBudget) {
    return onboardingBudgetLocation;
  }
  if (_isKnownPhone(prefs)) return loginLocation;
  return prefs.getBool(_introSeenKey) ?? false
      ? onboardingIntentLocation
      : onboardingIntroLocation;
}

const _introSeenKey = 'onboarding_intro_seen';

/// Without this, going back from sign-in would start the introduction again.
Future<void> markOnboardingIntroSeen(SharedPreferences prefs) =>
    prefs.setBool(_introSeenKey, true);
