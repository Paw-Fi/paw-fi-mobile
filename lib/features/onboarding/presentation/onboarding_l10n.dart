import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the strings in translations.json are exported to
/// the localization catalogs.
extension OnboardingSetupL10nX on AppLocalizations {
  String get onboardingIntentTitle => 'What brings you to Moneko?';
  String get onboardingIntentSubtitle =>
      'Pick one to start. Everything else stays available.';
  String get onboardingIntentBudget => 'Make a budget';
  String get onboardingIntentBudgetHint =>
      'Decide what you can spend this month';
  String get onboardingIntentTrack => 'Track my spending';
  String get onboardingIntentTrackHint =>
      'Add an expense or import transactions';
  String get onboardingIntentSplit => 'Split expenses with someone';
  String get onboardingIntentSplitHint => 'Share costs and see who owes what';
  String get onboardingIntentJoin => 'Join a Shared Space';
  String get onboardingIntentJoinHint =>
      'Open an invitation or a Space you already joined';
  String get onboardingExploreDemo => 'Explore a demo';
  String get onboardingExploreDemoHint => 'Uses sample data, not yours';

  String get onboardingTrackTitle => 'How do you want to start?';
  String get onboardingTrackSubtitle => 'You can do the other one at any time.';
  String get onboardingTrackAddHint => 'Type it, say it or take a photo';
  String get onboardingTrackImport => 'Import transactions';
  String get onboardingTrackImportHint =>
      'Bring a file from your bank or another app';

  String get onboardingJoinTitle => 'Open your Shared Space';
  String get onboardingJoinSubtitle =>
      'Paste the invitation link you received, or open a Space you already '
      'joined.';
  String get onboardingJoinLinkLabel => 'Invitation link';
  String get onboardingJoinLinkInvalid =>
      "That isn't a Moneko invitation link. Copy the whole link and try again.";
  String get onboardingJoinOpenLink => 'Open invitation';
  String get onboardingJoinAlready => 'I already joined';

  String get spaceLinkGuestInviteTitle => "You're invited";
  String get spaceLinkGuestInviteBody =>
      'Create an account or sign in to join. Nothing is shared until you do.';
  String get spaceLinkGuestSpaceTitle => 'Open your Shared Space';
  String get spaceLinkGuestSpaceBody =>
      'Sign in with the account you used to join.';
  String get spaceLinkOpening => 'Opening your Space';
  String get spaceLinkPickTitle => 'Which Space do you want to open?';
  String get spaceLinkNotMemberTitle => "You're not in this Space";
  String get spaceLinkNotMemberBody =>
      "This account isn't a member. Ask someone in the Space for an "
      'invitation, or use the account you joined with.';
  String get spaceLinkNoneTitle => 'No Shared Space on this account';
  String get spaceLinkNoneBody =>
      'You may have joined with another account. You can also ask for a new '
      'invitation link.';
  String get spaceLinkFailedTitle => "Couldn't reach Moneko";
  String get spaceLinkFailedBody =>
      'Your link is saved. Check your connection and try again.';
  String get spaceLinkUseAnotherAccount => 'Use another account';
  String get spaceLinkContinueWithout => 'Continue to Moneko';

  String get accountCheckLoading => 'Getting your account ready';
  String get accountCheckFailedTitle => "Couldn't load your account";
  String get accountCheckFailedBody =>
      'Your data is safe. Check your connection and try again.';

  String get onboardingBudgetSetupTitle => 'Set your monthly budget';
  String get onboardingBudgetSetupBody =>
      'Choose your currency. Add an amount if you know it.';
  String get onboardingBudgetAmountLabel => 'Monthly amount';
  String get onboardingBudgetAmountUnknown =>
      "Not sure? Leave it empty and we'll suggest one.";
  String get onboardingBudgetSeePlan => 'See my plan';
  String get onboardingBudgetPlanTitle => 'Your starting plan';
  String get onboardingBudgetEstimate =>
      'This amount is an estimate. Tap it to enter your own.';
  String get onboardingBudgetOwnAmount =>
      'Based on the amount you entered. Tap it to change it.';
  String get onboardingBudgetPocketsNote =>
      'The split between Pockets is a suggestion. You can edit it later.';
  String get onboardingBudgetImprove => 'Answer a few questions';
  String get onboardingBudgetImproveHint =>
      'Fits the plan to your life. Under a minute.';
  String get onboardingBudgetOneCategory => 'Start with one category';
  String get onboardingBudgetOneCategoryHint =>
      'Plan only what you want to keep an eye on.';
  String get onboardingBudgetFullPlan => 'Use the full plan';
  String get onboardingBudgetPickCategory => 'Which category?';
  String get onboardingBudgetTooLow =>
      'Your known costs are higher than this amount. Raise it, or track your '
      'spending first and set a budget later.';
  String get onboardingBudgetChangeAmount => 'Change the amount';
  String get onboardingBudgetTrackInstead => 'Track my spending instead';
  String get onboardingBudgetBackToPlan => 'Back to my plan';

  String get onboardingConfirmPlanTitle => 'Save this budget?';
  String get onboardingConfirmPlanBody => 'Nothing is saved until you confirm.';
  String get onboardingConfirmPlanSave => 'Save my budget';
  String get onboardingConfirmPlanEdit => 'Change it';
  String get onboardingConfirmPlanLater => 'Not now';
  String get onboardingBudgetSavedTitle => 'Your budget is saved';
  String get onboardingBudgetSavedBody =>
      'You can change any Pocket whenever you like.';
  String get onboardingBudgetKeptTitle => 'Your Pockets are unchanged';
  String get onboardingBudgetKeptBody =>
      'You already have Pockets for this month, so we kept them.';

  String get onboardingAccountBudgetTitle => 'Keep your budget';
  String get onboardingAccountBudgetBody =>
      'Create an account to save the plan you just made.';
  String get onboardingAccountTrackTitle => 'Create your account';
  String get onboardingAccountTrackBody =>
      'Your spending stays private to your account.';
  String get onboardingAccountSplitTitle => 'Create your account';
  String get onboardingAccountSplitBody =>
      'Then name your Space and invite someone.';
  String get onboardingHeardAboutLink => 'Tell us how you found Moneko';

  String get onboardingFirstExpenseTitle => 'Add your first expense';
  String get onboardingFirstExpenseBody =>
      'Say it as you would to a friend, for example “lunch 12 euros”.';
  String get onboardingFirstExpenseText => 'Type or speak';
  String get onboardingFirstExpensePhoto => 'Take a photo of a receipt';
  String get onboardingFirstExpenseDone => 'Your first expense is in';
  String get onboardingFirstExpenseRefused =>
      "That wasn't saved. Please try again.";
  String get onboardingWaitingToSyncTitle => 'Waiting to sync';
  String get onboardingWaitingToSyncBody =>
      "It's kept on this phone and will be sent when Moneko can reach the "
      'server.';
  String onboardingExpenseLogged(String amount, String category) =>
      '$amount logged for $category.';
  String onboardingPocketLeft(String amount) =>
      '$amount left in this Pocket this cycle.';
  String get onboardingImportTitle => 'Import your transactions';
  String get onboardingImportBody =>
      'Choose a file from your bank or another app. You check every row '
      'before it is saved.';
  String get onboardingImportStart => 'Choose a file';
  String get onboardingImportDone => 'Your transactions are in';
  String get onboardingSplitTitle => 'Share costs in a Space';
  String get onboardingSplitBody =>
      'Everyone in a Shared Space can add expenses and see who owes what.';
  String get onboardingSplitCreate => 'Create a Shared Space';
  String get onboardingSplitDone => 'Your Space is ready';
  String get onboardingSplitReadyBody =>
      'Invite someone now, or do it later from the Space.';
  String get onboardingSplitPick => 'Open a Space you already have';
  String onboardingSplitOpen(String name) => 'Open $name';
  String get onboardingSplitInvite => 'Invite someone';
  String get onboardingDoLater => 'Do this later';

  String get onboardingFeedbackTitle => 'How was getting started?';
  String onboardingFeedbackStar(int count) =>
      count == 1 ? '1 star' : '$count stars';
  String get onboardingFeedbackWhyLow => 'What went wrong?';
  String get onboardingFeedbackWhyFour => 'What kept it from 5 stars?';
  String get onboardingFeedbackPickAll => 'Choose all that apply.';
  String get onboardingFeedbackMore => 'Anything else?';
  String get onboardingFeedbackMoreBroken => "What didn't work?";
  String get onboardingFeedbackMoreMissing => 'What is missing?';
  String get onboardingFeedbackBudget => "The budget didn't fit me";
  String get onboardingFeedbackExpense => 'Adding an expense was hard';
  String get onboardingFeedbackImport => 'Importing was hard';
  String get onboardingFeedbackSpace => 'Sharing was hard to set up';
  String get onboardingFeedbackUnclear => "It was confusing";
  String get onboardingFeedbackLong => 'It took too long';
  String get onboardingFeedbackBroken => "Something didn't work";
  String get onboardingFeedbackSignUp => 'Sign-up was a hassle';
  String get onboardingFeedbackMissing => 'A feature is missing';
  String get onboardingFeedbackTrust => "Unsure about my data";
  String get onboardingFeedbackSend => 'Send feedback';
  String get onboardingFeedbackFailed =>
      "Couldn't send your feedback. Try again or skip it.";

  String get nextActionFinishBudget => 'Finish your budget';
  String get nextActionFinishBudgetHint => 'Your plan is waiting for you.';
  String get nextActionFirstExpense => 'Add an expense';
  String get nextActionFirstExpenseHint =>
      'See how much is left in your Pocket.';
  String get nextActionNotifications => 'Turn on notifications';
  String get nextActionNotificationsHint =>
      'Know when someone adds or settles an expense.';
  String get nextActionNotificationsReturningHint =>
      'Get bill reminders and Space updates on this phone.';
}
