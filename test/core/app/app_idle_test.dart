import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/whole_app.dart';

void main() {
  testWidgets('a tab that was left draws nothing any more', (tester) async {
    final directory = Directory.systemTemp.createTempSync('moneko_idle');
    addTearDown(() => directory.deleteSync(recursive: true));
    final app = WholeApp(tester, directory);
    await app.run(() async {
      await app.open();
      await app.pass(const Duration(seconds: 9));
      try {
        // Budgets has waves in its pockets and is left for each of the others.
        for (final tab in [1, 2, 3, 4, 0]) {
          app.showTab(tab);
          await app.pass(const Duration(seconds: 5));
          if (tab == 2) continue;
          var frames = 0;
          for (var frame = 0; frame < 60; frame++) {
            if (tester.binding.hasScheduledFrame) frames++;
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(frames, 0, reason: 'on tab $tab');
        }
      } finally {
        await app.close();
      }
    });
  });
}
