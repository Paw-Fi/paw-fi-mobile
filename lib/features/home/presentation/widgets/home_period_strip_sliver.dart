import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/home/presentation/state/home_period_strip_provider.dart';
import 'package:moneko/features/home/presentation/widgets/home_period_selector.dart';
import 'package:moneko/shared/widgets/date_period_selector.dart';

/// Home's period strip, first in the page's scroll view.
///
/// It moves with the page and leaves the screen to it. Opened again from the
/// top bar, it slides over the page without moving it.
class HomePeriodStripSliver extends StatelessWidget {
  const HomePeriodStripSliver({super.key});

  static const double height = DatePeriodSelector.height;

  @override
  Widget build(BuildContext context) => const SliverPersistentHeader(
    pinned: true,
    delegate: _HomePeriodStripDelegate(),
  );
}

class _HomePeriodStripDelegate extends SliverPersistentHeaderDelegate {
  const _HomePeriodStripDelegate();

  @override
  double get minExtent => HomePeriodStripSliver.height;

  @override
  double get maxExtent => HomePeriodStripSliver.height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return _HomePeriodStrip(scrolled: shrinkOffset);
  }

  @override
  bool shouldRebuild(_HomePeriodStripDelegate oldDelegate) => false;
}

class _HomePeriodStrip extends ConsumerStatefulWidget {
  const _HomePeriodStrip({required this.scrolled});

  /// How far the page has moved under the strip, up to the strip's height.
  final double scrolled;

  @override
  ConsumerState<_HomePeriodStrip> createState() => _HomePeriodStripState();
}

class _HomePeriodStripState extends ConsumerState<_HomePeriodStrip>
    with TickerProviderStateMixin {
  /// Fades the strip where it scrolls away with the page.
  late final AnimationController _fading;

  /// Slides the strip over the page, as a solid panel.
  late final AnimationController _reopening;
  late final CurvedAnimation _reopened;

  @override
  void initState() {
    super.initState();
    final state = ref.read(homePeriodStripProvider);
    _fading = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
      value: state == HomePeriodStripState.inPage ? 1 : 0,
    );
    _reopening = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      value: state == HomePeriodStripState.reopened ? 1 : 0,
    );
    _reopened = CurvedAnimation(
      parent: _reopening,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
  }

  @override
  void dispose() {
    _reopened.dispose();
    _reopening.dispose();
    _fading.dispose();
    super.dispose();
  }

  void _onStateChanged(
    HomePeriodStripState? previous,
    HomePeriodStripState state,
  ) {
    final reopening = state == HomePeriodStripState.reopened ? 1.0 : 0.0;
    final fading = state == HomePeriodStripState.inPage ? 1.0 : 0.0;
    final isStill = MediaQuery.disableAnimationsOf(context);
    if (isStill) {
      _reopening.value = reopening;
    } else {
      _reopening.animateTo(reopening);
    }
    // The panel covers the change while it slides.
    if (isStill || previous == HomePeriodStripState.reopened) {
      _fading.value = fading;
    } else {
      _fading.animateTo(fading);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isActive = ref.watch(
      mainShellTabIndexProvider.select((index) => index == 0),
    );
    final isFolded = ref.watch(
      homePeriodStripProvider.select(
        (state) => state == HomePeriodStripState.folded,
      ),
    );
    ref.listen(homePeriodStripProvider, _onStateChanged);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Separates the page from the top bar once the strip no longer does.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: isFolded ? 1 : 0,
              duration: duration,
              child: ColoredBox(
                color: colors.border,
                child: const SizedBox(height: 1),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: isFolded,
            child: ExcludeSemantics(
              excluding: isFolded,
              child: AnimatedBuilder(
                animation: Listenable.merge([_reopened, _fading]),
                child: TickerMode(
                  enabled: isActive,
                  child: HomePeriodSelector(isActive: isActive),
                ),
                builder: (context, strip) {
                  final reopened = _reopened.value;
                  return Opacity(
                    opacity: reopened > 0 ? 1 : _fading.value,
                    child: Transform.translate(
                      offset: Offset(
                        0,
                        lerpDouble(-widget.scrolled, 0, reopened)!,
                      ),
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // Always present: the strip after it would
                          // otherwise start over whenever this comes or goes.
                          Positioned.fill(
                            bottom: -10,
                            child: IgnorePointer(
                              ignoring: reopened == 0,
                              child: Opacity(
                                opacity: (reopened * 5).clamp(0.0, 1.0),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: colors.appBackground,
                                    border: Border(
                                      bottom: BorderSide(color: colors.border),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned.fill(child: strip!),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Folds and unfolds the period strip as the page inside [child] scrolls, and
/// never lets the page rest with only part of the strip gone.
class HomePeriodStripScrollObserver extends ConsumerWidget {
  const HomePeriodStripScrollObserver({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    bool update(ScrollMetrics metrics, int depth, {bool isDragging = false}) {
      if (depth != 0 || metrics.axis != Axis.vertical) return false;
      final current = ref.read(homePeriodStripProvider);
      final next = nextHomePeriodStripState(
        current,
        scrolled: metrics.pixels,
        scrollExtent: metrics.maxScrollExtent,
        stripHeight: HomePeriodStripSliver.height,
        isDragging: isDragging,
      );
      if (next != current) {
        ref.read(homePeriodStripProvider.notifier).state = next;
      }
      return false;
    }

    bool settle(ScrollEndNotification notification) {
      final metrics = notification.metrics;
      final scrollContext = notification.context;
      if (notification.depth != 0 ||
          metrics.axis != Axis.vertical ||
          scrollContext == null ||
          metrics.maxScrollExtent < HomePeriodStripSliver.height ||
          metrics.pixels <= 0.5 ||
          metrics.pixels >= HomePeriodStripSliver.height - 0.5) {
        return false;
      }
      // The page is still ending its scroll while it reports it.
      Future.microtask(() {
        if (!context.mounted || !scrollContext.mounted) return;
        final position = Scrollable.maybeOf(scrollContext)?.position;
        if (position == null || position.isScrollingNotifier.value) return;
        final target =
            ref.read(homePeriodStripProvider) == HomePeriodStripState.inPage
            ? 0.0
            : HomePeriodStripSliver.height;
        if (MediaQuery.disableAnimationsOf(context)) {
          position.jumpTo(target);
        } else {
          position.animateTo(
            target,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
        }
      });
      return false;
    }

    // Another Space brings its own scroll position without scrolling to it.
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) =>
          update(notification.metrics, notification.depth),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (notification) => update(
          notification.metrics,
          notification.depth,
          isDragging: notification.dragDetails != null,
        ),
        child: NotificationListener<ScrollEndNotification>(
          onNotification: settle,
          child: child,
        ),
      ),
    );
  }
}
