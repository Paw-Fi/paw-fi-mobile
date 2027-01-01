import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/state/home_period_strip_provider.dart';

void main() {
  HomePeriodStripState next(
    HomePeriodStripState current,
    double scrolled, {
    bool isDragging = true,
    double scrollExtent = 1000,
  }) => nextHomePeriodStripState(
    current,
    scrolled: scrolled,
    scrollExtent: scrollExtent,
    stripHeight: 100,
    isDragging: isDragging,
  );

  test('folds once most of the strip is gone, and returns near the top', () {
    expect(next(HomePeriodStripState.inPage, 50), HomePeriodStripState.inPage);
    expect(next(HomePeriodStripState.inPage, 56), HomePeriodStripState.folded);
    expect(next(HomePeriodStripState.folded, 30), HomePeriodStripState.inPage);
  });

  test('resting between the two points changes nothing', () {
    for (final scrolled in [31.0, 40.0, 54.0]) {
      expect(
        next(HomePeriodStripState.inPage, scrolled),
        HomePeriodStripState.inPage,
      );
      expect(
        next(HomePeriodStripState.folded, scrolled),
        HomePeriodStripState.folded,
      );
    }
  });

  test('a drag closes the opened strip, settling content does not', () {
    expect(
      next(HomePeriodStripState.reopened, 400, isDragging: false),
      HomePeriodStripState.reopened,
    );
    expect(
      next(HomePeriodStripState.reopened, 400),
      HomePeriodStripState.folded,
    );
  });

  test('a page that cannot scroll the whole strip away keeps it', () {
    for (final state in HomePeriodStripState.values) {
      expect(next(state, 90, scrollExtent: 90), HomePeriodStripState.inPage);
    }
  });

  test('the top of the page, or a pull beyond it, shows the strip', () {
    for (final state in HomePeriodStripState.values) {
      expect(next(state, 0), HomePeriodStripState.inPage);
      expect(next(state, -80), HomePeriodStripState.inPage);
    }
  });
}
