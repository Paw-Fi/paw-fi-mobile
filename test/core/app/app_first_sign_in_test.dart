import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/whole_app.dart';

void main() {
  late WholeApp app;

  /// Someone with an account signs in on an empty phone.
  void testSignIn(
    String description,
    Future<void> Function() body, {
    void Function(AppServer server)? prepare,
  }) {
    testWidgets(description, (tester) async {
      final directory = Directory.systemTemp.createTempSync('moneko_app');
      addTearDown(() => directory.deleteSync(recursive: true));
      app = WholeApp(tester, directory)..height = 6000;
      prepare?.call(app.server);
      await app.run(
        stored: {'notifications_prompted:$appUserId': true},
        () async {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await app.open();
          await app.pass(const Duration(seconds: 3));
          app.forget();
          unawaited(
            Supabase.instance.client.auth.signInWithPassword(
              email: 'mia@example.com',
              password: 'secret',
            ),
          );
          await app.pass(const Duration(seconds: 9));
          try {
            await body();
          } finally {
            await app.close();
          }
        },
      );
    });
  }

  int sentAt(String target) =>
      app.requests.firstWhere((request) => request.target == target).sentAt;

  testSignIn('the entries come while the account is looked up', () async {
    // The look at the account, then Home.
    final lookedUpAt = sentAt('household_members');
    final homeAt = sentAt('users');
    expect(homeAt, greaterThanOrEqualTo(lookedUpAt + 200));
    expect(sentAt('mobile_sync_pull_v1'), lookedUpAt);

    // Nothing in the way of the page's own reads.
    expect(sentAt('record_daily_app_activity'), greaterThan(homeAt + 1500));
    for (final target in [
      'initialize_app_v2',
      'subscriptions',
      'users',
      'currency-rates',
      'record_daily_app_activity',
      'update-preferred-language',
      'update-preferred-timezone',
      'update-preferred-platform',
    ]) {
      expect(app.asked[target], 1, reason: target);
    }
    expect(find.textContaining('Bakery 0'), findsWidgets);
  });

  testSignIn(
    'a sync that fails then keeps nobody waiting',
    prepare: (server) => server.failing.add('mobile_sync_pull_v1'),
    () async {
      expect(find.textContaining('Bakery 0'), findsWidgets);

      app.server.failing.clear();
      app.server.addEntry();
      await app.comeBack();
      await app.pass(const Duration(seconds: 6));
      expect(find.textContaining('Elsewhere'), findsWidgets);
    },
  );
}
