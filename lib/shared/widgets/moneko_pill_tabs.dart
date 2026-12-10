import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moneko/core/theme/app_theme.dart';

/// A single-select row of content-width pills.
///
/// [scrollable] lays the pills out on one horizontally scrolling line: labels
/// keep their natural width and font size, a pill that does not fit stays
/// partly visible at the edge as a scroll hint, and the selected pill scrolls
/// into view. Otherwise the pills wrap onto further lines.
class MonekoPillTabs extends StatefulWidget {
  const MonekoPillTabs({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
    this.scrollable = true,
    this.padding = EdgeInsets.zero,
    this.semanticLabel,
    this.keys,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool scrollable;
  final EdgeInsetsGeometry padding;

  /// Describes the group for screen readers.
  final String? semanticLabel;

  /// Optional keys for the individual pills, in label order.
  final List<Key>? keys;

  @override
  State<MonekoPillTabs> createState() => _MonekoPillTabsState();
}

class _MonekoPillTabsState extends State<MonekoPillTabs> {
  List<GlobalKey> _pillKeys = const [];

  @override
  void initState() {
    super.initState();
    _pillKeys = _createKeys();
    _revealSelected(animate: false);
  }

  @override
  void didUpdateWidget(MonekoPillTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.labels.length != widget.labels.length) {
      _pillKeys = _createKeys();
    }
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      _revealSelected(animate: true);
    }
  }

  List<GlobalKey> _createKeys() =>
      List.generate(widget.labels.length, (_) => GlobalKey());

  void _revealSelected({required bool animate}) {
    if (!widget.scrollable) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final index = widget.selectedIndex;
      if (!mounted || index < 0 || index >= _pillKeys.length) return;
      final pillContext = _pillKeys[index].currentContext;
      if (pillContext == null) return;
      final reduceMotion =
          MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      Scrollable.ensureVisible(
        pillContext,
        alignment: 0.5,
        duration: animate && !reduceMotion
            ? const Duration(milliseconds: 250)
            : Duration.zero,
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final pills = [
      for (var index = 0; index < widget.labels.length; index++)
        _Pill(
          key: _pillKeys[index],
          tapKey: widget.keys?[index],
          label: widget.labels[index],
          isSelected: index == widget.selectedIndex,
          wrapsLabel: !widget.scrollable,
          onTap: () {
            if (index == widget.selectedIndex) return;
            HapticFeedback.selectionClick();
            widget.onSelected(index);
          },
        ),
    ];

    final Widget content = widget.scrollable
        ? SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: widget.padding,
            child: Row(
              children: [
                for (var index = 0; index < pills.length; index++) ...[
                  if (index > 0) const SizedBox(width: 8),
                  pills[index],
                ],
              ],
            ),
          )
        : Padding(
            padding: widget.padding,
            child: Wrap(spacing: 8, runSpacing: 8, children: pills),
          );

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: widget.semanticLabel,
      child: content,
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    this.tapKey,
    required this.label,
    required this.isSelected,
    required this.wrapsLabel,
    required this.onTap,
  });

  final Key? tapKey;
  final String label;
  final bool isSelected;
  final bool wrapsLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: isSelected,
        inMutuallyExclusiveGroup: true,
        child: AnimatedContainer(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          decoration: ShapeDecoration(
            color: isSelected
                ? colorScheme.primary
                : colorScheme.muted.withValues(alpha: 0.12),
            shape: StadiumBorder(
              side: BorderSide(
                color: isSelected
                    ? colorScheme.primary
                    : colorScheme.border.withValues(alpha: 0.15),
              ),
            ),
          ),
          // The splash paints above the pill's fill.
          child: Material(
            type: MaterialType.transparency,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: tapKey,
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    // One weight for both states, so selecting never shifts
                    // the row.
                    child: Text(
                      label,
                      maxLines: wrapsLabel ? null : 1,
                      softWrap: wrapsLabel,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: isSelected
                            ? colorScheme.onPrimary
                            : colorScheme.mutedForeground,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
