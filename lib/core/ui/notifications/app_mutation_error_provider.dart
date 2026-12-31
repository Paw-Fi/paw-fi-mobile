import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/category_preferences_provider.dart'
    show categoryLearningErrorFeature;
import 'package:moneko/features/home/presentation/widgets/pocket_save_review_sheet.dart';
import 'package:moneko/features/households/presentation/held_settlement_l10n.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_refusal.dart';
import 'package:moneko/l10n/app_localizations.dart';

const transactionEditErrorFeature = 'transaction_edit';

/// An expense was not saved because its explicitly selected Pocket could not
/// accept it. [AppMutationErrorEvent.code] carries the server reason.
const pocketSaveRejectedFeature = 'pocket_save_rejected';

/// Server codes for a rejected explicit Pocket inclusion on save.
bool isPocketSaveRejectionCode(String? code) => const {
  'POCKET_FEATURE_NOT_ACTIVE',
  'POCKET_CLIENT_UPGRADE_REQUIRED',
  'POCKET_NOT_FOUND',
  'POCKET_INELIGIBLE',
  'POCKET_ASSIGNMENT_FAILED',
}.contains(code);

/// A queued transaction change is still retrying after its normal budget. It
/// remains saved locally, so this is a notice rather than a failure.
const transactionSyncDelayedFeature = 'transaction_sync_delayed';

/// A queued wallet change (create, edit, archive, restore, balance) was
/// rejected by the server and undone.
const walletChangeErrorFeature = 'wallet_change';

/// A queued shared budget was rejected by the server; nothing was saved.
const sharedBudgetErrorFeature = 'shared_budget';

/// The Space has another budget for that currency and period.
const sharedBudgetExistsCode = 'SHARED_BUDGET_EXISTS';

/// The database's answer to somebody who may not save budgets there.
const sharedBudgetNotPermittedCode = '42501';

/// A queued transfer (create, edit or delete) was rejected by the server and
/// undone.
const transferChangeErrorFeature = 'transfer_change';

/// A queued settlement was refused by the server and undone.
const householdSettlementRefusedFeature = 'household_settlement_refused';

/// A queued settlement whose reply was lost is recorded. A notice, not a
/// failure: without it the remaining balance reads as if nothing was paid.
const householdSettlementCompletedFeature = 'household_settlement_completed';

/// A queued settlement was not recorded (its code says why). It is held until
/// the user dismisses it.
const householdSettlementHeldFeature = 'household_settlement_held';

/// A queued edit reached the server after the transaction had changed
/// elsewhere; the newer values were kept and are now shown. A notice, not a
/// failure: nothing that was confirmed is lost.
const transactionEditKeptNewerFeature = 'transaction_edit_kept_newer';

/// A Pocket plan was saved without its carry-over edit, which the server
/// refused (its month has ended, or rollover is off).
const pocketCarryNotSavedFeature = 'pocket_carry_not_saved';

/// An accepted suggestion had nothing to accept any more: its payments
/// changed, or it was dismissed on another device. A notice, not a failure:
/// nothing was changed.
const recurringSuggestionGoneFeature = 'recurring_suggestion_gone';

/// An answer about bank payments was not taken: they changed meanwhile, or
/// their Space was left. A notice, not a failure: what is still open is asked
/// again.
const bankPaymentAnswerRefusedFeature = 'bank_payment_answer_refused';

/// A reviewed import was saved; its [AppMutationErrorEvent.message] rows were
/// already stored, as the import screen reports them.
const importDuplicatesSkippedFeature = 'import_duplicates_skipped';

@immutable
class AppMutationErrorEvent {
  const AppMutationErrorEvent({
    required this.id,
    required this.feature,
    this.ownerId,
    this.transactionLabel,
    this.code,
    this.message,
    this.originalError,
    this.stackTrace,
    this.diagnostics = const {},
  });

  final String id;
  final String feature;
  final String? ownerId;
  final String? transactionLabel;
  final String? code;

  /// The user-facing failure text, when the feature already has a more
  /// specific one than its generic message.
  final String? message;
  final Object? originalError;
  final StackTrace? stackTrace;
  final Map<String, dynamic> diagnostics;
}

final appMutationErrorProvider = StateProvider<AppMutationErrorEvent?>(
  (ref) => null,
);

void listenForAppMutationErrors(BuildContext context, WidgetRef ref) {
  ref.listen(appMutationErrorProvider, (previous, next) {
    if (next == null || previous?.id == next.id) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) return;
      if (next.ownerId != null && ref.read(authProvider).uid != next.ownerId) {
        return;
      }
      final l10n = AppLocalizations.of(context)!;
      final notifier = ref.read(appMutationErrorProvider.notifier);
      if (next.feature == transactionSyncDelayedFeature) {
        AppToast.warning(context, l10n.transactionSyncDelayed);
        if (notifier.state?.id == next.id) notifier.state = null;
        return;
      }
      if (next.feature == transactionEditKeptNewerFeature) {
        AppToast.warning(context, l10n.transactionEditKeptNewer);
        if (notifier.state?.id == next.id) notifier.state = null;
        return;
      }
      if (next.feature == pocketCarryNotSavedFeature) {
        AppToast.warning(context, l10n.pocketCarrySaveFailed);
        if (notifier.state?.id == next.id) notifier.state = null;
        return;
      }
      if (next.feature == householdSettlementCompletedFeature) {
        AppToast.success(context, l10n.settlementCompleted);
        if (notifier.state?.id == next.id) notifier.state = null;
        return;
      }
      if (next.feature == householdSettlementHeldFeature) {
        AppToast.warning(context, l10n.heldSettlementReasonFor(next.code));
        if (notifier.state?.id == next.id) notifier.state = null;
        return;
      }
      if (next.feature == recurringSuggestionGoneFeature) {
        AppToast.warning(context, l10n.recurringSuggestionGone);
        if (notifier.state?.id == next.id) notifier.state = null;
        return;
      }
      if (next.feature == bankPaymentAnswerRefusedFeature) {
        AppToast.warning(context, l10n.bankPaymentAnswerRefused);
        if (notifier.state?.id == next.id) notifier.state = null;
        return;
      }
      if (next.code == occurrenceNotConfirmedCode) {
        AppToast.warning(context, l10n.recurringPaymentAlreadyRemoved);
        if (notifier.state?.id == next.id) notifier.state = null;
        return;
      }
      if (next.feature == importDuplicatesSkippedFeature) {
        AppToast.info(context, '${l10n.duplicates}: ${next.message}');
        if (notifier.state?.id == next.id) notifier.state = null;
        return;
      }
      if (next.code == savedNotAccessibleCode) {
        // It is saved; only out of the user's reach.
        AppToast.info(context, l10n.spaceSaveAlreadySavedMessage);
        if (notifier.state?.id == next.id) notifier.state = null;
        return;
      }
      if (next.feature == pocketSaveRejectedFeature) {
        // Nothing was saved and nothing is lost: offer to fix it.
        AppToast.action(
          context,
          next.code == spaceAccessRevokedCode
              ? l10n.spaceAccessSaveHeldMessage
              : l10n.pocketSaveRejectedMessage(next.code),
          actionLabel: l10n.pocketSaveReviewFix,
          type: AppToastType.warning,
          duration: const Duration(seconds: 8),
          onPressed: () => unawaited(
            PocketSaveReviewSheet.showIfHeld(
              context,
              clientMutationId: next.id,
            ),
          ),
        );
        if (notifier.state?.id == next.id) notifier.state = null;
        return;
      }
      final transferRefusal = next.feature == transferChangeErrorFeature
          ? walletTransferRefusalMessage(l10n, next.code)
          : null;
      final featureMessage = switch (next.feature) {
        _ when transferRefusal != null => transferRefusal,
        _ when next.code == recurringHasHistoryCode =>
          l10n.recurringHasHistoryCannotDelete,
        _ when next.code == recurringSpaceRoleRequiredCode =>
          l10n.recurringSpaceManageRestricted,
        _ when next.code == walletUnavailableCode =>
          l10n.transactionWalletArchived,
        _ when next.code == recurringSharedSplitReviewCode =>
          l10n.recurringSharedSplitReviewRequired,
        _ when ErrorHandler.transactionWriteRefusalMessage(next.code) != null =>
          ErrorHandler.transactionWriteRefusalMessage(next.code)!,
        'recurring' => l10n.failedToSaveRecurringTransaction,
        'pockets' =>
          pocketFeatureErrorMessage(l10n, next.originalError ?? '') ??
              l10n.failedToUpdateBudget,
        categoryLearningErrorFeature => l10n.preferenceUpdateFailed,
        sharedBudgetErrorFeature => switch (next.code) {
          sharedBudgetExistsCode => l10n.sharedBudgetExists,
          sharedBudgetNotPermittedCode => l10n.errorNoPermission,
          _ => l10n.failedToUpdateBudget,
        },
        transactionEditErrorFeature => l10n.failedToUpdateExpense,
        walletChangeErrorFeature => l10n.walletChangeNotSaved,
        transferChangeErrorFeature => l10n.transferChangeNotSaved,
        householdSettlementRefusedFeature =>
          l10n.formerSpaceBalanceSettleFailed,
        pocketSaveRejectedFeature => l10n.pocketSaveRejectedMessage(next.code),
        'receipt' =>
          '${next.transactionLabel}\n${l10n.failedToLoadImage}. ${l10n.addReceiptPhoto}',
        _ => l10n.errorLoadingData,
      };
      final message = next.message ?? featureMessage;
      AppToast.error(
        context,
        message,
        originalError: next.originalError ?? next.code ?? message,
        originalActorId: next.ownerId,
        stackTrace: next.stackTrace,
        diagnostics: {
          'feature': next.feature,
          'clientMutationId': next.id,
          if (next.code != null) 'code': next.code,
          ...next.diagnostics,
        },
      );
      if (notifier.state?.id == next.id) notifier.state = null;
    });
  });
}
