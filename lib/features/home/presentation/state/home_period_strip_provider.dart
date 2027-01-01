import 'package:hooks_riverpod/hooks_riverpod.dart';

/// Where Home's period strip is.
enum HomePeriodStripState {
  /// At the top of the page, moving with it.
  inPage,

  /// Scrolled away. The top bar names the selected period instead.
  folded,

  /// Opened again from the top bar, over the scrolled page.
  reopened,
}

/// Shared by Home's page, which scrolls the strip, and the top bar, which
/// stands in for it.
final homePeriodStripProvider = StateProvider<HomePeriodStripState>(
  (ref) => HomePeriodStripState.inPage,
);

/// The strip's state once the page is [scrolled] away from its top.
///
/// Folding needs more scrolling than unfolding, so small movements near one of
/// the two points never flip the top bar back and forth. A page that cannot
/// scroll the whole strip away ([scrollExtent]) keeps it.
HomePeriodStripState nextHomePeriodStripState(
  HomePeriodStripState current, {
  required double scrolled,
  required double scrollExtent,
  required double stripHeight,
  required bool isDragging,
}) {
  if (scrolled <= stripHeight * 0.3 || scrollExtent < stripHeight) {
    return HomePeriodStripState.inPage;
  }
  return switch (current) {
    HomePeriodStripState.inPage =>
      scrolled >= stripHeight * 0.55
          ? HomePeriodStripState.folded
          : HomePeriodStripState.inPage,
    HomePeriodStripState.folded => HomePeriodStripState.folded,
    // Content settling under an opened strip must not close it.
    HomePeriodStripState.reopened =>
      isDragging ? HomePeriodStripState.folded : HomePeriodStripState.reopened,
  };
}
