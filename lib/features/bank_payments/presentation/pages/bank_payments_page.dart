import 'dart:async';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_questions.dart';
import 'package:moneko/features/bank_payments/presentation/providers/bank_payment_questions_provider.dart';
import 'package:moneko/features/bank_payments/presentation/widgets/bank_payment_cards.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_provider.dart';
import 'package:moneko/features/utils/sub_page_top_padding.dart';
import 'package:moneko/shared/widgets/async_data_skeleton.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:moneko/shared/widgets/status_bar_overlay_region.dart';

/// The bank payments that are worth a look, in Personal and every Space. They
/// all count already: whoever leaves without an answer misses nothing.
class BankPaymentsPage extends HookConsumerWidget {
  const BankPaymentsPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const BankPaymentsPage()));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final questions = ref.read(bankPaymentQuestionsProvider.notifier);
    final review = ref.watch(bankPaymentReviewProvider);
    final error = ref.watch(
      bankPaymentQuestionsProvider.select((state) => state.error),
    );
    useEffect(() {
      // Providers must not change while the tree is built.
      scheduleMicrotask(() => unawaited(questions.refresh()));
      return null;
    }, const []);

    return StatusBarOverlayRegion(
      child: AdaptiveScaffold(
        appBar: AdaptiveAppBar(title: context.l10n.bankPaymentsToCheck),
        body: Material(
          color: Theme.of(context).colorScheme.appBackground,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsets.only(top: getSubPageTopPadding(context)),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: review != null
                    ? RefreshIndicator(
                        onRefresh: questions.refresh,
                        child: _BankPaymentList(review: review),
                      )
                    : error != null
                    ? _LoadingFailed(
                        message: ErrorHandler.getUserFriendlyMessage(error),
                        onRetry: () => unawaited(questions.refresh()),
                      )
                    : const AsyncDataSkeleton(rowCount: 6),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BankPaymentList extends ConsumerWidget {
  const _BankPaymentList({required this.review});

  final BankPaymentReview review;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final BankPaymentReview(:items, :answers) = review;
    final BankPaymentQuestions(:pairs, :questions, :transfers) = items;
    final today = effectiveToday(
      preferredTimezone: ref.watch(appPreferredTimezoneProvider),
    );
    final userId = ref.watch(authProvider.select((user) => user.uid));
    final spaceNames = {
      for (final space
          in ref.watch(userHouseholdsProvider(userId)).valueOrNull ?? const [])
        space.id: space.name,
    };

    ValueChanged<String?> answerTo(BankPaymentItem item) =>
        (value) => unawaited(_answer(context, ref, item.key, value));

    Widget card(int index) {
      if (index < pairs.length) {
        final pair = pairs[index];
        return BankPaymentPairCard(
          key: ValueKey(pair.key),
          pair: pair,
          answer: answers[pair.key],
          spaceName: spaceNames[pair.householdId],
          today: today,
          onAnswer: answerTo(pair),
        );
      }
      final question = questions[index - pairs.length];
      return BankPaymentQuestionCard(
        key: ValueKey(question.key),
        question: question,
        answer: answers[question.key],
        spaceName: spaceNames[question.householdId],
        today: today,
        onAnswer: answerTo(question),
      );
    }

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          sliver: SliverToBoxAdapter(
            child: pairs.isEmpty && questions.isEmpty
                ? const _NothingToCheck()
                : Text(
                    context.l10n.bankPaymentsAlreadyCount,
                    style: TextStyle(
                      fontSize: 14,
                      color: colorScheme.mutedForeground,
                    ),
                  ),
          ),
        ),
        if (items.hasUnsorted) const SliverToBoxAdapter(child: _SortWithAi()),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          sliver: SliverList.separated(
            itemCount: pairs.length + questions.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (_, index) => card(index),
          ),
        ),
        if (transfers.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
            sliver: SliverToBoxAdapter(
              child: _Transfers(
                count: transfers.fold(
                  0,
                  (sum, item) => sum + item.paymentCount,
                ),
                rows: [
                  for (final transfer in transfers)
                    BankTransferRow(
                      key: ValueKey(transfer.key),
                      transfer: transfer,
                      answer: answers[transfer.key],
                      spaceName: spaceNames[transfer.householdId],
                      today: today,
                      onAnswer: answerTo(transfer),
                    ),
                ],
              ),
            ),
          ),
        SliverToBoxAdapter(
          child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 32),
        ),
      ],
    );
  }

  Future<void> _answer(
    BuildContext context,
    WidgetRef ref,
    String key,
    String? value,
  ) async {
    try {
      await ref.read(bankPaymentReviewProvider.notifier).answer(key, value);
    } catch (error) {
      if (!context.mounted) return;
      AppToast.error(context, ErrorHandler.getUserFriendlyMessage(error));
    }
  }
}

/// What counts as nothing. Folded, because nothing is asked about it.
class _Transfers extends StatelessWidget {
  const _Transfers({required this.count, required this.rows});

  final int count;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    const shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(10)),
    );
    return AdaptiveExpansionTile(
      shape: shape,
      collapsedShape: shape,
      clipBehavior: Clip.antiAlias,
      tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      backgroundColor: colorScheme.homeCardSurface,
      collapsedBackgroundColor: colorScheme.homeCardSurface,
      iconColor: colorScheme.mutedForeground,
      collapsedIconColor: colorScheme.mutedForeground,
      title: Text(
        context.l10n.bankTransfersNotCounted(count),
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: colorScheme.foreground,
        ),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            context.l10n.bankTransfersNotCountedHint,
            style: TextStyle(fontSize: 13, color: colorScheme.mutedForeground),
          ),
        ),
        for (final row in rows) ...[
          Divider(height: 1, color: colorScheme.homeCardBorder),
          row,
        ],
      ],
    );
  }
}

/// Offered to those who have not agreed to AI yet. For everybody else it has
/// been done already.
class _SortWithAi extends HookConsumerWidget {
  const _SortWithAi();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final consent = ref.watch(aiProcessingConsentProvider);
    final isBusy = useState(false);
    final isOffered = isBusy.value || !consent.isLoading && !consent.mayProcess;

    Future<void> sort() async {
      isBusy.value = true;
      if (await ensureAiProcessingConsent(context, ref) && context.mounted) {
        await ref.read(bankPaymentQuestionsProvider.notifier).sortWithAi();
      }
      if (context.mounted) isBusy.value = false;
    }

    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
      alignment: Alignment.topCenter,
      child: !isOffered
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    context.l10n.bankPaymentsSortWithAiHint,
                    style: TextStyle(
                      fontSize: 13,
                      color: colorScheme.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 10),
                  PrimaryAdaptiveButton.outlined(
                    compact: true,
                    onPressed: isBusy.value ? null : () => unawaited(sort()),
                    prefixIcon: isBusy.value
                        ? SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colorScheme.primary,
                            ),
                          )
                        : Icon(
                            Icons.auto_awesome_rounded,
                            size: 18,
                            color: colorScheme.primary,
                          ),
                    child: Text(context.l10n.bankPaymentsSortWithAi),
                  ),
                ],
              ),
            ),
    );
  }
}

class _NothingToCheck extends StatelessWidget {
  const _NothingToCheck();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40),
      child: Column(
        children: [
          Icon(
            Icons.check_circle_rounded,
            size: 48,
            color: colorScheme.success,
          ),
          const SizedBox(height: 12),
          Text(
            context.l10n.bankPaymentsAllSorted,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: colorScheme.foreground,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            context.l10n.bankPaymentsAllSortedHint,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: colorScheme.mutedForeground),
          ),
        ],
      ),
    );
  }
}

class _LoadingFailed extends StatelessWidget {
  const _LoadingFailed({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: colorScheme.foreground),
            ),
            const SizedBox(height: 16),
            PrimaryAdaptiveButton(
              compact: true,
              isExpanded: false,
              onPressed: onRetry,
              child: Text(context.l10n.retry),
            ),
          ],
        ),
      ),
    );
  }
}
