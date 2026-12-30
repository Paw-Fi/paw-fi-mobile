
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart'
    show
        AiLogSuccess,
        handleAiCameraCapture,
        handleAiFreeFormText,
        resumePendingAiInputs;
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';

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
