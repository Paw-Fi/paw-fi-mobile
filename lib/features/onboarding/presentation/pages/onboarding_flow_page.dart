// ignore_for_file: unused_element

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/widgets/ai_log_motion.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:intl/intl.dart';
import 'package:moneko/core/utils/intl_locale.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/import/domain/import_source_app.dart';
import 'package:moneko/features/import/presentation/pages/import_wizard_page.dart';
import 'package:moneko/shared/widgets/transaction_list_tile.dart';
import 'package:moneko/shared/widgets/plain_adaptive_button.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_intent_page.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

import 'package:moneko/shared/widgets/status_bar_overlay_region.dart';

const _kOnboardingCompletedPrefix = 'onboarding_completed:'; // per-user
const _kNotificationsPromptedPrefix = 'notifications_prompted:'; // per-user
String _importSourceLabel(ImportSourceApp source, BuildContext context) {
  switch (source) {
    case ImportSourceApp.ynab:
      return 'YNAB';
    case ImportSourceApp.monarch:
      return 'Monarch';
    case ImportSourceApp.copilot:
      return 'Copilot';
    case ImportSourceApp.pocketGuard:
      return 'PocketGuard';
    case ImportSourceApp.splitwise:
      return 'Splitwise';
    case ImportSourceApp.everyDollar:
      return 'EveryDollar';
    case ImportSourceApp.cashew:
      return 'Cashew';
    case ImportSourceApp.mint:
      return 'Mint';
    case ImportSourceApp.goodbudget:
      return 'Goodbudget';
    case ImportSourceApp.spendee:
      return 'Spendee';
    case ImportSourceApp.other:
      return context.l10n.other;
  }
}

class OnboardingFlowPage extends HookConsumerWidget {
  const OnboardingFlowPage({
    super.key,
    this.fromSettings = false,
    this.debugForcePostFlow = false,
  });

  final bool fromSettings;
  final bool debugForcePostFlow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    if (auth.isEmpty && !debugForcePostFlow) {
      return const OnboardingIntentPage();
    }

    final pageController = usePageController();
    final currentPage = useState(0);
    final colorScheme = Theme.of(context).colorScheme;
    final notificationFlowStarted = useState(false);
    final notificationFlowCompleted = useState(false);
    final selectedImportSource = useState<ImportSourceApp?>(null);
    final aiLogSuccess = useState<AiLogSuccess?>(null);
    final isPrimaryBusy = useState(false);
    const totalSteps = 3;

    void goToPage(int targetPage) {
      if (!context.mounted) return;
      void go() {
        unawaited(pageController.animateToPage(
          targetPage,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        ));
      }

      if (pageController.hasClients) {
        go();
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted) return;
          if (!pageController.hasClients) return;
          go();
        });
      }
    }

    Future<void> showFinishPage() async {
      if (!context.mounted) return;
      await _completeOnboarding(context, ref);
    }

    void next() {
      if (!context.mounted) return;
      if (currentPage.value < totalSteps - 1) {
        final targetPage = currentPage.value + 1;
        goToPage(targetPage);
      } else {
        unawaited(showFinishPage());
      }
    }

    void skip() {
      next();
    }

    Future<void> handleNotificationsFlow() async {
      if (!context.mounted) return;
      if (notificationFlowStarted.value || notificationFlowCompleted.value) {
        if (notificationFlowCompleted.value) {
          next();
        }
        return;
      }

      notificationFlowStarted.value = true;
      final uid = ref.read(authProvider).uid;
      final prefs = ref.read(sharedPreferencesProvider);
      final deviceRegistration = ref.read(deviceRegistrationServiceProvider);
      try {
        final promptedKey = '$_kNotificationsPromptedPrefix$uid';
        final prompted = prefs.getBool(promptedKey) ?? false;
        if (!prompted) {
          await prefs.setBool(promptedKey, true);
        }

        if (!context.mounted) return;

        try {
          await deviceRegistration.initialize();
        } catch (_) {}

        if (!context.mounted) return;

        notificationFlowCompleted.value = true;
        next();
      } finally {
        if (context.mounted) {
          notificationFlowStarted.value = false;
        }
      }
    }

    final aiStatus = ref.watch(aiLogStatusProvider((
      userId: ref.watch(authProvider.select((user) => user.uid)),
      onboarding: true,
    )));
    final aiWorking =
        currentPage.value == 2 && aiStatus.phase == AiLogPhase.working;
    Future<void> primary() async {
      if (isPrimaryBusy.value) return;
      isPrimaryBusy.value = true;
      try {
        if (currentPage.value == 0) {
          await handleNotificationsFlow();
          return;
        }

        if (currentPage.value == 1) {
          final source = selectedImportSource.value;
          if (source == null) {
            next();
            return;
          }

          final imported = await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (_) => ImportWizardPage(
                lockPersonalTarget: true,
                sourceApp: source,
              ),
            ),
          );

          if (!context.mounted) return;
          if (imported == true) {
            next();
            return;
          }
          return;
        }

        if (currentPage.value == 2) {
          if (aiLogSuccess.value != null) {
            next();
            return;
          }

          void showResult(AiLogSuccess success) {
            if (context.mounted && currentPage.value == 2)
              aiLogSuccess.value = success;
          }

          if (aiStatus.phase == AiLogPhase.waiting) return;
          if (aiStatus.captureId != null) {
            await resumePendingAiInputs(context, ref,
                captureId: aiStatus.captureId, onSuccess: showResult);
            return;
          }
          await handleAiFreeFormText(
            context,
            ref,
            isOnboarding: true,
            onSuccess: showResult,
          );
          return;
        }

        // Default: advance to next step
        next();
      } finally {
        if (context.mounted) {
          isPrimaryBusy.value = false;
        }
      }
    }

    return StatusBarOverlayRegion(
        child: AdaptiveScaffold(
      appBar: null,
      body: SafeArea(
        child: Material(
          color: colorScheme.appBackground,
          child: Column(
            children: [
              if (kDebugMode)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: currentPage.value > 0
                            ? () => goToPage(currentPage.value - 1)
                            : null,
                        icon: const Icon(Icons.arrow_back_rounded),
                        tooltip: 'Debug back',
                      ),
                      IconButton(
                        onPressed: currentPage.value < totalSteps - 1
                            ? () => goToPage(currentPage.value + 1)
                            : () => unawaited(showFinishPage()),
                        icon: const Icon(Icons.skip_next_rounded),
                        tooltip: 'Debug next',
                      ),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
              Expanded(
                child: PageView(
                  controller: pageController,
                  physics: const NeverScrollableScrollPhysics(),
                  onPageChanged: (i) => currentPage.value = i,
                  children: [
                    // IMPORTANT: Only build the current step.
                    // PageView keeps offstage pages alive; building all steps
                    // can trigger heavy providers/services during tests and
                    // early onboarding frames.
                    currentPage.value == 0
                        ? const _NotificationsStep()
                        : const SizedBox.shrink(),
                    currentPage.value == 1
                        ? _DataImportSourceStep(
                            selected: selectedImportSource.value,
                            onSelected: (value) {
                              selectedImportSource.value = value;
                            },
                          )
                        : const SizedBox.shrink(),
                    currentPage.value == 2
                        ? _AiLogStep(
                            onSuccess: (success) =>
                                aiLogSuccess.value = success,
                            lastSuccess: aiLogSuccess.value,
                          )
                        : const SizedBox.shrink(),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      height: MediaQuery.textScalerOf(context).scale(16) > 20
                          ? null
                          : 52,
                      child: PrimaryAdaptiveButton(
                        onPressed: isPrimaryBusy.value ||
                                aiWorking ||
                                (currentPage.value == 2 &&
                                    aiLogSuccess.value == null &&
                                    aiStatus.phase == AiLogPhase.waiting)
                            ? null
                            : () {
                                // Fire-and-forget call to async handler to avoid type mismatch
                                // and ensure reliable button taps
                                unawaited(primary());
                              },
                        child: AnimatedSwitcher(
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 220),
                          child: aiWorking
                              ? AiLogProgressRing(
                                  color: colorScheme.primaryForeground)
                              : Text(
                                  currentPage.value == 0
                                      ? context.l10n.turnOnNotifications
                                      : currentPage.value == 1
                                          ? (selectedImportSource.value == null
                                              ? context.l10n.continueAction
                                              : context.l10n.importAndContinue)
                                          : (aiLogSuccess.value != null
                                              ? context.l10n.continueAction
                                              : aiStatus.captureId != null
                                                  ? aiLogPhaseLabel(
                                                      context, aiStatus.phase)
                                                  : context.l10n.tryNow),
                                  key: ValueKey((
                                    currentPage.value,
                                    aiLogSuccess.value != null,
                                    aiStatus.phase
                                  )),
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    PlainAdaptiveButton(
                      onPressed:
                          (currentPage.value == 2 && aiLogSuccess.value != null)
                              ? null
                              : skip,
                      child: Text(
                        context.l10n.skipNow,
                        style: TextStyle(color: colorScheme.mutedForeground),
                      ),
                    )
                  ],
                ),
              )
            ],
          ),
        ),
      ),
    ));
  }

  Future<void> _markOnboardingCompleted(WidgetRef ref) async {
    final prefs = ref.read(sharedPreferencesProvider);
    final uid = ref.read(authProvider).uid;
    await prefs.setBool('$_kOnboardingCompletedPrefix$uid', true);
  }

  Future<void> _completeOnboarding(BuildContext context, WidgetRef ref) async {
    await _markOnboardingCompleted(ref);
    if (!context.mounted) return;
    if (fromSettings) {
      Navigator.of(context).pop();
    } else {
      context.go('/dashboard');
    }
  }
}

class _NotificationsStep extends HookConsumerWidget {
  const _NotificationsStep();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.l10n.getNotifiedBeforeSpendingLimit,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: colorScheme.foreground,
            ),
          ),
          const SizedBox(height: 16),
          Center(
            child: SvgPicture.asset(
              'lib/assets/images/onboarding/onboarding3.svg',
              width: 160,
              height: 160,
              fit: BoxFit.contain,
            ),
          ),
          const SizedBox(height: 24),
          // Sample notification card (visual only)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: colorScheme.card,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                  color: colorScheme.border.withValues(alpha: 0.06), width: 1),
              boxShadow: [
                BoxShadow(
                  color: colorScheme.shadow.withValues(alpha: 0.08),
                  blurRadius: 20,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: colorScheme.primary.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.notifications_active_rounded,
                      size: 16, color: colorScheme.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(context.l10n.newMessage,
                          style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: colorScheme.foreground)),
                      const SizedBox(height: 2),
                      Text(context.l10n.closeToSpendingLimit,
                          style: TextStyle(color: colorScheme.mutedForeground)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DataImportSourceStep extends StatelessWidget {
  const _DataImportSourceStep({
    required this.selected,
    required this.onSelected,
  });

  final ImportSourceApp? selected;
  final ValueChanged<ImportSourceApp> onSelected;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.l10n.areYouCurrentlyUsingOtherApp,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: colorScheme.foreground,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            context.l10n.pickYourSourceSubtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              color: colorScheme.mutedForeground,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 16),
          for (final source in importSourceSpecs) ...[
            _ImportSourceCard(
              spec: source,
              selected: selected == source.app,
              onTap: () => onSelected(source.app),
            ),
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }
}

class _ImportSourceCard extends StatelessWidget {
  const _ImportSourceCard({
    required this.spec,
    required this.selected,
    required this.onTap,
  });

  final ImportSourceSpec spec;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.surface.withValues(alpha: 0.0),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected
                ? colorScheme.primary.withValues(alpha: 0.08)
                : colorScheme.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? colorScheme.primary
                  : colorScheme.border.withValues(alpha: 0.2),
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? colorScheme.primary
                      : colorScheme.cardSurface.withValues(alpha: 0.9),
                ),
                child: Icon(
                  selected ? Icons.check_rounded : Icons.import_export_rounded,
                  size: 16,
                  color: selected
                      ? colorScheme.onPrimary
                      : colorScheme.mutedForeground,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _importSourceLabel(spec.app, context),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: colorScheme.foreground,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Expands [ParsedExpense] items so that each breakdown line becomes its own
/// display entry. Items without a breakdown are kept as-is.
List<ParsedExpense> _expandBreakdownItems(List<ParsedExpense> items) {
  final result = <ParsedExpense>[];
  final amountRe = RegExp(r'[\d]+[.,]?\d*');

  for (final item in items) {
    final breakdown = item.breakdown;
    if (breakdown == null || breakdown.length < 2) {
      result.add(item);
      continue;
    }

    for (final line in breakdown) {
      // Try to extract amount from the breakdown string (e.g. "burger €5.00")
      final match = amountRe.allMatches(line).lastOrNull;
      final amount = match != null
          ? double.tryParse(match.group(0)!.replaceAll(',', '.'))
          : null;

      // Description is everything before the amount match, stripped of
      // currency symbols and whitespace.
      final desc = match != null
          ? line
              .substring(0, match.start)
              .replaceAll(RegExp(r'[€\$£¥₹]'), '')
              .trim()
          : line.trim();

      result.add(item.copyWith(
        description: desc.isNotEmpty ? desc : item.description,
        amount: amount ?? item.amount / breakdown.length,
        breakdown: null,
      ));
    }
  }
  return result;
}

class _AiLogStep extends HookConsumerWidget {
  const _AiLogStep({required this.onSuccess, required this.lastSuccess});

  final ValueChanged<AiLogSuccess> onSuccess;
  final AiLogSuccess? lastSuccess;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final success = lastSuccess;
    final items = success != null
        ? _expandBreakdownItems(success.items)
        : const <ParsedExpense>[];
    final hasSuccess = success != null;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeInOut,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.08),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: hasSuccess
                  ? const SizedBox.shrink()
                  : Column(
                      key: const ValueKey('ai-log-intro'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 100,
                            height: 100,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color:
                                    colorScheme.border.withValues(alpha: 0.4),
                              ),
                            ),
                            child: ClipOval(
                              child: Image.asset(
                                'lib/assets/mascots/moneko-avatar.webp',
                                fit: BoxFit.cover,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          context.l10n.tryAiLoggingTitle,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            color: colorScheme.foreground,
                          ),
                        ),
                        Text(
                          context.l10n.tryAiLoggingSubtitle,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16,
                            color: colorScheme.mutedForeground,
                          ),
                        ),
                        const SizedBox(height: 35),
                        Text(
                          context.l10n.aiPromptExamplesTitle,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.foreground,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(24),
                          decoration: BoxDecoration(
                            color: colorScheme.homeCardSurface,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: colorScheme.homeCardBorder,
                              width: 1,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: colorScheme.homeCardShadow,
                                blurRadius: 32,
                                offset: const Offset(0, 8),
                                spreadRadius: -4,
                              ),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  _AiPromptChip(
                                    text: context.l10n.aiPromptExample1,
                                  ),
                                  _AiPromptChip(
                                    text: context.l10n.aiPromptExample2,
                                  ),
                                  _AiPromptChip(
                                    text: context.l10n.aiPromptExample3,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(
                          height: 20,
                        ),
                        Text(
                          context.l10n.aiPromptExamplesDescription,
                          style: TextStyle(
                            fontSize: 13,
                            color: colorScheme.mutedForeground,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
          if (success != null) ...[
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
              decoration: BoxDecoration(
                color: colorScheme.successSurface,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: colorScheme.successBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: colorScheme.success.withValues(alpha: 0.16),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.celebration_rounded,
                          color: colorScheme.success,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          context.l10n.aiFirstLogCongratsTitle,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.foreground,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    context.l10n.aiFirstLogCongratsBody(
                      items.length,
                      success.targetLabel,
                    ),
                    style: TextStyle(
                      fontSize: 14,
                      color: colorScheme.mutedForeground,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.l10n.aiLogSummaryTitle,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: colorScheme.foreground,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: colorScheme.homeCardSurface,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: colorScheme.homeCardBorder,
                  width: 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: colorScheme.homeCardShadow,
                    blurRadius: 32,
                    offset: const Offset(0, 8),
                    spreadRadius: -4,
                  ),
                ],
              ),
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                children: [
                  for (int i = 0; i < items.take(5).length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        indent: 56,
                        color: colorScheme.border.withValues(alpha: 0.08),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16.0),
                      child: TransactionListTile(
                        category: items[i].category,
                        title:
                            getCategoryTranslation(context, items[i].category),
                        description: items[i].description,
                        subtitle: DateFormat.yMMMd(
                          intlSafeLocaleName(Localizations.localeOf(context)),
                        ).format(items[i].date),
                        amount: items[i].amount,
                        currency: items[i].currency,
                        isIncome: items[i].isIncome,
                        merchantStructuredName: items[i].merchantStructuredName,
                        merchantName: items[i].merchant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (items.length > 5)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  context.l10n.aiLogSummaryMore(items.length - 5),
                  style: TextStyle(
                    fontSize: 12,
                    color: colorScheme.mutedForeground,
                  ),
                ),
              ),
            const SizedBox(height: 18),
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12.0, vertical: 4.0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.auto_awesome_rounded,
                      color: colorScheme.info, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      context.l10n.aiCapabilitiesHint,
                      style: TextStyle(
                        fontSize: 13,
                        color: colorScheme.mutedForeground,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

class _AiPromptChip extends StatelessWidget {
  const _AiPromptChip({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: Text(
        '"$text"',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: colorScheme.foreground,
        ),
      ),
    );
  }
}
