import 'dart:typed_data';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart'
    show
        AiLogSuccess,
        handleAiCameraCapture,
        handleAiFreeFormText,
        handleAiDocumentInput,
        resumePendingAiInputs;
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/import/domain/import_source_app.dart';

const _kNotificationsPromptedPrefix = 'notifications_prompted:';

const kOnboardingPhotoSource = 'Take photo';

class OnboardingLoggedExpensePreview {
  const OnboardingLoggedExpensePreview({
    required this.sourceLabel,
    required this.amount,
    required this.currency,
    required this.description,
    required this.category,
    required this.items,
    this.localIds = const [],
  });

  final String sourceLabel;
  final double amount;
  final String currency;
  final String description;
  final String category;
  final List<ParsedExpense> items; // Keep track of all items logged

  /// The local id of each of [items], to follow it to the server.
  final List<String> localIds;
}

typedef OnboardingPostAuthLogExpenseAction
    = Future<OnboardingLoggedExpensePreview?> Function(
        BuildContext context, WidgetRef ref, String sourceLabel);
typedef OnboardingPostAuthImportExpensesAction = Future<int?> Function(
  BuildContext context,
  WidgetRef ref,
  String selectedApp,
);
typedef OnboardingPostAuthNotificationsAction = Future<void> Function(
  WidgetRef ref,
  String uid,
);

final onboardingPostAuthLogExpenseActionProvider =
    Provider<OnboardingPostAuthLogExpenseAction>(
  (ref) => _defaultLogExpenseAction,
);

final onboardingPostAuthLogExpenseSuccessProvider =
    StateProvider<ValueChanged<OnboardingLoggedExpensePreview>?>((ref) => null);

final onboardingPostAuthImportExpensesActionProvider =
    Provider<OnboardingPostAuthImportExpensesAction>(
  (ref) => _defaultImportExpensesAction,
);

final onboardingPostAuthNotificationsActionProvider =
    Provider<OnboardingPostAuthNotificationsAction>(
  (ref) => _defaultNotificationsAction,
);

Future<void> _defaultNotificationsAction(WidgetRef ref, String uid) async {
  final prefs = ref.read(sharedPreferencesProvider);
  final deviceRegistration = ref.read(deviceRegistrationServiceProvider);
  final promptedKey = '$_kNotificationsPromptedPrefix$uid';
  final prompted = prefs.getBool(promptedKey) ?? false;
  if (!prompted) {
    await prefs.setBool(promptedKey, true);
  }

  try {
    await deviceRegistration.initialize();
  } catch (_) {}
}

Future<OnboardingLoggedExpensePreview?> _defaultLogExpenseAction(
  BuildContext context,
  WidgetRef ref,
  String sourceLabel,
) async {
  AiLogSuccess? success;

  void captureSuccess(AiLogSuccess value) {
    success = value;
    final firstItem = value.items.isNotEmpty ? value.items.first : null;
    if (firstItem == null) return;

    ref.read(onboardingPostAuthLogExpenseSuccessProvider)?.call(
          OnboardingLoggedExpensePreview(
            sourceLabel: sourceLabel,
            amount: firstItem.amount,
            currency: firstItem.currency,
            description: firstItem.description?.trim().isNotEmpty == true
                ? firstItem.description!.trim()
                : sourceLabel,
            category: firstItem.category,
            items: value.items,
            localIds: value.localIds,
          ),
        );
  }

  final status = ref.read(aiLogStatusProvider((
    userId: ref.read(authProvider).uid,
    onboarding: true,
  )));
  if (status.phase == AiLogPhase.waiting) return null;
  if (status.captureId != null) {
    await resumePendingAiInputs(context, ref,
        captureId: status.captureId, onSuccess: captureSuccess);
  } else if (sourceLabel == kOnboardingPhotoSource ||
      sourceLabel == context.l10n.onboardingPostAuthSourceTakePhoto) {
    await handleAiCameraCapture(
      context,
      ref,
      onSuccess: captureSuccess,
      isOnboarding: true,
    );
  } else {
    await handleAiFreeFormText(
      context,
      ref,
      onSuccess: captureSuccess,
      isOnboarding: true,
    );
  }

  final firstItem =
      success?.items.isNotEmpty == true ? success!.items.first : null;
  if (firstItem == null) {
    return null;
  }

  return OnboardingLoggedExpensePreview(
    sourceLabel: sourceLabel,
    amount: firstItem.amount,
    currency: firstItem.currency,
    description: firstItem.description?.trim().isNotEmpty == true
        ? firstItem.description!.trim()
        : sourceLabel,
    category: firstItem.category,
    items: success?.items ?? [],
    localIds: success?.localIds ?? const [],
  );
}

Future<int?> _defaultImportExpensesAction(
  BuildContext context,
  WidgetRef ref,
  String selectedApp,
) async {
  if (selectedApp == 'Not using an app') {
    return 1;
  }

  final allowedExtensions = _allowedImportExtensionsForApp(selectedApp);
  final file = await FilePickerPlatform.instance.pickFile(
    type: FileType.custom,
    allowedExtensions: allowedExtensions,
  );

  if (file == null || !context.mounted) {
    return null;
  }

  const maxBytes = 15 * 1024 * 1024;
  final Uint8List bytes;
  try {
    final fileSize = await file.length();
    if (!context.mounted) return null;
    if (fileSize != null && fileSize > maxBytes) {
      AppToast.error(context, context.l10n.fileTooLarge);
      return null;
    }
    bytes = await file.readAsBytes();
  } catch (_) {
    if (context.mounted) AppToast.error(context, context.l10n.failedToReadFile);
    return null;
  }

  if (bytes.length > maxBytes) {
    if (context.mounted) {
      AppToast.error(context, context.l10n.fileTooLarge);
    }
    return null;
  }

  if (!context.mounted) return null;
  return handleAiDocumentInput(context, ref,
      bytes: bytes,
      filename: file.name,
      inputTarget: const AiInputTarget(
          accountType: ActiveWalletType.personal,
          householdId: null,
          isPortfolio: false,
          accountId: null,
          accountCurrency: null));
}

List<String> _allowedImportExtensionsForApp(String selectedApp) {
  return supportedImportExtensions;
}
