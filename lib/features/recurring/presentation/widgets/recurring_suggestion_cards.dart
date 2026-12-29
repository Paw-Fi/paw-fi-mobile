import 'dart:async';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/utils/calendar_days.dart';
import 'package:moneko/core/utils/date_formatter.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/recurring/domain/models/recurring_suggestion.dart';
import 'package:moneko/features/recurring/domain/recurring_classification.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_suggestions_provider.dart';
import 'package:moneko/features/recurring/presentation/widgets/recurring_transaction_card.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:moneko/shared/widgets/transaction_category_avatar.dart';

/// Payments that look like a bill, subscription or income: one compact card
/// each, one at a time. Takes no space while there is nothing to suggest,
/// which is also how an unanswered or failed read looks.
class RecurringSuggestionCards extends HookConsumerWidget {
  const RecurringSuggestionCards({
    super.key,
    required this.scope,
    required this.classification,
    required this.currencies,
    this.topMargin = 0,
  });

  final RecurringSuggestionScope scope;
  final RecurringClassification classification;

  /// The currencies the page shows.
  final List<String> currencies;
  final double topMargin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = useRef(0);
    final provider = recurringSuggestionsProvider(scope);
    final suggestions = [
      for (final suggestion
          in ref.watch(provider).valueOrNull ?? const <RecurringSuggestion>[])
        if (currencies.contains(suggestion.currency) &&
            switch (classification) {
              RecurringClassification.all => true,
              RecurringClassification.bills => !suggestion.isIncome,
              RecurringClassification.income => suggestion.isIncome,
              RecurringClassification.reminders => false,
            })
          suggestion,
    ];
    final today = effectiveToday(
      preferredTimezone: ref.watch(appPreferredTimezoneProvider),
    );
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);

    Future<void> accept(RecurringSuggestion suggestion) async {
      try {
        await ref.read(provider.notifier).accept(suggestion);
      } catch (_) {
        if (context.mounted) _showNotSaved(context);
      }
    }

    Future<void> dismiss(RecurringSuggestion suggestion) async {
      final notifier = ref.read(provider.notifier);
      try {
        await notifier.dismiss(suggestion);
        if (!context.mounted) return;
        AppToast.action(
          context,
          context.l10n.recurringSuggestionDismissed,
          actionLabel: context.l10n.recurringSuggestionUndo,
          onPressed: () => unawaited(notifier.undoDismissal(suggestion)),
        );
      } catch (_) {
        if (context.mounted) _showNotSaved(context);
      }
    }

    return AnimatedSize(
      duration: duration,
      curve: Curves.easeInOut,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: duration,
        // The next card's buttons are where the answered ones were: the second
        // tap of a double tap must not answer it too.
        transitionBuilder: (child, animation) => AnimatedBuilder(
          animation: animation,
          builder: (context, child) =>
              IgnorePointer(ignoring: !animation.isCompleted, child: child),
          child: FadeTransition(opacity: animation, child: child),
        ),
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topCenter,
          children: [...previous, ?current],
        ),
        child: suggestions.isEmpty
            ? const SizedBox(width: double.infinity)
            : _SuggestionPager(
                // The answered card fades into the one that takes its place.
                key: ValueKey(
                  suggestions.map((suggestion) => suggestion.id).join(),
                ),
                initialPage: page.value.clamp(0, suggestions.length - 1),
                onPageChanged: (index) => page.value = index,
                topMargin: topMargin,
                cards: [
                  for (final suggestion in suggestions)
                    RecurringSuggestionCard(
                      suggestion: suggestion,
                      isPersonal: scope.householdId == null,
                      today: today,
                      onAccept: () => unawaited(accept(suggestion)),
                      onDismiss: () => unawaited(dismiss(suggestion)),
                    ),
                ],
              ),
      ),
    );
  }

  void _showNotSaved(BuildContext context) =>
      AppToast.error(context, context.l10n.failedToUpdateRecurringExpense);
}

/// A single card does not scroll, so a swipe on it still changes the tab.
class _SuggestionPager extends HookWidget {
  const _SuggestionPager({
    super.key,
    required this.cards,
    required this.initialPage,
    required this.onPageChanged,
    required this.topMargin,
  });

  final List<Widget> cards;
  final int initialPage;
  final ValueChanged<int> onPageChanged;
  final double topMargin;

  @override
  Widget build(BuildContext context) {
    final controller = usePageController(initialPage: initialPage);
    final current = useState(initialPage);
    useEffect(() {
      void follow() {
        current.value = controller.page?.round() ?? initialPage;
        onPageChanged(current.value);
      }

      controller.addListener(follow);
      return () => controller.removeListener(follow);
    }, [controller]);

    final margin = EdgeInsets.fromLTRB(16, topMargin, 16, 12);
    if (cards.length == 1) return Padding(padding: margin, child: cards.single);
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            controller: controller,
            scrollDirection: Axis.horizontal,
            physics: const PageScrollPhysics(),
            // A PageView has a fixed height; these grow with the text.
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final card in cards)
                    SizedBox(
                      width: constraints.maxWidth,
                      child: Padding(padding: margin, child: card),
                    ),
                ],
              ),
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var index = 0; index < cards.length; index++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: index == current.value ? 12 : 5,
                height: 5,
                margin: const EdgeInsets.fromLTRB(2, 0, 2, 12),
                decoration: BoxDecoration(
                  color: colorScheme.mutedForeground.withValues(
                    alpha: index == current.value ? 0.8 : 0.3,
                  ),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class RecurringSuggestionCard extends StatelessWidget {
  const RecurringSuggestionCard({
    super.key,
    required this.suggestion,
    required this.isPersonal,
    required this.today,
    required this.onAccept,
    required this.onDismiss,
  });

  final RecurringSuggestion suggestion;

  /// Custom category icons are the user's own.
  final bool isPersonal;
  final DateTime today;
  final VoidCallback onAccept;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final mutedStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: colorScheme.mutedForeground,
    );
    final payments = suggestion.transactionIds.length;

    Widget action(
      String label, {
      required VoidCallback onPressed,
      required Color color,
      Color? background,
    }) => AdaptiveButton.child(
      onPressed: onPressed,
      useNative: false,
      style: AdaptiveButtonStyle.plain,
      borderRadius: BorderRadius.circular(100),
      // The pill is smaller than what can be tapped.
      minSize: const Size(0, 32),
      padding: EdgeInsets.zero,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: ShapeDecoration(
          color: background,
          shape: const StadiumBorder(),
        ),
        child: Text(
          label,
          semanticsLabel: '$label, ${suggestion.merchant}',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ),
    );

    return MonekoTextScale(
      mode: MonekoTextScaling.constrained,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        decoration: BoxDecoration(
          color: colorScheme.homeCardSurface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colorScheme.homeCardBorder, width: 1),
          boxShadow: [
            BoxShadow(
              color: colorScheme.homeCardShadow,
              blurRadius: 20,
              offset: const Offset(0, 6),
              spreadRadius: -4,
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                TransactionCategoryAvatar(
                  category: suggestion.category ?? '',
                  categoryIconKey: suggestion.categoryIconKey,
                  merchantId: suggestion.merchantId,
                  merchantDomain: suggestion.merchantDomain,
                  merchantLogoUrl: suggestion.merchantLogoUrl,
                  merchantStructuredName: suggestion.merchantStructuredName,
                  merchantName: suggestion.merchant,
                  useCustomCategoryStyleOverrides: isPersonal,
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // An amount range that does not fit next to the name
                      // goes below it.
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        children: [
                          Text(
                            suggestion.merchant,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.foreground,
                            ),
                          ),
                          Text(
                            _amount(context),
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: suggestion.isIncome
                                  ? colorScheme.success
                                  : colorScheme.foreground,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          localizedFrequency(
                            context,
                            suggestion.frequency,
                            suggestion.interval,
                          ),
                          suggestion.isIncome
                              ? l10n.receivedTimes(payments)
                              : l10n.paidTimes(payments),
                          ?_due(context),
                        ].join(' · '),
                        style: mutedStyle,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                layoutBuilder: (current, previous) => Stack(
                  alignment: AlignmentDirectional.centerEnd,
                  children: [...previous, ?current],
                ),
                child: suggestion.isPending
                    ? Semantics(
                        liveRegion: true,
                        child: Text(l10n.pending, style: mutedStyle),
                      )
                    : Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 4,
                        children: [
                          action(
                            l10n.recurringSuggestionDismiss,
                            onPressed: onDismiss,
                            color: colorScheme.mutedForeground,
                          ),
                          action(
                            l10n.makeRecurring,
                            onPressed: onAccept,
                            color: colorScheme.primary,
                            background: colorScheme.primary.withValues(
                              alpha: 0.12,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _amount(BuildContext context) {
    String number(int cents) => formatLocalizedNumber(context, cents / 100);
    final range = switch ((
      suggestion.minAmountCents,
      suggestion.maxAmountCents,
    )) {
      (final int min, final int max) when min != max =>
        '${number(min)}–${number(max)}',
      _ => number(suggestion.amountCents),
    };
    return '${suggestion.isIncome ? '+' : '-'}'
        '${resolveCurrencySymbol(suggestion.currency)}$range';
  }

  /// A date too far away to count the days to, and none once it has passed:
  /// the list may have been read days ago.
  String? _due(BuildContext context) {
    final date = suggestion.nextDate;
    if (date == null) return null;
    final l10n = context.l10n;
    return switch (calendarDaysBetween(today, date)) {
      < 0 => null,
      0 => l10n.dueTodayStatus,
      1 => l10n.dueTomorrowStatus,
      final days && <= 31 => l10n.dueInDaysStatus(days),
      _ => formatLocalizedDate(
        context,
        date,
        includeYear: date.year != today.year,
      ),
    };
  }
}
