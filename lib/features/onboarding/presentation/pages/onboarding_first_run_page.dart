import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/home/presentation/widgets/ai_log_motion.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/pages/create_space_page.dart';
import 'package:moneko/features/households/presentation/pages/invite_members_page.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/households/presentation/utils/open_space.dart';
import 'package:moneko/features/import/presentation/pages/import_wizard_page.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_notifier.dart';
import 'package:moneko/features/onboarding/data/first_expense_pocket.dart';
import 'package:moneko/features/onboarding/data/logged_expense_sync.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/data/onboarding_trial.dart';
import 'package:moneko/features/onboarding/domain/budget_recommender.dart';
import 'package:moneko/features/onboarding/domain/onboarding_budget_sync_service.dart';
import 'package:moneko/features/onboarding/domain/preauth_budget_profile.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_intent_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_post_auth_flow_actions.dart';
import 'package:moneko/features/onboarding/presentation/widgets/onboarding_feedback_step.dart';
import 'package:moneko/features/onboarding/presentation/widgets/onboarding_page_frame.dart';
import 'package:moneko/features/onboarding/presentation/widgets/starter_plan_list.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/shared/widgets/plain_adaptive_button.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

/// Opens the import wizard; true only once production confirmed the import.
final onboardingImportActionProvider =
    Provider<Future<bool> Function(BuildContext context, WidgetRef ref)>(
      (_) => (context, ref) async {
        ref.read(importWizardProvider.notifier).resetAfterImport();
        final imported = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => const ImportWizardPage(lockPersonalTarget: true),
          ),
        );
        return imported ?? false;
      },
    );

/// The Shared Spaces the account can use now. Throws when it cannot be asked.
final onboardingSharedSpacesProvider =
    Provider<Future<List<Household>> Function(ProviderContainer container)>(
      (_) => (container) async {
        final spaces = await loadCurrentSpaces(
          container,
          container.read(authProvider).uid,
        );
        return spaces
            .where((space) => !space.isPortfolio)
            .toList(growable: false);
      },
    );

/// Opens a Space, so that the app shows it after setup.
final onboardingOpenSpaceProvider =
    Provider<
      Future<void> Function(ProviderContainer container, String spaceId)
    >((_) => showSpace);

/// Saves a plan as the budget of a Shared Space. Existing Pockets are kept.
final onboardingSpaceBudgetWriterProvider =
    Provider<
      Future<StarterBudgetOutcome> Function(
        WidgetRef ref, {
        required String spaceId,
        required String currency,
        required OnboardingBudgetRecommendation plan,
      })
    >(
      (_) => (ref, {required spaceId, required currency, required plan}) {
        final startDay = ref.read(financialMonthStartDayProvider);
        return OnboardingBudgetSyncService.createStarterBudget(
          ref: ref,
          scopeParams: PocketsScopeParams(
            scope: PocketsScopeType.household,
            householdId: spaceId,
            periodMonth: financialCycleStartForDate(
              DateTime.now(),
              startDay: startDay,
            ),
            financialMonthStartDay: startDay,
          ),
          userId: ref.read(authProvider).uid,
          selectedCurrency: currency,
          totalBudget: plan.totalBudget,
          pockets: plan.pockets,
        );
      },
    );

/// After sign-in: the one first action of the chosen path, then feedback, then
/// the screen that shows its result.
class OnboardingFirstRunPage extends HookConsumerWidget {
  const OnboardingFirstRunPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(authProvider.select((user) => user.uid));
    final account = OnboardingAccountState(
      ref.watch(sharedPreferencesProvider),
      uid,
    );
    final store = ref.watch(onboardingPreauthDraftStoreProvider);
    final draft = store.load();
    final isActionDone = useState(account.isFirstActionDone);
    final isLeaving = useRef(false);

    Future<void> finishAction() async {
      await account.setFirstActionDone(true);
      if (context.mounted) isActionDone.value = true;
    }

    Future<void> enterApp() async {
      if (isLeaving.value) return;
      isLeaving.value = true;
      final container = ProviderScope.containerOf(context, listen: false);
      await account.markCompleted();
      // The budget's result is its Pockets; everything else shows on Home.
      container.read(mainShellTabIndexProvider.notifier).state =
          draft.intent == OnboardingIntent.makeBudget &&
              draft.planChoice == OnboardingPlanChoice.saved
          ? 2
          : 0;
      if (context.mounted) context.go(dashboardLocation);
      unawaited(ensurePostAuthTrial(container));
    }

    void chooseAgain() => context.go(onboardingIntentLocation);

    final Widget page;
    if (isActionDone.value || draft.intent == OnboardingIntent.makeBudget) {
      // The plan was saved right after sign-in.
      page = OnboardingFeedbackStep(
        key: const ValueKey('feedback'),
        onDone: enterApp,
      );
    } else if (draft.intent == OnboardingIntent.trackSpending) {
      page = draft.firstAction == OnboardingFirstAction.importTransactions
          ? _ImportAction(
              key: const ValueKey('import'),
              onDone: finishAction,
              onBack: chooseAgain,
            )
          : _ExpenseAction(
              key: const ValueKey('expense'),
              onDone: finishAction,
              onBack: chooseAgain,
            );
    } else if (draft.intent == OnboardingIntent.splitExpenses) {
      page = _SpaceAction(
        key: const ValueKey('space'),
        onDone: finishAction,
        onBack: chooseAgain,
      );
    } else {
      page = const OnboardingIntentPage(key: ValueKey('intent'));
    }

    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 240),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: page,
    );
  }
}

class _ExpenseAction extends HookConsumerWidget {
  const _ExpenseAction({super.key, required this.onDone, required this.onBack});

  final Future<void> Function() onDone;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final result = useState<OnboardingLoggedExpensePreview?>(null);
    final isRefused = useState(false);
    final isBusy = useState(false);
    final status = ref.watch(
      aiLogStatusProvider((
        userId: ref.watch(authProvider.select((user) => user.uid)),
        onboarding: true,
      )),
    );

    void show(OnboardingLoggedExpensePreview preview) {
      if (!context.mounted || result.value != null) return;
      result.value = preview;
      isRefused.value = false;
      ref.read(onboardingPostAuthLogExpenseSuccessProvider.notifier).state =
          null;
    }

    Future<void> log(String source) async {
      if (isBusy.value) return;
      isBusy.value = true;
      // A slow capture can finish after its sheet closed.
      ref.read(onboardingPostAuthLogExpenseSuccessProvider.notifier).state =
          show;
      try {
        final preview = await ref.read(
          onboardingPostAuthLogExpenseActionProvider,
        )(context, ref, source);
        if (preview != null) show(preview);
      } finally {
        if (context.mounted) isBusy.value = false;
      }
    }

    final logged = result.value;
    if (logged != null) {
      return _LoggedExpense(
        preview: logged,
        onDone: onDone,
        onRefused: () {
          result.value = null;
          isRefused.value = true;
        },
      );
    }

    final isWaiting = status.phase == AiLogPhase.waiting;
    final isWorking = status.phase == AiLogPhase.working;
    final canStart = !isBusy.value && !isWaiting && !isWorking;
    return OnboardingPageFrame(
      image: 'lib/assets/mascots/moneko-receipt.png',
      title: l10n.onboardingFirstExpenseTitle,
      body: l10n.onboardingFirstExpenseBody,
      onBack: onBack,
      actions: [
        PlainAdaptiveButton(
          onPressed: () => unawaited(onDone()),
          child: Text(l10n.onboardingDoLater),
        ),
      ],
      children: [
        OnboardingInlineError(
          message: isRefused.value ? l10n.onboardingFirstExpenseRefused : null,
        ),
        if (status.captureId != null)
          // One capture is already on its way, so it is continued instead of
          // starting a second one.
          OnboardingChoiceTile(
            icon: Icons.hourglass_empty_rounded,
            label: aiLogPhaseLabel(context, status.phase),
            onTap: canStart ? () => unawaited(log('')) : null,
          )
        else ...[
          OnboardingChoiceTile(
            icon: Icons.graphic_eq_rounded,
            label: l10n.onboardingFirstExpenseText,
            onTap: canStart ? () => unawaited(log('')) : null,
          ),
          OnboardingChoiceTile(
            icon: Icons.photo_camera_outlined,
            label: l10n.onboardingFirstExpensePhoto,
            onTap: canStart
                ? () => unawaited(log(kOnboardingPhotoSource))
                : null,
          ),
        ],
      ],
    );
  }
}

/// The result of the first entry. It is called saved only once the server has
/// it; until then it is on its way, and later kept to be sent.
class _LoggedExpense extends HookConsumerWidget {
  const _LoggedExpense({
    required this.preview,
    required this.onDone,
    required this.onRefused,
  });

  final OnboardingLoggedExpensePreview preview;
  final Future<void> Function() onDone;
  final VoidCallback onRefused;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final remainingCents = useState<int?>(null);
    final isTakingLong = useState(false);
    final states =
        ref
            .watch(loggedExpenseSyncProvider(preview.localIds.join(',')))
            .valueOrNull ??
        const <LoggedExpenseSync>[];
    final saved = [
      for (final (index, item) in preview.items.indexed)
        if (index < states.length && states[index] == LoggedExpenseSync.saved)
          item,
    ];
    final isWaiting =
        states.isEmpty || states.contains(LoggedExpenseSync.waiting);
    final isRefused = !isWaiting && saved.isEmpty;

    useEffect(() {
      final timer = Timer(
        const Duration(seconds: 4),
        () => isTakingLong.value = true,
      );
      return timer.cancel;
    }, const []);
    useEffect(() {
      if (!isRefused) return null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) onRefused();
      });
      return null;
    }, [isRefused]);
    useEffect(() {
      if (isWaiting || saved.length != 1) return null;
      unawaited(
        ref
            .read(firstExpensePocketRemainingProvider)(saved.single)
            .then((cents) {
              if (context.mounted) remainingCents.value = cents;
            })
            .catchError((_) {}),
      );
      return null;
    }, [isWaiting]);

    final continueButton = PrimaryAdaptiveButton(
      onPressed: () => unawaited(onDone()),
      child: Text(l10n.continueAction),
    );
    if (isWaiting || isRefused) {
      return OnboardingPageFrame(
        image: 'lib/assets/mascots/moneko-receipt.png',
        title: isTakingLong.value
            ? l10n.onboardingWaitingToSyncTitle
            : l10n.saving,
        body: isTakingLong.value ? l10n.onboardingWaitingToSyncBody : null,
        actions: [if (isTakingLong.value) continueButton],
        children: [
          if (!isTakingLong.value)
            const Center(child: CircularProgressIndicator()),
        ],
      );
    }
    return OnboardingPageFrame(
      image: 'lib/assets/mascots/moneko-celebrating.png',
      title: saved.every((item) => item.isIncome)
          ? l10n.incomeSaved
          : l10n.onboardingFirstExpenseDone,
      actions: [continueButton],
      children: [
        _LoggedResult(
          items: saved,
          currency: preview.currency,
          remainingCents: remainingCents.value,
        ),
      ],
    );
  }
}

class _LoggedResult extends StatelessWidget {
  const _LoggedResult({
    required this.items,
    required this.currency,
    required this.remainingCents,
  });

  final List<ParsedExpense> items;
  final String currency;
  final int? remainingCents;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    String line(ParsedExpense item) => l10n.onboardingExpenseLogged(
      formatPlanAmount(context, item.amount, item.currency),
      getCategoryTranslation(context, item.category),
    );

    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in items.take(5))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                line(item),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  height: 1.3,
                  color: colorScheme.foreground,
                ),
              ),
            ),
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: remainingCents == null
                ? const SizedBox(width: double.infinity)
                : Text(
                    l10n.onboardingPocketLeft(
                      formatPlanAmount(
                        context,
                        remainingCents! / 100,
                        currency,
                      ),
                    ),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 16,
                      height: 1.35,
                      color: colorScheme.mutedForeground,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _ImportAction extends HookConsumerWidget {
  const _ImportAction({super.key, required this.onDone, required this.onBack});

  final Future<void> Function() onDone;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final isImported = useState(false);
    final isBusy = useState(false);

    Future<void> start() async {
      if (isBusy.value) return;
      isBusy.value = true;
      try {
        final imported = await ref.read(onboardingImportActionProvider)(
          context,
          ref,
        );
        if (context.mounted && imported) isImported.value = true;
      } finally {
        if (context.mounted) isBusy.value = false;
      }
    }

    return OnboardingPageFrame(
      image: isImported.value
          ? 'lib/assets/mascots/moneko-celebrating.png'
          : 'lib/assets/mascots/moneko-box.png',
      title: isImported.value
          ? l10n.onboardingImportDone
          : l10n.onboardingImportTitle,
      body: isImported.value ? null : l10n.onboardingImportBody,
      onBack: isImported.value ? null : onBack,
      actions: isImported.value
          ? [
              PrimaryAdaptiveButton(
                onPressed: () => unawaited(onDone()),
                child: Text(l10n.continueAction),
              ),
            ]
          : [
              PrimaryAdaptiveButton(
                onPressed: isBusy.value ? null : () => unawaited(start()),
                child: Text(l10n.onboardingImportStart),
              ),
              PlainAdaptiveButton(
                onPressed: () => unawaited(onDone()),
                child: Text(l10n.onboardingDoLater),
              ),
            ],
    );
  }
}

class _SpaceAction extends HookConsumerWidget {
  const _SpaceAction({super.key, required this.onDone, required this.onBack});

  final Future<void> Function() onDone;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // Null until the backend answered. Offering to create a Space before that
    // could make a second one after a lost reply.
    final spaces = useState<List<Household>?>(null);
    final hasFailed = useState(false);
    final isBusy = useState(false);
    final opened = useState<Household?>(null);
    final store = ref.watch(onboardingPreauthDraftStoreProvider);
    final draft = store.load();
    final hasPlan = useState(
      draft.hasPlan &&
          draft.planChoice.isEmpty &&
          draft.selectedCurrency.isNotEmpty,
    );

    Future<void> load({bool openNewest = false}) async {
      final container = ProviderScope.containerOf(context, listen: false);
      final known = {
        for (final space in spaces.value ?? const <Household>[]) space.id,
      };
      hasFailed.value = false;
      try {
        final loaded = await ref.read(onboardingSharedSpacesProvider)(
          container,
        );
        if (!context.mounted) return;
        spaces.value = loaded;
        if (openNewest) {
          opened.value = loaded
              .where((space) => !known.contains(space.id))
              .firstOrNull;
        }
      } catch (_) {
        if (context.mounted) hasFailed.value = true;
      }
    }

    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) unawaited(load());
      });
      return null;
    }, const []);

    Future<void> run(Future<void> Function() action) async {
      if (isBusy.value) return;
      isBusy.value = true;
      try {
        await action();
      } catch (error) {
        if (context.mounted) {
          AppToast.error(context, ErrorHandler.getUserFriendlyMessage(error));
        }
      } finally {
        if (context.mounted) isBusy.value = false;
      }
    }

    Future<void> create() async {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => const CreateSpacePage(
            fromOnboarding: true,
            initialIsSharedSpace: true,
          ),
        ),
      );
      // Asked again whatever the page returned: a Space can exist even when
      // its confirmation was lost.
      if (context.mounted) await load(openNewest: true);
    }

    Future<void> open(Household space) async {
      await ref.read(onboardingOpenSpaceProvider)(
        ProviderScope.containerOf(context, listen: false),
        space.id,
      );
      if (context.mounted) opened.value = space;
    }

    Future<void> invite(Household space) => Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (pageContext) => InviteMembersPage(
          householdId: space.id,
          householdName: space.name,
          onDone: () => Navigator.of(pageContext).pop(),
        ),
      ),
    );

    const image = 'lib/assets/mascots/moneko-splitting.png';
    final ready = opened.value;
    if (ready != null && hasPlan.value) {
      return _SpaceBudget(space: ready, onDone: () => hasPlan.value = false);
    }
    if (ready != null) {
      return OnboardingPageFrame(
        image: image,
        title: l10n.onboardingSplitDone,
        body: l10n.onboardingSplitReadyBody,
        actions: [
          PrimaryAdaptiveButton(
            onPressed: () => unawaited(onDone()),
            child: Text(l10n.onboardingSplitOpen(ready.name)),
          ),
          const SizedBox(height: 10),
          PrimaryAdaptiveButton.outlined(
            onPressed: isBusy.value
                ? null
                : () => unawaited(run(() => invite(ready))),
            child: Text(l10n.onboardingSplitInvite),
          ),
        ],
      );
    }

    final loaded = spaces.value;
    return OnboardingPageFrame(
      image: image,
      title: l10n.onboardingSplitTitle,
      body: l10n.onboardingSplitBody,
      onBack: onBack,
      actions: [
        if (hasFailed.value)
          PrimaryAdaptiveButton(
            onPressed: () => unawaited(load()),
            child: Text(l10n.retry),
          )
        else
          PrimaryAdaptiveButton(
            onPressed: loaded == null || isBusy.value
                ? null
                : () => unawaited(run(create)),
            child: Text(l10n.onboardingSplitCreate),
          ),
        PlainAdaptiveButton(
          onPressed: () => unawaited(onDone()),
          child: Text(l10n.onboardingDoLater),
        ),
      ],
      children: [
        OnboardingInlineError(
          message: hasFailed.value ? l10n.accountCheckFailedBody : null,
        ),
        if (loaded != null && loaded.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              l10n.onboardingSplitPick,
              style: TextStyle(
                fontSize: 14,
                color: Theme.of(context).colorScheme.mutedForeground,
              ),
            ),
          ),
          for (final space in loaded)
            OnboardingChoiceTile(
              icon: Icons.group_outlined,
              label: space.name,
              onTap: isBusy.value
                  ? null
                  : () => unawaited(run(() => open(space))),
            ),
        ],
      ],
    );
  }
}

/// Saves the budget made before sign-up to its Space, now that this exists.
/// Only a failed save asks for anything.
class _SpaceBudget extends HookConsumerWidget {
  const _SpaceBudget({required this.space, required this.onDone});

  final Household space;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final store = ref.watch(onboardingPreauthDraftStoreProvider);
    final error = useState<String?>(null);

    Future<void> save() async {
      error.value = null;
      final draft = store.load();
      try {
        final outcome = await ref.read(onboardingSpaceBudgetWriterProvider)(
          ref,
          spaceId: space.id,
          currency: draft.selectedCurrency.toUpperCase(),
          plan: BudgetRecommender.recommend(
            context,
            derivePreauthBudgetProfile(draft),
          ),
        );
        await store.save(
          store.load().copyWith(planChoice: OnboardingPlanChoice.saved),
        );
        if (!context.mounted) return;
        if (outcome == StarterBudgetOutcome.keptExisting) {
          AppToast.info(context, l10n.onboardingBudgetKeptBody);
        } else {
          AppToast.success(context, l10n.onboardingBudgetSavedTitle);
        }
        onDone();
      } catch (cause) {
        if (context.mounted) {
          error.value = ErrorHandler.getUserFriendlyMessage(cause);
        }
      }
    }

    // It was made for this Space only, so it is not offered on Home either.
    Future<void> leave() async {
      await store.save(store.load().copyWith(wantsStarterPockets: false));
      if (context.mounted) onDone();
    }

    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) unawaited(save());
      });
      return null;
    }, const []);

    final hasFailed = error.value != null;
    return OnboardingPageFrame(
      image: 'lib/assets/mascots/moneko-planning.png',
      title: hasFailed ? l10n.onboardingPreparingTitleError : l10n.saving,
      body: hasFailed ? l10n.onboardingPreparingBodyErrorRetry : null,
      actions: [
        if (hasFailed) ...[
          PrimaryAdaptiveButton(
            onPressed: () => unawaited(save()),
            child: Text(l10n.onboardingPreparingCtaTryAgain),
          ),
          PlainAdaptiveButton(
            onPressed: () => unawaited(leave()),
            child: Text(l10n.onboardingConfirmPlanLater),
          ),
        ],
      ],
      children: [
        if (!hasFailed) const Center(child: CircularProgressIndicator()),
        OnboardingInlineError(message: error.value),
      ],
    );
  }
}
