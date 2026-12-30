import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/widget_text_styles.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/utils/date_formatter.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/constants/pocket_icon_constants.dart';
import 'package:moneko/features/pockets/presentation/constants/pocket_style_constants.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_ai_budget_suggestions.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';
import 'package:moneko/features/subscription/presentation/widgets/plus_locked_sheet.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/blocking_processing_dialog.dart';
import 'package:moneko/shared/widgets/modal_sheet_handle.dart';
import 'package:moneko/shared/widgets/preparation_loading_view.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

class PocketsAiBudgetSuggestionsPage extends HookConsumerWidget {
  const PocketsAiBudgetSuggestionsPage({
    super.key,
    required this.scopeParams,
    required this.currency,
  });

  final PocketsScopeParams scopeParams;
  final String currency;

  static Future<void> open(
    BuildContext context, {
    required PocketsScopeParams scopeParams,
    required String currency,
  }) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => PocketsAiBudgetSuggestionsPage(
            scopeParams: scopeParams,
            currency: currency,
          ),
        ),
      );

  static Future<void> openIfEntitled(
    BuildContext context,
    WidgetRef ref, {
    required PocketsScopeParams scopeParams,
    required String currency,
  }) async {
    final hasAccess = await PlusLockedSheet.ensureAccess(
      context,
      ref,
      feature: PlusFeature.aiMonthlyBudgetSuggestions,
    );
    if (!hasAccess || !context.mounted) return;
    if (!await ensureAiProcessingConsent(context, ref) || !context.mounted) {
      return;
    }
    await open(
      context,
      scopeParams: scopeParams,
      currency: currency,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    // The plan is for one currency: apply it to that currency's Pockets only.
    final scopeParams = currency.trim().isEmpty
        ? this.scopeParams
        : nativePocketsScopeParams(this.scopeParams, currency: currency);
    final isApplying = useState(false);
    // Source-to-copied Pocket IDs from a copy this page already made, so a
    // retry after a failed save applies the plan to those Pockets.
    final copiedPocketIdsRef = useRef<Map<String, String>?>(null);
    // A copy of last month's Pockets held for review: the plan cannot be
    // applied from here until it is reviewed.
    final heldCopyRef = useRef<PocketsChangeNeedsReview?>(null);
    // Each copied source Pocket's lineage, to find its copy in this month
    // when the copy's own ID mapping was lost.
    final copyLineageRef = useRef<Map<String, String?>?>(null);
    final locale = Localizations.localeOf(context).toLanguageTag();

    final request = useMemoized(
      () => PocketsAiBudgetSuggestionsRequest(
        scopeParams: scopeParams,
        currency: currency,
        locale: locale,
      ),
      [scopeParams, currency, locale],
    );

    final result = ref.watch(pocketsAiBudgetSuggestionsProvider(request));
    // The entry point checks Plus first; the server stays the authority when
    // the subscription lapsed or could not be read on this device.
    ref.listen(pocketsAiBudgetSuggestionsProvider(request), (_, next) {
      final error = next.error;
      if (next is AsyncError &&
          error is PocketsAiBudgetSuggestionsException &&
          error.isPlusDenied) {
        PlusLockedSheet.show(
          context,
          highlightedFeature: PlusFeature.aiMonthlyBudgetSuggestions,
        );
      }
    });
    final pocketsState = ref.watch(pocketsProvider(scopeParams));
    final pocketsNotifier = ref.read(pocketsProvider(scopeParams).notifier);

    final pocketMap = {
      for (final p in pocketsState.editing) p.id: p,
      for (final p in pocketsState.saved) p.id: p,
    };

    final effectiveCurrency =
        currency.trim().isNotEmpty ? currency.trim() : 'USD';
    final currencySymbol = resolveCurrencySymbol(effectiveCurrency);

    final periodMonth = scopeParams.periodMonth ?? DateTime.now();
    final normalizedFinancialStartDay =
        normalizeFinancialMonthStartDay(scopeParams.financialMonthStartDay);
    final isCurrentYear = periodMonth.year == DateTime.now().year;
    final monthLabel = normalizedFinancialStartDay == 1
        ? (isCurrentYear
            ? formatLocalizedMonth(context, periodMonth, abbreviated: false)
            : '${formatLocalizedMonth(context, periodMonth, abbreviated: false)} ${periodMonth.year}')
        : formatLocalizedMonth(context, periodMonth, abbreviated: false);

    return Scaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        backgroundColor: colorScheme.surface,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          tooltip: context.l10n.back,
          icon: Icon(Icons.arrow_back_ios_new_rounded,
              color: colorScheme.foreground, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          context.l10n.planForMonth(monthLabel),
          style: textTheme.titleMedium?.copyWith(
            color: colorScheme.foreground,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
          ),
        ),
        centerTitle: true,
      ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 450),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) {
          final offset = Tween<Offset>(
            begin: const Offset(0, 0.025),
            end: Offset.zero,
          ).animate(animation);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(position: offset, child: child),
          );
        },
        child: result.when(
          loading: () => const KeyedSubtree(
            key: ValueKey('pockets_ai_budget_suggestions_loading'),
            child: _SuggestionsLoadingView(),
          ),
          error: (error, _) => KeyedSubtree(
            key: const ValueKey('pockets_ai_budget_suggestions_error'),
            child: _SuggestionsErrorView(
              colorScheme: colorScheme,
              message: _suggestionsErrorMessage(context.l10n, error),
              onRetry: _canRetrySuggestions(error)
                  ? () => ref
                      .invalidate(pocketsAiBudgetSuggestionsProvider(request))
                  : null,
            ),
          ),
          data: (data) {
            final totalPocketTargetsCents = data.suggestions.fold<int>(
              0,
              (sum, item) => sum + item.amountCents,
            );
            final totalSuggestedCents =
                data.suggestedTotalBudgetCents == totalPocketTargetsCents
                    ? data.suggestedTotalBudgetCents!
                    : totalPocketTargetsCents;
            final totalIncomingCarryCents = data.suggestions.fold<int>(
              0,
              (sum, item) {
                final pocket = pocketMap[item.envelopeId];
                final incomingCarryCents = item.incomingCarryCents ??
                    pocket?.rolloverFromPreviousCents ??
                    pocket?.openingRolloverCents ??
                    0;
                return sum + incomingCarryCents;
              },
            );

            final coachingCards = data.insights.isNotEmpty
                ? data.insights
                    .map(
                      (insight) => _CoachingCardItem(
                        title: insight.title.trim(),
                        body: insight.summary.trim(),
                        action: insight.action?.trim(),
                        tagColor: colorScheme.primary,
                      ),
                    )
                    .toList(growable: false)
                : [
                    if (data.celebration != null &&
                        data.celebration!.trim().isNotEmpty)
                      _CoachingCardItem(
                        tag: context.l10n.win,
                        title: context.l10n.whatYouDidWell,
                        body: data.celebration!.trim(),
                        tagColor: colorScheme.primary,
                      ),
                    if (data.topSpendInsight != null &&
                        data.topSpendInsight!.trim().isNotEmpty)
                      _CoachingCardItem(
                        tag: context.l10n.strategy,
                        title: context.l10n.smartSpendingStrategy,
                        body: data.topSpendInsight!.trim(),
                        tagColor: colorScheme.primary,
                      ),
                    if (data.pocketsHealthTip != null &&
                        data.pocketsHealthTip!.trim().isNotEmpty)
                      _CoachingCardItem(
                        tag: context.l10n.mindset,
                        title: context.l10n.budgetingPeaceOfMind,
                        body: data.pocketsHealthTip!.trim(),
                        tagColor: colorScheme.primary,
                      ),
                  ];

            return KeyedSubtree(
              key: const ValueKey('pockets_ai_budget_suggestions_data'),
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 6, 18, 40),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Hero Editorial Statement (Apple-style Typography)
                          _EditorialHeroHeader(
                            colorScheme: colorScheme,
                            currencySymbol: currencySymbol,
                            totalSuggestedCents: totalSuggestedCents,
                            totalIncomingCarryCents: totalIncomingCarryCents,
                            monthLabel: monthLabel,
                            headline: data.headline,
                            summary: data.summary,
                            cashFlow: data.cashFlow,
                          ),
                          const SizedBox(height: 20),

                          // Coaching Stories Carousel
                          if (coachingCards.isNotEmpty) ...[
                            _CoachingFlashCardsCarousel(
                              cards: coachingCards,
                              colorScheme: colorScheme,
                              textTheme: textTheme,
                            ),
                            const SizedBox(height: 24),
                          ],

                          // Section Header
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${context.l10n.suggestedPocketTargets.toUpperCase()} (${data.suggestions.length})',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.2,
                                    color: colorScheme.mutedForeground,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  context
                                      .l10n.pocketsAiPagePocketsSectionSubtitle,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: colorScheme.mutedForeground,
                                    letterSpacing: -0.1,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),

                          // Pocket Suggestion Items
                          ListView.separated(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: data.suggestions.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 12),
                            itemBuilder: (context, index) {
                              final item = data.suggestions[index];
                              final pocket = pocketMap[item.envelopeId];
                              return _PocketSuggestionComboItem(
                                item: item,
                                pocket: pocket,
                                totalBudget: pocketsState.totalBudget,
                                usesPreviousMonthPockets:
                                    data.usesPreviousMonthPockets,
                                currency: effectiveCurrency,
                                currencySymbol: currencySymbol,
                                colorScheme: colorScheme,
                                textTheme: textTheme,
                              );
                            },
                          ),

                          const SizedBox(height: 28),
                          Text(
                            context.l10n.pocketsAiPageDisclaimer,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.mutedForeground
                                  .withValues(alpha: 0.7),
                              height: 1.45,
                            ),
                          ),
                          const SizedBox(height: 20),

                          // Bottom Apply Button
                          PrimaryAdaptiveButton(
                            onPressed: isApplying.value ||
                                    (pocketsState.isLoading &&
                                        !pocketsState.hasDisplayData)
                                ? null
                                : () async {
                                    final rootNavigator = Navigator.of(context,
                                        rootNavigator: true);
                                    final toastContext = rootNavigator.context;
                                    isApplying.value = true;
                                    var dialogOpen = false;
                                    showBlockingProcessingDialog(
                                      context: toastContext,
                                      message: context.l10n.saving,
                                    );
                                    dialogOpen = true;

                                    void closeDialog() {
                                      if (!dialogOpen) return;
                                      if (rootNavigator.canPop()) {
                                        rootNavigator.pop();
                                      }
                                      dialogOpen = false;
                                    }

                                    try {
                                      final heldCopy = heldCopyRef.value;
                                      if (heldCopy != null) {
                                        if (await pocketsNotifier
                                            .isPocketsChangeHeldForReview(
                                          heldCopy,
                                        )) {
                                          throw heldCopy;
                                        }
                                        // Reviewed: carry on.
                                        heldCopyRef.value = null;
                                      }
                                      if (isFirstPocketPlan(
                                        data,
                                        pocketMap.keys.toSet(),
                                      )) {
                                        // New Pockets only go into a month
                                        // that still has none.
                                        if (pocketsState.editing.isNotEmpty) {
                                          throw const PocketsAiBudgetSuggestionsException(
                                            'Your pockets changed while your plan was being prepared. Please try again.',
                                            code: 'POCKETS_CHANGED',
                                          );
                                        }
                                        // Applying a plan is online-only:
                                        // it never queues part of itself.
                                        await applyFirstPocketPlan(
                                          pocketsNotifier,
                                          data,
                                          allowQueue: false,
                                        );
                                      } else {
                                        final sourceSuggestedMap = <String, int>{
                                          for (final s in data.suggestions)
                                            s.envelopeId: s.amountCents,
                                        };
                                        var suggestedMap = sourceSuggestedMap;

                                        final copiedEarlier =
                                            copiedPocketIdsRef.value;
                                        final lineage = copyLineageRef.value;
                                        final editingIds = {
                                          for (final pocket
                                              in pocketsState.editing)
                                            pocket.id,
                                        };
                                        // Suggestions for last month's
                                        // Pockets carry their IDs: never
                                        // apply by them in this month.
                                        final usesSourceIds =
                                            (data.usesPreviousMonthPockets ||
                                                    lineage != null) &&
                                                data.suggestions.any(
                                                  (suggestion) => !editingIds
                                                      .contains(suggestion
                                                          .envelopeId),
                                                );
                                        if (pocketsState.editing.isNotEmpty &&
                                            (copiedEarlier != null ||
                                                usesSourceIds)) {
                                          var editing = pocketsState.editing;
                                          bool hasTemporaryIds(
                                            List<PocketEnvelope> pockets,
                                          ) =>
                                              pockets.any(
                                                (pocket) => pocket.id
                                                    .startsWith('optimistic-'),
                                              );
                                          if (lineage != null &&
                                              hasTemporaryIds(editing)) {
                                            // Copies not yet shown by their
                                            // saved IDs: read the month.
                                            final reloaded =
                                                await pocketsNotifier
                                                    .reloadFromServer();
                                            editing = ref
                                                .read(pocketsProvider(
                                                    scopeParams))
                                                .editing;
                                            if (!reloaded ||
                                                hasTemporaryIds(editing)) {
                                              throw PocketsCopiedApplyAgain(
                                                copiedPocketIds:
                                                    copiedEarlier ?? const {},
                                                sourceRolloverGroupIds:
                                                    lineage,
                                              );
                                            }
                                          }
                                          // Rebinding refuses a source
                                          // Pocket without a known copy.
                                          suggestedMap =
                                              rebindCopiedPocketSuggestionAmounts(
                                            sourceAmountsCents:
                                                sourceSuggestedMap,
                                            copiedPocketIds: {
                                              if (lineage != null)
                                                ...copiedPocketIdsByLineage(
                                                  sourceRolloverGroupIds:
                                                      lineage,
                                                  pockets: editing,
                                                ),
                                              ...?copiedEarlier,
                                            },
                                          );
                                          // Every amount must land on a
                                          // Pocket in this month.
                                          final shownIds = {
                                            for (final pocket in editing)
                                              pocket.id,
                                          };
                                          if (suggestedMap.keys.any(
                                            (id) => !shownIds.contains(id),
                                          )) {
                                            throw const PocketsAiBudgetSuggestionsException(
                                              'Your pockets changed while your plan was being prepared. Please try again.',
                                              code: 'POCKETS_CHANGED',
                                            );
                                          }
                                        } else if (pocketsState
                                                .editing.isEmpty &&
                                            (pocketsState
                                                    .hasPreviousMonthPockets ||
                                                data.usesPreviousMonthPockets) &&
                                            scopeParams.periodMonth != null) {
                                          final prevMonth =
                                              previousFinancialCycleStart(
                                            scopeParams.periodMonth!,
                                            startDay: scopeParams
                                                .normalizedFinancialMonthStartDay,
                                          );
                                          final copiedPocketIds =
                                              await pocketsNotifier
                                                  .copyPocketsFromMonth(
                                            prevMonth,
                                            allowQueue: false,
                                          );
                                          copiedPocketIdsRef.value =
                                              copiedPocketIds;
                                          suggestedMap =
                                              rebindCopiedPocketSuggestionAmounts(
                                            sourceAmountsCents:
                                                sourceSuggestedMap,
                                            copiedPocketIds: copiedPocketIds,
                                          );
                                        }

                                        pocketsNotifier
                                            .applySuggestedPocketAmounts(
                                          suggestedMap,
                                          suggestedTotalBudgetCents:
                                              data.suggestedTotalBudgetCents,
                                        );
                                        await pocketsNotifier.saveChanges(
                                          allowQueue: false,
                                        );
                                      }

                                      if (scopeParams != this.scopeParams) {
                                        // The view it was opened from.
                                        ref
                                            .read(pocketsRefreshSignalProvider
                                                .notifier)
                                            .state++;
                                      }
                                      closeDialog();
                                      if (context.mounted) {
                                        AppToast.success(
                                          context,
                                          context.l10n
                                              .aiBudgetPlanAppliedSuccessfully,
                                        );
                                        Navigator.of(context).pop();
                                      }
                                    } catch (error) {
                                      closeDialog();
                                      if (context.mounted &&
                                          error is PocketsOfflineUnavailable) {
                                        // Nothing was queued; the plan stays
                                        // here to try again.
                                        AppToast.error(
                                          context,
                                          context.l10n
                                              .pocketsAiPlanOfflineFailed,
                                        );
                                      } else if (context.mounted &&
                                          error is PocketsCopiedApplyAgain) {
                                        // The copy was applied; the plan was
                                        // not. It stays here, bound to the
                                        // copies.
                                        copiedPocketIdsRef.value =
                                            error.copiedPocketIds;
                                        copyLineageRef.value =
                                            error.sourceRolloverGroupIds;
                                        AppToast.info(
                                          context,
                                          context
                                              .l10n.pocketsAiCopiedApplyAgain,
                                        );
                                      } else if (context.mounted &&
                                          error is PocketsChangeStillSyncing) {
                                        // Still being sent: not failed, not
                                        // known to be saved. The plan stays.
                                        if (error.isCopy) {
                                          copyLineageRef.value =
                                              error.sourceRolloverGroupIds;
                                        }
                                        AppToast.info(
                                          context,
                                          context.l10n.pocketsAiStillSaving,
                                        );
                                      } else if (error
                                          is PocketsChangeSuperseded) {
                                        // A newer change to the month owns
                                        // the screen; nothing to say.
                                      } else if (context.mounted &&
                                          error is PocketsChangeNeedsReview &&
                                          error.isCopy) {
                                        // Only the copy is held; the plan was
                                        // not applied. It stays here.
                                        heldCopyRef.value = error;
                                        copyLineageRef.value =
                                            error.sourceRolloverGroupIds;
                                        final l10n = context.l10n;
                                        AppToast.info(
                                          context,
                                          l10n.pocketsAiCopyNeedsReview(
                                            l10n.pocketPlanNeedsReview,
                                          ),
                                        );
                                      } else if (context.mounted &&
                                          error is PocketsChangeNeedsReview) {
                                        // Reached the server, which could not
                                        // confirm it: held for review.
                                        // The plan is on the Pockets page,
                                        // under its review banner.
                                        final l10n = context.l10n;
                                        AppToast.info(
                                          context,
                                          l10n.pocketsAiPlanNeedsReview(
                                            l10n.pocketPlanNeedsReview,
                                          ),
                                        );
                                        Navigator.of(context).pop();
                                      } else if (error
                                          is PocketMonthWriteDeferred) {
                                        // Kept for the account that made it;
                                        // its outbox decides. Not offline.
                                      } else if (context.mounted &&
                                          error
                                              is PocketsEarlierChangeWaiting) {
                                        // Not offline: an earlier change has
                                        // to sync, or be reviewed, first.
                                        final l10n = context.l10n;
                                        AppToast.info(
                                          context,
                                          error.needsReview
                                              ? l10n
                                                  .pocketsEarlierChangeNeedsReview(
                                                  l10n.pocketPlanNeedsReview,
                                                )
                                              : l10n
                                                  .pocketsEarlierChangeSyncing,
                                        );
                                      } else if (context.mounted &&
                                          // A rejected change is reported
                                          // app-wide; do not repeat it.
                                          !isReportedPocketsFailure(error)) {
                                        AppToast.error(
                                          context,
                                          error is PocketMonthRevisionConflict ||
                                                  (error is PocketsAiBudgetSuggestionsException &&
                                                      error.code ==
                                                          'POCKETS_CHANGED')
                                              ? context.l10n
                                                  .pocketsChangedWhilePreparingPlan
                                              // Never raw exception text.
                                              : context.l10n
                                                  .pocketsAiPlanApplyFailed,
                                        );
                                      }
                                    } finally {
                                      closeDialog();
                                      if (context.mounted) {
                                        isApplying.value = false;
                                      }
                                    }
                                  },
                            prefixIcon: isApplying.value
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator.adaptive(
                                        strokeWidth: 2),
                                  )
                                : const SizedBox(),
                            child: Text(context.l10n.apply),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _EditorialHeroHeader extends StatelessWidget {
  const _EditorialHeroHeader({
    required this.colorScheme,
    required this.currencySymbol,
    required this.totalSuggestedCents,
    required this.totalIncomingCarryCents,
    required this.monthLabel,
    required this.headline,
    required this.summary,
    required this.cashFlow,
  });

  final ColorScheme colorScheme;
  final String currencySymbol;
  final int totalSuggestedCents;
  final int totalIncomingCarryCents;
  final String monthLabel;
  final String? headline;
  final String summary;
  final PocketsAiKnownCashFlow? cashFlow;

  @override
  Widget build(BuildContext context) {
    final totalAvailableCents = totalSuggestedCents + totalIncomingCarryCents;
    final hasDebt = totalIncomingCarryCents < 0;
    final hasComposition = totalIncomingCarryCents != 0;

    final totalDisplay =
        '$currencySymbol${formatLocalizedNumber(context, totalAvailableCents.abs() / 100.0)}';
    final suggestedDisplay =
        '$currencySymbol${formatLocalizedNumber(context, totalSuggestedCents.abs() / 100.0)}';
    final carryDisplay =
        '$currencySymbol${formatLocalizedNumber(context, totalIncomingCarryCents.abs() / 100.0)}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          (headline?.trim().isNotEmpty ?? false)
              ? monthLabel.toUpperCase()
              : '$monthLabel • ${context.l10n.aiBlueprint}'.toUpperCase(),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.3,
            color: colorScheme.mutedForeground,
          ),
        ),
        if (headline?.trim().isNotEmpty ?? false) ...[
          const SizedBox(height: 6),
          Text(
            headline!.trim(),
            style: TextStyle(
              fontSize: 24,
              height: 1.15,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
              color: colorScheme.foreground,
            ),
          ),
        ],
        const SizedBox(height: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              totalDisplay,
              style: WidgetTextStyles.roundedNumber(
                Theme.of(context),
                baseStyle: TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1.0,
                  height: 1.05,
                  color: colorScheme.foreground,
                ),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              context.l10n.totalAvailableThisMonth,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                letterSpacing: -0.1,
                color: colorScheme.mutedForeground,
              ),
            ),
          ],
        ),
        if (hasComposition) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: colorScheme.cardSurface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: colorScheme.surfaceBorder),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        suggestedDisplay,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                          color: colorScheme.foreground,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        context.l10n.planForThisMonth,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: colorScheme.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Icon(
                    hasDebt
                        ? Icons.trending_down_rounded
                        : Icons.trending_up_rounded,
                    size: 18,
                    color: colorScheme.mutedForeground.withValues(alpha: 0.7),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        carryDisplay,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                          color:
                              hasDebt ? colorScheme.error : colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        hasDebt
                            ? context.l10n.toCoverFromLastMonth
                            : context.l10n.carriedFromLastMonth,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: colorScheme.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        if (summary.trim().isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            summary.trim(),
            style: TextStyle(
              fontSize: 14,
              height: 1.5,
              letterSpacing: -0.1,
              color: colorScheme.foreground.withValues(alpha: 0.8),
            ),
          ),
        ],
        if (cashFlow?.dataStatus == 'complete' &&
            cashFlow!.knownIncomeCents > 0) ...[
          const SizedBox(height: 18),
          _KnownCashFlowSummary(
            currencySymbol: currencySymbol,
            cashFlow: cashFlow!,
          ),
        ],
      ],
    );
  }
}

class _KnownCashFlowSummary extends StatelessWidget {
  const _KnownCashFlowSummary({
    required this.currencySymbol,
    required this.cashFlow,
  });

  final String currencySymbol;
  final PocketsAiKnownCashFlow cashFlow;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final remaining = cashFlow.fundingMarginAfterCarryCents;

    String format(int cents) =>
        '$currencySymbol${formatLocalizedNumber(context, cents.abs() / 100.0)}';

    final outflowRatio = cashFlow.knownIncomeCents > 0
        ? (cashFlow.knownOutflowCents / cashFlow.knownIncomeCents)
            .clamp(0.0, 1.0)
        : 0.0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colorScheme.cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colorScheme.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                context.l10n.cashFlow.toUpperCase(),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                  color: colorScheme.mutedForeground,
                ),
              ),
              if (cashFlow.knownCommitmentsCovered == true)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: colorScheme.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle_outline_rounded,
                          size: 12, color: colorScheme.primary),
                      const SizedBox(width: 4),
                      Text(
                        context.l10n.covered.toUpperCase(),
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                          color: colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              _CashFlowAmount(
                label: context.l10n.income,
                amount: format(cashFlow.knownIncomeCents),
                color: colorScheme.foreground,
              ),
              _CashFlowAmount(
                label: context.l10n.expenses,
                amount: format(cashFlow.knownOutflowCents),
                color: colorScheme.foreground,
              ),
              _CashFlowAmount(
                label: context.l10n.remaining,
                amount: format(remaining),
                color: remaining < 0 ? colorScheme.error : colorScheme.primary,
                isNegative: remaining < 0,
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: outflowRatio,
              minHeight: 4,
              backgroundColor: colorScheme.surfaceBorder,
              color: remaining < 0 ? colorScheme.error : colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

class _CashFlowAmount extends StatelessWidget {
  const _CashFlowAmount({
    required this.label,
    required this.amount,
    required this.color,
    this.isNegative,
  });

  final String label;
  final String amount;
  final Color color;
  final bool? isNegative;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SignedAmountDisplay(
            amount: amount,
            color: color,
            isNegative: isNegative,
            fontSize: 16,
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: colorScheme.mutedForeground,
            ),
          ),
        ],
      ),
    );
  }
}

class _CoachingCardItem {
  const _CoachingCardItem({
    this.tag,
    required this.title,
    required this.body,
    this.action,
    required this.tagColor,
  });

  final String? tag;
  final String title;
  final String body;
  final String? action;
  final Color tagColor;
}

class _CoachingFlashCardsCarousel extends HookWidget {
  const _CoachingFlashCardsCarousel({
    required this.cards,
    required this.colorScheme,
    required this.textTheme,
  });

  final List<_CoachingCardItem> cards;
  final ColorScheme colorScheme;
  final TextTheme textTheme;

  @override
  Widget build(BuildContext context) {
    if (cards.isEmpty) return const SizedBox.shrink();

    final pageController = usePageController(viewportFraction: 0.94);
    final currentPage = useState(0);
    final pageHeights = useState<Map<int, double>>({});

    useEffect(() {
      void onPageChange() {
        if (!pageController.hasClients) return;
        final page = pageController.page?.round() ?? 0;
        if (currentPage.value != page) {
          currentPage.value = page;
        }
      }

      pageController.addListener(onPageChange);
      return () => pageController.removeListener(onPageChange);
    }, [pageController]);

    final activeHeight = pageHeights.value[currentPage.value] ?? 140.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: SizedBox(
            height: activeHeight,
            child: PageView.builder(
              controller: pageController,
              itemCount: cards.length,
              onPageChanged: (index) => currentPage.value = index,
              itemBuilder: (context, index) {
                final card = cards[index];
                return OverflowBox(
                  alignment: Alignment.topCenter,
                  minHeight: 0,
                  maxHeight: double.infinity,
                  child: _MeasureSize(
                    onChange: (size) {
                      if (pageHeights.value[index] != size.height) {
                        pageHeights.value = {
                          ...pageHeights.value,
                          index: size.height,
                        };
                      }
                    },
                    child: Card(
                      color: colorScheme.cardSurface,
                      elevation: 3,
                      shadowColor: colorScheme.shadow.withValues(alpha: 0.12),
                      surfaceTintColor:
                          colorScheme.surface.withValues(alpha: 0.0),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: BorderSide(
                          color: colorScheme.pocketCardBorder,
                          width: 1,
                        ),
                      ),
                      margin: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 3),
                      clipBehavior: Clip.antiAlias,
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                if (card.tag?.isNotEmpty ?? false)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          card.tagColor.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(7),
                                    ),
                                    child: Text(
                                      card.tag!.toUpperCase(),
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 0.8,
                                        color: card.tagColor,
                                      ),
                                    ),
                                  )
                                else
                                  const Spacer(),
                                Text(
                                  '${index + 1} / ${cards.length}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: colorScheme.mutedForeground
                                        .withValues(alpha: 0.8),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Text(
                              card.title,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                                color: colorScheme.foreground,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              card.body,
                              style: TextStyle(
                                fontSize: 13.5,
                                height: 1.48,
                                color: colorScheme.mutedForeground,
                              ),
                            ),
                            if (card.action?.isNotEmpty ?? false) ...[
                              const SizedBox(height: 12),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: colorScheme.surface
                                      .withValues(alpha: 0.5),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                      color: colorScheme.pocketCardBorder
                                          .withValues(alpha: 0.5)),
                                ),
                                child: Text(
                                  card.action!,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.4,
                                    fontWeight: FontWeight.w600,
                                    color: colorScheme.foreground,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (cards.length > 1) ...[
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(cards.length, (index) {
              final isSelected = currentPage.value == index;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeInOut,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: isSelected ? 18 : 6,
                height: 4,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  color: isSelected
                      ? colorScheme.primary
                      : colorScheme.mutedForeground.withValues(alpha: 0.2),
                ),
              );
            }),
          ),
        ],
      ],
    );
  }
}

/// A clean Apple-style combo component: Sleek unified card with instant rationale and details trigger
class _PocketSuggestionComboItem extends StatelessWidget {
  const _PocketSuggestionComboItem({
    required this.item,
    required this.pocket,
    required this.totalBudget,
    required this.usesPreviousMonthPockets,
    required this.currency,
    required this.currencySymbol,
    required this.colorScheme,
    required this.textTheme,
  });

  final PocketsAiBudgetSuggestion item;
  final PocketEnvelope? pocket;
  final double totalBudget;
  final bool usesPreviousMonthPockets;
  final String currency;
  final String currencySymbol;
  final ColorScheme colorScheme;
  final TextTheme textTheme;

  @override
  Widget build(BuildContext context) {
    final rawColor = pocket?.color ?? item.color;
    Color baseColor = getPocketColor(rawColor, colorScheme.primary);
    baseColor = AppTheme.tunedPocketBaseColor(
      baseColor,
      colorScheme,
      hasCustomColor: rawColor != null,
    );
    final iconColor = getPocketIconColor(rawColor, colorScheme);

    final iconData = getPocketIconData(pocket?.icon ?? item.icon);
    final pocketName =
        pocket?.name ?? item.pocketName ?? context.l10n.pocketSegmentLabel;

    final spent = pocket?.spent ??
        (item.previousSpentCents != null
            ? item.previousSpentCents! / 100.0
            : 0.0);
    final previousLimit = item.previousBudgetCents != null
        ? item.previousBudgetCents! / 100.0
        : (pocket?.getLimit(totalBudget) ?? 0.0);
    final displayLimit =
        previousLimit > 0 ? previousLimit : item.amountCents / 100.0;

    final spentNormalized = double.parse(formatAmount(spent));
    final spentLocalized = formatLocalizedNumber(context, spentNormalized);
    final spentDisplay = '$currencySymbol$spentLocalized';

    final limitNormalized = double.parse(formatAmount(displayLimit));
    final limitLocalized = formatLocalizedNumber(context, limitNormalized);
    final limitDisplay = '$currencySymbol$limitLocalized';

    // The review response may be built from last month's pocket. Prefer that
    // authoritative carry value over a current-month local row, which can be
    // newly created and therefore still report zero.
    final incomingCarryCents = item.incomingCarryCents ??
        pocket?.rolloverFromPreviousCents ??
        pocket?.openingRolloverCents ??
        0;
    final rolloverEnabled =
        item.rolloverEnabled || (pocket?.rolloverEnabled ?? false);
    final suggestedAvailableCents = item.amountCents + incomingCarryCents;

    String moneyFromCents(int cents) {
      final amount = formatLocalizedNumber(context, cents.abs() / 100.0);
      return '$currencySymbol$amount';
    }

    final availableAfterPlanDisplay = moneyFromCents(
      suggestedAvailableCents,
    );

    void showPlanDetails() {
      showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        backgroundColor: colorScheme.sheetBackground,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        builder: (_) => _PocketPlanDetailsSheet(
          pocketName: pocketName,
          suggestedAddDisplay: moneyFromCents(item.amountCents),
          incomingCarryDisplay: moneyFromCents(incomingCarryCents),
          incomingCarryIsNegative: incomingCarryCents < 0,
          incomingCarryHasDirection: incomingCarryCents != 0,
          availableAfterPlanDisplay: availableAfterPlanDisplay,
          availableAfterPlanIsNegative: suggestedAvailableCents < 0,
          rolloverEnabled: rolloverEnabled,
          historicalSpentDisplay: spentDisplay,
          historicalPlannedDisplay: limitDisplay,
          historicalPeriodLabel: usesPreviousMonthPockets
              ? context.l10n.lastMonth
              : context.l10n.thisMonthSoFar,
          reason: item.reason.trim(),
          tip: item.tip?.trim(),
          colorScheme: colorScheme,
          baseColor: iconColor,
        ),
      );
    }

    return Semantics(
      container: true,
      label:
          '$pocketName. ${context.l10n.availableAfterPlan} $availableAfterPlanDisplay. ${context.l10n.viewMore}',
      child: GestureDetector(
        onTap: showPlanDetails,
        child: Container(
          decoration: BoxDecoration(
            color: colorScheme.pocketTileFill(baseColor),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: colorScheme.pocketTileBorder,
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: colorScheme.shadow.withValues(alpha: 0.05),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colorScheme.pocketTileIconSurface,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: colorScheme.pocketIconShadow,
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Icon(iconData, size: 20, color: iconColor),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(14, 11, 14, 8),
                    decoration: BoxDecoration(
                      color: colorScheme.pocketTileContentSurface,
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: [
                        BoxShadow(
                          color: colorScheme.pocketGlassShadow,
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                pocketName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: colorScheme.pocketTitle,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            _SignedAmountDisplay(
                              amount: availableAfterPlanDisplay,
                              color: colorScheme.pocketTitle,
                              isNegative:
                                  suggestedAvailableCents < 0 ? true : null,
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (item.reason.trim().isNotEmpty)
                              Expanded(
                                child: Text(
                                  item.reason.trim(),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.35,
                                    color: colorScheme.pocketSubtitle,
                                  ),
                                ),
                              )
                            else
                              const Spacer(),
                            const SizedBox(width: 4),
                            GestureDetector(
                              key: ValueKey(
                                  'pocket-suggestion-details-${item.envelopeId}'),
                              onTap: showPlanDetails,
                              behavior: HitTestBehavior.opaque,
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 2),
                                child: Text(
                                  context.l10n.viewMore,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: colorScheme.primary,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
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

class _PocketPlanDetailsSheet extends StatelessWidget {
  const _PocketPlanDetailsSheet({
    required this.pocketName,
    required this.suggestedAddDisplay,
    required this.incomingCarryDisplay,
    required this.incomingCarryIsNegative,
    required this.incomingCarryHasDirection,
    required this.availableAfterPlanDisplay,
    required this.availableAfterPlanIsNegative,
    required this.rolloverEnabled,
    required this.historicalSpentDisplay,
    required this.historicalPlannedDisplay,
    required this.historicalPeriodLabel,
    required this.reason,
    required this.tip,
    required this.colorScheme,
    required this.baseColor,
  });

  final String pocketName;
  final String suggestedAddDisplay;
  final String incomingCarryDisplay;
  final bool incomingCarryIsNegative;
  final bool incomingCarryHasDirection;
  final String availableAfterPlanDisplay;
  final bool availableAfterPlanIsNegative;
  final bool rolloverEnabled;
  final String historicalSpentDisplay;
  final String historicalPlannedDisplay;
  final String historicalPeriodLabel;
  final String reason;
  final String? tip;
  final ColorScheme colorScheme;
  final Color baseColor;

  @override
  Widget build(BuildContext context) {
    final hasTip = tip != null && tip!.isNotEmpty;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      minChildSize: 0.8,
      maxChildSize: 0.8,
      builder: (context, controller) => ListView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          const ModalSheetHandle(),
          const SizedBox(height: 12),
          Text(
            context.l10n.howThisPlanWasMade,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              color: colorScheme.foreground,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: baseColor,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                pocketName,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.mutedForeground,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _PlanDetailSection(
            title: context.l10n.thisMonthSoFar,
            colorScheme: colorScheme,
            children: [
              _PlanDetailRow(
                label: context.l10n.addThisMonth,
                value: suggestedAddDisplay,
                colorScheme: colorScheme,
              ),
              if (rolloverEnabled)
                _PlanDetailRow(
                  label: context.l10n.carriedIn,
                  value: incomingCarryDisplay,
                  isNegative: incomingCarryIsNegative,
                  showDirectionIcon: incomingCarryHasDirection,
                  colorScheme: colorScheme,
                ),
              _PlanDetailRow(
                label: context.l10n.availableAfterPlan,
                value: availableAfterPlanDisplay,
                isNegative: availableAfterPlanIsNegative,
                showDirectionIcon: availableAfterPlanIsNegative,
                emphasized: true,
                colorScheme: colorScheme,
              ),
            ],
          ),
          const SizedBox(height: 16),
          _PlanDetailSection(
            title: historicalPeriodLabel,
            colorScheme: colorScheme,
            children: [
              _PlanDetailRow(
                label: context.l10n.lastMonthSpent,
                value: historicalSpentDisplay,
                colorScheme: colorScheme,
              ),
              _PlanDetailRow(
                label: context.l10n.planned,
                value: historicalPlannedDisplay,
                colorScheme: colorScheme,
              ),
            ],
          ),
          const SizedBox(height: 22),
          Text(
            context.l10n.whyThisTargetFits,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
              color: colorScheme.foreground,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colorScheme.sheetElementBackground,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colorScheme.surfaceBorder),
            ),
            child: Text(
              reason,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: colorScheme.foreground.withValues(alpha: 0.85),
              ),
            ),
          ),
          if (hasTip) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: baseColor.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: baseColor.withValues(alpha: 0.18)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.tips_and_updates_outlined,
                    color: baseColor,
                    size: 19,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      tip!,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.45,
                        color: colorScheme.foreground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PlanDetailSection extends StatelessWidget {
  const _PlanDetailSection({
    required this.title,
    required this.children,
    required this.colorScheme,
  });

  final String title;
  final List<Widget> children;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colorScheme.sheetElementBackground,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: colorScheme.surfaceBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
                color: colorScheme.mutedForeground,
              ),
            ),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      );
}

class _PlanDetailRow extends StatelessWidget {
  const _PlanDetailRow({
    required this.label,
    required this.value,
    required this.colorScheme,
    this.emphasized = false,
    this.isNegative = false,
    this.showDirectionIcon = false,
  });

  final String label;
  final String value;
  final ColorScheme colorScheme;
  final bool emphasized;
  final bool isNegative;
  final bool showDirectionIcon;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: colorScheme.mutedForeground,
                ),
              ),
            ),
            const SizedBox(width: 12),
            _SignedAmountDisplay(
              amount: value,
              color: emphasized ? colorScheme.primary : colorScheme.foreground,
              isNegative: showDirectionIcon ? isNegative : null,
              fontSize: emphasized ? 16 : 14.5,
              fontWeight: emphasized ? FontWeight.w800 : FontWeight.w600,
            ),
          ],
        ),
      );
}

class _SignedAmountDisplay extends StatelessWidget {
  const _SignedAmountDisplay({
    required this.amount,
    required this.color,
    required this.isNegative,
    required this.fontSize,
    this.fontWeight = FontWeight.w700,
  });

  final String amount;
  final Color color;
  final bool? isNegative;
  final double fontSize;
  final FontWeight fontWeight;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      amount,
      style: TextStyle(
        fontSize: fontSize,
        fontWeight: fontWeight,
        letterSpacing: -0.3,
        color: color,
      ),
    );
    if (isNegative == null) return text;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          isNegative! ? Icons.trending_down_rounded : Icons.trending_up_rounded,
          size: fontSize + 2,
          color: color,
        ),
        const SizedBox(width: 2),
        text,
      ],
    );
  }
}

class _SuggestionsLoadingView extends StatelessWidget {
  const _SuggestionsLoadingView();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return PreparationLoadingView(
      title: l10n.personalizingYourPlan,
      body: l10n.pocketsAiPageLoadingBody,
      steps: [
        l10n.reviewingPastSpending,
        l10n.analyzingRecurringCommitments,
        l10n.balancingPocketTargets,
        l10n.finalizingYourPlan,
      ],
      iconSize: 132,
      stepDurations: const [
        Duration(milliseconds: 3500),
        Duration(milliseconds: 4500),
        Duration(milliseconds: 6000),
      ],
    );
  }
}

/// The server explains why it refused to build a plan; a generic error would
/// suggest that retrying helps.
String _suggestionsErrorMessage(AppLocalizations l10n, Object error) {
  final code = error is PocketsAiBudgetSuggestionsException ? error.code : null;
  return switch (code) {
    'SUBSCRIPTION_REQUIRED' => l10n.plusLockedTitle,
    'POCKETS_REQUIRED' => l10n.pocketsAiNeedsSpendingHistory,
    'AI_SUGGESTION_POCKET_LIMIT' => l10n.pocketsAiTooManyPockets,
    aiProcessingOffCode => l10n.aiProcessingOff,
    _ => l10n.pocketsAiSuggestionsUnavailable,
  };
}

/// Asking again cannot change these refusals: the user has to act first.
bool _canRetrySuggestions(Object error) =>
    error is! PocketsAiBudgetSuggestionsException ||
    !const {
      'POCKETS_REQUIRED',
      'AI_SUGGESTION_POCKET_LIMIT',
      aiProcessingOffCode,
    }.contains(error.code);

/// English fallback until the strings in translations.json are exported to
/// the localization catalogs.
extension _PocketsAiReviewL10n on AppLocalizations {
  String get pocketsAiNeedsSpendingHistory =>
      'There is not enough spending or recurring activity yet to suggest '
      'your first pockets.';

  String get pocketsAiTooManyPockets =>
      'AI plans cannot cover this many pockets. Combine or remove some '
      'pockets, then try again.';
}

class _SuggestionsErrorView extends StatelessWidget {
  const _SuggestionsErrorView({
    required this.colorScheme,
    required this.message,
    required this.onRetry,
  });

  final ColorScheme colorScheme;
  final String message;

  /// Null shows no Retry.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 36),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colorScheme.mutedForeground.withValues(alpha: 0.1),
              ),
              child: Icon(
                Icons.auto_awesome_rounded,
                size: 26,
                color: colorScheme.mutedForeground,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                height: 1.45,
                color: colorScheme.mutedForeground,
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 24),
              PrimaryAdaptiveButton(
                onPressed: onRetry,
                child: Text(context.l10n.retry),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MeasureSize extends SingleChildRenderObjectWidget {
  const _MeasureSize({
    required this.onChange,
    required super.child,
  });

  final ValueChanged<Size> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasureSize(onChange);

  @override
  void updateRenderObject(
      BuildContext context, covariant _RenderMeasureSize renderObject) {
    renderObject.onChange = onChange;
  }
}

class _RenderMeasureSize extends RenderProxyBox {
  _RenderMeasureSize(this.onChange);

  ValueChanged<Size> onChange;
  Size? _oldSize;

  @override
  void performLayout() {
    super.performLayout();
    final newSize = size;
    if (_oldSize != newSize) {
      _oldSize = newSize;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        onChange(newSize);
      });
    }
  }
}
