import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/dashboard_user_context_provider.dart';
import 'package:moneko/features/home/presentation/widgets/connect_social_banner.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_post_auth_flow_actions.dart';

enum HomeNextAction { finishBudget, firstExpense, notifications }

/// The single most useful next step, or null when nothing is waiting.
///
/// [hasTransactions] is null while that is unknown.
HomeNextAction? resolveHomeNextAction({
  required bool isSpace,
  required bool isBudgetUnfinished,
  required bool isBudgetSaved,
  required bool? hasTransactions,
  required bool canOfferNotifications,
}) {
  if (!isSpace && isBudgetUnfinished) return HomeNextAction.finishBudget;
  if (!isSpace && isBudgetSaved && hasTransactions != true) {
    return hasTransactions == null ? null : HomeNextAction.firstExpense;
  }
  return canOfferNotifications ? HomeNextAction.notifications : null;
}

/// Whether a plan the user started or set aside is still to be saved.
bool isBudgetDraftUnfinished(OnboardingPreauthDraftStore store) {
  if (!store.hasDraft) return false;
  final draft = store.load();
  return switch (draft.planChoice) {
    OnboardingPlanChoice.later => true,
    OnboardingPlanChoice.saved => false,
    // Confirmed, but its save was cut off.
    OnboardingPlanChoice.save => draft.hasPersonalPlan,
    _ =>
      draft.hasPersonalPlan &&
          // An optional budget counts once it was made, not when it was offered.
          (!draft.isBudgetPartOfPath || store.isPreauthCompleted()) &&
          // Before plans were confirmed (version 7), the sync saved them.
          !(draft.flowVersion < 7 && store.isSyncedForUser(store.uid)),
  };
}

String nextActionStepId(HomeNextAction action) => 'next_${action.name}';

/// One dismissible next step. Once it is done or dismissed, [fallback] takes
/// its place, so a new user never faces both at once.
class HomeNextActionCard extends ConsumerWidget {
  const HomeNextActionCard({
    super.key,
    this.isSpace = false,
    this.fallback = const SizedBox.shrink(),
  });

  final bool isSpace;
  final Widget fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(authProvider.select((user) => user.uid));
    if (uid.isEmpty || ref.watch(previewModeProvider).isActive) return fallback;

    final prefs = ref.watch(sharedPreferencesProvider);
    final store = ref.watch(onboardingPreauthDraftStoreProvider);
    final isBudgetSaved = store.load().planChoice == OnboardingPlanChoice.saved;
    final action = resolveHomeNextAction(
      isSpace: isSpace,
      isBudgetUnfinished: isBudgetDraftUnfinished(store),
      isBudgetSaved: isBudgetSaved,
      hasTransactions: isBudgetSaved && !isSpace
          ? ref.watch(dashboardHasLoggedTransactionsProvider).valueOrNull
          : null,
      canOfferNotifications:
          !(prefs.getBool('notifications_prompted:$uid') ?? false),
    );
    final isDismissed =
        action == null ||
        ref
            .watch(dismissedChecklistStepsProvider)
            .contains(nextActionStepId(action));

    return AnimatedSize(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: isDismissed
          ? fallback
          : _NextActionTile(
              key: ValueKey(action),
              action: action,
              isSpace: isSpace,
              onTap: () => unawaited(_open(context, ref, action, uid)),
              onDismiss: () => unawaited(
                dismissChecklistStep(ref, nextActionStepId(action)),
              ),
            ),
    );
  }

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    HomeNextAction action,
    String uid,
  ) async {
    switch (action) {
      case HomeNextAction.finishBudget:
        // Whatever setup went on with, this is the user's own budget now.
        final store = ref.read(onboardingPreauthDraftStoreProvider);
        await store.save(
          store.load().copyWith(
            intent: OnboardingIntent.makeBudget,
            wantsStarterPockets: true,
          ),
        );
        if (!context.mounted) return;
        context.go(
          // Only a save that was cut off goes on by itself. Any other plan is
          // shown first, with the button that saves it.
          store.isReadyToPrepare && store.load().isPlanToBeSaved
              ? onboardingPrepareLocation
              : onboardingBudgetLocation,
        );
      case HomeNextAction.firstExpense:
        await handleAiFreeFormText(context, ref);
      case HomeNextAction.notifications:
        // The system asks here, right after the user said yes. Whatever they
        // answer there, the offer is over.
        await ref.read(onboardingPostAuthNotificationsActionProvider)(ref, uid);
        if (context.mounted) {
          await dismissChecklistStep(ref, nextActionStepId(action));
        }
    }
  }
}

class _NextActionTile extends StatelessWidget {
  const _NextActionTile({
    super.key,
    required this.action,
    required this.isSpace,
    required this.onTap,
    required this.onDismiss,
  });

  final HomeNextAction action;
  final bool isSpace;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final (icon, title, hint) = switch (action) {
      HomeNextAction.finishBudget => (
        Icons.savings_outlined,
        l10n.nextActionFinishBudget,
        l10n.nextActionFinishBudgetHint,
      ),
      HomeNextAction.firstExpense => (
        Icons.add_circle_outline_rounded,
        l10n.nextActionFirstExpense,
        l10n.nextActionFirstExpenseHint,
      ),
      HomeNextAction.notifications => (
        Icons.notifications_none_rounded,
        l10n.nextActionNotifications,
        isSpace
            ? l10n.nextActionNotificationsHint
            : l10n.nextActionNotificationsReturningHint,
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Material(
        color: colorScheme.homeCardSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: colorScheme.homeCardBorder),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 4, 12),
            child: Row(
              children: [
                Icon(icon, size: 24, color: colorScheme.primary),
                const SizedBox(width: 14),
                Expanded(
                  child: Semantics(
                    button: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.foreground,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          hint,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.35,
                            color: colorScheme.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  onPressed: onDismiss,
                  tooltip: l10n.dismiss,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: colorScheme.mutedForeground,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
