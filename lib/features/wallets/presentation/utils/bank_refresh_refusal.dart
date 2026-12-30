import 'package:flutter/widgets.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/subscription/presentation/widgets/plus_locked_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';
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

/// Explains a refused manual refresh the way desktop does. [reconnect] opens
/// the page's reconnect flow for the refused connection.
Future<void> showBankRefreshRefusal(
  BuildContext context,
  String reason, {
  required Future<void> Function() reconnect,
}) {
  switch (reason) {
    // The bank login expired (or no account is shared any more); the server
    // has marked the connection as needing a reconnect.
    case 'reconnect_required':
      return _offerReconnect(context, reconnect);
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

Future<void> _offerReconnect(
  BuildContext context,
  Future<void> Function() reconnect,
) async {
  final result = await MonekoAlertDialog.show(
    context: context,
    title: context.l10n.reconnectBank,
    description: context.l10n.bankRefreshNeedsReconnect,
    confirmLabel: context.l10n.bankConnectionReconnect,
    cancelLabel: context.l10n.cancel,
  );
  if (result?.confirmed == true && context.mounted) await reconnect();
}

/// How long until a bank can be refreshed again.
String formatBankRefreshWait(AppLocalizations l10n, Duration wait) {
  final hours = wait.inHours;
  final minutes = wait.inMinutes % 60;
  if (wait.inMinutes <= 0) return l10n.lessThanOneMinuteShort;
  if (hours == 0) return l10n.minutesShort('$minutes');
  if (minutes == 0) return l10n.hoursShort('$hours');
  return l10n.hoursMinutesShort('$hours', '$minutes');
}
