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
import 'package:moneko/shared/widgets/async_data_skeleton.dart';
import 'package:moneko/shared/widgets/atmospheric_header_lines.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:moneko/features/home/presentation/utils/budget_companion_style.dart';

Duration _motion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 240);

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
    this.isRefreshing = false,
    this.onSpentTap,
    this.onBudgetSummaryTap,
    this.onAddTap,
    this.onTransferTap,
    this.onInsightsTap,
  });

  final AsyncValue<BudgetCompanionSummary> summary;
  final String currency;
  final HomePeriodMode mode;
  final DateTime? selectedDate;
  final VoidCallback onBudgetTap;
  final VoidCallback onRetry;
  final bool isRefreshing;
  final VoidCallback? onSpentTap;
  final VoidCallback? onBudgetSummaryTap;
  final VoidCallback? onAddTap;
  final VoidCallback? onTransferTap;
  final VoidCallback? onInsightsTap;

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
        AsyncRefreshStrip(isRefreshing: isRefreshing),
        const SizedBox(height: 6),
        AnimatedSwitcher(
          duration: _motion(context),
          child: value != null
              ? _SummaryValues(
                  key: const ValueKey('dashboard-budget-header-content'),
                  summary: value,
                  currency: currency,
                  mode: mode,
                  selectedDate: selectedDate,
                  accent: accent,
                  onBudgetTap: onBudgetTap,
                  onSpentTap: onSpentTap,
                  onBudgetSummaryTap: onBudgetSummaryTap,
                  onAddTap: onAddTap,
                  onTransferTap: onTransferTap,
                  onInsightsTap: onInsightsTap,
                )
              : summary.hasError
              ? _HeaderError(
                  key: const ValueKey('dashboard-budget-header-error'),
                  onRetry: onRetry,
                )
              : DashboardBudgetHeaderSkeleton(
                  mode: mode,
                  selectedDate: selectedDate,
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
      onTap: value == null ? null : onBudgetTap,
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
    this.isSkeleton = false,
    this.onSpentTap,
    this.onBudgetSummaryTap,
    this.onAddTap,
    this.onTransferTap,
    this.onInsightsTap,
  });

  final BudgetCompanionSummary summary;
  final String currency;
  final HomePeriodMode mode;
  final DateTime? selectedDate;
  final Color accent;
  final VoidCallback onBudgetTap;
  final VoidCallback? onSpentTap;
  final VoidCallback? onBudgetSummaryTap;
  final bool isSkeleton;
  final VoidCallback? onAddTap;
  final VoidCallback? onTransferTap;
  final VoidCallback? onInsightsTap;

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
        : formatLocalizedMonth(context, date);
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
    final noBudgetMessage = context.l10n.budgetCompanionNoBudget;
    final noBudgetStyle = theme.textTheme.bodyMedium!.copyWith(
      color: colors.mutedForeground,
    );
    const textGap = 4.0;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (gaugeLabel != null) ...[
          _PeriodLabel(
            label: gaugeLabel,
            isOverBudget:
                summary.reaction == BudgetCompanionReaction.overBudget,
          ),
          const SizedBox(height: textGap),
        ],
        _BudgetAmount(amount: primaryAmount, semanticLabel: primarySemantics),
        if (!hasBudget) ...[
          const SizedBox(height: textGap),
          Text(
            noBudgetMessage,
            textAlign: TextAlign.center,
            style: noBudgetStyle,
          ),
        ],
      ],
    );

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
        final contentWidth = _gaugeContentWidth(gaugeWidth, strokeWidth);
        final contentHeight =
            (gaugeLabel == null
                ? 0
                : textGap +
                      _measureText(
                        context,
                        gaugeLabel,
                        _periodStyle(theme),
                        contentWidth,
                      ).height) +
            _measureText(
              context,
              primaryAmount,
              _budgetAmountStyle(context),
              contentWidth,
              direction: TextDirection.ltr,
            ).height +
            (hasBudget
                ? 0
                : textGap +
                      _measureText(
                        context,
                        noBudgetMessage,
                        noBudgetStyle,
                        contentWidth,
                      ).height);
        // Use an inscribed rectangle inside the inner edge of the ellipse.
        final innerScale =
            _gaugeInnerDiameter(gaugeWidth, strokeWidth) /
            math.max(1.0, gaugeWidth - _budgetGaugeArcGeometryStrokeWidth);
        final safeContentHeight =
            1.3 *
            innerScale *
            (gaugeHeight - _budgetGaugeArcGeometryStrokeWidth);
        final fitsInside =
            contentWidth > 0 && contentHeight <= safeContentHeight;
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
                math.max(1, bubbleWidth - 22),
              ).height,
            )
            .reduce(math.max);
        final topClearance = stackedBubble
            ? bubbleHeight + 14 + catHeight
            : math.max(44.0, bubbleHeight + 16);
        final totalGaugeSectionHeight =
            gaugeHeight +
            _gaugeArcExtension(gaugeHeight, strokeWidth) +
            topClearance;
        final gaugeAccent = summary.reaction.accent(colors);
        final gaugeColor = hasBudget ? gaugeAccent : colors.mutedForeground;
        final totals = hasBudget
            ? Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _BudgetSummaryCards(
                  spent: amount,
                  gaugeWidth: gaugeWidth,
                  onSpentTap: onSpentTap,
                  onBudgetTap: onBudgetSummaryTap,
                  showPlaceholderChevrons: isSkeleton,
                  budget: formatCurrency(
                    summary.budget!,
                    currency,
                    context: context,
                  ),
                ),
              )
            : const SizedBox.shrink();
        final motion = _motion(context);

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
                      center: fitsInside ? content : null,
                      selectedDate: selectedDate,
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AnimatedContainer(
                        height: totalGaugeSectionHeight,
                        duration: _motion(context),
                        curve: Curves.easeInOutCubic,
                      ),
                      if (!fitsInside) ...[const SizedBox(height: 6), content],
                      if (!hasBudget) ...[
                        const SizedBox(height: 8),
                        AdaptiveButton(
                          label: context.l10n.setBudget,
                          style: AdaptiveButtonStyle.plain,
                          useNative: false,
                          padding: EdgeInsets.zero,
                          onPressed: onBudgetTap,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            if (motion == Duration.zero)
              totals
            else
              AnimatedSize(
                duration: motion,
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: totals,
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
const _budgetGaugeStartAngle = 3 * math.pi / 4;
const _budgetGaugeSweepAngle = 3 * math.pi / 2;

double _gaugeInnerDiameter(double width, double strokeWidth) => math.max(
  0.0,
  width - _budgetGaugeArcGeometryStrokeWidth - strokeWidth - 12,
);

double _gaugeContentWidth(double width, double strokeWidth) =>
    .76 * _gaugeInnerDiameter(width, strokeWidth);

// Keep the original arc center and reserve room below it for the rounded tips.
double _gaugeArcExtension(double height, double strokeWidth) => math.max(
  0.0,
  (height - _budgetGaugeArcGeometryStrokeWidth) * math.sqrt1_2 +
      (strokeWidth - _budgetGaugeArcGeometryStrokeWidth) / 2,
);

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
        child: Text(
          amount,
          key: const ValueKey('budget-companion-primary-amount'),
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
          style: style,
        ),
      ),
    );
  }
}

class _BudgetSummaryCards extends StatelessWidget {
  const _BudgetSummaryCards({
    required this.spent,
    required this.budget,
    required this.gaugeWidth,
    required this.onSpentTap,
    required this.onBudgetTap,
    required this.showPlaceholderChevrons,
  });
  final String spent;
  final String budget;
  final double gaugeWidth;
  final VoidCallback? onSpentTap;
  final VoidCallback? onBudgetTap;
  final bool showPlaceholderChevrons;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final labelStyle = _periodStyle(theme);
    final amountStyle = _budgetAmountStyle(context).copyWith(fontSize: 20);
    final spentLabel = context.l10n.spent;
    final budgetLabel = context.l10n.budget;
    final icon = Icon(
      Directionality.of(context) == TextDirection.rtl
          ? Icons.chevron_left_rounded
          : Icons.chevron_right_rounded,
      size: 16,
      color: theme.colorScheme.mutedForeground,
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 384),
      child: LayoutBuilder(
        builder: (context, constraints) {
          bool showChevron(VoidCallback? onTap) =>
              onTap != null || showPlaceholderChevrons;
          const chevronSpace = 18.0;
          double labelInsets(VoidCallback? onTap) =>
              showChevron(onTap) ? 2 * chevronSpace : 0;
          final gap = math.min(16.0, gaugeWidth * .06);
          final idealCardWidth = [
            _measureText(
                  context,
                  spentLabel,
                  labelStyle,
                  double.infinity,
                ).width +
                labelInsets(onSpentTap),
            _measureText(
                  context,
                  budgetLabel,
                  labelStyle,
                  double.infinity,
                ).width +
                labelInsets(onBudgetTap),
            _measureText(
              context,
              spent,
              amountStyle,
              double.infinity,
              direction: TextDirection.ltr,
            ).width,
            _measureText(
              context,
              budget,
              amountStyle,
              double.infinity,
              direction: TextDirection.ltr,
            ).width,
          ].reduce(math.max);
          final rowWidth = math.min(
            constraints.maxWidth,
            math.max(gaugeWidth, 2 * idealCardWidth + gap),
          );
          final width = (rowWidth - gap) / 2;
          double labelWidth(VoidCallback? onTap) =>
              math.max(0, width - labelInsets(onTap));
          final labelHeight = math.max(
            _measureText(
              context,
              spentLabel,
              labelStyle,
              labelWidth(onSpentTap),
            ).height,
            _measureText(
              context,
              budgetLabel,
              labelStyle,
              labelWidth(onBudgetTap),
            ).height,
          );

          Widget card(
            String label,
            String amount,
            String amountKey,
            VoidCallback? onTap,
          ) => Expanded(
            child: Semantics(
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
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          height: math.max(labelHeight, 16),
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (showChevron(onTap))
                                  const SizedBox(width: chevronSpace),
                                Flexible(
                                  child: Text(
                                    label,
                                    style: labelStyle,
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                                if (showChevron(onTap)) ...[
                                  const SizedBox(width: 2),
                                  icon,
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          amount,
                          key: ValueKey(amountKey),
                          style: amountStyle,
                          textDirection: TextDirection.ltr,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );

          return Center(
            child: SizedBox(
              width: rowWidth,
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    card(
                      spentLabel,
                      spent,
                      'budget-companion-spent-amount',
                      onSpentTap,
                    ),
                    SizedBox(width: gap),
                    card(
                      budgetLabel,
                      budget,
                      'budget-companion-budget-amount',
                      onBudgetTap,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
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
    required this.center,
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
  final Widget? center;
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
      center: widget.center,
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
    this.glowColor,
  });

  final double value;
  final Color color;
  final Color backgroundColor;
  final double strokeWidth;
  final double width;
  final double? height;
  final Widget? center;

  /// Optional halo painted beneath the active arc; omitted when null.
  final Color? glowColor;

  @override
  Widget build(BuildContext context) {
    final arcHeight = height ?? (width + strokeWidth) / 2;
    final paintHeight = arcHeight + _gaugeArcExtension(arcHeight, strokeWidth);
    final contentInset = (width - _gaugeContentWidth(width, strokeWidth)) / 2;
    return SizedBox(
      width: width,
      height: paintHeight,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          Skeleton.shade(
            child: CustomPaint(
              size: Size(width, paintHeight),
              painter: _BudgetGaugePainter(
                progress: value,
                color: color,
                backgroundColor: backgroundColor,
                strokeWidth: strokeWidth,
                arcHeight: arcHeight,
                glowColor: glowColor,
              ),
            ),
          ),
          if (center != null)
            Positioned(
              top: 0,
              height: 2 * arcHeight - _budgetGaugeArcGeometryStrokeWidth,
              left: contentInset,
              right: contentInset,
              child: Center(child: center),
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
    required this.arcHeight,
    this.glowColor,
  });

  final double progress;
  final Color color;
  final Color backgroundColor;
  final double strokeWidth;
  final double arcHeight;
  final Color? glowColor;

  @override
  void paint(Canvas canvas, Size size) {
    // Keep the arc path on its original geometry while allowing the visible
    // stroke to grow independently.
    const geometryStrokeWidth = _budgetGaugeArcGeometryStrokeWidth;
    final radius = (size.width - geometryStrokeWidth) / 2;
    if (radius <= 0) return;

    final center = Offset(size.width / 2, arcHeight - geometryStrokeWidth / 2);
    final rect = Rect.fromCenter(
      center: center,
      width: radius * 2,
      height: (arcHeight - geometryStrokeWidth) * 2,
    );

    final bgPaint = Paint()
      ..color = backgroundColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      rect,
      _budgetGaugeStartAngle,
      _budgetGaugeSweepAngle,
      false,
      bgPaint,
    );

    if (progress > 0) {
      final sweepAngle = progress.clamp(0.0, 1.0) * _budgetGaugeSweepAngle;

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
        canvas.drawArc(
          rect,
          _budgetGaugeStartAngle,
          sweepAngle,
          false,
          glowPaint,
        );
      }

      final progressPaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        rect,
        _budgetGaugeStartAngle,
        sweepAngle,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BudgetGaugePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.arcHeight != arcHeight ||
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
    this.currency = 'USD',
  });

  final HomePeriodMode mode;
  final DateTime? selectedDate;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: Skeletonizer(
          effect: ShimmerEffect(
            baseColor: colors.skeletonBase,
            highlightColor: colors.skeletonHighlight,
          ),
          child: _SummaryValues(
            summary: const BudgetCompanionSummary(spent: 400, budget: 700),
            currency: currency,
            mode: mode,
            selectedDate: selectedDate,
            accent: colors.skeletonBase,
            onBudgetTap: () {},
            isSkeleton: true,
          ),
        ),
      ),
    );
  }
}
