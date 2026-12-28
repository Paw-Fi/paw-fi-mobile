import 'dart:math' as math;

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/onboarding/presentation/widgets/moneko_guide.dart';
import 'package:moneko/features/onboarding/presentation/widgets/onboarding_backdrop.dart';
import 'package:moneko/shared/widgets/status_bar_overlay_region.dart';

/// One first-run screen: a graphic or Moneko speaking, one heading, its content
/// and the actions.
///
/// The graphic keeps one size per screen height, so it never moves while the
/// content below it changes. The actions stay in reach below the scrolling
/// content, unless large type on a small phone leaves no room for both; then
/// they follow it.
class OnboardingPageFrame extends StatelessWidget {
  const OnboardingPageFrame({
    super.key,
    this.image,
    this.guide,
    required this.title,
    this.body,
    this.children = const [],
    this.actions = const [],
    this.onBack,
  }) : assert((image == null) != (guide == null));

  /// Asset path; decorative, because [title] says the same in words.
  final String? image;

  /// Takes the place of [image].
  final MonekoGuide? guide;
  final String title;
  final String? body;
  final List<Widget> children;
  final List<Widget> actions;
  final VoidCallback? onBack;

  static const _maxContentWidth = 520.0;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // The full height, not the part above the keyboard: the graphic must not
    // jump when a field takes focus.
    final imageHeight = math.min(
      156.0,
      MediaQuery.sizeOf(context).height * 0.19,
    );

    final hasRoomForActions =
        MediaQuery.sizeOf(context).height /
            MediaQuery.textScalerOf(context).scale(1) >=
        480;
    final actionColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: actions,
    );

    return StatusBarOverlayRegion(
      child: AdaptiveScaffold(
        appBar: null,
        body: OnboardingBackdrop(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _maxContentWidth),
                child: Column(
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 56),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          8,
                          4,
                          16,
                          4,
                        ),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: onBack == null
                              ? null
                              : IconButton(
                                  onPressed: onBack,
                                  tooltip: context.l10n.back,
                                  icon: Icon(
                                    Icons.arrow_back_rounded,
                                    color: colorScheme.foreground,
                                  ),
                                ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                        children: [
                          if (guide case final guide?)
                            guide
                          else
                            SizedBox(
                              height: imageHeight,
                              child: Center(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(24),
                                  child: Image.asset(
                                    image!,
                                    height: imageHeight,
                                    fit: BoxFit.contain,
                                    excludeFromSemantics: true,
                                    gaplessPlayback: true,
                                  ),
                                ),
                              ),
                            ),
                          const SizedBox(height: 16),
                          Semantics(
                            header: true,
                            child: Text(
                              title,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.w700,
                                height: 1.15,
                                letterSpacing: -0.4,
                                color: colorScheme.foreground,
                              ),
                            ),
                          ),
                          if (body != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              body!,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 15,
                                height: 1.4,
                                color: colorScheme.mutedForeground,
                              ),
                            ),
                          ],
                          const SizedBox(height: 24),
                          ...children,
                          if (!hasRoomForActions) ...[
                            const SizedBox(height: 16),
                            actionColumn,
                          ],
                        ],
                      ),
                    ),
                    if (actions.isNotEmpty && hasRoomForActions)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                        child: actionColumn,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A full-width choice with a short explanation.
class OnboardingChoiceTile extends StatelessWidget {
  const OnboardingChoiceTile({
    super.key,
    required this.icon,
    required this.label,
    this.hint,
    required this.onTap,
    this.isSelected = false,
  });

  final IconData icon;
  final String label;
  final String? hint;
  final VoidCallback? onTap;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        button: true,
        selected: isSelected,
        child: Material(
          color: isSelected
              ? colorScheme.primary.withValues(alpha: 0.12)
              : colorScheme.cardSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: isSelected
                  ? colorScheme.primary
                  : colorScheme.border.withValues(alpha: 0.4),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Icon(icon, size: 24, color: colorScheme.primary),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.foreground,
                          ),
                        ),
                        if (hint != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            hint!,
                            style: TextStyle(
                              fontSize: 13.5,
                              height: 1.35,
                              color: colorScheme.mutedForeground,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One editable value: its name, what it is set to, and a tap to change it.
class OnboardingValueRow extends StatelessWidget {
  const OnboardingValueRow({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.leading,
  });

  final String label;
  final String value;
  final VoidCallback onTap;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      child: Material(
        color: colorScheme.cardSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colorScheme.border.withValues(alpha: 0.4)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 15,
                        color: colorScheme.mutedForeground,
                      ),
                    ),
                  ),
                  Flexible(
                    flex: 2,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(width: 12),
                        if (leading != null) ...[
                          leading!,
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: Text(
                            value,
                            textAlign: TextAlign.end,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.foreground,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: colorScheme.mutedForeground,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Announces and shows an error next to its field, and closes up without one.
class OnboardingInlineError extends StatelessWidget {
  const OnboardingInlineError({super.key, required this.message});

  final String? message;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return AnimatedSize(
      duration: duration,
      alignment: Alignment.topCenter,
      child: message == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  message!,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.35,
                    color: Theme.of(context).colorScheme.destructive,
                  ),
                ),
              ),
            ),
    );
  }
}
