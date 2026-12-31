import 'package:flutter/material.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/utils/intl_locale.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/domain/budget_recommender.dart';
import 'package:moneko/features/onboarding/domain/preauth_budget_amounts.dart';
import 'package:moneko/features/pockets/presentation/constants/pocket_icon_constants.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';

/// Asks for a monthly amount. Null when the user leaves it as it was.
Future<double?> showBudgetAmountDialog(
  BuildContext context, {
  required double initialAmount,
}) async {
  final locale = intlSafeLocaleName(Localizations.localeOf(context));
  final result = await MonekoAlertDialog.show(
    context: context,
    title: context.l10n.onboardingBudgetAmountLabel,
    description: context.l10n.onboardingPreAuthAdjustBudgetSubtitle,
    confirmLabel: context.l10n.save,
    cancelLabel: context.l10n.cancel,
    inputConfig: MonekoAlertDialogInputConfig(
      initialValue: initialAmount > 0 ? initialAmount.toStringAsFixed(0) : '',
      placeholder: '0',
      isRequired: true,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      validator: (text) =>
          parseManualPreauthBudgetAmount(text, locale: locale) != null,
      validationMessage: context.l10n.onboardingPreAuthAdjustBudgetValidation,
    ),
  );
  if (result == null || !result.confirmed || result.text == null) return null;
  return parseManualPreauthBudgetAmount(result.text!, locale: locale);
}

/// Asks for the amount of [draft]'s plan, which now is [currentAmount]. Null
/// when the user leaves it as it was.
Future<OnboardingPreauthDraft?> editPlanAmount(
  BuildContext context, {
  required OnboardingPreauthDraft draft,
  required double currentAmount,
}) async {
  final amount = await showBudgetAmountDialog(
    context,
    initialAmount: currentAmount,
  );
  if (amount == null) return null;
  return draft.starterCategory.isNotEmpty
      ? draft
            .withAnswer('starter_category_limit', budgetAnswerAmount(amount))
            .copyWith(starterCategoryAmount: amount)
      : draft
            .withAnswer('monthly_spending_limit', budgetAnswerAmount(amount))
            .copyWith(monthlyBudget: amount);
}

String formatPlanAmount(BuildContext context, double amount, String currency) =>
    '${resolveCurrencySymbol(currency)}${formatLocalizedNumber(context, amount)}';

/// The plan as it would be saved: the monthly amount, whether it is an
/// estimate, and each Pocket's share. It shows no spending, because there is
/// none to show yet.
class StarterPlanList extends StatelessWidget {
  const StarterPlanList({
    super.key,
    required this.plan,
    required this.currency,
    required this.isEstimate,
    this.onEditAmount,
  });

  final OnboardingBudgetRecommendation plan;
  final String currency;
  final bool isEstimate;
  final VoidCallback? onEditAmount;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colorScheme.border.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: colorScheme.surface.withValues(alpha: 0.0),
            child: InkWell(
              onTap: onEditAmount,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(20),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.onboardingBudgetAmountLabel,
                      style: TextStyle(
                        fontSize: 14,
                        color: colorScheme.mutedForeground,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(
                              formatPlanAmount(
                                context,
                                plan.totalBudget,
                                currency,
                              ),
                              style: TextStyle(
                                fontSize: 32,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.6,
                                color: colorScheme.foreground,
                              ),
                            ),
                          ),
                        ),
                        if (onEditAmount != null) ...[
                          const SizedBox(width: 10),
                          Icon(
                            Icons.edit_outlined,
                            size: 20,
                            color: colorScheme.primary,
                            semanticLabel: l10n.onboardingBudgetChangeAmount,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    AnimatedSwitcher(
                      duration: duration,
                      layoutBuilder: (current, previous) => Stack(
                        alignment: AlignmentDirectional.topStart,
                        children: [...previous, if (current != null) current],
                      ),
                      child: Text(
                        key: ValueKey(isEstimate),
                        isEstimate
                            ? l10n.onboardingBudgetEstimate
                            : l10n.onboardingBudgetOwnAmount,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.35,
                          color: colorScheme.mutedForeground,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: duration,
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Column(
              children: [
                for (final pocket in plan.pockets) ...[
                  Divider(
                    height: 1,
                    color: colorScheme.border.withValues(alpha: 0.4),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          getPocketIconData(pocket.iconName),
                          size: 20,
                          color: AppTheme.adaptCategoryColorForTheme(
                            pocket.color ?? colorScheme.primary,
                            colorScheme,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            pocket.name,
                            style: TextStyle(
                              fontSize: 15,
                              color: colorScheme.foreground,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          formatPlanAmount(
                            context,
                            plan.totalBudget * pocket.weight,
                            currency,
                          ),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: colorScheme.foreground,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
