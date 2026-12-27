import 'dart:async';
import 'dart:math' as math;

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:moneko/shared/widgets/status_bar_overlay_region.dart';

/// What Moneko does, in a few pictures: the first start on this phone. Its last
/// button leads to "What brings you to Moneko?".
class OnboardingIntroPage extends HookConsumerWidget {
  const OnboardingIntroPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final controller = usePageController();
    final current = useState(0);
    final slides = [
      (
        image: 'lib/assets/images/onboarding/intro1.webp',
        title: l10n.onboardingIntroCarouselSlide1Title,
        body: l10n.onboardingIntroCarouselSlide1Body,
      ),
      (
        image: 'lib/assets/images/onboarding/intro2.webp',
        title: l10n.onboardingIntroCarouselSlide2Title,
        body: l10n.onboardingIntroCarouselSlide2Body,
      ),
      (
        image: 'lib/assets/images/onboarding/intro3.webp',
        title: l10n.onboardingIntroCarouselSlide3Title,
        body: l10n.onboardingIntroCarouselSlide3Body,
      ),
      (
        image: 'lib/assets/images/onboarding/intro4.webp',
        title: l10n.onboardingIntroCarouselSlide4Title,
        body: l10n.onboardingIntroCarouselSlide4Body,
      ),
      (
        image: 'lib/assets/images/onboarding/intro5.webp',
        title: l10n.onboardingIntroSlide5Title,
        body: defaultTargetPlatform == TargetPlatform.iOS
            ? l10n.onboardingIntroSlide5AppleBody
            : l10n.onboardingIntroSlide5AndroidBody,
      ),
    ];

    Future<void> next() async {
      final page = current.value + 1;
      if (page < slides.length) {
        if (MediaQuery.disableAnimationsOf(context)) {
          controller.jumpToPage(page);
        } else {
          await controller.animateToPage(
            page,
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeInOut,
          );
        }
        return;
      }
      await markOnboardingIntroSeen(ref.read(sharedPreferencesProvider));
      if (context.mounted) context.go(onboardingIntentLocation);
    }

    final height = MediaQuery.sizeOf(context).height;
    final textScaler = MediaQuery.textScalerOf(context);
    // Large type on a small phone leaves no room for a fixed heading, so there
    // it scrolls with the slide.
    final hasRoomForHeading = height / textScaler.scale(1) >= 600;
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            l10n.onboardingIntroCarouselTitle,
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              color: colorScheme.foreground,
              height: 1.15,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          l10n.onboardingIntroCarouselSubtitle,
          style: TextStyle(
            fontSize: 15,
            color: colorScheme.mutedForeground,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 16),
      ],
    );

    return StatusBarOverlayRegion(
      child: AdaptiveScaffold(
        appBar: null,
        body: Material(
          color: colorScheme.appBackground,
          child: Stack(
            children: [
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SvgPicture.asset(
                  'lib/assets/images/paywall/background-gradient.svg',
                  width: MediaQuery.sizeOf(context).width,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                ),
              ),
              SafeArea(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(28, 44, 28, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (hasRoomForHeading) heading,
                          Expanded(
                            child: PageView.builder(
                              controller: controller,
                              physics: const BouncingScrollPhysics(),
                              onPageChanged: (page) => current.value = page,
                              itemCount: slides.length,
                              itemBuilder: (context, index) => _IntroSlide(
                                heading: hasRoomForHeading ? null : heading,
                                image: slides[index].image,
                                imageHeight: math.min(320, height * 0.38),
                                title: slides[index].title,
                                body: slides[index].body,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              for (var i = 0; i < slides.length; i++)
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 300),
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  height: 8,
                                  width: i == current.value ? 18 : 8,
                                  decoration: BoxDecoration(
                                    color: i == current.value
                                        ? colorScheme.primary
                                        : colorScheme.border.withValues(
                                            alpha: 0.3,
                                          ),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            height: textScaler.scale(16) > 20 ? null : 52,
                            child: PrimaryAdaptiveButton(
                              onPressed: () => unawaited(next()),
                              child: Text(l10n.next),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IntroSlide extends StatelessWidget {
  const _IntroSlide({
    required this.heading,
    required this.image,
    required this.imageHeight,
    required this.title,
    required this.body,
  });

  final Widget? heading;
  final String image;
  final double imageHeight;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (heading != null) heading!,
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Image.asset(
              image,
              height: imageHeight,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              excludeFromSemantics: true,
              gaplessPlayback: true,
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.5,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.foreground,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    fontWeight: FontWeight.w500,
                    color: colorScheme.mutedForeground,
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
