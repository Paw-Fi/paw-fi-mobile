import 'package:flutter/material.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';

class SpaceVisibilitySelectorCard extends StatelessWidget {
  const SpaceVisibilitySelectorCard({
    super.key,
    required this.isSharedSpace,
    required this.onChanged,
    this.forCreation = false,
    this.sharedSettings,
    this.enabled = true,
  });

  final bool isSharedSpace;
  final ValueChanged<bool>? onChanged;
  final bool forCreation;
  final Widget? sharedSettings;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final canChange = enabled && onChanged != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            forCreation ? l10n.chooseYourSpace : l10n.whoCanSeeAndAddExpense,
            style:
                (forCreation
                        ? theme.textTheme.headlineMedium
                        : theme.textTheme.titleMedium)
                    ?.copyWith(
                      color: theme.colorScheme.foreground,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.75,
                    ),
          ),
        ),
        const SizedBox(height: 12),
        RadioGroup<bool>(
          groupValue: isSharedSpace,
          onChanged: (value) {
            if (canChange && value != null) onChanged?.call(value);
          },
          child: Column(
            children: [
              _SpaceOption(
                isShared: false,
                selected: !isSharedSpace,
                enabled: canChange,
                icon: Icons.lock_outline_rounded,
                title: l10n.privateSpace,
                description: forCreation
                    ? l10n.createSpacePrivateSubtitle
                    : l10n.justMyself,
                outline: forCreation,
              ),
              SizedBox(height: forCreation ? 8 : 4),
              _SpaceOption(
                isShared: true,
                selected: isSharedSpace,
                enabled: canChange,
                icon: Icons.group_outlined,
                title: l10n.sharedSpace,
                description: forCreation
                    ? l10n.createSpaceSharedSubtitle
                    : l10n.allGroupMembers,
                outline: forCreation,
                settings: sharedSettings,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SpaceOption extends StatelessWidget {
  const _SpaceOption({
    required this.isShared,
    required this.selected,
    required this.enabled,
    required this.icon,
    required this.title,
    required this.description,
    required this.outline,
    this.settings,
  });

  final bool isShared;
  final bool selected;
  final bool enabled;
  final IconData icon;
  final String title;
  final String description;
  final bool outline;
  final Widget? settings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );

    const startPadding = 16.0;
    const leadingWidth = 28.0;
    const titleGap = 14.0;
    final tile = Material(
      type: MaterialType.transparency,
      child: RadioListTile<bool>.adaptive(
        value: isShared,
        enabled: enabled,
        shape: shape,
        controlAffinity: ListTileControlAffinity.trailing,
        contentPadding: const EdgeInsetsDirectional.fromSTEB(
          startPadding,
          5,
          6,
          5,
        ),
        horizontalTitleGap: titleGap,
        minLeadingWidth: leadingWidth,
        minTileHeight: 68,
        activeColor: colors.primary,
        secondary: Icon(
          icon,
          size: 27,
          color: selected ? colors.primary : colors.foreground,
        ),
        title: Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            color: colors.foreground,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(
          description,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.mutedForeground,
          ),
        ),
      ),
    );

    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      decoration: ShapeDecoration(
        shape: outline
            ? shape.copyWith(
                side: BorderSide(
                  color: selected
                      ? colors.primary.withValues(alpha: 0.48)
                      : colors.controlBorder,
                ),
              )
            : shape,
        color: selected
            ? colors.selectedStateBackground
            : colors.surface.withValues(alpha: 0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          tile,
          if (settings case final content?)
            Padding(
              padding: const EdgeInsetsDirectional.only(
                start: startPadding + leadingWidth + titleGap,
                end: startPadding,
              ),
              child: content,
            ),
        ],
      ),
    );
  }
}
