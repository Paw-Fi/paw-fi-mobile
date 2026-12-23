import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/utils/amount_input_formatter.dart';

/// Shared building blocks for the Pocket editor sheet. Every surface shares one
/// radius, one fill and the same left/right edges, and rows are separated by
/// space or a single hairline, never by a border around each row.
const double pocketEditorFieldMinHeight = 52;
const double pocketEditorFieldRadius = 12;

/// The fill, radius and shadow of `CustomTextField`, shared by every surface.
BoxDecoration pocketEditorSurfaceDecoration(ColorScheme colorScheme) {
  return BoxDecoration(
    color: colorScheme.sheetElementBackground,
    borderRadius: BorderRadius.circular(pocketEditorFieldRadius),
    boxShadow: [
      BoxShadow(
        color: colorScheme.homeCardShadow,
        blurRadius: 6,
        offset: const Offset(0, 1),
      ),
    ],
  );
}

/// The small caption above a field.
class PocketEditorFieldLabel extends StatelessWidget {
  const PocketEditorFieldLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: colorScheme.mutedForeground,
      ),
    );
  }
}

/// A filled, borderless single row, the same surface as `CustomTextField`.
class PocketEditorFieldSurface extends StatelessWidget {
  const PocketEditorFieldSurface({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final surface = Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: pocketEditorFieldMinHeight),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      alignment: AlignmentDirectional.centerStart,
      decoration: pocketEditorSurfaceDecoration(colorScheme),
      child: child,
    );
    if (onTap == null) return surface;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: surface,
    );
  }
}

/// One surface holding several settings rows separated by inset hairlines.
class PocketEditorGroup extends StatelessWidget {
  const PocketEditorGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      decoration: pocketEditorSurfaceDecoration(colorScheme),
      child: Column(
        children: [
          for (var index = 0; index < children.length; index++) ...[
            if (index > 0) const PocketEditorDivider(),
            children[index],
          ],
        ],
      ),
    );
  }
}

class PocketEditorDivider extends StatelessWidget {
  const PocketEditorDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Divider(
      height: 1,
      thickness: 1,
      indent: 16,
      color: colorScheme.border,
    );
  }
}

/// A yes/no setting row. The title and description never change with the
/// value; only the switch does. Tapping the row toggles it. [infoMessage]
/// moves longer explanations behind a small tap-to-read hint.
class PocketEditorSwitchRow extends StatelessWidget {
  const PocketEditorSwitchRow({
    super.key,
    required this.title,
    this.description,
    required this.value,
    required this.onChanged,
    this.infoMessage,
  });

  final String title;
  final String? description;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? infoMessage;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return MergeSemantics(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: pocketEditorFieldMinHeight,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: colorScheme.foreground,
                              ),
                            ),
                          ),
                          if (infoMessage != null) _InfoTip(infoMessage!),
                        ],
                      ),
                      if (description != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          description!,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.3,
                            color: colorScheme.mutedForeground,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                AdaptiveSwitch(value: value, onChanged: onChanged),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A label on the left and an inline editable value on the right, so a number
/// takes one line instead of a label, a field and a hint.
class PocketEditorValueRow extends StatelessWidget {
  const PocketEditorValueRow({
    super.key,
    required this.label,
    required this.controller,
    required this.hint,
    required this.symbol,
    required this.currency,
    required this.keyboardType,
    this.infoMessage,
  });

  final String label;
  final TextEditingController controller;
  final String hint;
  final String symbol;
  final String currency;
  final TextInputType keyboardType;
  final String? infoMessage;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final valueStyle = TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w500,
      color: colorScheme.foreground,
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: pocketEditorFieldMinHeight),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.foreground,
                      ),
                    ),
                  ),
                  if (infoMessage != null) _InfoTip(infoMessage!),
                ],
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 100,
              child: TextField(
                controller: controller,
                keyboardType: keyboardType,
                inputFormatters: [AmountInputFormatter(currency)],
                style: valueStyle,
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: colorScheme.surface.withValues(alpha: 0.0),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  hintText: hint,
                  hintStyle: valueStyle.copyWith(
                    fontWeight: FontWeight.w400,
                    color: colorScheme.mutedForeground,
                  ),
                  prefixText: symbol,
                  prefixStyle: valueStyle,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoTip extends StatelessWidget {
  const _InfoTip(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: message,
      triggerMode: TooltipTriggerMode.tap,
      showDuration: const Duration(seconds: 6),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Icon(
          Icons.info_outline_rounded,
          size: 16,
          color: colorScheme.mutedForeground,
        ),
      ),
    );
  }
}
