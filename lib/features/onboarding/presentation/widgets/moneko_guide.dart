import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/onboarding/presentation/widgets/onboarding_backdrop.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

/// The part Moneko plays while speaking: a detective, a teacher, a gardener.
/// Each is an animation that loops and rests on its first frame when animations
/// are switched off.
enum MonekoMood {
  hello('hello'),
  welcome('welcome'),
  track('track'),
  join('join'),
  invite('invite'),
  budget('budget'),
  plan('plan'),
  home('home'),
  sharedBills('shared-bills'),
  subscriptions('subscriptions'),
  eatingOut('eating-out'),
  lifestyle('lifestyle'),
  goal('goal'),
  savings('savings'),
  making('making'),
  readyBudget('ready-budget'),
  readyTrack('ready-track'),
  readyImport('ready-import'),
  readySplit('ready-split');

  const MonekoMood(this._file);

  final String _file;

  String get image => 'lib/assets/mascots/guide/$_file.webp';
}

/// Moneko next to a speech bubble about the current page. A new [mood] or
/// [message] pops in.
class MonekoGuide extends StatelessWidget {
  const MonekoGuide({super.key, required this.mood, required this.message});

  final MonekoMood mood;
  final String message;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context).width < 360 ? 92.0 : 116.0;
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation.drive(_Clamped()),
        child: ScaleTransition(
          scale: animation.drive(Tween(begin: 0.9, end: 1)),
          child: child,
        ),
      ),
      child: _GuideRow(
        key: ValueKey((mood, message)),
        mood: mood,
        message: message,
        size: size,
      ),
    );
  }
}

class _GuideRow extends HookWidget {
  const _GuideRow({
    super.key,
    required this.mood,
    required this.message,
    required this.size,
  });

  final MonekoMood mood;
  final String message;
  final double size;

  @override
  Widget build(BuildContext context) {
    final speech = _useSpeech(message);
    return Row(
      children: [
        _MonekoPicture(mood: mood, size: size),
        const SizedBox(width: 4),
        Flexible(
          child: _SpeechBubble(message: message, speech: speech),
        ),
      ],
    );
  }
}

/// How far Moneko is in saying [message], from 0 to 1. It speaks once, when
/// the widget appears; without animations everything is said at once.
AnimationController _useSpeech(String message) {
  final isStill = MediaQuery.disableAnimationsOf(useContext());
  final speech = useAnimationController(
    duration: Duration(
      milliseconds: (message.characters.length * 32).clamp(600, 3200),
    ),
    initialValue: isStill ? 1 : 0,
  );
  useEffect(() {
    if (!isStill) speech.forward();
    return null;
  }, const []);
  return speech;
}

class _MonekoPicture extends StatelessWidget {
  const _MonekoPicture({required this.mood, required this.size});

  final MonekoMood mood;
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    mood.image,
    width: size,
    height: size,
    fit: BoxFit.contain,
    excludeFromSemantics: true,
    gaplessPlayback: true,
  );
}

/// [Curves.easeOutBack] goes past 1, which an opacity must not.
class _Clamped extends Animatable<double> {
  @override
  double transform(double t) => t.clamp(0, 1).toDouble();
}

/// Moneko floats up and says what happens next. Returns whether the user wants
/// to go on; tapping beside it or going back returns to the page.
Future<bool> showMonekoReaction(
  BuildContext context, {
  required MonekoMood mood,
  required String message,
}) async {
  final goesOn = await showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.8),
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 300),
    transitionBuilder: (_, animation, _, child) => FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: animation
            .drive(CurveTween(curve: Curves.easeOutBack))
            .drive(Tween(begin: const Offset(0, 0.3), end: Offset.zero)),
        child: child,
      ),
    ),
    pageBuilder: (context, _, _) =>
        _MonekoReaction(mood: mood, message: message),
  );
  return goesOn ?? false;
}

class _MonekoReaction extends HookWidget {
  const _MonekoReaction({required this.mood, required this.message});

  final MonekoMood mood;
  final String message;

  @override
  Widget build(BuildContext context) {
    final speech = _useSpeech(message);
    return SafeArea(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SpeechBubble(
                    message: message,
                    speech: speech,
                    isAbove: true,
                    fontSize: 17,
                  ),
                  const SizedBox(height: 14),
                  Center(child: _MonekoPicture(mood: mood, size: 190)),
                  const SizedBox(height: 20),
                  PrimaryAdaptiveButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: Text(context.l10n.onboardingGuideGo),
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

/// Moneko makes the plan. The plan itself is there at once; seeing it made shows
/// that it follows from the answers. Covers the page for [duration].
class MonekoMakingPlan extends StatelessWidget {
  const MonekoMakingPlan({super.key, required this.progress});

  static const duration = Duration(milliseconds: 4500);

  /// Runs from 0 to 1 in [duration].
  final Animation<double> progress;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final messages = [
      l10n.onboardingGuideMakingAnswers,
      l10n.onboardingGuideMakingPockets,
      l10n.onboardingGuideMakingAmounts,
    ];
    return BlockSemantics(
      child: OnboardingBackdrop(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      header: true,
                      liveRegion: true,
                      child: Text(
                        l10n.onboardingMakingPlanTitle,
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
                    const SizedBox(height: 28),
                    AnimatedBuilder(
                      animation: progress,
                      builder: (context, _) {
                        final said = (progress.value * messages.length)
                            .floor()
                            .clamp(0, messages.length - 1);
                        return Stack(
                          alignment: Alignment.bottomCenter,
                          children: [
                            // The longest one keeps Moneko in place.
                            for (final message in messages)
                              Visibility(
                                visible: false,
                                maintainState: true,
                                maintainAnimation: true,
                                maintainSize: true,
                                child: _SpeechBubble(
                                  message: message,
                                  speech: kAlwaysCompleteAnimation,
                                  isAbove: true,
                                  fontSize: 17,
                                ),
                              ),
                            _SaidAbove(
                              key: ValueKey(said),
                              message: messages[said],
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 14),
                    const Center(
                      child: _MonekoPicture(mood: MonekoMood.making, size: 210),
                    ),
                    const SizedBox(height: 28),
                    ExcludeSemantics(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: AnimatedBuilder(
                          animation: progress,
                          builder: (context, _) => LinearProgressIndicator(
                            value: Curves.easeInOut.transform(progress.value),
                            minHeight: 10,
                            backgroundColor: colorScheme.mutedForeground
                                .withValues(alpha: 0.25),
                            color: colorScheme.primary,
                          ),
                        ),
                      ),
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

class _SaidAbove extends HookWidget {
  const _SaidAbove({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => _SpeechBubble(
    message: message,
    speech: _useSpeech(message),
    isAbove: true,
    fontSize: 17,
  );
}

class _SpeechBubble extends StatelessWidget {
  const _SpeechBubble({
    required this.message,
    required this.speech,
    this.isAbove = false,
    this.fontSize = 15,
  });

  final String message;
  final Animation<double> speech;

  /// Above Moneko instead of beside.
  final bool isAbove;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: colorScheme.cardSurface,
        shape: _BubbleShape(
          isAbove: isAbove,
          side: BorderSide(color: colorScheme.border.withValues(alpha: 0.4)),
        ),
      ),
      child: Padding(
        padding: isAbove
            ? const EdgeInsets.fromLTRB(20, 16, 20, 16 + _BubbleShape.tail)
            : const EdgeInsetsDirectional.fromSTEB(
                14 + _BubbleShape.tail,
                12,
                14,
                12,
              ),
        child: AnimatedBuilder(
          animation: speech,
          builder: (context, _) {
            final said = _said(context);
            return Text.rich(
              TextSpan(
                text: said,
                children: [
                  // Takes its place from the start, so the bubble never grows
                  // and a screen reader gets the whole message.
                  TextSpan(
                    text: message.substring(said.length),
                    style: TextStyle(
                      color: colorScheme.foreground.withValues(alpha: 0),
                    ),
                  ),
                ],
              ),
              textAlign: isAbove ? TextAlign.center : TextAlign.start,
              style: TextStyle(
                fontSize: fontSize,
                height: 1.35,
                fontWeight: FontWeight.w500,
                color: colorScheme.foreground,
              ),
            );
          },
        ),
      ),
    );
  }

  /// Letter by letter, or word by word where letters join into each other.
  String _said(BuildContext context) {
    final letters = message.characters;
    final count = (letters.length * speech.value).ceil();
    if (count >= letters.length) return message;
    final said = letters.take(count).toString();
    return Directionality.of(context) == TextDirection.rtl
        ? said.substring(0, said.lastIndexOf(' ') + 1)
        : said;
  }
}

/// A rounded box whose tail points at Moneko.
class _BubbleShape extends ShapeBorder {
  const _BubbleShape({required this.isAbove, required this.side});

  static const tail = 9.0;

  final bool isAbove;
  final BorderSide side;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final isLeft = textDirection != TextDirection.rtl;
    final box = isAbove
        ? Rect.fromLTRB(rect.left, rect.top, rect.right, rect.bottom - tail)
        : isLeft
        ? Rect.fromLTRB(rect.left + tail, rect.top, rect.right, rect.bottom)
        : Rect.fromLTRB(rect.left, rect.top, rect.right - tail, rect.bottom);
    final center = box.center;
    final points = isAbove
        ? [
            Offset(center.dx - 11, box.bottom - 1),
            Offset(center.dx, rect.bottom),
            Offset(center.dx + 11, box.bottom - 1),
          ]
        : isLeft
        ? [
            Offset(box.left + 1, center.dy - 9),
            Offset(rect.left, center.dy),
            Offset(box.left + 1, center.dy + 9),
          ]
        : [
            Offset(box.right - 1, center.dy - 9),
            Offset(rect.right, center.dy),
            Offset(box.right - 1, center.dy + 9),
          ];
    return Path.combine(
      PathOperation.union,
      Path()..addRRect(RRect.fromRectAndRadius(box, const Radius.circular(18))),
      Path()..addPolygon(points, true),
    );
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) =>
      canvas.drawPath(
        getOuterPath(rect, textDirection: textDirection),
        side.toPaint(),
      );

  @override
  ShapeBorder scale(double t) => this;
}
