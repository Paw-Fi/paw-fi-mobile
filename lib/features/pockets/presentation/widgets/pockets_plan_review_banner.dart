import 'dart:convert';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/held_pocket_plan.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';

class PocketsPlanReviewBanner extends HookWidget {
  const PocketsPlanReviewBanner({
    super.key,
    required this.reviews,
    required this.prepare,
    required this.resolve,
  });

  final List<LocalMutationOutboxData> reviews;
  final Future<PocketsState> Function(LocalMutationOutboxData) prepare;
  final Future<void> Function(
    LocalMutationOutboxData,
    bool reapply,
    Map<String, String?> nameAnswers,
  )
  resolve;

  @override
  Widget build(BuildContext context) {
    final busy = useState<String?>(null);
    final colors = Theme.of(context).colorScheme;

    Future<void> review(LocalMutationOutboxData row, bool discard) async {
      busy.value = row.clientMutationId;
      try {
        final payload = Map<String, dynamic>.from(
          jsonDecode(row.payloadJson) as Map,
        );
        final currency = payload['currency'] as String;
        String money(num value) =>
            '$currency ${formatLocalizedNumber(context, value)}';
        final current = discard ? null : await prepare(row);
        final before = payload['rollbackState'];
        final names = <Object?, Object?>{
          if (before is Map && before['saved'] is List)
            for (final pocket in (before['saved'] as List).whereType<Map>())
              pocket['id']: pocket['name'],
          for (final pocket in current?.saved ?? const <PocketEnvelope>[])
            pocket.id: pocket.name,
        };
        // An older version's converted total isn't applied: this currency
        // keeps its own. Neither is the total of a carry-over change.
        final pendingBudget =
            payload['carryOverridesOnly'] == true ||
                isMixedCurrencyPocketSnapshot(payload)
            ? current?.savedTotalBudget
            : (payload['totalBudgetCents'] as num) / 100;
        final pendingPockets = (payload['pockets'] as List).cast<Map>().where(
          (pocket) => (pocket['currency'] ?? currency) == currency,
        );
        if (!context.mounted) return;
        String describe(Map pocket) {
          final budget = pocket['budgetAmountCents'] as num?;
          if (budget != null) {
            return '${pocket['name']}: ${money(budget / 100)}';
          }
          // Only the carry-over changed: the row holds no more than its ID.
          final name = names[pocket['id']];
          final carry = pocket['carryOverrideCents'] as num?;
          final change = carry == null
              ? context.l10n.pocketCarryUseAutomatic
              : '${context.l10n.pocketCarryThisCycle} ${money(carry / 100)}';
          return name == null ? change : '$name: $change';
        }

        final result = await MonekoAlertDialog.show(
          context: context,
          title: context.l10n.pocketPlanNeedsReview,
          description: [
            discard
                ? context.l10n.pocketPlanDiscardDescription
                : context.l10n.pocketPlanReviewDescription,
            '',
            if (current != null) ...[
              '${context.l10n.pocketPlanCurrent}: ${money(current.savedTotalBudget)}',
              for (final pocket in current.saved)
                '${pocket.name}: ${money(pocket.baseBudget)}',
              '',
            ],
            '${context.l10n.pocketPlanSaved}:'
                '${pendingBudget == null ? '' : ' ${money(pendingBudget)}'}',
            for (final pocket in pendingPockets) describe(pocket),
          ].join('\n'),
          confirmLabel: discard
              ? context.l10n.pocketPlanDiscard
              : context.l10n.pocketPlanReapply,
          isDestructive: discard,
        );
        if (result?.confirmed != true || !context.mounted) return;
        final answers = <String, String?>{};
        while (true) {
          try {
            return await resolve(row, !discard, answers);
          } on HeldPocketNamesTaken catch (error) {
            for (final pocket in error.pockets) {
              if (!context.mounted) return;
              final choice = await MonekoAlertDialog.show(
                context: context,
                title: pocket.name,
                description: context.l10n.pocketNameTakenError,
                inputConfig: MonekoAlertDialogInputConfig(
                  initialValue: pocket.name,
                  isRequired: true,
                ),
                confirmLabel: context.l10n.pocketPlanReapply,
                secondaryLabel: pocket.canUpdateExisting
                    ? context.l10n.pocketPlanUpdateExisting
                    : null,
              );
              final isUpdate =
                  choice?.action == MonekoAlertDialogAction.secondary;
              if (choice?.confirmed != true && !isUpdate) return;
              answers[pocket.id] = isUpdate ? null : choice!.text;
            }
          }
        }
      } catch (error) {
        // A rejected re-apply is reported app-wide; do not repeat it.
        if (context.mounted && !isReportedPocketsFailure(error)) {
          AppToast.error(
            context,
            pocketFeatureErrorMessage(context.l10n, error) ??
                ErrorHandler.getUserFriendlyMessage(error),
          );
        }
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    return AnimatedSize(
      duration: MediaQuery.of(context).disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 200),
      child: reviews.isEmpty
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.surfaceContainer,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10n.pocketPlanNeedsReview,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    for (final row in reviews)
                      Wrap(
                        spacing: 12,
                        children: [
                          AdaptiveButton.child(
                            onPressed: busy.value != null
                                ? null
                                : () => review(row, false),
                            child: Text(
                              '${context.l10n.needsReview} ${(jsonDecode(row.payloadJson) as Map)['currency']}',
                            ),
                          ),
                          AdaptiveButton.child(
                            onPressed: busy.value != null
                                ? null
                                : () => review(row, true),
                            child: Text(context.l10n.pocketPlanDiscard),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}
