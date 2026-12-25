import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/sync/android_notification_capture_sync_provider.dart';
import 'package:moneko/core/sync/ios_wallet_capture_sync_provider.dart';

import '../../helpers/whole_app.dart';

// The other ways the app hears that the server has something new, with the
// whole app open on Home.

const _round = Duration(seconds: 6);

void main() {
  late WholeApp app;

  void testApp(String description, Future<void> Function() body) {
    testWidgets(description, (tester) async {
      final directory = Directory.systemTemp.createTempSync('moneko_app');
      addTearDown(() => directory.deleteSync(recursive: true));
      // High enough to show the latest entries.
      app = WholeApp(tester, directory)..height = 6000;
      await app.run(() async {
        await app.open();
        await app.pass(const Duration(seconds: 9));
        app.forget();
        try {
          await body();
        } finally {
          await app.close();
        }
      });
    });
  }

  for (final (source, revision) in [
    ('Apple Pay', iosWalletCaptureSyncRevisionProvider),
    ('a notification', androidNotificationCaptureSyncRevisionProvider),
  ]) {
    testApp('a payment caught from $source shows once it is saved', () async {
      app.server.addEntry();
      app.container.read(revision.notifier).state++;
      await app.pass(_round);
      expect(app.asked, containsPair('mobile_sync_pull_v1', 1));
      expect(find.textContaining('Elsewhere'), findsWidgets);
    });
  }
}
