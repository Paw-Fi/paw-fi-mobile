import 'package:flutter/widgets.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/subscription/presentation/widgets/plus_locked_sheet.dart';

/// Reports a failed capture-setting save. update-wallet-capture-setting is
/// the authority on Plus: its refusal (403 SUBSCRIPTION_REQUIRED) opens the
/// Plus sheet, as the page's entry check does; anything else is a generic
/// failure.
Future<void> showCaptureSettingFailure(BuildContext context, Object error) {
  if (ErrorHandler.isPlusFeatureLimitError(error)) {
    return PlusLockedSheet.show(
      context,
      highlightedFeature: PlusFeature.messagingAppCapture,
    );
  }
  AppToast.error(context, context.l10n.failedToUpdateSetting);
  return Future.value();
}
