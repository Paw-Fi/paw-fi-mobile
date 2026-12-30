import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:moneko/core/theme/app_theme.dart';

/// The app background with the onboarding artwork in two opposite corners,
/// behind [child].
///
/// Use it as the whole body of a page. The artwork is placed on the screen, not
/// on the space above the keyboard, so it stays still while the user types.
class OnboardingBackdrop extends StatelessWidget {
  const OnboardingBackdrop({super.key, this.child});

  final Widget? child;

  static const _topAspect = 1000 / 1200;
  static const _bottomAspect = 600 / 1200;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = theme.brightness == Brightness.dark ? 'dark' : 'light';
    final screen = MediaQuery.sizeOf(context);
    // Both limits keep the artwork off the headings on small and wide screens.
    final height = math.min(
      screen.width * 0.51 / _topAspect,
      screen.height * 0.285,
    );
    return Material(
      color: theme.colorScheme.appBackground,
      child: Stack(
        fit: StackFit.expand,
        children: [
          PositionedDirectional(
            start: 0,
            top: 0,
            width: height * _topAspect,
            height: height,
            child: _Artwork('onboarding-top-$name.webp'),
          ),
          PositionedDirectional(
            end: 0,
            top: screen.height - height,
            width: height * _bottomAspect,
            height: height,
            child: _Artwork('onboarding-bottom-$name.webp'),
          ),
          if (child != null) child!,
        ],
      ),
    );
  }
}

class _Artwork extends StatelessWidget {
  const _Artwork(this.file);

  final String file;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Image.asset(
      'lib/assets/images/onboarding/$file',
      fit: BoxFit.fill,
      // Mirrored for right-to-left languages.
      matchTextDirection: true,
      excludeFromSemantics: true,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      frameBuilder: (context, image, frame, wasLoaded) =>
          wasLoaded || MediaQuery.disableAnimationsOf(context)
          ? image
          : AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
              child: image,
            ),
    ),
  );
}
