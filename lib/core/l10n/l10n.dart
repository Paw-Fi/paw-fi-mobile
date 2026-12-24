import 'package:flutter/widgets.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/l10n/app_localizations_en.dart';

extension L10nX on BuildContext {
  /// Safe localization getter.
  /// Returns generated English localizations if the context is not yet
  /// wrapped with Localizations (early frames) or the locale is unsupported.
  AppLocalizations get l10n {
    final loc = AppLocalizations.of(this);
    if (loc != null) return loc;
    return AppLocalizationsEn('en');
  }
}

/// English fallback until the error-report translation catalog is exported.
extension IssueReportL10n on AppLocalizations {
  String get reportIssue => 'Report issue';
  String get issueReportSending => 'Sending diagnostic report...';
  String get issueReportSent => 'Issue reported. Thank you.';
  String get issueReportFailed => 'Report was not confirmed. Please try again.';
}

extension ExpenseActivityL10n on AppLocalizations {
  String get expenseActivityTitle => 'Expense activity';
  String expenseActivityProcessing(int count) => 'Processing $count';
  String expenseActivityAttention(int count) =>
      count == 1 ? '1 needs attention' : '$count need attention';
  String expenseActivityAdded(int count) => '$count added';
  String get expenseActivityCaughtUp => 'All caught up';
  String get expenseActivityAddAnother => 'Add another expense';
  String get expenseActivityReceipt => 'Receipt photo';
  String get expenseActivityVoice => 'Voice expense';
  String get expenseActivityQueued => 'Queued';
  String get expenseActivitySaveFailed => 'Unable to save';
}

/// English fallback until the reset strings are exported.
extension FinancialResetL10n on AppLocalizations {
  String get resetWaiting =>
      'Reset in progress. Entries are paused until it finishes. You can close the app and return later.';
  String get resetOtherAccount =>
      'Sign back into the account that started the reset to finish it on this device.';
  String get resetResumeCleanup => 'Finish reset on this device';
  String get resetCheckRetry =>
      'Could not finish checking or cleaning up the reset. Tap Retry to continue.';
}

/// English fallback until the account deletion string is exported.
extension AccountDeletionL10n on AppLocalizations {
  String get accountDeletionUnconfirmed =>
      "We couldn't confirm whether your account was deleted, so nothing was removed from this device. Check your connection and try again.";
}

/// English fallback until the destructive-action warnings are exported.
extension DestructiveWarningL10n on AppLocalizations {
  String deleteSpaceDescription(String space) =>
      "Delete $space? This deletes the Space for every member: its "
      "wallets, Pockets, transfers, splits and settlement history. Each "
      "member's own transactions move to their Personal space. This can't "
      "be undone.";
  String get deleteWalletWarning =>
      "This permanently deletes the wallet with all its transactions and "
      "transfers, and disconnects its linked bank account. Its transfers "
      "also disappear from your other wallets, which changes their "
      "balances. Want to keep them? Use Archive instead. This can't be "
      "undone.";
  String get resetDataWarning =>
      "This permanently removes your Personal transactions, budgets, "
      "wallets and insights history, and your transactions and Pocket plans "
      "in Spaces nobody else is in. Transactions you split with someone who "
      "left stay, so what you owe each other doesn't change. Spaces you share "
      "with others stay as they are. Type RESET to continue.";
  String get deleteAccountWarning =>
      "This will permanently delete your account and all your data, "
      "including the entries you recorded in Spaces. If you own a shared "
      "Space, its longest-standing member becomes the owner. Your Pocket "
      "plans in shared Spaces go to the Space's owner. This action cannot be "
      "undone. Type DELETE to confirm.";
}

/// English fallback until the future transfer refusal is exported.
extension TransferDateRefusalL10n on AppLocalizations {
  String get walletTransferDateInFuture =>
      "A transfer can't be dated in the future. Choose today or an earlier "
      "date.";
}

/// English fallback until the sign-in failure is exported.
extension SignInFailureL10n on AppLocalizations {
  String get signInFailedTryAgain => 'Could not sign in. Please try again.';
}

/// English fallback until the consent translation catalog is exported.
extension AiProcessingConsentL10nX on AppLocalizations {
  String get aiConsentPrivacySettings => 'Privacy Settings';
  String get aiConsentTitle => 'Choose how you use AI';
  String get aiConsentToggle => 'AI processing';
  String get aiConsentProviderDisclosure =>
      'Moneko uses Google Gemini through Google Cloud Vertex AI to analyze your input and provide AI-powered financial assistance.';
  String get aiConsentDataDisclosure =>
      'When you use AI features, Moneko sends your text, original audio recordings, images and documents, along with relevant financial and household context, to this provider for processing. This content may contain personal information.';
  String get aiConsentChoiceDisclosure =>
      'AI processing is optional. You can continue logging transactions manually without it. Choose Not now to continue without enabling AI processing.';
  String get aiConsentAllow => 'Allow AI processing';
  String get aiConsentNotNow => 'Not now';
  String get aiConsentSaving => 'Saving your choice...';
  String get aiConsentError =>
      'Could not verify or save your AI processing choice. AI processing is blocked until your choice can be confirmed. Please try again.';
  String get aiConsentPrivacyPolicy => 'Read the Privacy Policy';
  String get aiConsentPrivacyLinkError =>
      'Could not open the Privacy Policy. Please try again.';
  String get aiConsentSettingsDescription =>
      'Manage sharing with Google Gemini through Google Cloud Vertex AI. Manual transaction logging remains available.';
  String get aiConsentRevocationFailed =>
      'Could not confirm withdrawal of consent. Your previous choice is still shown. Please try again.';
}

/// English fallback until these translation-catalog entries are exported.
extension HoldToRecordL10nX on AppLocalizations {
  String get slideToCancel => 'Slide to cancel';
  String get microphoneReadyHoldToRecord =>
      'Microphone is ready. Press and hold to record.';
  String get holdToRecordReleaseToSend => 'Hold to record, release to send';
  String get microphoneOffTitle => 'Microphone is off';
  String get microphoneOffDescription =>
      'Turn on microphone access for Moneko in Settings to log by voice. You can keep typing anytime.';
  String get openSettingsAction => 'Open Settings';
}

/// English fallback until these translation-catalog entries are exported.
extension HouseholdInvitationReviewL10nX on AppLocalizations {
  String get invitationReviewTitle => "You're invited";
  String invitationJoinAsRole(String role) => "You'll join as $role";
}

extension RecurrencePickerL10nX on AppLocalizations {
  String recurrenceDaysUnit(int count) => count == 1 ? 'day' : 'days';
  String recurrenceWeeksUnit(int count) => count == 1 ? 'week' : 'weeks';
  String recurrenceMonthsUnit(int count) => count == 1 ? 'month' : 'months';
  String recurrenceYearsUnit(int count) => count == 1 ? 'year' : 'years';
}

/// English fallback until these translation-catalog entries are exported.
extension RecurringMonthlyBreakdownL10n on AppLocalizations {
  String get recurringMonthlyBreakdownTooltip => 'Show monthly breakdown';
  String get recurringMonthlyCurrencyBreakdown => 'Currency breakdown';
}

/// English fallback until the recurring lifecycle strings in
/// translations.json are exported to the localization catalogs.
extension RecurringLifecycleL10n on AppLocalizations {
  String get recurringItemType => 'Recurring item type';
  String get recurringBillsAndSubscriptions => 'Bills & subscriptions';
  String get recurringReminders => 'Reminders';
  String get recurringTourTabsDescriptionClassified =>
      'Switch between all recurring items, bills and subscriptions, income and reminders.';
  String activeIncomeSourceCount(int count) =>
      count == 1 ? '1 active income source' : '$count active income sources';
  String activeReminderCount(int count) =>
      count == 1 ? '1 active reminder' : '$count active reminders';
  String get recurringActiveReminders => 'Active reminders';
  String recurringRemindersDueThisMonth(int count) => '$count due this month';
  String get noRecurringItems => 'No recurring items yet';
  String get setupRecurringItems =>
      'Add bills, subscriptions, income and reminders that repeat.';
  String get addRecurringItem => 'Add recurring item';
  String get noBillsOrSubscriptions => 'No bills or subscriptions';
  String get addBillOrSubscription => 'Add bill or subscription';
  String get noRecurringReminders => 'No reminders';
  String get setupRecurringReminders =>
      "Get reminded about things that repeat. Reminders don't create transactions or affect balances.";
  String get addRecurringReminder => 'Add reminder';
  String get recurringReminderCreateHint =>
      "Reminders don't create transactions or affect balances, budgets or reports.";
  String get recurringReminderConversionHint =>
      'Applies to occurrences that are not due yet. Occurrences already due keep their current type.';
  String get recurringReminderConversionUnavailable =>
      "Split, bank-detected and stopped schedules can't switch between reminder and transaction.";
  String get recurringReminderLabel => 'Reminder';
  String get recurringEnds => 'Ends';
  String get recurringEndsNever => 'Never';
  String get recurringEndsOnDate => 'On a date';
  String get recurringEndsAfterCount => 'After a number of times';
  String get recurringEndsAfterOccurrences => 'After occurrences';
  String get recurringOccurrences => 'Occurrences';
  String recurringEndsAfterTimes(int count, String formattedCount) =>
      'After $formattedCount ${count == 1 ? 'time' : 'times'}';
  String get recurringOccurrenceCount => 'Number of times';
  String get recurringOccurrenceCountInvalid =>
      'Enter a whole number from 1 to 10,000.';
  String recurringOccurrenceProgress(int elapsed, int total, String date) =>
      '$elapsed of $total due · last on $date';
  String get recurringStopSchedule => 'Stop schedule';
  String get recurringStopScheduleDescription =>
      'No new occurrences will be scheduled. Your history and any occurrences already due are kept.';
  String get recurringStoppedSchedule => 'Stopped';
  String get recurringCompletedSchedule => 'Completed';
  String get recurringChangeSchedule => 'Change schedule';
  String get recurringScheduleLockedHint =>
      'This schedule already has due or recorded occurrences. Use Change schedule to repeat it differently from a future date.';
  String recurringReplaceScheduleDescription(String date) =>
      'The current schedule keeps its due and recorded occurrences and then stops. A new schedule starts on $date.';
  String get recurringReplacementCount => 'Times in the new schedule';
  String get recurringReplacementCountRequired =>
      'No scheduled times remain. Enter how many times the new schedule repeats.';
  String recurringReplacementEndsOn(String date) =>
      'The new schedule keeps the end date $date.';
  String get recurringHasHistoryCannotDelete =>
      "This schedule has history, so it can't be deleted. Stop it instead.";
  String get recurringMarkDone => 'Mark as done';
  String recurringCompletedOn(String date) => 'Done on $date';
  String get recurringUndoCompletion => 'Mark as not done';
  String get recurringScheduleChangePending => 'Schedule change pending sync';
}

/// English fallback until these translation-catalog entries are exported.
extension WalletDebtL10nX on AppLocalizations {
  String get walletRemainingDebt => 'Remaining debt';
  String get walletDebtPaidOff => 'Debt paid off';
  String get walletRepaid => 'Repaid';
  String get walletInitialDebt => 'Initial debt';
  String get walletStartingBalance => 'Starting balance';
  String get walletTargetBalance => 'Target balance';
}

/// English fallback until these translation-catalog entries are exported.
extension HomeDashboardL10nX on AppLocalizations {
  String spendingDailyPerDay(String amount) => '$amount/day';
  String spendingDailyVsLastMonth(String percent) =>
      '$percent% from last month';
  String get spendingDailyNoComparison => 'No previous-month comparison';
  String budgetCompanionSpentOf(String amount) => 'spent of $amount';
  String budgetCompanionLeft(String amount) => '$amount left';
  String budgetCompanionOver(String amount) => '$amount over budget';
  String get budgetCompanionHappy => 'Looking good!';
  String get budgetCompanionEncouraging => "Nice! You're on track.";
  String get budgetCompanionConcerned => 'Getting close!';
  String get budgetCompanionOops => 'Oops! We went over this month.';
  String get budgetCompanionPlanning => "Let's make a plan!";
  String get budgetCompanionNoBudget => 'No budget configured';
  String get budgetCompanionSpentThisDay => 'spent this day';
  String get budgetCompanionNoComparison => 'No previous-period comparison';
  String get budgetCompanionNoCategories => 'No category spending available';
  String get budgetCompanionSpentByCategory => 'Spent by category';
  String budgetCompanionLess(String percent) =>
      '$percent% less than last month';
  String budgetCompanionMore(String percent) =>
      '$percent% more than last month';
  String budgetCompanionLessDay(String percent) =>
      '$percent% less than the previous day';
  String budgetCompanionMoreDay(String percent) =>
      '$percent% more than the previous day';
  String get budgetCompanionSame => 'Same spending as last month';
  String get budgetCompanionSameDay => 'Same spending as the previous day';
}

/// English fallback until the notification processing catalog is exported.
extension NotificationRepairL10nX on AppLocalizations {
  String get notificationRepairProcessing => 'Checking push notifications…';
}

/// English fallback until the transaction sync catalog is exported.
extension TransactionSyncL10nX on AppLocalizations {
  String get transactionNotSynced => 'Not synced';
  String get transactionSyncDelayed =>
      "Your change hasn't synced yet. It's saved on this device, and Moneko will keep trying.";
}

extension MerchantIdentityL10nX on AppLocalizations {
  String get merchantWebsite => 'Merchant website';
  String get addMerchantWebsite => 'Add merchant website';
  String get findMerchantLogos => 'Find merchant logos';
  String get findMerchantLogosDescription =>
      'Scan unresolved merchants, reuse known matches, and review only ambiguous results.';
  String get merchantLogoScanError =>
      'Merchant logo scan is unavailable right now. Try again.';
  String get merchantLogoQuotaReached =>
      'Today\'s search limit was reached. Your progress is saved.';
  String get resolved => 'Resolved';
  String get needsReview => 'Needs review';
  String get skipped => 'Skipped';
}

extension PocketsAiSuggestionsL10nX on AppLocalizations {
  String get pocketsCopyPreviousPlanTitle => 'Copy your previous plan?';
  String get pocketsCopyPreviousPlanDescription =>
      'Copy the pockets and monthly budget from your most recent setup. '
      'Pocket names, icons, colors, categories, and budget amounts are preserved. '
      'You can edit everything afterwards.';
  String get win => 'Win';
  String get strategy => 'Strategy';
  String get mindset => 'Mindset';
  String get covered => 'Covered';
  String get aiBlueprint => 'AI Blueprint';
  String get pocketsChangedWhilePreparingPlan =>
      'Your pockets changed while your plan was being prepared. Please try again.';
}

/// English fallback until the normal translation catalog export.
extension PocketsPlanReviewL10nX on AppLocalizations {
  String get pocketSetBudgetHereFirst => 'Set a budget here first.';
  String get pocketPlanNeedsReview => 'Saved Pocket plan needs review';
  String get pocketPlanReviewDescription =>
      'Compare your saved changes with the current plan before reapplying them.';
  String get pocketPlanDiscardDescription =>
      'Discard these saved changes and keep the current server plan?';
  String get pocketPlanReapply => 'Reapply saved changes';
  String get pocketPlanDiscard => 'Discard saved changes';
  String get pocketPlanCurrent => 'Current plan';
  String get pocketPlanSaved => 'Saved changes';
}

extension SharedWidgetsL10nX on AppLocalizations {
  String workingForElapsed(String elapsed) => 'Working for $elapsed';
}

extension MonthlyIntroInsightsL10nX on AppLocalizations {
  String get welcome => 'Welcome';
  String get freshStart => 'Fresh start';
  String get progress => 'Progress';
  String get upcoming => 'Upcoming';
  String get milestone => 'Milestone';
  String helloMonthName(String month) => 'Hello, $month ✨';
  String startingMonthWithExtra(String amount, String month) =>
      'You\'re starting $month with $amount extra';
  String introRolloverDescription(String month) =>
      'Your unused budget from $month has rolled forward. Let\'s decide where it can help most.';
  String get carriedForward => 'Carried forward';
  String get newMonthFreshBalance => 'New month, fresh balance';
  String introPocketAdjustmentDescription(
    String amount,
    String month,
    String pocket,
  ) =>
      '$pocket ran $amount above plan last month. We can adjust $month around how you actually spend.';
  String abovePlanInMonth(String month) => 'Above plan in $month';
  String youFinishedMonthOnPlan(String month) =>
      'You finished $month on plan 🎉';
  String introOnTrackDescription(String month) =>
      'You stayed within your monthly budget. Let\'s build $month around what worked.';
  String onTrackOfTotal(int onTrack, int total) => '$onTrack of $total';
  String get pocketsOnBudget => 'Pockets on budget';
  String get greatProgressLastMonth => 'Great progress last month';
  String introProgressDescription(String amount, String month) =>
      'You spent $amount less than the month before. Let\'s keep that momentum going in $month.';
  String spentVsMonth(String month) => 'Spent vs $month';
  String monthIsLookingBusy(String month) => '$month is looking busy';
  String introUpcomingDescription(String amount) =>
      'You already have $amount of recurring payments coming up. Let\'s make sure the rest of your budget fits around them.';
  String get scheduledBills => 'Scheduled bills';
  String yourOrdinalMonthWithMoneko(String ordinal) =>
      'Your $ordinal month with Moneko';
  String introMilestoneDescription(String month) =>
      'We now have enough history to make $month\'s plan more tailored to how you actually spend.';
  String monthsAbbreviation(int count) => '$count mos';
  String get withMoneko => 'With Moneko';
  String get introFreshStartDescription =>
      'A new month and a clean starting point. Set up your plan and Moneko will learn from how you spend.';
  String monthsWithMoneko(int count) => '$count months with Moneko';
}

extension PaywallCommitmentL10nX on AppLocalizations {
  String get paywallLifetimeAvailableAfterSubscriptionEnds =>
      'Cancel your App Store subscription first. You can buy Lifetime after your current access ends.';
  String get paywallLifetimeAlreadyIncludesPlus =>
      'Lifetime already includes Plus access. No other subscription is needed.';
}

/// Bank-connection recovery copy is intentionally kept in the translation
/// catalog; English is the runtime fallback until the normal l10n export runs.
extension BankConnectionsRecoveryL10nX on AppLocalizations {
  String get bankConnectionPersonal => 'Personal';
  String get bankConnectionHousehold => 'Household';
  String get bankConnectionConnected => 'Connected';
  String get bankConnectionRoleGuidance =>
      'A household owner or admin must manage this bank connection.';
}

extension PlaidClassificationReviewL10nX on AppLocalizations {
  String plaidAnalyticsClassLabel(String analyticsClass) =>
      switch (analyticsClass) {
        'consumer_spend' => plaidConsumerSpend,
        'income' => plaidIncome,
        'transfer_out' => plaidTransferOut,
        'transfer_in' => plaidTransferIn,
        'debt_payment' => plaidDebtPayment,
        'loan_disbursement' => plaidLoanDisbursement,
        'refund_or_reversal' => plaidRefundOrReversal,
        'bank_fee' => plaidBankFee,
        'cash_movement' => plaidCashMovement,
        _ => plaidExcludeFromBudget,
      };
}

/// English fallback until the normal translation catalog export.
extension WalletOrderL10nX on AppLocalizations {
  String get walletOrderSaveFailed =>
      'Could not save wallet order. Please try again.';
}

/// English fallback until the normal translation catalog export.
extension HouseholdGroupInviteL10nX on AppLocalizations {
  String get personalMessageOptional => 'Message (optional)';
  String get inviteLinkCopiedToClipboard => 'Link copied';
  String get createNewInviteLink => 'Create new link';
  String get inviteByEmail => 'Invite by email';
  String get inviteMembersDescription => 'Share a link or invite by email.';
  String get savedInviteLinks => 'Available links';
  String get noAvailableInviteLinks => 'No active links.';
  String get shareGroupLink => 'Share group link';
  String get createGroupLink => 'Create group link';
  String get groupInviteLink => 'Group invite link';
  String get groupInviteLinkDescription =>
      'Anyone with this link can join this space.';
  String get inviteIndividual => 'Invite someone individually';
  String get invitedUserRole => 'Join as';
  String get invitationRoleHelp =>
      'Admins can add expenses, view balances, and manage space settings and members.\n\nMembers can only add expenses and view balances.';
  String get inviteNeverExpires => 'Never expires';
  String get shareInviteLink => 'Share link';
  String get showInvitationQr => 'Show QR code';
  String get invitationQrCode => 'Invitation QR code';
  String get invitationQrScanHint =>
      'Scan with your camera to open the invite.';
  String get shareInvitationQr => 'Share QR image';
  String get downloadInvitationQr => 'Download QR image';
  String get invitationQrSaved => 'QR image saved';
  String get invitationQrExportFailed =>
      'Could not export the QR image. Please try again.';
}

/// English fallback until these translation-catalog entries are exported.
extension PocketCarryL10n on AppLocalizations {
  String get pocketEditCurrentCarry => 'Edit this month’s carry-over';
  String get pocketCarryThisCycle => 'Carry-over this month';
  String get pocketCarryUseAutomatic => 'Use automatic amount';
  String get pocketCarryInvalidAmount =>
      'Enter an amount with up to two decimal places.';
  String get pocketCarryPendingSync =>
      'Carry-over saved on this device. Waiting to sync.';
  String get pocketCarrySaveFailed =>
      'Could not save this carry-over. Reopen the Pocket to check the latest amount.';
  String get pocketCarryManualAdjustment => 'Manual carry-over adjustment';
  String get pocketNextCycleCarryLimit => 'Next month’s carry-over limit';
  String pocketCarryRemainingPreview(String amount) =>
      'Remaining after the edit: $amount';
}

/// English fallback until the Space creation strings are exported.
extension CreateSpaceL10nX on AppLocalizations {
  String get createSpacePrivateSubtitle => 'Manage money on your own';
  String get createSpaceSharedSubtitle => 'Manage money together';
  String get createSpaceAutoSplitSubtitle => 'Automatically split new expenses';
  String get createSpaceSharePlusTitle => 'Share your Plus';
  String get createSpaceSharePlusSummary =>
      'One subscription for multiple members';
  String createSpaceSharePlusLimit(String limit) =>
      'One subscription, up to $limit others';
  String get createSpaceSeatsAvailable => 'Seats available';
  String get createSpaceSeatsFull => 'All seats filled';
  String get createSpacePlusSharingHelp =>
      'Eligible members who join automatically share your active Plus subscription. When all shared seats are occupied, additional members can still join using their own plan.';
  String createSpaceSharePlusWithMembers(String limit) =>
      'One Plus subscription covers you and up to $limit eligible members. '
      'They share your Plus automatically when they join.';
  String get createSpaceJoinOnOwnPlan =>
      'When the shared seats are full, others can still join on their own plan.';
  String get createSpaceTypeHelp =>
      'Private Spaces are just for you. In Shared Spaces, members can view and add transactions.';
  String get createSpaceSharedHelp =>
      'Invite people to view and add transactions together.';
  String get createSpaceOneSubscription => 'One Plus subscription';
  String createSpaceSharingAllowance(String count) =>
      'Covers up to $count eligible members';
  String createSpaceSeatRemaining(String count) => '$count seat remaining';
  String createSpaceSeatsRemaining(String count) => '$count seats remaining';
  String createSpaceSeatCountLastKnown(String status) => '$status (last known)';
  String get createSpaceSeatSharingRequiresPlus =>
      'Plus required to share seats';
  String get createSpaceSeatCountUnavailable => 'Live seat count unavailable';
  String get createSpaceSharingHelp =>
      'One Plus subscription can cover up to 5 eligible members across Spaces. Invites still work when all seats are filled.';
  String get createSpaceAutoSplitOn =>
      'Split new expenses among members automatically.';
  String get createSpaceAutoSplitOff => 'Split expenses manually.';
  String createSpaceCoverImageOption(String number) => 'Cover image $number';
}

/// English fallback until the transfer refusal strings are exported.
extension WalletTransferRefusalL10n on AppLocalizations {
  String get walletTransferClientUpdateRequired =>
      "This transfer has a received amount or fee that your change didn't include, so it wasn't saved. Open the transfer and edit it again.";
  String get walletTransferFeeConflict =>
      "This transfer's fee was changed separately, so your transfer change wasn't saved. Open the transfer and try again.";
  String get walletTransferFeeSettled =>
      "This transfer's fee is part of a recorded settlement, so the transfer can't be changed or deleted. Contact support if that settlement needs to be reversed.";
  String get walletTransferDeleted =>
      "This transfer was deleted, so your change wasn't saved.";
  String get walletTransferFeeSplit =>
      "This transfer's fee is split in its Space. Change its split first.";
}

/// English fallback until the wallet transfer strings are exported.
extension WalletTransferL10n on AppLocalizations {
  String get transferSentAmount => 'Amount sent';
  String get transferReceivedAmount => 'Amount received';
  String get transferExchangeRate => 'Exchange rate';
  String get transferFee => 'Fee';
  String get transferTotalDeducted => 'Total deducted';
  String get transferSuggestedRate => 'Suggested rate';
  String get transferCalculatedRate => 'Calculated from the amounts';
  String get transferCustomRate => 'Your rate';
  String get transferSavedRate => 'Saved rate';
  String get transferRateUnavailable => 'Enter a rate or both amounts';
  String get transferStaleRate => 'Saved estimate. Check the rate you got.';
  String get transferFeeExplanation =>
      'The fee is taken from the sending wallet and counts as spending.';
  String transferRateAsOf(String date) => 'Suggested rate as of $date';
}

/// A save held because the user is no longer a member of its Shared Space.
extension SpaceAccessSaveReviewL10nX on AppLocalizations {
  String get spaceAccessSaveHeldMessage =>
      "Not saved yet: you're no longer a member of this Space.";
  String get spaceAccessSaveReviewMessage =>
      "You're no longer a member of the Space this expense was for, so it "
      "wasn't saved there. Save it to Personal, or discard it.";
  String get spaceAccessSaveToPersonal => 'Save to Personal';
  String get spaceSaveAlreadySavedMessage =>
      "Already saved in the Space before you left, so you can't see it here "
      'anymore.';
}

/// Compact labels used by the text and camera capture pickers.
extension AiEntryDestinationL10n on AppLocalizations {
  String get aiEntryAddingTo => switch (localeName) {
    'de' => 'Hinzufügen zu',
    'es' => 'Añadir a',
    'fr' => 'Ajouter à',
    'it' => 'Aggiungi a',
    'ja' => '追加先',
    'ko' => '추가 위치',
    'nl' => 'Toevoegen aan',
    'ru' => 'Добавить в',
    'th' => 'เพิ่มไปยัง',
    'uk' => 'Додати до',
    'ur' => 'شامل کریں',
    'vi' => 'Thêm vào',
    'zh' => '添加到',
    'zh_TW' => '新增至',
    _ => 'Adding to',
  };

  String get aiPocketAutoTrack => switch (localeName) {
    'de' => 'Auto-Zuordnung',
    'es' => 'Autoasignar',
    'fr' => 'Suivi auto',
    'it' => 'Traccia auto',
    'ja' => '自動追跡',
    'ko' => '자동 추적',
    'nl' => 'Auto-volgen',
    'ru' => 'Автоучёт',
    'th' => 'ติดตามอัตโนมัติ',
    'uk' => 'Автооблік',
    'ur' => 'خودکار ٹریکنگ',
    'vi' => 'Tự theo dõi',
    'zh' => '自动跟踪',
    'zh_TW' => '自動追蹤',
    _ => 'Auto-track',
  };
}
