import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';

class MonekoSegmentedControl extends StatelessWidget {
  const MonekoSegmentedControl({
    super.key,
    required this.labels,
    this.icons,
    required this.selectedIndex,
    required this.onValueChanged,
    this.height = 40,
    this.iconSize,
  });

  final List<String> labels;
  final List<IconData>? icons;
  final int selectedIndex;
  final ValueChanged<int> onValueChanged;
  final double height;
  final double? iconSize;

  bool get _usesIcons => icons != null && icons!.isNotEmpty;

  int get _segmentCount => _usesIcons ? icons!.length : labels.length;

  @override
  Widget build(BuildContext context) {
    final colorScheme = _resolveColorScheme(context);
    final isLargeText = MonekoTextScale.isAtLeast(context, 1.5);

    if (PlatformInfo.isIOS) {
      return _buildCupertinoSegmentedControl(colorScheme, isLargeText);
    }

    return _buildAndroidSegmentedControl(colorScheme, isLargeText);
  }

  ColorScheme _resolveColorScheme(BuildContext context) {
    return Theme.of(context).colorScheme;
  }

  Widget _buildCupertinoSegmentedControl(
    ColorScheme colorScheme,
    bool isLargeText,
  ) {
    return SizedBox(
      height: isLargeText ? height + 8 : height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (_segmentCount == 0) {
            return const SizedBox.shrink();
          }

          final segmentWidth = constraints.maxWidth / _segmentCount;

          return CupertinoSlidingSegmentedControl<int>(
            groupValue: selectedIndex,
            backgroundColor: colorScheme.muted,
            thumbColor: colorScheme.tabThumb,
            children: {
              for (int i = 0; i < _segmentCount; i++)
                i: SizedBox(
                  width: segmentWidth,
                  child: Center(
                    child: _buildSegmentContent(
                      colorScheme,
                      i,
                      isSelected: i == selectedIndex,
                      isLargeText: isLargeText,
                    ),
                  ),
                ),
            },
            onValueChanged: (value) {
              if (value == null) return;
              onValueChanged(value);
            },
          );
        },
      ),
    );
  }

  Widget _buildAndroidSegmentedControl(
    ColorScheme colorScheme,
    bool isLargeText,
  ) {
    return SizedBox(
      height: isLargeText ? height + 8 : height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (_segmentCount == 0) {
            return const SizedBox.shrink();
          }

          final segmentWidth = constraints.maxWidth / _segmentCount;
          final thumbLeft =
              segmentWidth * selectedIndex.clamp(0, _segmentCount - 1);

          return ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Stack(
              children: [
                Container(
                  color: colorScheme.muted,
                ),
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  left: thumbLeft,
                  top: 0,
                  bottom: 0,
                  child: Container(
                    width: segmentWidth,
                    decoration: BoxDecoration(
                      color: colorScheme.tabThumb,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (int i = 0; i < _segmentCount; i++)
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => onValueChanged(i),
                          child: Center(
                            child: _buildSegmentContent(
                              colorScheme,
                              i,
                              isSelected: i == selectedIndex,
                              isLargeText: isLargeText,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildSegmentContent(
    ColorScheme colorScheme,
    int index, {
    required bool isSelected,
    required bool isLargeText,
  }) {
    final color = isSelected
        ? colorScheme.tabSelectedForeground
        : colorScheme.tabUnselectedForeground;

    if (_usesIcons) {
      return Icon(
        icons![index],
        size: iconSize ?? 18,
        color: color,
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: isLargeText
          ? Text(
              labels[index],
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            )
          : FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                labels[index],
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
    );
  }
}
