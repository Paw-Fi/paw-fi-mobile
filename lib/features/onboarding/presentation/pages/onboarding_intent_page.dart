import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/navigation/pending_space_link.dart';
import 'package:moneko/core/notifications/notification_dispatcher.dart';
import 'package:moneko/core/notifications/notification_intent_parser.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/widgets/currency_selector_modal.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/data/onboarding_trial.dart';
import 'package:moneko/features/onboarding/presentation/onboarding_l10n.dart';
import 'package:moneko/features/onboarding/presentation/widgets/onboarding_page_frame.dart';
import 'package:moneko/shared/widgets/moneko_text_form_field.dart';
import 'package:moneko/shared/widgets/plain_adaptive_button.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

enum _IntentStep { choose, track, join }

/// "What brings you to Moneko?" — for guests, and for an account that signed
/// in before choosing.
class OnboardingIntentPage extends HookConsumerWidget {
  const OnboardingIntentPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final step = useState(_IntentStep.choose);
    final isGuest = ref.watch(authProvider.select((user) => user.isEmpty));

    void back() => step.value = _IntentStep.choose;

    final page = switch (step.value) {
      _IntentStep.choose => _IntentChoices(
        key: const ValueKey(_IntentStep.choose),
        isGuest: isGuest,
        onTrack: () => step.value = _IntentStep.track,
        onJoin: () => step.value = _IntentStep.join,
      ),
      _IntentStep.track => _TrackChoices(
        key: const ValueKey(_IntentStep.track),
        onBack: back,
      ),
      _IntentStep.join => _JoinSpace(
        key: const ValueKey(_IntentStep.join),
        onBack: back,
      ),
    };

    return PopScope(
      canPop: step.value == _IntentStep.choose,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) back();
      },
      child: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: page,
      ),
    );
  }
}

/// Ends the choice: a guest creates an account next, an account is prepared.
Future<void> finishOnboardingChoice(
  BuildContext context,
  WidgetRef ref,
  OnboardingPreauthDraft draft,
) async {
  final store = ref.read(onboardingPreauthDraftStoreProvider);
  final uid = ref.read(authProvider).uid;
  if (uid.isNotEmpty) {
    await OnboardingAccountState(
      ref.read(sharedPreferencesProvider),
      uid,
    ).setFirstActionDone(false);
  }
  await store.save(draft);
  await store.markPreauthCompleted();
  if (!context.mounted) return;
  context.go(
    ref.read(authProvider).isEmpty
        ? onboardingCreateAccountLocation
        : onboardingPrepareLocation,
  );
}

class _IntentChoices extends ConsumerWidget {
  const _IntentChoices({
    super.key,
    required this.isGuest,
    required this.onTrack,
    required this.onJoin,
  });

  final bool isGuest;
  final VoidCallback onTrack;
  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final store = ref.watch(onboardingPreauthDraftStoreProvider);

    Future<void> chooseBudget() async {
      final draft = store.load();
      await store.save(
        draft
            .withAnswer('intent', OnboardingIntent.makeBudget)
            .copyWith(
              intent: OnboardingIntent.makeBudget,
              wantsStarterPockets: true,
              planChoice: '',
            ),
      );
      if (context.mounted) context.go(onboardingBudgetLocation);
    }

    Future<void> chooseSplit() => finishOnboardingChoice(
      context,
      ref,
      store
          .load()
          .withAnswer('intent', OnboardingIntent.splitExpenses)
          .copyWith(
            intent: OnboardingIntent.splitExpenses,
            wantsStarterPockets: false,
          ),
    );

    Future<void> exploreDemo() async {
      final prefs = ref.read(sharedPreferencesProvider);
      await prefs.setBool(kPreviewModeActiveKey, true);
      await prefs.setBool(kPreviewReturnToPreauthKey, false);
      await prefs.setString(kPreviewExitRouteKey, onboardingIntentLocation);
      ref.read(previewModeProvider.notifier).enable();
      if (context.mounted) context.go(dashboardLocation);
    }

    Future<void> enterWithoutChoice() async {
      final container = ProviderScope.containerOf(context, listen: false);
      await OnboardingAccountState(
        ref.read(sharedPreferencesProvider),
        ref.read(authProvider).uid,
      ).markCompleted();
      if (context.mounted) context.go(dashboardLocation);
      unawaited(ensurePostAuthTrial(container));
    }

    return OnboardingPageFrame(
      image: 'lib/assets/mascots/moneko-cheering.png',
      title: l10n.onboardingIntentTitle,
      body: l10n.onboardingIntentSubtitle,
      trailing: isGuest
          ? PlainAdaptiveButton(
              onPressed: () => context.go('/login'),
              child: Text(l10n.signIn),
            )
          : null,
      actions: [
        if (isGuest) ...[
          PlainAdaptiveButton(
            onPressed: () => unawaited(exploreDemo()),
            child: Text(l10n.onboardingExploreDemo),
          ),
          Text(
            l10n.onboardingExploreDemoHint,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: Theme.of(context).colorScheme.mutedForeground,
            ),
          ),
        ] else
          PlainAdaptiveButton(
            onPressed: () => unawaited(enterWithoutChoice()),
            child: Text(l10n.onboardingDoLater),
          ),
      ],
      children: [
        OnboardingChoiceTile(
          icon: Icons.savings_outlined,
          label: l10n.onboardingIntentBudget,
          hint: l10n.onboardingIntentBudgetHint,
          onTap: () => unawaited(chooseBudget()),
        ),
        OnboardingChoiceTile(
          icon: Icons.receipt_long_outlined,
          label: l10n.onboardingIntentTrack,
          hint: l10n.onboardingIntentTrackHint,
          onTap: onTrack,
        ),
        OnboardingChoiceTile(
          icon: Icons.call_split_rounded,
          label: l10n.onboardingIntentSplit,
          hint: l10n.onboardingIntentSplitHint,
          onTap: () => unawaited(chooseSplit()),
        ),
        OnboardingChoiceTile(
          icon: Icons.group_add_outlined,
          label: l10n.onboardingIntentJoin,
          hint: l10n.onboardingIntentJoinHint,
          onTap: onJoin,
        ),
      ],
    );
  }
}

class _TrackChoices extends HookConsumerWidget {
  const _TrackChoices({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final store = ref.watch(onboardingPreauthDraftStoreProvider);
    final currency = useState(store.load().selectedCurrency);

    Future<bool> pickCurrency() async {
      final picked = await showCurrencySelectorModal(
        context,
        ref,
        showAllByDefault: true,
        preselectPrimary: false,
        isOnboardingFlow: true,
      );
      if (picked == null || picked.isEmpty || !context.mounted) return false;
      currency.value = picked.toUpperCase();
      await store.save(store.load().withCurrency(currency.value));
      return context.mounted;
    }

    // Amounts without a currency would be shown in the wrong one, so it is
    // asked for once, on the way to the action.
    Future<void> choose(String action) async {
      if (currency.value.isEmpty && !await pickCurrency()) return;
      if (!context.mounted) return;
      await finishOnboardingChoice(
        context,
        ref,
        store
            .load()
            .withAnswer('intent', OnboardingIntent.trackSpending)
            .withAnswer('first_action', action)
            .copyWith(
              intent: OnboardingIntent.trackSpending,
              firstAction: action,
              wantsStarterPockets: false,
            ),
      );
    }

    return OnboardingPageFrame(
      image: 'lib/assets/mascots/moneko-exploring.png',
      title: l10n.onboardingTrackTitle,
      body: l10n.onboardingTrackSubtitle,
      onBack: onBack,
      children: [
        OnboardingChoiceTile(
          icon: Icons.add_circle_outline_rounded,
          label: l10n.nextActionFirstExpense,
          hint: l10n.onboardingTrackAddHint,
          onTap: () => unawaited(choose(OnboardingFirstAction.addExpense)),
        ),
        OnboardingChoiceTile(
          icon: Icons.upload_file_outlined,
          label: l10n.onboardingTrackImport,
          hint: l10n.onboardingTrackImportHint,
          onTap: () =>
              unawaited(choose(OnboardingFirstAction.importTransactions)),
        ),
        const SizedBox(height: 6),
        OnboardingValueRow(
          label: l10n.currency,
          value: currency.value.isEmpty
              ? l10n.onboardingPreAuthCurrencySelect
              : currency.value,
          onTap: () => unawaited(pickCurrency()),
        ),
      ],
    );
  }
}

class _JoinSpace extends HookConsumerWidget {
  const _JoinSpace({super.key, required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final controller = useTextEditingController();
    useListenable(controller);
    final isInvalid = useState(false);

    void openInvitation() {
      final uri = Uri.tryParse(controller.text.trim());
      final intent = uri == null
          ? null
          : NotificationIntentParser().fromUri(uri);
      final link = intent == null
          ? null
          : NotificationDispatcher.spaceLinkFor(intent);
      if (link == null) {
        isInvalid.value = true;
        return;
      }
      unawaited(ref.read(pendingSpaceLinkProvider.notifier).open(link));
    }

    return OnboardingPageFrame(
      image: 'lib/assets/images/household/shared_space_illustration.png',
      title: l10n.onboardingJoinTitle,
      body: l10n.onboardingJoinSubtitle,
      onBack: onBack,
      actions: [
        PrimaryAdaptiveButton(
          onPressed: controller.text.trim().isEmpty ? null : openInvitation,
          child: Text(l10n.onboardingJoinOpenLink),
        ),
        const SizedBox(height: 10),
        PrimaryAdaptiveButton.outlined(
          onPressed: () => unawaited(
            ref
                .read(pendingSpaceLinkProvider.notifier)
                .open(const PendingSpaceLink.joined()),
          ),
          child: Text(l10n.onboardingJoinAlready),
        ),
      ],
      children: [
        MonekoTextFormField(
          controller: controller,
          placeholder: l10n.onboardingJoinLinkLabel,
          keyboardType: TextInputType.url,
          onChanged: (_) => isInvalid.value = false,
        ),
        OnboardingInlineError(
          message: isInvalid.value ? l10n.onboardingJoinLinkInvalid : null,
        ),
      ],
    );
  }
}
