import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/sync/android_notification_capture_sync_provider.dart';
import 'package:moneko/core/sync/ios_wallet_capture_sync_provider.dart';
import 'package:moneko/features/home/presentation/pages/home_page.dart';

import '../../helpers/whole_app.dart';

// The other ways the app hears that the server has something new, with the
// whole app open on Home.

const _round = Duration(seconds: 6);

void main() {
  late WholeApp app;

  void testApp(
    String description,
    Future<void> Function() body, {
    bool withSpace = false,
  }) {
    testWidgets(description, (tester) async {
      final directory = Directory.systemTemp.createTempSync('moneko_app');
      addTearDown(() => directory.deleteSync(recursive: true));
      // High enough to show the latest entries.
      app = WholeApp(tester, directory, withSpace: withSpace)..height = 6000;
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

  testApp('pulling Home down asks each question once', () async {
    Future<Map<String, int>> pullDown() async {
      app.forget();
      unawaited(
        app.tester
            .state<RefreshIndicatorState>(
              find
                  .descendant(
                    of: find.byType(HomePage),
                    matching: find.byType(RefreshIndicator),
                  )
                  .first,
            )
            .show(),
      );
      await app.pass(_round);
      return app.asked;
    }

    const questions = {
      'users': 1,
      'get_household_home_members_v1': 1,
      'shared_budgets': 1,
      // The recurring payments.
      'expenses': 1,
      'mobile_sync_pull_v1': 1,
      'households_get_pairwise_settlement_balances_v2': 1,
      // The month on screen, and the others together.
      'read_pocket_months_v1': 2,
    };
    expect(await pullDown(), questions);

    app.server.addEntry(appSpaceId);
    expect(
      await pullDown()
        ..remove('recurring-read'),
      questions,
    );
    expect(find.textContaining('Elsewhere'), findsWidgets);

    // Nothing arrived, so whoever shows entries tries it again.
    app.server.failing.add('mobile_sync_pull_v1');
    expect(await pullDown(), {...questions, 'mobile_sync_pull_v1': 2});
  }, withSpace: true);
}
