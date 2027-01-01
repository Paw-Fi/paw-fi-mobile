import 'dart:math' as math;
import 'dart:ui' as ui show BlurStyle, lerpDouble;

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/widget_text_styles.dart';
import 'package:moneko/core/utils/date_formatter.dart';
import 'package:moneko/features/home/presentation/constants/budget_companion_messages.dart';
import 'package:moneko/features/home/presentation/state/budget_companion_provider.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection.dart';

import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/shared/widgets/atmospheric_header_lines.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:moneko/features/home/presentation/utils/budget_companion_style.dart';

Duration _motion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 240);

ShimmerEffect _shimmer(BuildContext context) {
  final colors = Theme.of(context).colorScheme;
  return ShimmerEffect(
    baseColor: colors.skeletonBase,
    highlightColor: colors.skeletonHighlight,
  );
}

/// Page header shared by Personal, Private and Shared dashboards.
class DashboardBudgetHeader extends StatelessWidget {
  const DashboardBudgetHeader({
    super.key,
    required this.summary,
    required this.currency,
    required this.mode,
    required this.selectedDate,
    required this.onBudgetTap,
    required this.onRetry,
    required this.income,
    this.today,
    this.onIncomeTap,
    this.onSpentTap,
    this.onBudgetSummaryTap,
  });

  final AsyncValue<BudgetCompanionSummary> summary;
  final String currency;
  final HomePeriodMode mode;
  final DateTime? selectedDate;

  /// The user's today. A month of another year is named with its year.
  final DateTime? today;
  final VoidCallback onBudgetTap;
  final VoidCallback onRetry;

  /// Income recorded in the same period, in [currency].
  final AsyncValue<double> income;
  final VoidCallback? onIncomeTap;
  final VoidCallback? onSpentTap;
  final VoidCallback? onBudgetSummaryTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final value = summary.valueOrNull;

    final accent = (value?.reaction ?? BudgetCompanionReaction.planning).accent(
      colors,
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        AnimatedSwitcher(
          duration: _motion(context),
          child: value != null
              ? _SummaryValues(
                  key: const ValueKey('dashboard-budget-header-content'),
                  summary: value,
                  currency: currency,
                  mode: mode,
                  selectedDate: selectedDate,
                  today: today,
                  accent: accent,
                  onBudgetTap: onBudgetTap,
                  income: income,
                  onIncomeTap: onIncomeTap,
                  onSpentTap: onSpentTap,
                  onBudgetSummaryTap: onBudgetSummaryTap,
                )
              : summary.hasError
              ? _HeaderError(
                  key: const ValueKey('dashboard-budget-header-error'),
                  onRetry: onRetry,
                )
              : DashboardBudgetHeaderSkeleton(
                  mode: mode,
                  selectedDate: selectedDate,
                  today: today,
                  currency: currency,
                  key: const ValueKey('dashboard-budget-header-loading'),
                ),
        ),
      ],
    );
    // The header belongs to the page background, without a card surface,
    // border, shadow or rounded container around the mascot and gauge.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onBudgetTap,
      child: Padding(
        key: const ValueKey('dashboard-budget-header'),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: MediaQuery.disableAnimationsOf(context)
            ? content
            : AnimatedSize(
                duration: _motion(context),
                alignment: Alignment.topCenter,
                child: content,
              ),
      ),
    );
  }
}

String _resolveMascotAsset({
  required bool hasBudget,
  required double? progress,
}) {
  return budgetCompanionReactionForProgress(
    hasBudget ? progress : null,
  ).mascotAsset;
}

class _SummaryValues extends StatelessWidget {
  const _SummaryValues({
    super.key,
    required this.summary,
    required this.currency,
    required this.mode,
    required this.selectedDate,
    required this.accent,
    required this.onBudgetTap,
    required this.income,
    this.today,
    this.onIncomeTap,
    this.onSpentTap,
    this.onBudgetSummaryTap,
    this.isSkeleton = false,
  });

  final BudgetCompanionSummary summary;
  final String currency;
  final HomePeriodMode mode;
  final DateTime? selectedDate;
  final DateTime? today;
  final Color accent;
  final VoidCallback onBudgetTap;
  final AsyncValue<double> income;
  final VoidCallback? onIncomeTap;
  final VoidCallback? onSpentTap;
  final VoidCallback? onBudgetSummaryTap;
  final bool isSkeleton;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final remaining = summary.remaining;
    final amount = formatCurrency(summary.spent, currency, context: context);
    final date = selectedDate;
    final period = date == null
        ? null
        : mode == HomePeriodMode.daily
        ? formatLocalizedDate(context, date, includeYear: true)
        : today == null || date.year == today!.year
        ? formatLocalizedMonth(context, date)
        : formatLocalizedMonthYear(context, date, abbreviated: true);
    final foreground = summary.reaction.foreground(colors);
    final mascotAsset = _resolveMascotAsset(
      hasBudget: summary.hasBudget,
      progress: summary.progress,
    );

    // Daily mode never carries a monthly budget, so it keeps the compact
    // spent-today header instead of a permanently-disabled gauge.
    if (mode == HomePeriodMode.daily) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _AnimatedMascot(asset: mascotAsset, width: 80, height: 40),
              const SizedBox(width: 8),
              Flexible(
                child: _CompanionChatBubble(
                  reaction: summary.reaction,
                  foreground: foreground,
                  accent: accent,
                  selectedDate: selectedDate,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (period != null)
            _PeriodLabel(
              label: context.l10n.dashboardBudgetSpentPeriodLabel(period),
            ),
          const SizedBox(height: 4),
          _BudgetAmount(
            amount: amount,
            semanticLabel: context.l10n.dashboardBudgetSpentAmount(amount),
          ),
        ],
      );
    }

    // An unset budget keeps the same gauge silhouette, dimmed, so the section
    // reads as unavailable instead of disappearing entirely.
    final hasBudget = summary.hasBudget;
    final isOverBudget = hasBudget && remaining! < 0;
    final layoutAmount = hasBudget ? remaining!.abs() : summary.spent.abs();
    final integerDigits = formatAmount(layoutAmount).split('.').first.length;
    final symbolLength = resolveCurrencySymbol(currency).characters.length;
    final fitsCompactLength = symbolLength + integerDigits <= 5;
    final primaryAmount = hasBudget
        ? formatCurrency(remaining!.abs(), currency, context: context)
        : amount;
    final primarySemantics = !hasBudget
        ? context.l10n.dashboardBudgetSpentAmount(primaryAmount)
        : isOverBudget
        ? context.l10n.budgetCompanionOver(primaryAmount)
        : context.l10n.budgetCompanionLeft(primaryAmount);
    final label = period == null
        ? null
        : !hasBudget
        ? context.l10n.dashboardBudgetSpentPeriodLabel(period)
        : isOverBudget
        ? context.l10n.dashboardBudgetOverPeriodLabel(period)
        : context.l10n.dashboardBudgetRemainingPeriodLabel(period);
    final gaugeLabel = label?.toUpperCase();

    return LayoutBuilder(
      builder: (context, constraints) {
        final cardWidth = constraints.maxWidth;
        const strokeWidth = 24.0;
        final captionSize = gaugeLabel == null
            ? Size.zero
            : _measureText(
                context,
                gaugeLabel,
                _periodStyle(theme),
                double.infinity,
              );
        final desiredWidth = math.max(
          captionSize.width + 64,
          captionSize.width / .8 + strokeWidth,
        );
        final gaugeWidth = math.min(cardWidth, math.max(220.0, desiredWidth));
        final captionHeight = gaugeLabel == null
            ? 0.0
            : _measureText(
                context,
                gaugeLabel,
                _periodStyle(theme),
                _gaugeCaptionWidth(gaugeWidth, strokeWidth),
              ).height;
        final gaugeHeight = _gaugeHeightForCaption(
          gaugeWidth,
          _budgetGaugeArcGeometryStrokeWidth,
          captionHeight,
        );
        final amountStyle = _budgetAmountStyle(context);
        final amountSize = _measureText(
          context,
          primaryAmount,
          amountStyle,
          double.infinity,
          direction: TextDirection.ltr,
        );
        // The text straddles the arc endpoints, so leave room for their
        // rounded strokes and a little clearance on both sides.
        final amountRoom =
            gaugeWidth - _budgetGaugeArcGeometryStrokeWidth - strokeWidth - 8;
        final isCompactAmount =
            fitsCompactLength && amountSize.width <= amountRoom;
        final amountHeight = amountSize.height;
        final captionSpaceBelow = isCompactAmount ? amountHeight / 2 + 4 : 0.0;
        final captionTopCeiling = math.max(
          0.0,
          1 - (captionHeight + captionSpaceBelow) / gaugeHeight,
        );
        final desiredCaptionTopFactor = isCompactAmount ? 1.0 : .82;
        final captionTopFactor = math.min(
          desiredCaptionTopFactor,
          captionTopCeiling,
        );
        const catWidth = 96.0;
        const catHeight = 58.0;
        final stackedBubble =
            MediaQuery.textScalerOf(context).scale(12) > 16 || cardWidth < 300;
        final bubbleWidth = stackedBubble ? cardWidth - 32 : cardWidth / 2 - 40;
        final bubbleHeight = budgetCompanionMessageKeys[summary.reaction]!
            .map(
              (key) => _measureText(
                context,
                resolveBudgetCompanionMessage(
                  context.l10n,
                  key,
                  selectedDate: selectedDate,
                ),
                theme.textTheme.labelMedium!.copyWith(
                  fontWeight: FontWeight.w700,
                  height: 1.25,
                ),
                // The bubble insets its text by 11px padding and a 0.8px border.
                math.max(1, bubbleWidth - 2 * (11 + 0.8)),
              ).height,
            )
            .reduce(math.max);
        final topClearance = stackedBubble
            ? bubbleHeight + 14 + catHeight
            : math.max(44.0, bubbleHeight + 16);
        final totalGaugeSectionHeight = gaugeHeight + topClearance;
        final contentTop = math.max(
          0.0,
          totalGaugeSectionHeight + (isCompactAmount ? -amountHeight / 2 : 6.0),
        );

        final gaugeAccent = summary.reaction.accent(colors);
        final gaugeColor = hasBudget ? gaugeAccent : colors.mutedForeground;

        final incomeAmount = income.valueOrNull;
        final isIncomeLoading = incomeAmount == null && !income.hasError;
        final cashflow = <_CashflowItem>[
          (
            label: context.l10n.income,
            // While it loads, the larger known amount sizes the placeholder:
            // early in a month little is spent, and income is about the budget.
            amount: incomeAmount != null
                ? formatCurrency(incomeAmount, currency, context: context)
                : isIncomeLoading
                ? formatCurrency(
                    math.max(summary.spent, summary.budget ?? 0),
                    currency,
                    context: context,
                  )
                : '—',
            unknownLabel: incomeAmount != null
                ? null
                : isIncomeLoading
                ? context.l10n.loading
                : context.l10n.errorLoadingData,
            isLoading: isIncomeLoading,
            amountKey: 'budget-companion-income-amount',
            icon: Icons.trending_up_rounded,
            color: colors.budgetSuccessForeground,
            onTap: onIncomeTap,
          ),
          // Without a budget the main number already is the spent amount.
          if (hasBudget)
            (
              label: context.l10n.spent,
              amount: amount,
              unknownLabel: null,
              isLoading: false,
              amountKey: 'budget-companion-spent-amount',
              icon: Icons.trending_down_rounded,
              color: colors.budgetDangerForeground,
              onTap: onSpentTap,
            ),
        ];

        final content = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _BudgetAmount(
              amount: primaryAmount,
              semanticLabel: primarySemantics,
            ),
            if (hasBudget)
              Center(
                child: _BudgetLine(
                  amount: formatCurrency(
                    summary.budget!,
                    currency,
                    context: context,
                  ),
                  onTap: onBudgetSummaryTap,
                ),
              )
            else ...[
              const SizedBox(height: 4),
              Text(
                context.l10n.budgetCompanionNoBudget,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.mutedForeground,
                ),
              ),
              const SizedBox(height: 8),
              AdaptiveButton(
                label: context.l10n.setBudget,
                style: AdaptiveButtonStyle.plain,
                useNative: false,
                padding: EdgeInsets.zero,
                onPressed: onBudgetTap,
              ),
            ],
            const SizedBox(height: 8),
            Center(child: _CashflowSummary(items: cashflow)),
          ],
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const SizedBox(height: 4),
            SizedBox(
              width: cardWidth,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: totalGaugeSectionHeight,
                    child: _BudgetHeroStage(
                      progress: hasBudget
                          ? isSkeleton
                                ? 1.0
                                : summary.progress!
                          : null,
                      reaction: summary.reaction,
                      mascotAsset: mascotAsset,
                      gaugeColor: gaugeColor,
                      accent: accent,
                      foreground: foreground,
                      cardWidth: cardWidth,
                      gaugeWidth: gaugeWidth,
                      gaugeHeight: gaugeHeight,
                      strokeWidth: strokeWidth,
                      catWidth: catWidth,
                      catHeight: catHeight,
                      topClearance: topClearance,
                      stackedBubble: stackedBubble,
                      showBubble: !isSkeleton,
                      showMascot: !isSkeleton,
                      periodLabel: gaugeLabel,
                      periodLabelTopFactor: captionTopFactor,
                      selectedDate: selectedDate,
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AnimatedContainer(
                        height: contentTop,
                        duration: _motion(context),
                        curve: Curves.easeInOutCubic,
                      ),
                      content,
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

TextStyle _periodStyle(ThemeData theme) => theme.textTheme.bodyMedium!.copyWith(
  fontSize: 13,
  color: theme.colorScheme.mutedForeground,
  fontWeight: FontWeight.w500,
  height: 1.3,
);

TextStyle _budgetAmountStyle(BuildContext context) {
  final theme = Theme.of(context);
  return WidgetTextStyles.roundedNumber(
    theme,
    baseStyle: theme.textTheme.headlineLarge!.copyWith(
      fontSize: 34,
      height: 1.15,
      fontWeight: FontWeight.w800,
      letterSpacing: -.5,
      color: theme.colorScheme.foreground,
    ),
  );
}

double _gaugeCaptionWidth(double width, double strokeWidth) =>
    math.max(1.0, math.min(width - 64, (width - strokeWidth) * .8));

const _budgetGaugeArcGeometryStrokeWidth = 22.0;

double _gaugeHeightForCaption(
  double width,
  double strokeWidth,
  double captionHeight,
) {
  final radius = (width - strokeWidth) / 2;
  final safeRadius = math.max(1.0, radius - strokeWidth / 2 - 4);
  final captionRadius = _gaugeCaptionWidth(width, strokeWidth) / 2;
  final arcFactor = math.sqrt(
    1 - math.pow((captionRadius / safeRadius).clamp(0.0, .95), 2),
  );
  // Reserve enough height for the caption, including accessibility-scaled
  // wrapping.
  final curvedRoom =
      (captionHeight / 2 +
          4 -
          strokeWidth / 2 +
          arcFactor * (strokeWidth * 1.5 + 4)) /
      (arcFactor - .225);
  return math.max(
    (width + strokeWidth) / 2,
    math.max(curvedRoom, (captionHeight + 8) / .45),
  );
}

Size _measureText(
  BuildContext context,
  String text,
  TextStyle style,
  double maxWidth, {
  TextScaler? textScaler,
  TextDirection? direction,
}) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: direction ?? Directionality.of(context),
    locale: Localizations.localeOf(context),
    textScaler: textScaler ?? MediaQuery.textScalerOf(context),
  )..layout(maxWidth: maxWidth);
  final size = painter.size;
  painter.dispose();
  return size;
}

class _PeriodLabel extends StatelessWidget {
  const _PeriodLabel({required this.label, this.isOverBudget = false});
  final String label;
  final bool isOverBudget;

  @override
  Widget build(BuildContext context) => Text(
    label,
    key: const ValueKey('budget-companion-period'),
    textAlign: TextAlign.center,
    style: _periodStyle(Theme.of(context)).copyWith(
      color: isOverBudget
          ? Theme.of(context).colorScheme.budgetDangerForeground
          : Theme.of(context).colorScheme.mutedForeground,
    ),
  );
}

class _BudgetAmount extends StatelessWidget {
  const _BudgetAmount({required this.amount, required this.semanticLabel});
  final String amount;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final style = _budgetAmountStyle(context);
    return Semantics(
      label: semanticLabel,
      child: ExcludeSemantics(
        child: _OneLineAmount(
          child: Text(
            amount,
            key: const ValueKey('budget-companion-primary-amount'),
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            style: style,
          ),
        ),
      ),
    );
  }
}

/// Shrinks an amount wider than its space instead of breaking its digits over
/// two lines. Narrower amounts keep their size.
class _OneLineAmount extends StatelessWidget {
  const _OneLineAmount({
    required this.child,
    this.alignment = Alignment.center,
  });
  final Widget child;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) =>
      FittedBox(fit: BoxFit.scaleDown, alignment: alignment, child: child);
}

/// The limit the main number is measured against, kept quieter than the
/// amounts around it.
class _BudgetLine extends StatelessWidget {
  const _BudgetLine({required this.amount, required this.onTap});
  final String amount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = context.l10n.budget;
    return Semantics(
      container: true,
      label: label,
      value: amount,
      button: onTap != null,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        Text(label, style: _periodStyle(theme)),
                        _OneLineAmount(
                          child: Text(
                            amount,
                            key: const ValueKey(
                              'budget-companion-budget-amount',
                            ),
                            textDirection: TextDirection.ltr,
                            style: _budgetAmountStyle(context).copyWith(
                              fontSize: 15,
                              height: 1.3,
                              letterSpacing: 0,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (onTap != null) ...[
                    const SizedBox(width: 2),
                    Icon(
                      Directionality.of(context) == TextDirection.rtl
                          ? Icons.chevron_left_rounded
                          : Icons.chevron_right_rounded,
                      size: 18,
                      applyTextScaling: true,
                      color: colors.mutedForeground,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

typedef _CashflowItem = ({
  String label,
  String amount,

  /// Read out instead of [amount] while there is no amount to read.
  String? unknownLabel,
  bool isLoading,
  String amountKey,
  IconData icon,
  Color color,
  VoidCallback? onTap,
});

/// Money in and money out side by side. Exact amounts are never shortened: the
/// pair steps down in size together to stay side by side, and turns into
/// full-width rows only when the text no longer fits that way.
class _CashflowSummary extends StatelessWidget {
  const _CashflowSummary({required this.items});
  final List<_CashflowItem> items;

  static const _amountSizes = [20.0, 18.0, 16.0, 14.0];
  static const _cellPadding = 8.0;
  static const _iconSize = 20.0;
  static const _iconGap = 6.0;
  static const _dividerWidth = 1.0;

  @override
  Widget build(BuildContext context) {
    final divider = ColoredBox(
      color: Theme.of(
        context,
      ).colorScheme.mutedForeground.withValues(alpha: .28),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: Material(
        type: MaterialType.transparency,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            if (items.length == 1) {
              final size =
                  _fittingSize(context, width - 2 * _cellPadding, _stacked) ??
                  _amountSizes.last;
              return _column(context, items.single, size);
            }
            final columnSize = _fittingSize(
              context,
              (width - _dividerWidth) / 2 - 2 * _cellPadding,
              _stacked,
            );
            if (columnSize != null) {
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _column(context, items[0], columnSize)),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: SizedBox(width: _dividerWidth, child: divider),
                    ),
                    Expanded(child: _column(context, items[1], columnSize)),
                  ],
                ),
              );
            }
            // Null when a row can't hold its label and amount on one line;
            // every row then puts the amount below, so the pair still matches.
            final rowSize = _fittingSize(
              context,
              width - 2 * _cellPadding,
              (label, amount) => label + 12 + amount,
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, item) in items.indexed) ...[
                  if (index > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: _cellPadding,
                      ),
                      child: SizedBox(height: _dividerWidth, child: divider),
                    ),
                  _row(context, item, rowSize),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  static double _stacked(double label, double amount) =>
      math.max(label, amount);

  TextStyle _amountStyle(BuildContext context, double size) =>
      _budgetAmountStyle(context).copyWith(fontSize: size);

  /// Largest size at which every item fits [maxWidth], so the pair always
  /// matches. [combine] turns a label and amount width into the item's width.
  double? _fittingSize(
    BuildContext context,
    double maxWidth,
    double Function(double label, double amount) combine,
  ) {
    final iconWidth =
        MediaQuery.textScalerOf(context).scale(_iconSize) + _iconGap;
    final labelStyle = _periodStyle(Theme.of(context));
    for (final size in _amountSizes) {
      final amountStyle = _amountStyle(context, size);
      if (items.every((item) {
        final label = _measureText(
          context,
          item.label,
          labelStyle,
          double.infinity,
        ).width;
        final amount = _measureText(
          context,
          item.amount,
          amountStyle,
          double.infinity,
          direction: TextDirection.ltr,
        ).width;
        return combine(iconWidth + label, amount) <= maxWidth;
      })) {
        return size;
      }
    }
    return null;
  }

  Widget _label(BuildContext context, _CashflowItem item) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(
        item.icon,
        size: _iconSize,
        applyTextScaling: true,
        color: item.color,
      ),
      const SizedBox(width: _iconGap),
      Flexible(child: Text(item.label, style: _periodStyle(Theme.of(context)))),
    ],
  );

  Widget _amount(BuildContext context, _CashflowItem item, double size) =>
      _OneLineAmount(
        alignment: AlignmentDirectional.centerStart,
        child: AnimatedSwitcher(
          duration: _motion(context),
          layoutBuilder: (current, previous) => Stack(
            alignment: AlignmentDirectional.centerStart,
            children: [...previous, ?current],
          ),
          child: item.isLoading
              ? Skeletonizer(
                  key: ValueKey('${item.amountKey}-loading'),
                  effect: _shimmer(context),
                  child: Text(item.amount, style: _amountStyle(context, size)),
                )
              : Text(
                  item.amount,
                  key: ValueKey(item.amountKey),
                  style: _amountStyle(context, size),
                  textDirection: TextDirection.ltr,
                ),
        ),
      );

  Widget _tappable(_CashflowItem item, Widget child) => Semantics(
    container: true,
    label: item.label,
    value: item.unknownLabel ?? item.amount,
    button: item.onTap != null,
    onTap: item.onTap,
    excludeSemantics: true,
    child: InkWell(
      onTap: item.onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: _cellPadding,
          vertical: 10,
        ),
        child: child,
      ),
    ),
  );

  Widget _labelOverAmount(
    BuildContext context,
    _CashflowItem item,
    double size,
  ) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _label(context, item),
      const SizedBox(height: 4),
      _amount(context, item, size),
    ],
  );

  /// Centered in its half, so the pair mirrors around the gauge's axis.
  Widget _column(BuildContext context, _CashflowItem item, double size) =>
      _tappable(
        item,
        Center(heightFactor: 1, child: _labelOverAmount(context, item, size)),
      );

  Widget _row(BuildContext context, _CashflowItem item, double? size) =>
      _tappable(
        item,
        size == null
            ? _labelOverAmount(context, item, _amountSizes.last)
            : Row(
                children: [
                  Expanded(child: _label(context, item)),
                  _amount(context, item, size),
                ],
              ),
      );
}

/// Choreographs the hero section as one timeline: the gauge rests at 0% for a
/// beat, fills to the real ratio, the mascot pops in while the gauge
/// is still filling, and the speech bubble reacts last. Later summary changes
/// settle the gauge from its displayed value instead of replaying the intro.
class _BudgetHeroStage extends StatefulWidget {
  const _BudgetHeroStage({
    required this.progress,
    required this.reaction,
    required this.mascotAsset,
    required this.gaugeColor,
    required this.accent,
    required this.foreground,
    required this.cardWidth,
    required this.gaugeWidth,
    required this.gaugeHeight,
    required this.strokeWidth,
    required this.catWidth,
    required this.catHeight,
    required this.topClearance,
    required this.stackedBubble,
    required this.showBubble,
    required this.showMascot,
    required this.periodLabel,
    required this.periodLabelTopFactor,
    required this.selectedDate,
  });

  /// Unclamped spent/budget ratio; null when no budget is set.
  final double? progress;
  final BudgetCompanionReaction reaction;
  final String mascotAsset;
  final Color gaugeColor;
  final Color accent;
  final Color foreground;
  final double cardWidth;
  final double gaugeWidth;
  final double gaugeHeight;
  final double strokeWidth;
  final double catWidth;
  final double catHeight;
  final double topClearance;
  final bool stackedBubble;
  final bool showBubble;
  final bool showMascot;
  final String? periodLabel;
  final double periodLabelTopFactor;
  final DateTime? selectedDate;

  @override
  State<_BudgetHeroStage> createState() => _BudgetHeroStageState();
}

class _BudgetHeroStageState extends State<_BudgetHeroStage>
    with TickerProviderStateMixin {
  // Intro timeline (2000ms): hold 0% → fill → mascot pop → bubble pop.
  static const _introDuration = Duration(milliseconds: 2000);
  static const _settleDuration = Duration(milliseconds: 700);
  static const _gaugeInterval = Interval(
    0.25,
    0.85,
    curve: Curves.easeInOutCubic,
  );
  static const _mascotInterval = Interval(0.64, 0.92);
  static const _bubbleInterval = Interval(0.84, 1.0);
  // Back-out springs: overshoot slightly past rest, then settle.
  static const _mascotSpring = Cubic(0.34, 1.56, 0.64, 1.0);
  static const _bubbleSpring = Cubic(0.34, 1.42, 0.64, 1.0);

  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: _introDuration,
  );
  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: _settleDuration,
  );
  late final CurvedAnimation _gaugeFill = CurvedAnimation(
    parent: _intro,
    curve: _gaugeInterval,
  );
  late final CurvedAnimation _mascotEntrance = CurvedAnimation(
    parent: _intro,
    curve: _mascotInterval,
  );
  late final CurvedAnimation _bubbleEntrance = CurvedAnimation(
    parent: _intro,
    curve: _bubbleInterval,
  );
  late final CurvedAnimation _settleCurve = CurvedAnimation(
    parent: _settle,
    curve: Curves.easeInOutCubic,
  );

  double _introFrom = 0;
  late double _introTo = _target;
  Tween<double>? _settleTween;

  double get _target => widget.progress ?? 0;

  /// Unclamped percentage currently on screen; the arc clamps it to 0–1.
  double get _displayed {
    final tween = _settleTween;
    if (tween != null) return tween.evaluate(_settleCurve);
    return ui.lerpDouble(_introFrom, _introTo, _gaugeFill.value)!;
  }

  @override
  void initState() {
    super.initState();
    // This stage only mounts once a summary has resolved, so the timeline
    // starts exactly when valid data is available.
    _intro.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) && !_intro.isCompleted) {
      _intro.value = 1;
    }
  }

  @override
  void didUpdateWidget(_BudgetHeroStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.progress != widget.progress) _retarget(_target);
  }

  void _retarget(double target) {
    final shown = _displayed;
    final fill = _gaugeFill.value;
    if (_settleTween == null && fill < 0.98) {
      // Re-aim the running intro so lerp(from, to, fill) still equals what is
      // on screen right now and the remaining fill lands on the new target.
      _introTo = target;
      _introFrom = (shown - fill * target) / (1 - fill);
      return;
    }
    _settleTween = Tween<double>(begin: shown, end: target);
    _settle.forward(from: 0);
  }

  @override
  void dispose() {
    _gaugeFill.dispose();
    _mascotEntrance.dispose();
    _bubbleEntrance.dispose();
    _settleCurve.dispose();
    _intro.dispose();
    _settle.dispose();
    super.dispose();
  }

  Widget _buildGauge(BuildContext context, double shown) {
    final colors = Theme.of(context).colorScheme;
    final hasBudget = widget.progress != null;
    return BudgetGaugeIndicator(
      key: const ValueKey('budget-companion-progress'),
      value: shown.clamp(0.0, 1.0),
      color: widget.gaugeColor,
      backgroundColor: widget.gaugeColor.withValues(alpha: .15),
      glowColor: hasBudget ? colors.budgetGaugeGlow(widget.gaugeColor) : null,
      strokeWidth: widget.strokeWidth,
      width: widget.gaugeWidth,
      height: widget.gaugeHeight,
      center: widget.periodLabel == null
          ? null
          : _PeriodLabel(
              label: widget.periodLabel!,
              isOverBudget:
                  widget.reaction == BudgetCompanionReaction.overBudget,
            ),
      centerTopFactor: widget.periodLabelTopFactor,
    );
  }

  Widget _buildMascotEntrance(BuildContext context, Widget? child) {
    final t = _mascotEntrance.value;
    if (t == 0) return const SizedBox.shrink();
    final spring = _mascotSpring.transform(t);
    return Opacity(
      opacity: Curves.easeOut.transform(math.min(1.0, t * 2.5)),
      child: Transform.translate(
        offset: Offset(0, (1 - spring) * 14),
        child: Transform.scale(
          scale: ui.lerpDouble(0.6, 1.0, spring)!,
          alignment: Alignment.bottomCenter,
          child: child,
        ),
      ),
    );
  }

  Widget _buildBubbleEntrance(BuildContext context, Widget? child) {
    final t = _bubbleEntrance.value;
    if (t == 0) return const SizedBox.shrink();
    final spring = _bubbleSpring.transform(t);
    final towardMascot = Directionality.of(context) == TextDirection.rtl
        ? 8.0
        : -8.0;
    return Opacity(
      opacity: Curves.easeOut.transform(math.min(1.0, t * 2)),
      child: Transform.translate(
        offset: Offset(towardMascot * (1 - spring), 6 * (1 - spring)),
        child: Transform.scale(
          scale: ui.lerpDouble(0.6, 1.0, spring)!,
          alignment: AlignmentDirectional.bottomStart,
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final cardWidth = widget.cardWidth;
    final mascot = _AnimatedMascot(
      asset: widget.mascotAsset,
      width: widget.catWidth,
      height: widget.catHeight,
      animateEntrance: reduced,
    );
    final bubble = _CompanionChatBubble(
      reaction: widget.reaction,
      foreground: widget.foreground,
      accent: widget.accent,
      animateEntrance: reduced,
      selectedDate: widget.selectedDate,
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: AtmosphericHeaderLines(
            color: widget.gaugeColor.withValues(alpha: 0.08),
          ),
        ),
        Positioned(
          bottom: 0,
          left: (cardWidth - widget.gaugeWidth) / 2,
          child: reduced
              ? _buildGauge(context, _target)
              : AnimatedBuilder(
                  animation: Listenable.merge([_intro, _settle]),
                  builder: (context, _) => _buildGauge(context, _displayed),
                ),
        ),
        if (widget.showMascot)
          Positioned(
            top: widget.topClearance - widget.catHeight + 14,
            left: (cardWidth - widget.catWidth) / 2,
            width: widget.catWidth,
            height: widget.catHeight,
            child: reduced
                ? mascot
                : AnimatedBuilder(
                    animation: _mascotEntrance,
                    builder: _buildMascotEntrance,
                    child: mascot,
                  ),
          ),
        if (widget.showBubble)
          PositionedDirectional(
            top: 2,
            start: widget.stackedBubble ? 16 : (cardWidth / 2) + 36,
            end: widget.stackedBubble ? 16 : 4,
            child: Align(
              alignment: widget.stackedBubble
                  ? Alignment.center
                  : AlignmentDirectional.centerStart,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.max(
                    1,
                    widget.stackedBubble ? cardWidth - 32 : cardWidth / 2 - 40,
                  ),
                ),
                child: reduced
                    ? bubble
                    : AnimatedBuilder(
                        animation: _bubbleEntrance,
                        builder: _buildBubbleEntrance,
                        child: bubble,
                      ),
              ),
            ),
          ),
      ],
    );
  }
}

class _AnimatedMascot extends StatefulWidget {
  const _AnimatedMascot({
    required this.asset,
    required this.width,
    required this.height,
    this.animateEntrance = true,
  });

  final String asset;
  final double width;
  final double height;

  /// When false the mascot mounts at rest (a parent choreographs its
  /// entrance) but still bounces when the asset changes.
  final bool animateEntrance;

  @override
  State<_AnimatedMascot> createState() => _AnimatedMascotState();
}

class _AnimatedMascotState extends State<_AnimatedMascot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scaleAnimation;
  late final Animation<double> _slideAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 550),
      value: widget.animateEntrance ? 0 : 1,
    );
    _scaleAnimation = Tween<double>(
      begin: 0.82,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutBack));
    _slideAnimation = Tween<double>(
      begin: 12.0,
      end: 0.0,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));

    _controller.forward();
  }

  @override
  void didUpdateWidget(_AnimatedMascot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.asset != widget.asset) {
      _controller.forward(from: 0.2);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = Image.asset(
      widget.asset,
      width: widget.width,
      height: widget.height,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
      cacheWidth: (widget.width * MediaQuery.devicePixelRatioOf(context))
          .round(),
    );

    if (MediaQuery.disableAnimationsOf(context)) {
      return RepaintBoundary(child: image);
    }

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, _slideAnimation.value),
          child: Transform.scale(
            scale: _scaleAnimation.value,
            alignment: Alignment.bottomCenter,
            child: child,
          ),
        );
      },
      child: RepaintBoundary(child: image),
    );
  }
}

class _ChatBubble extends StatefulWidget {
  const _ChatBubble({
    required this.message,
    required this.foreground,
    required this.accent,
    this.animateEntrance = true,
  });

  final String message;
  final Color foreground;
  final Color accent;

  /// When false the first appearance skips the built-in pop (a parent
  /// choreographs it); later message changes still pop.
  final bool animateEntrance;

  @override
  State<_ChatBubble> createState() => _ChatBubbleState();
}

class _ChatBubbleState extends State<_ChatBubble>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<int> _charAnimation;
  late Animation<double> _popAnimation;
  late bool _shouldPop = widget.animateEntrance;

  @override
  void initState() {
    super.initState();
    final durationMs = math.min(
      800,
      math.max(300, widget.message.characters.length * 28),
    );
    _controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: durationMs),
    );
    _popAnimation = Tween<double>(begin: 0.7, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.4, curve: Curves.easeOutBack),
      ),
    );
    _charAnimation = StepTween(begin: 1, end: widget.message.characters.length)
        .animate(
          CurvedAnimation(
            parent: _controller,
            curve: const Interval(0.15, 1.0, curve: Curves.linear),
          ),
        );

    _controller.forward();
  }

  @override
  void didUpdateWidget(_ChatBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message != widget.message) {
      _shouldPop = true;
      final durationMs = math.min(
        800,
        math.max(300, widget.message.characters.length * 28),
      );
      _controller.duration = Duration(milliseconds: durationMs);
      _charAnimation =
          StepTween(begin: 1, end: widget.message.characters.length).animate(
            CurvedAnimation(
              parent: _controller,
              curve: const Interval(0.15, 1.0, curve: Curves.linear),
            ),
          );
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final count = disableAnimations
            ? widget.message.characters.length
            : _charAnimation.value.clamp(1, widget.message.characters.length);
        final displayedText = widget.message.characters.take(count).toString();
        final scale = disableAnimations || !_shouldPop
            ? 1.0
            : _popAnimation.value;

        return Transform.scale(
          scale: scale,
          alignment: AlignmentDirectional.bottomStart,
          child: AnimatedContainer(
            key: const ValueKey('budget-companion-bubble'),
            duration: _motion(context),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            decoration: BoxDecoration(
              color: widget.accent.withValues(alpha: .14),
              borderRadius: const BorderRadiusDirectional.only(
                topStart: Radius.circular(16),
                topEnd: Radius.circular(16),
                bottomEnd: Radius.circular(16),
                bottomStart: Radius.circular(4),
              ),
              border: Border.all(
                color: widget.accent.withValues(alpha: .22),
                width: 0.8,
              ),
            ),
            child: Semantics(
              label: widget.message,
              child: ExcludeSemantics(
                child: Stack(
                  children: [
                    // Reserve the complete translated message while typing.
                    Opacity(opacity: 0, child: _messageText(widget.message)),
                    _messageText(displayedText),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _messageText(String message) => Text(
    message,
    textAlign: TextAlign.start,
    style: Theme.of(context).textTheme.labelMedium?.copyWith(
      color: widget.foreground,
      fontWeight: FontWeight.w700,
      height: 1.25,
    ),
  );
}

/// Picks one random chat-bubble message for the current budget state once per
/// mount and re-rolls only when the reaction changes, so parent rebuilds do
/// not replay the typing animation.
class _CompanionChatBubble extends StatefulWidget {
  const _CompanionChatBubble({
    required this.reaction,
    required this.foreground,
    required this.accent,
    this.animateEntrance = true,
    this.selectedDate,
  });

  final BudgetCompanionReaction reaction;
  final Color foreground;
  final Color accent;
  final bool animateEntrance;
  final DateTime? selectedDate;

  @override
  State<_CompanionChatBubble> createState() => _CompanionChatBubbleState();
}

class _CompanionChatBubbleState extends State<_CompanionChatBubble> {
  late String _messageKey = randomBudgetCompanionMessageKey(widget.reaction);

  @override
  void didUpdateWidget(_CompanionChatBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reaction != widget.reaction) {
      _messageKey = randomBudgetCompanionMessageKey(widget.reaction);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _ChatBubble(
      message: resolveBudgetCompanionMessage(
        context.l10n,
        _messageKey,
        selectedDate: widget.selectedDate,
      ),
      foreground: widget.foreground,
      accent: widget.accent,
      animateEntrance: widget.animateEntrance,
    );
  }
}

class BudgetGaugeIndicator extends StatelessWidget {
  const BudgetGaugeIndicator({
    super.key,
    required this.value,
    required this.color,
    required this.backgroundColor,
    this.strokeWidth = 24.0,
    this.width = 210.0,
    this.height,
    this.center,
    this.centerTopFactor = .82,
    this.glowColor,
  });

  final double value;
  final Color color;
  final Color backgroundColor;
  final double strokeWidth;
  final double width;
  final double? height;
  final Widget? center;
  final double centerTopFactor;

  /// Optional halo painted beneath the active arc; omitted when null.
  final Color? glowColor;

  @override
  Widget build(BuildContext context) {
    final height = this.height ?? (width + strokeWidth) / 2;
    final captionInset = (width - _gaugeCaptionWidth(width, strokeWidth)) / 2;
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          Skeleton.shade(
            child: CustomPaint(
              size: Size(width, height),
              painter: _BudgetGaugePainter(
                progress: value,
                color: color,
                backgroundColor: backgroundColor,
                strokeWidth: strokeWidth,
                glowColor: glowColor,
              ),
            ),
          ),
          if (center != null)
            AnimatedPositioned(
              duration: _motion(context),
              curve: Curves.easeInOutCubic,
              top: height * centerTopFactor,
              left: captionInset,
              right: captionInset,
              child: center!,
            ),
        ],
      ),
    );
  }
}

class _BudgetGaugePainter extends CustomPainter {
  const _BudgetGaugePainter({
    required this.progress,
    required this.color,
    required this.backgroundColor,
    required this.strokeWidth,
    this.glowColor,
  });

  final double progress;
  final Color color;
  final Color backgroundColor;
  final double strokeWidth;
  final Color? glowColor;

  @override
  void paint(Canvas canvas, Size size) {
    // Keep the arc path on its original geometry while allowing the visible
    // stroke to grow independently.
    const geometryStrokeWidth = _budgetGaugeArcGeometryStrokeWidth;
    final radius = (size.width - geometryStrokeWidth) / 2;
    if (radius <= 0) return;

    final center = Offset(
      size.width / 2,
      size.height - geometryStrokeWidth / 2,
    );
    final rect = Rect.fromCenter(
      center: center,
      width: radius * 2,
      height: (size.height - geometryStrokeWidth) * 2,
    );

    final bgPaint = Paint()
      ..color = backgroundColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, math.pi, math.pi, false, bgPaint);

    if (progress > 0) {
      final sweepAngle = (progress.clamp(0.0, 1.0) * math.pi);

      final glow = glowColor;
      if (glow != null) {
        // A blurred, slightly wider copy of the arc underneath reads as a
        // halo that follows the fill without touching the arc's own edge.
        final glowPaint = Paint()
          ..color = glow
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth + 6
          ..strokeCap = StrokeCap.round
          ..maskFilter = MaskFilter.blur(ui.BlurStyle.normal, strokeWidth * .6);
        canvas.drawArc(rect, math.pi, sweepAngle, false, glowPaint);
      }

      final progressPaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(rect, math.pi, sweepAngle, false, progressPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _BudgetGaugePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.glowColor != glowColor;
  }
}

class _HeaderError extends StatelessWidget {
  const _HeaderError({super.key, required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 220),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          context.l10n.errorLoadingDashboard,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: Theme.of(context).colorScheme.mutedForeground,
          ),
        ),
        AdaptiveButton(
          label: context.l10n.retry,
          onPressed: onRetry,
          style: AdaptiveButtonStyle.plain,
          useNative: false,
        ),
      ],
    ),
  );
}

class DashboardBudgetHeaderSkeleton extends StatelessWidget {
  const DashboardBudgetHeaderSkeleton({
    super.key,
    this.mode = HomePeriodMode.monthly,
    this.selectedDate,
    this.today,
    this.currency = 'USD',
  });

  final HomePeriodMode mode;
  final DateTime? selectedDate;
  final DateTime? today;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: Skeletonizer(
          effect: _shimmer(context),
          child: _SummaryValues(
            summary: const BudgetCompanionSummary(
              spent: 1234567,
              budget: 3000000,
            ),
            currency: currency,
            mode: mode,
            selectedDate: selectedDate,
            today: today,
            accent: colors.skeletonBase,
            onBudgetTap: () {},
            income: const AsyncData(3000000),
            isSkeleton: true,
          ),
        ),
      ),
    );
  }
}
