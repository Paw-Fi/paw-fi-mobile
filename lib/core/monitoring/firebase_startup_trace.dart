import 'dart:async';

import 'package:firebase_performance/firebase_performance.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

void traceForegroundStartupToFirstFrame() {
  if (!kReleaseMode ||
      kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.iOS &&
          defaultTargetPlatform != TargetPlatform.android)) {
    return;
  }

  final binding = WidgetsBinding.instance;
  final firstFrame = Completer<void>();
  binding.addPostFrameCallback((_) => firstFrame.complete());
  unawaited(_traceStartup(firstFrame));
}

Future<void> _traceStartup(Completer<void> firstFrame) async {
  try {
    final performance = FirebasePerformance.instance;
    await performance.setPerformanceCollectionEnabled(true);
    if (firstFrame.isCompleted) return;
    final trace = performance.newTrace('mobile_foreground_to_first_frame');
    await trace.start();
    await firstFrame.future;
    await trace.stop();
  } catch (_) {
    // Monitoring is best-effort and must not interfere with startup.
  }
}
