import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/year_review/year_review_status.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'year_review_fakes.dart';

void main() {
  late FakeYearReviewApi api;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = FakeYearReviewApi(newReview);
  });

  Future<ProviderContainer> start({
    String uid = 'robin',
    List<Override> also = const [],
  }) async {
    final container = ProviderContainer(
      overrides: [
        ...await yearReviewOverrides(api, uid: uid),
        ...also,
      ],
    );
    addTearDown(container.dispose);
    container.listen(yearReviewStatusProvider, (_, _) {});
    return container;
  }

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('reads the answer of the server and nothing else', () {
    expect(
      YearReviewStatus.fromJson({
        'year': 2026,
        'isOpened': false,
        'isOnHome': true,
      }),
      newReview,
    );
    for (final answer in [
      null,
      <String, Object>{},
      {'year': '2026', 'isOpened': false, 'isOnHome': true},
      'text',
    ]) {
      expect(YearReviewStatus.fromJson(answer), isNull);
    }
  });

  test('nothing is shown before the first answer', () async {
    final app = await start();
    expect(app.read(yearReviewStatusProvider), isNull);
    await settle();
    expect(app.read(yearReviewStatusProvider), newReview);
  });

  test('the next start shows it at once, also without a connection', () async {
    await start();
    await settle();
    api.isOffline = true;
    final app = await start();
    expect(app.read(yearReviewStatusProvider), newReview);
    await settle();
    expect(app.read(yearReviewStatusProvider), newReview);
  });

  test('a review the server took back is gone after the next start', () async {
    await start();
    await settle();
    api.status = null;
    await start();
    await settle();
    api.isOffline = true;
    final app = await start();
    expect(app.read(yearReviewStatusProvider), isNull);
  });

  test('another account on the same phone never sees it', () async {
    final app = await start();
    await settle();
    api.status = null;
    (app.read(authProvider.notifier) as TestAuth).switchTo('alex');
    expect(app.read(yearReviewStatusProvider), isNull);
    await settle();
    expect(app.read(yearReviewStatusProvider), isNull);
  });

  test('an answer for the account before is dropped', () async {
    final slow = _SlowApi();
    final app = await start(
      also: [yearReviewApiProvider.overrideWithValue(slow)],
    );
    await settle();
    (app.read(authProvider.notifier) as TestAuth).switchTo('alex');
    expect(app.read(yearReviewStatusProvider), isNull);
    await settle();
    slow.answers.first.complete(newReview);
    await settle();
    expect(app.read(yearReviewStatusProvider), isNull);
    slow.answers.last.complete(null);
    await settle();
    expect(app.read(yearReviewStatusProvider), isNull);
  });

  test('the demo has no review and asks for none', () async {
    final app = await start(
      also: [
        previewModeProvider.overrideWith(
          (ref) => PreviewModeNotifier(initiallyActive: true),
        ),
      ],
    );
    await settle();
    expect(app.read(yearReviewStatusProvider), isNull);
    expect(api.asked, 0);
  });

  test(
    'put away without a connection, it stays away and is told later',
    () async {
      final app = await start();
      await settle();
      api.isOffline = true;
      app.read(yearReviewStatusProvider.notifier).dismiss();
      const away = YearReviewStatus(
        year: 2026,
        isOpened: false,
        isOnHome: false,
      );
      expect(app.read(yearReviewStatusProvider), away);
      await settle();
      expect(api.dismissed, isEmpty);

      // The server has not heard of it and still wants it on Home.
      api.isOffline = false;
      final later = await start();
      expect(later.read(yearReviewStatusProvider), away);
      await settle();
      expect(later.read(yearReviewStatusProvider), away);
      expect(api.dismissed, [2026]);

      // The review of the next year is a new one.
      api.status = const YearReviewStatus(
        year: 2027,
        isOpened: false,
        isOnHome: true,
      );
      await later.read(yearReviewStatusProvider.notifier).refresh();
      expect(later.read(yearReviewStatusProvider), api.status);
    },
  );

  test('coming back to the app asks again, but not each time', () async {
    final app = await start();
    await settle();
    expect(api.asked, 1);
    final status = app.read(yearReviewStatusProvider.notifier);
    await status.refreshAfterPause();
    expect(api.asked, 1);

    // The last answer never came.
    api.isOffline = true;
    await status.refresh();
    api.isOffline = false;
    await status.refreshAfterPause();
    expect(api.asked, 3);
  });

  test('being online again asks at once', () async {
    final network = StreamController<bool>();
    addTearDown(network.close);
    api.isOffline = true;
    final app = await start(
      also: [networkReachabilityProvider.overrideWith((ref) => network.stream)],
    );
    network.add(false);
    await settle();
    expect(app.read(yearReviewStatusProvider), isNull);
    api.isOffline = false;
    network.add(true);
    await settle();
    await settle();
    expect(app.read(yearReviewStatusProvider), newReview);
  });
}

class _SlowApi implements YearReviewApi {
  final List<Completer<YearReviewStatus?>> answers = [];

  @override
  Future<YearReviewStatus?> loadStatus() {
    answers.add(Completer());
    return answers.last.future;
  }

  @override
  Future<void> markDismissed(int year) async {}
}
