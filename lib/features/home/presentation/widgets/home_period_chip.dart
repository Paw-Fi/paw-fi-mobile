import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/core/utils/date_formatter.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';
import 'package:moneko/features/home/presentation/state/home_period_strip_provider.dart';
import 'package:moneko/features/home/presentation/widgets/home_period_selector.dart';
import 'package:moneko/shared/widgets/date_period_selector.dart';

/// Names Home's selected period in the top bar while the period strip is
/// scrolled away. A tap opens the strip over the page, or closes it again.
class HomePeriodChip extends ConsumerWidget {
  const HomePeriodChip({super.key, required this.maxWidth});

  final double maxWidth;

  static const double _ringSize = 24;
  static const double _ringGap = 7;
  static const double _ringInset = 8;
  static const double _textInset = 13;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userId = ref.watch(homePeriodActiveUserIdProvider);
    if (userId.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final selection = ref.watch(homePeriodSelectionProvider(userId));
    final date = selection.selectedDate;
    final isMonthly = selection.mode == HomePeriodMode.monthly;
    final status = isMonthly
        ? watchHomePeriodRingStatus(ref, colors, date)
        : null;
    final isReopened = ref.watch(
      homePeriodStripProvider.select(
        (state) => state == HomePeriodStripState.reopened,
      ),
    );
    final labels = isMonthly
        ? [
            formatLocalizedMonthYear(context, date),
            formatLocalizedMonthYear(context, date, abbreviated: true),
          ]
        : [formatLocalizedDate(context, date, includeYear: true)];
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 240);
    final textStyle = DefaultTextStyle.of(context).style.merge(
      TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: colors.foreground,
      ),
    );

    return MonekoTextScale(
      mode: MonekoTextScaling.compact,
      child: Builder(
        builder: (context) {
          double widthOf(String label) =>
              _measure(context, label, textStyle).width;
          const ringWidth = _ringInset + _ringSize + _ringGap + _textInset;
          // A name may shrink slightly before it gives way to a shorter one.
          bool fits(String label, double room) =>
              widthOf(label) * (label == labels.first ? 1 : 0.85) <= room;
          final besideRing = status == null
              ? null
              : labels
                    .where((label) => fits(label, maxWidth - ringWidth))
                    .firstOrNull;
          // The period matters more than the ring where both don't fit.
          final showsRing = besideRing != null;
          final label =
              besideRing ??
              labels.firstWhere(
                (label) => fits(label, maxWidth - 2 * _textInset),
                orElse: () => formatLocalizedNumericDate(
                  context,
                  date,
                  includeDay: !isMonthly,
                ),
              );

          return Semantics(
            button: true,
            expanded: isReopened,
            label: labels.first,
            value: status?.percentage == null ? null : '${status!.percentage}%',
            excludeSemantics: true,
            onTap: () => _toggle(ref),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _toggle(ref),
              child: AnimatedContainer(
                duration: duration,
                curve: Curves.easeOutCubic,
                height: 40,
                constraints: BoxConstraints(maxWidth: maxWidth),
                padding: EdgeInsetsDirectional.only(
                  start: showsRing ? _ringInset : _textInset,
                  end: _textInset,
                ),
                decoration: BoxDecoration(
                  color: isReopened
                      ? colors.periodSelectedSurface
                      : colors.cardSurface,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: AnimatedSize(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  alignment: AlignmentDirectional.centerStart,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (showsRing) ...[
                        _PeriodRing(status: status!, duration: duration),
                        const SizedBox(width: _ringGap),
                      ],
                      Flexible(
                        child: AnimatedSwitcher(
                          duration: duration,
                          layoutBuilder: (current, previous) => Stack(
                            alignment: AlignmentDirectional.centerStart,
                            children: [
                              // A name on its way out must not hold the width.
                              for (final name in previous)
                                Positioned.fill(child: name),
                              ?current,
                            ],
                          ),
                          child: FittedBox(
                            key: ValueKey(label),
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(
                              label,
                              maxLines: 1,
                              softWrap: false,
                              style: textStyle,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _toggle(WidgetRef ref) {
    final strip = ref.read(homePeriodStripProvider.notifier);
    // The chip is on its way out: the strip is already back in the page.
    if (strip.state == HomePeriodStripState.inPage) return;
    HapticFeedback.selectionClick();
    strip.state = strip.state == HomePeriodStripState.reopened
        ? HomePeriodStripState.folded
        : HomePeriodStripState.reopened;
  }

  static Size _measure(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final size = painter.size;
    painter.dispose();
    return size;
  }
}

class _PeriodRing extends StatelessWidget {
  const _PeriodRing({required this.status, required this.duration});

  final DatePeriodRingStatus status;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final track = Theme.of(context).colorScheme.periodRingTrack;
    return SizedBox.square(
      dimension: HomePeriodChip._ringSize,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: status.color),
          duration: duration,
          builder: (context, color, _) => TweenAnimationBuilder<double>(
            tween: Tween(end: status.progress.clamp(0.0, 1.0)),
            duration: duration,
            curve: Curves.easeOutCubic,
            builder: (context, progress, _) => CircularProgressIndicator(
              value: progress,
              strokeWidth: 3,
              strokeCap: StrokeCap.round,
              color: color,
              backgroundColor: track,
            ),
          ),
        ),
      ),
    );
  }
}
