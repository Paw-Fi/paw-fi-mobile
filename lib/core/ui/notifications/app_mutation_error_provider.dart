import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/category_preferences_provider.dart'
    show categoryLearningErrorFeature;
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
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

@immutable
class AppMutationErrorEvent {
  const AppMutationErrorEvent({
    required this.id,
    required this.feature,
    this.ownerId,
    this.transactionLabel,
    this.code,
  });

  final String id;
  final String feature;
  final String? ownerId;
  final String? transactionLabel;
  final String? code;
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
      final message = switch (next.feature) {
        'recurring' => l10n.failedToSaveRecurringTransaction,
        'pockets' => l10n.failedToUpdateBudget,
        categoryLearningErrorFeature => l10n.preferenceUpdateFailed,
        transactionEditErrorFeature => l10n.failedToUpdateExpense,
        pocketSaveRejectedFeature => l10n.pocketSaveRejectedMessage(next.code),
        'receipt' =>
          '${next.transactionLabel}\n${l10n.failedToLoadImage}. ${l10n.addReceiptPhoto}',
        _ => l10n.errorLoadingData,
      };
      AppToast.error(context, message);
      if (notifier.state?.id == next.id) notifier.state = null;
    });
  });
}
