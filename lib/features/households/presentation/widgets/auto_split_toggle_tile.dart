import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';

import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/l10n/l10n.dart';

class AutoSplitToggleTile extends StatelessWidget {
  const AutoSplitToggleTile({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.compact = false,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final description = compact
        ? l10n.createSpaceAutoSplitSubtitle
        : (value ? l10n.autoSplitDescriptionOn : l10n.autoSplitDescriptionOff);
    final supportingText = Text(
      description,
      style: TextStyle(
        fontSize: compact ? 12 : 13,
        height: 1.4,
        color: colorScheme.mutedForeground,
      ),
    );

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: enabled ? () => onChanged(!value) : null,
        borderRadius: BorderRadius.circular(compact ? 8 : 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: compact
                ? const EdgeInsets.only(top: 8, bottom: 16)
                : const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: compact
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.autoSplit,
                        style: TextStyle(
                          fontSize: compact ? 14 : 16,
                          fontWeight: FontWeight.w600,
                          color: colorScheme.foreground,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 4),
                      if (MediaQuery.disableAnimationsOf(context))
                        supportingText
                      else
                        AnimatedSize(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeInOut,
                          child: supportingText,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Padding(
                  padding: EdgeInsets.only(top: compact ? 0 : 4),
                  child: AdaptiveSwitch(
                    value: value,
                    onChanged: enabled ? onChanged : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
