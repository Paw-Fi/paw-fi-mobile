import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';

import '../../helpers/whole_app.dart';

/// What the app asks on every return, however short.
const _always = {
  'subscriptions': 1,
  'app_version_config': 1,
  'mobile_sync_pull_v1': 1,
};

/// What it asks besides when it last did a while ago: categories, people, the
/// own profile, recurring payments and wallets.
const _afterAWhile = {
  'user_category_remaps': 1,
  'manage-user-categories': 1,
  'users': 1,
  'get_user_profile_snapshot_v1': 1,
  // The recurring payments, and once more for what the wallets keep of them.
  'expenses': 2,
  'list-wallets': 1,
};

const _start = Duration(seconds: 9);
const _round = Duration(seconds: 6);

void main() {
  late WholeApp app;

  void testApp(String description, Future<void> Function() body) {
    testWidgets(description, (tester) async {
      final directory = Directory.systemTemp.createTempSync('moneko_app');
      addTearDown(() => directory.deleteSync(recursive: true));
      app = WholeApp(tester, directory);
      await app.run(() async {
        await app.open();
        await app.pass(_start);
        try {
          await body();
        } finally {
          await app.close();
        }
      });
    });
  }

  testApp('opening the app again asks each question once', () async {
    await app.close();
    app.forget();
    await app.open();
    await app.pass(_start);
    expect(app.asked, {
      'initialize_app_v2': 1,
      'mobile_sync_pull_v1': 1,
      ..._afterAWhile,
      // Once for the wallets of all Spaces, which the widgets need at once.
      'list-wallets': 2,
      'get_user_transactions_page_v6': 1,
      // The number on the tab and the list.
      'recurring-read': 2,
      'app_version_config': 1,
      'get-subscription': 1,
    });
  });

  testApp(
    'coming back asks what may have changed, each question once',
    () async {
      await app.comeBack();
      await app.pass(_round);
      expect(app.asked..remove('record_daily_app_activity'), _always);

      await app.comeBack(away: const Duration(minutes: 2));
      await app.pass(_round);
      expect(app.asked, {..._always, ..._afterAWhile});

      // The tab on screen is asked for on every return, the others are not.
      app.showTab(3);
      await app.pass(const Duration(seconds: 1));
      await app.comeBack();
      await app.pass(_round);
      expect(app.asked, {..._always, 'list-wallets': 1, 'expenses': 1});
      app.showTab(2);
      await app.pass(const Duration(seconds: 1));
      await app.comeBack();
      await app.pass(_round);
      expect(app.asked..remove('read_pocket_months_v1'), {
        ..._always,
        // Whether next month is planned already.
        'budgets': 1,
      });

      app.showTab(1);
      await app.pass(const Duration(seconds: 1));
      await app.comeBack();
      await app.pass(_round);
      expect(app.asked, {..._always, 'expenses': 1});
    },
  );

  testApp('after a change the next return asks everything again', () async {
    app.server.addEntry();
    await app.comeBack();
    await app.pass(_round);
    expect(app.asked, containsPair('mobile_sync_pull_v1', 1));
    for (final MapEntry(key: target, value: times) in _afterAWhile.entries) {
      expect(app.asked, containsPair(target, times));
    }

    // Known now.
    await app.comeBack();
    await app.pass(_round);
    expect(app.asked, _always);

    // As every save on this phone does.
    app.container.read(transactionsFeedRefreshSignalProvider.notifier).state++;
    await app.pass(const Duration(seconds: 1));
    await app.comeBack();
    await app.pass(_round);
    expect(app.asked, {..._always, ..._afterAWhile});

    // The wallets in another currency are another question.
    app.container.read(homeFilterProvider.notifier).setSelectedCurrency('USD');
    await app.pass(const Duration(seconds: 1));
    await app.comeBack();
    await app.pass(_round);
    expect(app.asked, {..._always, 'list-wallets': 1});
  });

  testApp('what was not answered is asked again on the next return', () async {
    app.server.failing.addAll(['list-wallets', 'manage-user-categories']);
    await app.comeBack(away: const Duration(minutes: 2));
    await app.pass(_round);
    app.server.failing.clear();
    await app.comeBack();
    await app.pass(_round);
    expect(app.asked, {
      ..._always,
      'manage-user-categories': 1,
      'list-wallets': 1,
      'expenses': 1,
    });

    // Without the news no earlier answer counts, not even in the same round.
    app.server.failing.add('mobile_sync_pull_v1');
    await app.comeBack();
    await app.pass(_round);
    expect(app.asked, containsPair('list-wallets', 1));
    app.server.failing.clear();
    await app.comeBack();
    await app.pass(_round);
    expect(app.asked, containsPair('manage-user-categories', 1));
  });

  testApp('back online the app asks everything again', () async {
    app.goOnline(false);
    await app.comeBack();
    await app.pass(_round);
    expect(app.asked, isNot(contains('mobile_sync_pull_v1')));

    app.forget();
    app.goOnline(true);
    await app.pass(_round);
    for (final target in ['mobile_sync_pull_v1', ..._afterAWhile.keys]) {
      expect(app.asked, contains(target));
    }
  });

  testApp('a return goes on with a round that has just begun', () async {
    await app.comeBack(away: const Duration(minutes: 2));
    await app.pass(const Duration(seconds: 1));
    // The system asked for the face.
    await app.comeBack(away: const Duration(seconds: 1));
    await app.pass(_round);
    expect(app.asked, isNot(contains('mobile_sync_pull_v1')));
    expect(app.asked, containsPair('list-wallets', 1));

    // But never with one from before a longer absence.
    await app.comeBack();
    await app.pass(const Duration(seconds: 1));
    await app.comeBack(away: const Duration(minutes: 10));
    await app.pass(_round);
    expect(app.asked, containsPair('mobile_sync_pull_v1', 1));
    expect(app.asked, containsPair('manage-user-categories', 1));
  });
}
