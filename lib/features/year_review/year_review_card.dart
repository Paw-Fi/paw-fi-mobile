import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/core/theme/widget_text_styles.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/year_review/year_review_page.dart';
import 'package:moneko/features/year_review/year_review_status.dart';

/// On Home while a review is new, until the end of January or put away.
class YearReviewCard extends ConsumerWidget {
  const YearReviewCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(yearReviewStatusProvider);
    return AnimatedSize(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      // The button that hides the card stands over its corner.
      clipBehavior: Clip.none,
      child: status == null || !status.isOnHome
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: _Card(
                status: status,
                onOpen: () => YearReviewPage.open(
                  context,
                  YearReviewPage.location(status.year, from: 'home'),
                ),
                onHide: () {
                  ref.read(yearReviewStatusProvider.notifier).dismiss();
                  AppToast.success(context, context.l10n.yearReviewMoved);
                },
              ),
            ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.status,
    required this.onOpen,
    required this.onHide,
  });

  final YearReviewStatus status;
  final VoidCallback onOpen;
  final VoidCallback onHide;

  static const _radius = BorderRadius.all(Radius.circular(24));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final l10n = context.l10n;
    final title = l10n.yearReviewTitle('${status.year}');
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    TextStyle rounded(double size, Color color) =>
        WidgetTextStyles.roundedNumber(
          theme,
          baseStyle: TextStyle(
            fontSize: size,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        );

    return LayoutBuilder(
      builder: (context, constraints) {
        // Beside the text the picture needs room, which large text takes.
        final isWide =
            constraints.maxWidth >= 320 &&
            !MonekoTextScale.isAtLeast(context, 1.4);
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Semantics(
              button: true,
              child: Material(
                color: colorScheme.yearReviewCard,
                borderRadius: _radius,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onOpen,
                  child: CustomPaint(
                    painter: _Ribbon(colorScheme.yearReviewCardInk),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: double.infinity,
                        minHeight: isWide ? 180 : 206,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              // Free of the button in the corner.
                              padding: EdgeInsetsDirectional.only(
                                end: isWide ? 110 : 20,
                              ),
                              // Large already, and long words must not break.
                              child: MonekoTextScale(
                                mode: MonekoTextScaling.compact,
                                child: Text(
                                  title,
                                  style: rounded(
                                    24,
                                    colorScheme.yearReviewCardInk,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Padding(
                              padding: EdgeInsetsDirectional.only(
                                end: isWide ? 118 : 80,
                              ),
                              child: _OpenButton(
                                label: status.isOpened
                                    ? l10n.yearReviewOpenAgain
                                    : l10n.yearReviewOpen,
                                style: rounded(
                                  15,
                                  colorScheme.yearReviewButtonInk,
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
            ),
            PositionedDirectional(
              end: 12,
              bottom: 6,
              child: IgnorePointer(
                child: Transform.flip(
                  flipX: isRtl,
                  child: Image.asset(
                    'lib/assets/images/year-review/moneko.webp',
                    height: isWide ? 148 : 104,
                    excludeFromSemantics: true,
                  ),
                ),
              ),
            ),
            PositionedDirectional(
              top: -16,
              end: -12,
              child: IconButton(
                onPressed: onHide,
                tooltip: l10n.yearReviewHide,
                icon: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colorScheme.homeCardSurface,
                    shape: BoxShape.circle,
                    border: Border.all(color: colorScheme.homeCardBorder),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(5),
                    child: Icon(
                      Icons.close_rounded,
                      size: 17,
                      color: colorScheme.mutedForeground,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// On top of Browse as long as there is a review, also once its card has left
/// Home.
class YearReviewBanner extends ConsumerWidget {
  const YearReviewBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final year = ref.watch(
      yearReviewStatusProvider.select((status) => status?.year),
    );
    return AnimatedSize(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: year == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: _Banner(
                label: context.l10n.yearReviewView('$year'),
                onOpen: () {
                  HapticFeedback.lightImpact();
                  YearReviewPage.open(
                    context,
                    YearReviewPage.location(year, from: 'insights'),
                  );
                },
              ),
            ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.label, required this.onOpen});

  final String label;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.yearReviewCardInk;
    // On the smallest phones long words need the room of the picture.
    final hasPicture = MediaQuery.sizeOf(context).width >= 352;
    return Semantics(
      button: true,
      child: Material(
        color: theme.colorScheme.yearReviewCard,
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: CustomPaint(
            painter: _Ribbon(ink),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, end: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            child: MonekoTextScale(
                              mode: MonekoTextScaling.constrained,
                              child: Text(
                                label,
                                textWidthBasis: TextWidthBasis.longestLine,
                                style: WidgetTextStyles.roundedNumber(
                                  theme,
                                  baseStyle: TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w800,
                                    height: 1.25,
                                    color: ink,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(Icons.chevron_right_rounded, size: 22, color: ink),
                      ],
                    ),
                  ),
                  if (hasPicture)
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(8, 6, 0, 6),
                      child: Transform.flip(
                        flipX: Directionality.of(context) == TextDirection.rtl,
                        child: Image.asset(
                          'lib/assets/images/year-review/moneko.webp',
                          height: 64,
                          excludeFromSemantics: true,
                        ),
                      ),
                    )
                  else
                    const SizedBox(height: 76),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Looks like a button. The whole card opens the review.
class _OpenButton extends StatelessWidget {
  const _OpenButton({required this.label, required this.style});

  final String label;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: Theme.of(context).colorScheme.yearReviewButton,
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 11, 10, 11),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: Text(label, style: style)),
            const SizedBox(width: 2),
            Icon(Icons.chevron_right_rounded, size: 21, color: style.color),
          ],
        ),
      ),
    );
  }
}

/// The ribbon behind the story starts here.
class _Ribbon extends CustomPainter {
  const _Ribbon(this.ink);

  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final Size(width: w, height: h) = size;
    final path = Path()
      ..moveTo(-0.1 * w, 1.2 * h)
      ..cubicTo(0.2 * w, 1.2 * h, 0.34 * w, 0.3 * h, 0.62 * w, 0.34 * h)
      ..cubicTo(0.9 * w, 0.38 * h, 0.96 * w, 0.7 * h, 1.12 * w, -0.2 * h);
    for (final width in const [150.0, 92.0, 40.0]) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = ink.withValues(alpha: 0.09),
      );
    }
  }

  @override
  bool shouldRepaint(_Ribbon before) => before.ink != ink;
}
