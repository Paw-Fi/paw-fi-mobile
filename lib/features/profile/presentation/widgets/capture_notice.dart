import 'package:flutter/material.dart';
import 'package:moneko/core/theme/app_theme.dart';

/// Why capture does not work although it is switched on, and what helps.
class CaptureNotice extends StatelessWidget {
  const CaptureNotice({
    super.key,
    required this.text,
    required this.action,
    required this.onTap,
    this.padding = const EdgeInsets.all(12),
    this.borderRadius,
  });

  final String text;
  final String action;
  final VoidCallback onTap;
  final EdgeInsets padding;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: colorScheme.warning.withValues(alpha: isDark ? 0.1 : 0.05),
        borderRadius: borderRadius,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline_rounded,
            color: colorScheme.warning,
            size: 18,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark
                        ? colorScheme.foreground
                        : colorScheme.foreground.withValues(alpha: 0.8),
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 6),
                GestureDetector(
                  onTap: onTap,
                  behavior: HitTestBehavior.opaque,
                  child: Text(
                    action,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
