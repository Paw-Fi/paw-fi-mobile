import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/core/utils/date_formatter.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection.dart';

/// The shelf a period belongs to: its year for months, its month for days.
int datePeriodShelfKey(HomePeriodMode mode, DateTime period) =>
    mode == HomePeriodMode.monthly
    ? period.year
    : period.year * 12 + period.month;

/// Cards behind a strip of periods that tell apart periods with the
/// same name, such as March of two years. Each shelf is named once, and its
/// name stays in view for as long as any of its periods do.
///
/// Months need no shelf while every visible one is in the current year. Days
/// always have one: a day number alone never says which month it is in.
class DatePeriodShelves extends StatefulWidget {
  const DatePeriodShelves({
    super.key,
    required this.controller,
    required this.isPositioned,
    required this.itemExtent,
    required this.visibleItemCount,
    required this.itemCount,
    required this.periodAt,
    required this.mode,
    required this.now,
    required this.selectedPeriod,
  });

  /// Scrolls the periods that the shelves follow.
  final ScrollController controller;

  /// Whether [controller] has reached its first real position.
  final ValueListenable<bool> isPositioned;
  final double itemExtent;
  final int visibleItemCount;
  final int itemCount;
  final DateTime Function(int index) periodAt;
  final HomePeriodMode mode;
  final DateTime now;
  final DateTime selectedPeriod;

  static const double labelHeight = 20;

  /// Space between two shelves.
  static const double gap = 4;

  @override
  State<DatePeriodShelves> createState() => _DatePeriodShelvesState();
}

/// Consecutive visible periods of one shelf, in pixels from the strip's start.
typedef _ShelfSpan = ({
  int key,
  DateTime period,
  double start,
  double end,
  bool isLeading,
});

class _DatePeriodShelvesState extends State<DatePeriodShelves> {
  static const _gap = DatePeriodShelves.gap;
  static const _labelInset = 10.0;
  static const _minimumLabelInset = 3.0;

  // Labels are formatted and measured once, not on every scroll frame.
  final _labels = <(int, bool), List<String>>{};
  final _labelWidths = <String, double>{};
  late TextStyle _textStyle;
  late TextScaler _textScaler;
  late TextDirection _textDirection;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    Localizations.localeOf(context);
    _textStyle = DefaultTextStyle.of(
      context,
    ).style.merge(const TextStyle(fontSize: 11.5, height: 1.2));
    _textScaler = MediaQuery.textScalerOf(
      context,
    ).clamp(maxScaleFactor: MonekoTextScaling.compact.maxScaleFactor!);
    _textDirection = Directionality.of(context);
    _labels.clear();
    _labelWidths.clear();
  }

  @override
  void didUpdateWidget(covariant DatePeriodShelves oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode) _labels.clear();
  }

  /// Names of a shelf, longest first. Narrow shelves use a later one.
  List<String> _labelsFor(DateTime period, {required bool withYear}) {
    final key = datePeriodShelfKey(widget.mode, period);
    return _labels.putIfAbsent((key, withYear), () {
      if (widget.mode == HomePeriodMode.monthly) {
        return [formatLocalizedYear(context, period)];
      }
      final locale = Localizations.localeOf(context).toString();
      return [
        if (withYear) ...[
          formatLocalizedMonthYear(context, period),
          formatLocalizedMonthYear(context, period, abbreviated: true),
        ] else
          DateFormat.LLLL(locale).format(period),
        DateFormat.MMM(locale).format(period),
      ];
    });
  }

  double _widthOf(String label) => _labelWidths.putIfAbsent(label, () {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: _textStyle.copyWith(fontWeight: FontWeight.w800),
      ),
      textDirection: _textDirection,
      textScaler: _textScaler,
      maxLines: 1,
    )..layout();
    final width = painter.width.ceilToDouble();
    painter.dispose();
    return width;
  });

  List<_ShelfSpan> _visibleSpans() {
    final extent = widget.itemExtent;
    final offset = widget.controller.offset;
    final viewportWidth = extent * widget.visibleItemCount;
    final lastItem = widget.itemCount - 1;
    final first = (offset / extent).floor().clamp(0, lastItem);
    final last = (((offset + viewportWidth) / extent).ceil() - 1).clamp(
      first,
      lastItem,
    );

    final spans = <_ShelfSpan>[];
    for (var index = first; index <= last; index++) {
      final period = widget.periodAt(index);
      final key = datePeriodShelfKey(widget.mode, period);
      final start = math.max(0.0, index * extent - offset);
      final end = math.min(viewportWidth, (index + 1) * extent - offset);
      if (spans.isNotEmpty && spans.last.key == key) {
        final previous = spans.removeLast();
        spans.add((
          key: key,
          period: previous.period,
          start: previous.start,
          end: end,
          isLeading: previous.isLeading,
        ));
      } else {
        spans.add((
          key: key,
          period: period,
          start: start,
          end: end,
          isLeading: spans.isEmpty,
        ));
      }
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    // The periods name themselves in full to screen readers.
    return ExcludeSemantics(
      child: MonekoTextScale(
        mode: MonekoTextScaling.compact,
        child: AnimatedBuilder(
          animation: Listenable.merge([widget.controller, widget.isPositioned]),
          builder: (context, _) {
            if (!widget.isPositioned.value || !widget.controller.hasClients) {
              return const SizedBox.expand();
            }
            final spans = _visibleSpans();
            // A sliver of the next period, left by rounding, is not in view.
            final showsOtherYear = spans.any(
              (span) =>
                  span.period.year != widget.now.year &&
                  span.end - span.start > widget.itemExtent * 0.05,
            );
            final selectedKey = datePeriodShelfKey(
              widget.mode,
              widget.selectedPeriod,
            );
            return AnimatedOpacity(
              key: const ValueKey('date-period-shelves'),
              opacity: showsOtherYear || widget.mode == HomePeriodMode.daily
                  ? 1
                  : 0,
              duration: duration,
              curve: Curves.easeInOut,
              child: Stack(
                children: [
                  for (final span in spans)
                    if (span.end - span.start > _gap)
                      PositionedDirectional(
                        key: ValueKey(span.key),
                        start: span.start + _gap / 2,
                        width: span.end - span.start - _gap,
                        top: 0,
                        bottom: 0,
                        child: _buildShelf(
                          context,
                          span,
                          isSelected: span.key == selectedKey,
                          withYear: showsOtherYear,
                          duration: duration,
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

  Widget _buildShelf(
    BuildContext context,
    _ShelfSpan span, {
    required bool isSelected,
    required bool withYear,
    required Duration duration,
  }) {
    final colors = Theme.of(context).colorScheme;
    final width = span.end - span.start - _gap;
    final labels = _labelsFor(span.period, withYear: withYear);
    final label = labels.firstWhere(
      (label) => _widthOf(label) <= width - 2 * _labelInset,
      orElse: () => labels.last,
    );

    // The shortest name always fits above a single period.
    final isShortest = label == labels.last;
    final singleWidth = widget.itemExtent - _gap;
    final labelWidth = isShortest
        ? math.min(_widthOf(label), singleWidth - 2 * _minimumLabelInset)
        : _widthOf(label);
    final inset = isShortest
        ? math.min(_labelInset, (singleWidth - labelWidth) / 2)
        : _labelInset;
    // The name waits at the strip's start and leaves with its last period.
    final labelStart = span.isLeading
        ? math.min(inset, width - labelWidth - _minimumLabelInset)
        : inset;

    return Opacity(
      // A shelf grows out of the strip's edge instead of popping in.
      opacity: (width / 20).clamp(0.0, 1.0),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colors.cardSurface,
          borderRadius: BorderRadius.circular(16),
          boxShadow: colors.groupedCardShadows,
        ),
        child: Stack(
          children: [
            PositionedDirectional(
              start: labelStart,
              top: 4,
              height: DatePeriodShelves.labelHeight - 4,
              child: AnimatedSwitcher(
                duration: duration,
                layoutBuilder: (current, previous) => Stack(
                  alignment: AlignmentDirectional.centerStart,
                  children: [...previous, ?current],
                ),
                child: ConstrainedBox(
                  key: ValueKey(label),
                  constraints: BoxConstraints(maxWidth: labelWidth),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: AnimatedDefaultTextStyle(
                      duration: duration,
                      style: _textStyle.copyWith(
                        fontWeight: isSelected
                            ? FontWeight.w800
                            : FontWeight.w600,
                        color: isSelected
                            ? colors.foreground
                            : colors.mutedForeground,
                      ),
                      child: Text(label, maxLines: 1, softWrap: false),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
