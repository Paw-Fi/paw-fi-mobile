import 'dart:async';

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
import 'package:moneko/shared/widgets/moneko_rich_text.dart';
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
    // Apple Pay on iPhone, notifications of bank apps on Android.
    final isIOS = defaultTargetPlatform == TargetPlatform.iOS;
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
        image: isIOS
            ? 'lib/assets/images/onboarding/intro5.webp'
            : 'lib/assets/images/onboarding/intro5_android.webp',
        title: l10n.onboardingIntroSlide5Title,
        body: isIOS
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
            fontWeight: FontWeight.w400,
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
                bottom: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    28,
                    44,
                    28,
                    36 + MediaQuery.paddingOf(context).bottom,
                  ),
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
                            maxImageHeight: height * 0.51,
                            title: slides[index].title,
                            body: slides[index].body,
                          ),
                        ),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (var i = 0; i < slides.length; i++)
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 300),
                              margin: const EdgeInsets.symmetric(horizontal: 4),
                              height: 8,
                              width: i == current.value ? 18 : 8,
                              decoration: BoxDecoration(
                                color: i == current.value
                                    ? colorScheme.primary
                                    : colorScheme.border.withValues(alpha: 0.3),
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
            ],
          ),
        ),
      ),
    );
  }
}

/// A picture that fades out at its bottom, with its text crossing onto the
/// faded part, together in the middle of the free space.
class _IntroSlide extends StatelessWidget {
  const _IntroSlide({
    required this.heading,
    required this.image,
    required this.maxImageHeight,
    required this.title,
    required this.body,
  });

  /// The pictures are transparent from here down. Cutting them higher would cut
  /// off the fade; lower, the last one shows a text drawn into it.
  static const _imageAspect = 548 / 582;

  /// How much of the picture is above the text.
  static const _imageShareAboveText = 0.86;

  final Widget? heading;
  final String image;
  final double maxImageHeight;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final background = colorScheme.appBackground;
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (heading != null) heading!,
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: maxImageHeight * _imageAspect,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.topCenter,
                    heightFactor: _imageShareAboveText,
                    child: AspectRatio(
                      aspectRatio: _imageAspect,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(24),
                        child: DecoratedBox(
                          position: DecorationPosition.foreground,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                background.withValues(alpha: 0),
                                background.withValues(alpha: 0),
                                background,
                              ],
                              stops: const [0, 0.6, 0.92],
                            ),
                          ),
                          child: Image.asset(
                            image,
                            fit: BoxFit.cover,
                            alignment: Alignment.topCenter,
                            excludeFromSemantics: true,
                            gaplessPlayback: true,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MonekoRichText(
                          text: title,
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
            ),
          ],
        ),
      ),
    );
  }
}
