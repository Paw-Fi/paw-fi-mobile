import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/state/category_preferences_provider.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';

const int _maxPromptLabelLength = 96;

/// The description the server stores for a wallet capture that arrived with
/// neither a merchant nor a note. It is a machine sentinel, not text about the
/// transaction, and the server never anchors a preference to it.
const String walletCapturePlaceholderDescription = 'Wallet auto capture';

/// The text a learned preference is anchored to: the merchant, or the
/// description when the transaction has no merchant.
String? rememberCategoryLabel({
  required String? merchant,
  required String? description,
}) {
  final merchantText = merchant?.trim() ?? '';
  if (merchantText.isNotEmpty) return merchantText;
  final descriptionText = description?.trim() ?? '';
  if (descriptionText == walletCapturePlaceholderDescription) return null;
  return descriptionText.isEmpty ? null : descriptionText;
}

/// Whether an edit should ask "Remember this category?": the transaction has
/// a merchant or description, the category really changed, and the new
/// category is a specific one.
bool shouldOfferToRememberCategory({
  required String? merchant,
  required String? description,
  required String? previousCategory,
  required String? category,
}) {
  final next = category?.trim().toLowerCase() ?? '';
  final previous = previousCategory?.trim().toLowerCase() ?? '';
  return rememberCategoryLabel(merchant: merchant, description: description) !=
          null &&
      next.isNotEmpty &&
      next != previous &&
      next != 'other' &&
      next != 'uncategorized';
}

/// The one post-edit prompt shared by the transaction and recurring sheets.
///
/// "Always" queues `set_preference` for [expenseId] through the local-first
/// outbox. "Just this one", or dismissing the dialog, does nothing.
Future<void> promptToRememberCategory({
  required BuildContext context,
  required ProviderContainer container,
  required String userId,
  required String expenseId,
  required String? householdId,
  required String transactionType,
  required String? merchant,
  required String? description,
  required String category,
}) async {
  final label = rememberCategoryLabel(
    merchant: merchant,
    description: description,
  );
  if (label == null) return;
  final characters = label.characters;
  final shownLabel = characters.length > _maxPromptLabelLength
      ? '${characters.take(_maxPromptLabelLength)}…'
      : label;

  final l10n = context.l10n;
  final result = await MonekoAlertDialog.show(
    context: context,
    title: l10n.rememberCategoryTitle,
    description: l10n.rememberCategoryBody(
      getCategoryTranslation(context, category),
      shownLabel,
    ),
    confirmLabel: l10n.rememberCategoryAlways,
    cancelLabel: l10n.rememberCategoryJustThisOne,
    barrierDismissible: true,
  );
  if (result?.confirmed != true) return;
  if (container.read(authProvider).uid != userId) return;

  await rememberCategoryForTransaction(
    container,
    userId: userId,
    householdId: householdId,
    expenseId: expenseId,
    transactionType: transactionType,
    merchant: merchant,
    description: description,
    category: category,
  );
}
