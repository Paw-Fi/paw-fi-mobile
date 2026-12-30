import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// The switch at the end of a [MonekoSettingsTile] whose choice the server
/// keeps. It shows neither on nor off before the choice is known.
class SettingsSwitch extends StatelessWidget {
  const SettingsSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  /// Null while it is being read.
  final bool? value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(end: 16),
    child: AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: switch (value) {
        null => const _SwitchPlaceholder(),
        final value => AdaptiveSwitch(value: value, onChanged: onChanged),
      },
    ),
  );
}

/// Takes the room of the switch, which differs between the platforms.
class _SwitchPlaceholder extends StatelessWidget {
  const _SwitchPlaceholder();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Stack(
      alignment: Alignment.center,
      children: [
        const Visibility(
          visible: false,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: AdaptiveSwitch(value: false, onChanged: null),
        ),
        Skeletonizer(
          effect: ShimmerEffect(
            baseColor: colorScheme.skeletonBase,
            highlightColor: colorScheme.skeletonHighlight,
          ),
          child: const Bone(
            width: 48,
            height: 28,
            borderRadius: BorderRadius.all(Radius.circular(14)),
          ),
        ),
      ],
    );
  }
}
