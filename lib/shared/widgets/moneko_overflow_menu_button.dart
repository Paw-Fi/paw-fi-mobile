import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

class MonekoOverflowMenuButton<T> extends StatelessWidget {
  const MonekoOverflowMenuButton({
    super.key,
    required this.items,
    required this.onSelected,
    this.icon,
    this.tint,
    this.size = 44,
    this.buttonStyle = PopupButtonStyle.glass,
  });

  final List<AdaptivePopupMenuEntry> items;
  final void Function(int index, AdaptivePopupMenuItem<T> item) onSelected;
  final dynamic icon;
  final Color? tint;
  final double size;
  final PopupButtonStyle buttonStyle;

  @override
  Widget build(BuildContext context) {
    final menuItems = List<AdaptivePopupMenuEntry>.unmodifiable(items);
    // The Material fallback resolves a selected index against its current
    // items. Dispose its button when the actions behind those indices change.
    return KeyedSubtree(
      key: _OverflowActionsKey<T>([
        for (final item in menuItems)
          if (item is AdaptivePopupMenuItem<T>)
            (item.value, item.label, item.enabled, item.isDestructive)
          else
            null,
      ]),
      child: Builder(
        builder: (menuContext) => AdaptivePopupMenuButton.icon<T>(
          icon: icon ??
              (PlatformInfo.isIOS26OrHigher()
                  ? 'ellipsis.circle'
                  : Icons.more_horiz),
          items: menuItems,
          onSelected: (index, item) {
            if (menuContext.mounted) onSelected(index, item);
          },
          tint: tint,
          size: size,
          buttonStyle: buttonStyle,
        ),
      ),
    );
  }
}

class _OverflowActionsKey<T> extends LocalKey {
  const _OverflowActionsKey(this.actions);

  final List<(T?, String, bool, bool)?> actions;

  @override
  bool operator ==(Object other) =>
      other is _OverflowActionsKey<T> && listEquals(actions, other.actions);

  @override
  int get hashCode => Object.hashAll(actions);
}
