import 'package:flutter/material.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';

class MonekoDisclosureRow extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback? onTap;
  final bool isFirst;
  final bool isLast;
  final bool multiline;
  final bool isValuePlaceholder;
  final IconData? trailingIcon;
  final Widget? valueContent;

  const MonekoDisclosureRow({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.isFirst = false,
    this.isLast = false,
    this.multiline = false,
    this.isValuePlaceholder = false,
    this.trailingIcon = Icons.chevron_right,
    this.valueContent,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isEnabled = onTap != null;
    final isLargeText = MonekoTextScale.isAtLeast(context, 1.5);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.vertical(
        top: isFirst ? const Radius.circular(12) : Radius.zero,
        bottom: isLast ? const Radius.circular(12) : Radius.zero,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 16.0),
        child: isLargeText
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      color: isEnabled
                          ? colorScheme.onSurface
                          : colorScheme.onSurface.withValues(alpha: 0.4),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child:
                            valueContent ??
                            Text(
                              value,
                              maxLines: 6,
                              overflow: TextOverflow.visible,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w400,
                                color: isValuePlaceholder || !isEnabled
                                    ? colorScheme.onSurface.withValues(
                                        alpha: 0.4,
                                      )
                                    : colorScheme.onSurface.withValues(
                                        alpha: 0.6,
                                      ),
                              ),
                            ),
                      ),
                      if (isEnabled && trailingIcon != null) ...[
                        const SizedBox(width: 8),
                        Icon(
                          trailingIcon,
                          size: 20,
                          color: colorScheme.onSurface.withValues(alpha: 0.2),
                        ),
                      ],
                    ],
                  ),
                ],
              )
            : Row(
                crossAxisAlignment: multiline
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      color: isEnabled
                          ? colorScheme.onSurface
                          : colorScheme.onSurface.withValues(alpha: 0.4),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child:
                        valueContent ??
                        Text(
                          value,
                          textAlign: TextAlign.end,
                          maxLines: multiline ? 3 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w400,
                            color: isValuePlaceholder || !isEnabled
                                ? colorScheme.onSurface.withValues(alpha: 0.4)
                                : colorScheme.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                  ),
                  if (isEnabled && trailingIcon != null) ...[
                    const SizedBox(width: 8),
                    Icon(
                      trailingIcon,
                      size: 20,
                      color: colorScheme.onSurface.withValues(alpha: 0.2),
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}
