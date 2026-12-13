import 'package:flutter/widgets.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/subscription/presentation/widgets/plus_locked_sheet.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// plaid-item-control refuses a manual refresh with 409 and a `reason`.
/// Returns that reason, or null when [error] is not such a refusal.
String? bankRefreshRefusalReason(Object error) {
  if (error is! FunctionException || error.status != 409) return null;
  final details = error.details;
  final reason = details is Map ? details['reason'] : null;
  return reason is String && reason.isNotEmpty ? reason : null;
}

/// Explains a refused manual refresh the way desktop does.
Future<void> showBankRefreshRefusal(BuildContext context, String reason) {
  switch (reason) {
    case 'cooldown_active' || 'recent_sync' || 'sync_in_progress':
      return MonekoAlertDialog.show(
        context: context,
        title: context.l10n.syncUnavailable,
        description: context.l10n.cannotRequestAnotherPlaidRefreshYet,
        confirmLabel: context.l10n.gotIt,
        showCancelButton: false,
      );
    case 'trial_blocked':
      return MonekoAlertDialog.show(
        context: context,
        title: context.l10n.refreshUnavailable,
        description: context.l10n.manualPlaidRefreshPaidUsersOnly,
        confirmLabel: context.l10n.gotIt,
        showCancelButton: false,
      );
    case 'paid_only':
      return PlusLockedSheet.show(
        context,
        highlightedFeature: PlusFeature.bankSync,
      );
    default:
      AppToast.error(context, context.l10n.couldNotSyncThisBankRightNow);
      return Future.value();
  }
}
