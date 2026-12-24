import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/presentation/pages/register_screen.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/analytics/onboarding_flow_analytics_service.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/presentation/onboarding_l10n.dart';
import 'package:moneko/features/onboarding/presentation/widgets/heard_about_sheet.dart';
import 'package:moneko/features/onboarding/presentation/widgets/onboarding_backdrop.dart';
import 'package:moneko/shared/widgets/plain_adaptive_button.dart';

class OnboardingSaveBudgetPage extends HookConsumerWidget {
  const OnboardingSaveBudgetPage({super.key});

  Future<void> _exploreAppInPreview(BuildContext context, WidgetRef ref) async {
    final analytics = ref.read(onboardingFlowAnalyticsServiceProvider);

    await analytics.trackAction(
      flowName: 'onboarding_funnel',
      pageId: 'onboarding_save_budget',
      stepIndex: 14,
      actionId: 'preview_app_tapped',
      result: 'used',
      properties: const <String, Object?>{
        'step_group': 'preauth',
        'step_key': 'create_account',
        'preview_entry_point': 'save_budget',
      },
    );

    await analytics.trackEvent(
      eventName: 'onboarding_preview_clicked',
      flowName: 'onboarding_funnel',
      pageId: 'onboarding_save_budget',
      properties: const <String, Object?>{
        'step_group': 'preauth',
        'step_key': 'create_account',
        'preview_entry_point': 'save_budget',
      },
    );

    await analytics.trackAction(
      flowName: 'onboarding_funnel',
      pageId: 'onboarding_save_budget',
      stepIndex: 14,
      actionId: 'try_demo',
      result: 'used',
      properties: const <String, Object?>{
        'step_group': 'preauth',
        'step_key': 'create_account',
        'preview_entry_point': 'save_budget',
      },
    );

    await analytics.endPage(
      reason: 'try_demo',
      transitionTo: '/dashboard',
    );

    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setBool(kPreviewModeActiveKey, true);
    await prefs.setBool(kPreviewReturnToPreauthKey, true);
    await prefs.setString(
        kPreviewExitRouteKey, '/onboarding?stage=save_budget');
    ref.read(previewModeProvider.notifier).enable();
    if (!context.mounted) return;
    context.go('/dashboard');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final analytics = ref.read(onboardingFlowAnalyticsServiceProvider);

    useEffect(() {
      analytics.beginPage(
        flowName: 'onboarding_funnel',
        pageId: 'onboarding_save_budget',
        stepIndex: 14,
        properties: const <String, Object?>{
          'step_group': 'preauth',
          'step_key': 'create_account',
        },
      );
      return null;
    }, const []);

    final l10n = context.l10n;
    final intent = ref.watch(onboardingPreauthDraftStoreProvider).load().intent;
    final (image, title, body, backLocation) = switch (intent) {
      OnboardingIntent.trackSpending => (
          'lib/assets/mascots/moneko-analyzing.png',
          l10n.onboardingAccountTrackTitle,
          l10n.onboardingAccountTrackBody,
          onboardingIntentLocation,
        ),
      OnboardingIntent.splitExpenses => (
          'lib/assets/images/household/budget-together.png',
          l10n.onboardingAccountSplitTitle,
          l10n.onboardingAccountSplitBody,
          onboardingIntentLocation,
        ),
      _ => (
          'lib/assets/mascots/moneko-saving.png',
          l10n.onboardingAccountBudgetTitle,
          l10n.onboardingAccountBudgetBody,
          onboardingBudgetLocation,
        ),
    };

    final header = Column(
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: IconButton(
            onPressed: () => context.go(backLocation),
            tooltip: l10n.back,
            icon: Icon(
              Icons.arrow_back_rounded,
              color: theme.colorScheme.foreground,
            ),
          ),
        ),
        Image.asset(
          image,
          height: 120,
          fit: BoxFit.contain,
          excludeFromSemantics: true,
        ),
        const SizedBox(height: 16),
        Semantics(
          header: true,
          child: Text(
            title,
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
              color: theme.colorScheme.foreground,
            ),
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          body,
          style: TextStyle(
            fontSize: 15,
            color: theme.colorScheme.mutedForeground,
            height: 1.4,
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );

    final footer = Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '${context.l10n.alreadyHaveAccount} ',
              style: TextStyle(
                fontSize: 15,
                color: theme.colorScheme.mutedForeground,
              ),
            ),
            GestureDetector(
              onTap: () {
                unawaited(() async {
                  await analytics.trackAction(
                    flowName: 'onboarding_funnel',
                    pageId: 'onboarding_save_budget',
                    stepIndex: 14,
                    actionId: 'save_budget_sign_in_tapped',
                    result: 'used',
                    properties: const <String, Object?>{
                      'step_group': 'preauth',
                      'step_key': 'create_account',
                    },
                  );
                  await analytics.endPage(
                    reason: 'save_budget_sign_in',
                    transitionTo: '/login',
                  );
                  if (!context.mounted) return;
                  context.go('/login');
                }());
              },
              child: Text(
                context.l10n.signInLower,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 32),
        SizedBox(
          width: double.infinity,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Material(
              color: theme.colorScheme.card,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _exploreAppInPreview(context, ref),
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: theme.colorScheme.border),
                  ),
                  child: Text(
                    context.l10n.onboardingExploreDemo,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.foreground,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        PlainAdaptiveButton(
          onPressed: () => unawaited(showHeardAboutSheet(context)),
          child: Text(l10n.onboardingHeardAboutLink),
        ),
      ],
    );

    return OnboardingBackdrop(
      child: RegisterScreen(
        header: header,
        footer: footer,
        backgroundColor: theme.colorScheme.surface.withValues(alpha: 0),
      ),
    );
  }
}
