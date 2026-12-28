import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'spotlight_step.dart';
import 'spotlight_tour.dart';

class SpotlightTourController {
  /// Tracks the globally active spotlight tour to prevent multiple
  /// overlapping overlays from being shown at the same time.
  static SpotlightTourController? _activeController;

  /// Whether nothing covers the page. Set by `SpotlightTourGate`; tours wait for
  /// it, and one that already started stays hidden while it is false.
  static final ValueNotifier<bool> isClear = ValueNotifier(false);

  static const String _prefsPrefix = 'onboarding_tour_completed_';

  final String tourId;
  final List<SpotlightStep> _steps = [];

  List<SpotlightStep> get steps => List.unmodifiable(_steps);

  SpotlightTourController({
    required this.tourId,
    List<SpotlightStep> steps = const [],
  }) {
    _steps.addAll(steps);
  }

  /// Clears completion flags for all spotlight tours. Intended for
  /// development/debugging so tours can be re-run easily.
  static Future<void> resetAllTours() async {
    final prefs = await SharedPreferences.getInstance();
    final keys = prefs.getKeys().where((key) => key.startsWith(_prefsPrefix));
    for (final key in keys) {
      await prefs.remove(key);
    }
  }

  OverlayEntry? _overlayEntry;
  bool _isStarting = false;

  /// The page that asked last. It can be replaced while its tour waits.
  BuildContext? _startContext;

  /// ValueNotifier to drive the current step index in the overlay.
  final ValueNotifier<int> currentStepNotifier = ValueNotifier(0);

  /// Starts the tour if it hasn't been completed yet, once nothing covers the
  /// page. Does nothing if the user has left the tab by then: the page asks
  /// again when it is back on screen.
  Future<void> start(BuildContext context) async {
    if (_overlayEntry != null) return;
    _startContext = context;
    if (_isStarting) return;
    _isStarting = true;
    try {
      await _startWhenClear();
    } finally {
      _isStarting = false;
      _startContext = null;
    }
  }

  /// The page to show the tour on, unless it is gone or its tab is hidden.
  BuildContext? _visiblePage() {
    final page = _startContext;
    return page != null && page.mounted && Visibility.of(page) ? page : null;
  }

  Future<void> _startWhenClear() async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'onboarding_tour_completed_$tourId';
    final hasCompleted = prefs.getBool(key) ?? false;

    if (hasCompleted) {
      return;
    }

    BuildContext? page;
    do {
      await _waitUntilClear();
      if (_visiblePage() == null) return;

      // Wait until all spotlight targets are actually laid out so that
      // their GlobalKeys have a valid context and size before we
      // compute highlight rectangles in the overlay.
      final targetsReady = await _waitForTargetsToBeReady();
      page = _visiblePage();
      if (page == null || !targetsReady) return;
    } while (!isClear.value);

    if (page.mounted) _showOverlay(page);
  }

  Future<void> _waitUntilClear() async {
    if (isClear.value) return;
    final cleared = Completer<void>();
    void listener() {
      if (isClear.value && !cleared.isCompleted) cleared.complete();
    }

    isClear.addListener(listener);
    await cleared.future;
    isClear.removeListener(listener);
  }

  /// Forces the tour to start ignoring the completion status (useful for debugging or manual triggers)
  void forceStart(BuildContext context) {
    // If another tour is currently active, finish it before starting
    // this one so that we never have overlapping overlays.
    if (_activeController != null && _activeController != this) {
      _activeController!._finish();
    }
    _showOverlay(context);
  }

  /// Waits until all step target widgets have a mounted context and a
  /// valid RenderBox with size. This prevents starting the tour while
  /// the layout tree is still building, which would otherwise cause
  /// null contexts and zero-sized highlight rects.
  Future<bool> _waitForTargetsToBeReady() async {
    const maxAttempts = 20;
    var attempt = 0;

    while (attempt < maxAttempts) {
      final allReady = _steps.every((step) {
        final context = step.targetKey.currentContext;
        if (context == null) return false;

        final renderObject = context.findRenderObject();
        if (renderObject is! RenderBox) return false;

        return renderObject.attached && renderObject.hasSize;
      });

      if (allReady) {
        return true;
      }

      attempt++;
      await Future.delayed(const Duration(milliseconds: 50));
    }

    return false;
  }

  void _showOverlay(BuildContext context) {
    if (_overlayEntry != null) return; // Already showing

    // Do not start if there are no steps registered.
    if (_steps.isEmpty) return;

    // If another controller is already active and it's not this one,
    // skip starting to avoid multiple spotlight overlays.
    if (_activeController != null && _activeController != this) {
      return;
    }

    currentStepNotifier.value = 0;

    _overlayEntry = OverlayEntry(builder: (ctx) {
      return ValueListenableBuilder<bool>(
        valueListenable: isClear,
        builder: (context, isClear, _) => IgnorePointer(
          ignoring: !isClear,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: isClear
                ? SpotlightTourOverlay(controller: this, steps: steps)
                : const SizedBox.shrink(),
          ),
        ),
      );
    });

    _activeController = this;
    Overlay.of(context).insert(_overlayEntry!);
  }

  void next() {
    if (currentStepNotifier.value < _steps.length - 1) {
      currentStepNotifier.value++;
    } else {
      skip(); // Finish logic is the same
    }
  }

  void skip() {
    _finish();
  }

  Future<void> _finish() async {
    _overlayEntry?.remove();
    _overlayEntry = null;

    if (_activeController == this) {
      _activeController = null;
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('onboarding_tour_completed_$tourId', true);
  }

  void registerStep(SpotlightStep step) {
    final existingIndex = _steps.indexWhere((s) => s.id == step.id);
    if (existingIndex >= 0) {
      _steps[existingIndex] = step;
    } else {
      _steps.add(step);
    }

    // Maintain a stable, intentional ordering for known Home tour steps
    // so the user sees the FAB first, then the header name, then the
    // personal/household switch.
    const Map<String, int> homeStepOrder = {
      'home_unified_fab': 0,
      'home_header_mode_switch': 1,
      'home_header_currency': 2,
    };

    _steps.sort((a, b) {
      final int? aOrder = homeStepOrder[a.id];
      final int? bOrder = homeStepOrder[b.id];

      if (aOrder != null && bOrder != null) {
        return aOrder.compareTo(bOrder);
      }
      if (aOrder != null) return -1;
      if (bOrder != null) return 1;
      return 0;
    });
  }

  /// Removes a step, unless a newer target already took it over.
  void unregisterStep(String id, GlobalKey targetKey) {
    _steps.removeWhere((s) => s.id == id && s.targetKey == targetKey);
  }
}
