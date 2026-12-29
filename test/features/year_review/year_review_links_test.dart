import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/constants/deep_links.dart';
import 'package:moneko/core/navigation/pending_year_review.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('the link of the email and of the app open the year they name', () {
    const links = {
      'https://dashboard.moneko.io/year-in-review/2026?from=email&lang=ur':
          '/year-in-review/2026?from=email',
      'https://dashboard.moneko.io/year-in-review/2027':
          '/year-in-review/2027?from=link',
      'https://dashboard.moneko.io/year-in-review/2026/?from=email':
          '/year-in-review/2026?from=email',
      'moneko://year-in-review/2026/': '/year-in-review/2026?from=link',
      'moneko://year-in-review/2026': '/year-in-review/2026?from=link',
      'moneko://year-in-review/2026?from=someone':
          '/year-in-review/2026?from=link',
    };
    links.forEach((link, location) {
      expect(DeepLinks.yearInReviewLocation(Uri.parse(link)), location);
    });
  });

  test('anything else is not a review', () {
    for (final link in [
      'moneko://year-in-review',
      'moneko://year-in-review/',
      'moneko://year-in-review/2025',
      'moneko://year-in-review/next',
      'moneko://year-in-review/2026/more',
      'moneko://insights/2026',
      'https://dashboard.moneko.io/dashboard?tab=home',
      'https://dashboard.moneko.io/year-in-review',
      'https://dashboard.moneko.io/year-in-review/',
      'https://dashboard.moneko.io/2026',
      'https://dashboard.moneko.io.example.com/year-in-review/2026',
      'https://example.com/year-in-review/2026',
      'http://dashboard.moneko.io/year-in-review/2026',
    ]) {
      expect(
        DeepLinks.yearInReviewLocation(Uri.parse(link)),
        isNull,
        reason: link,
      );
    }
  });

  test('a link outlives a restart and is opened once', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    ProviderContainer start() {
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);
      return container;
    }

    const location = '/year-in-review/2026?from=email';
    final before = start();
    expect(before.read(pendingYearReviewProvider), isNull);
    await before.read(pendingYearReviewProvider.notifier).open(location);

    final after = start();
    expect(after.read(pendingYearReviewProvider), location);
    await after.read(pendingYearReviewProvider.notifier).finish(location);
    expect(after.read(pendingYearReviewProvider), isNull);

    expect(start().read(pendingYearReviewProvider), isNull);
  });

  testWidgets(
    'a link waits for the sign-in and the app lock, then opens once',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        pendingYearReviewKey: '/year-in-review/2026?from=email',
      });
      final prefs = await SharedPreferences.getInstance();
      final app = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(app.dispose);
      final canOpen = ValueNotifier(false);
      addTearDown(canOpen.dispose);
      final router = GoRouter(
        initialLocation: '/dashboard',
        routes: [
          GoRoute(
            path: '/dashboard',
            builder: (_, _) => HookConsumer(
              builder: (_, ref, _) {
                usePendingYearReview(ref, canOpen: useValueListenable(canOpen));
                return const Text('Home');
              },
            ),
          ),
          GoRoute(
            path: '/year-in-review/:year',
            builder: (_, state) => Text(
              'review ${state.pathParameters['year']} '
              '${state.uri.queryParameters['from']}',
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: app,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      expect(prefs.getString(pendingYearReviewKey), isNotNull);

      canOpen.value = true;
      await tester.pumpAndSettle();
      expect(find.text('review 2026 email'), findsOneWidget);
      expect(prefs.getString(pendingYearReviewKey), isNull);

      // Locking and unlocking the app does not open it again.
      router.pop();
      canOpen.value = false;
      await tester.pumpAndSettle();
      canOpen.value = true;
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);

      // The next link does.
      await app
          .read(pendingYearReviewProvider.notifier)
          .open('/year-in-review/2027?from=link');
      await tester.pumpAndSettle();
      expect(find.text('review 2027 link'), findsOneWidget);
    },
  );

  test('a link that arrives while another one opens is not lost', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final app = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(app.dispose);
    final pending = app.read(pendingYearReviewProvider.notifier);
    await pending.open('/year-in-review/2026?from=email');
    await pending.open('/year-in-review/2027?from=email');
    await pending.finish('/year-in-review/2026?from=email');
    expect(
      app.read(pendingYearReviewProvider),
      '/year-in-review/2027?from=email',
    );
    expect(
      prefs.getString(pendingYearReviewKey),
      '/year-in-review/2027?from=email',
    );
  });
}
