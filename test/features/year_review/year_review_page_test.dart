import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:moneko/core/app/router.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/year_review/year_review_page.dart';
import 'package:moneko/features/year_review/year_review_web_view.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fake_web_view.dart';
import 'year_review_fakes.dart';

/// An access token that says itself how long it is valid.
String _token(String name, DateTime expiresAt) => [
  for (final part in [
    {'alg': 'none'},
    {'name': name, 'exp': expiresAt.millisecondsSinceEpoch ~/ 1000},
  ])
    base64Url.encode(utf8.encode(jsonEncode(part))),
  'signature',
].join('.');

/// A sign-in of [uid] that is valid until [expiresAt].
String _session(String uid, DateTime expiresAt, {String? name}) => jsonEncode({
  'access_token': _token(name ?? uid, expiresAt),
  'refresh_token': 'never for the page',
  'token_type': 'bearer',
  'expires_in': 3600,
  'expires_at': expiresAt.millisecondsSinceEpoch ~/ 1000,
  'user': {
    'id': uid,
    'aud': 'authenticated',
    'app_metadata': <String, dynamic>{},
    'user_metadata': <String, dynamic>{},
    'created_at': '2026-10-01T00:00:00Z',
  },
});

final _inAnHour = DateTime.now().add(const Duration(hours: 1));

void main() {
  late FakeWebViews web;
  late FakeYearReviewApi api;
  late SupabaseClient client;
  late GoRouter router;
  late ProviderContainer app;
  late int pulls;

  final loading = find.byType(CircularProgressIndicator);
  AppLocalizations texts(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(YearReviewPage)))!;

  setUp(() {
    SharedPreferences.setMockInitialValues({'moneko_view_mode': 'household'});
    dotenv.testLoad(fileInput: '');
    web = FakeWebViews.install();
    api = FakeYearReviewApi(newReview);
    pulls = 0;
    client = SupabaseClient(
      'https://project.example',
      'key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        // The app renews a sign-in that has run out.
        expect(request.url.path, '/auth/v1/token');
        return http.Response(
          _session('robin', _inAnHour, name: 'robin, renewed'),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  tearDown(() async => client.dispose());

  /// Home with the review opened over it.
  Future<void> openReview(
    WidgetTester tester, {
    String language = 'de',
    String signedIn = 'robin',
    DateTime? expiresAt,
    ThemeData? theme,
  }) async {
    await client.auth.setInitialSession(
      _session(signedIn, expiresAt ?? _inAnHour),
    );
    router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        GoRoute(
          path: '/dashboard',
          builder: (_, _) => const Scaffold(body: Text('Home')),
        ),
        yearReviewRoute(),
      ],
    );
    addTearDown(router.dispose);
    app = ProviderContainer(
      overrides: [
        ...await yearReviewOverrides(api),
        supabaseClientProvider.overrideWithValue(client),
        serverSavedRowsPullProvider.overrideWithValue(() async => pulls++),
      ],
    );
    addTearDown(app.dispose);
    final parts = language.split('_');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: app,
        child: MaterialApp.router(
          theme: theme ?? AppTheme.darkTheme(),
          locale: Locale(parts.first, parts.elementAtOrNull(1)),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    YearReviewPage.open(
      tester.element(find.text('Home')),
      YearReviewPage.location(2026, from: 'home'),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<Object?> askForSession(WidgetTester tester) async {
    final answer = await web.page.call('yearReviewSession');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    return answer;
  }

  testWidgets('the page gets the sign-in, language and theme of the app', (
    tester,
  ) async {
    await openReview(tester, language: 'zh_TW');
    expect(
      web.page.address.toString(),
      'https://dashboard.moneko.io/year-in-review/2026'
      '?from=home&lang=zh_TW&app=1',
    );
    expect(loading, findsOneWidget);

    expect(await askForSession(tester), {
      'accessToken': _token('robin', _inAnHour),
      'language': 'zh_TW',
      'theme': 'dark',
    });
    expect(loading, findsNothing);
    expect(web.page.scripts.single, contains('--app-inset-'));
  });

  testWidgets('a sign-in that ran out is renewed first', (tester) async {
    await openReview(
      tester,
      expiresAt: DateTime.now().subtract(const Duration(minutes: 5)),
    );
    final answer = await tester.runAsync(
      () => web.page.call('yearReviewSession'),
    );
    expect(
      (answer! as Map)['accessToken'],
      _token('robin, renewed', _inAnHour),
    );
  });

  testWidgets('nobody else gets the sign-in', (tester) async {
    // Another account than the one that opened the review.
    await openReview(tester, signedIn: 'alex');
    expect(await askForSession(tester), isNull);

    // Another page than the review.
    await tester.pumpWidget(const SizedBox());
    await openReview(tester);
    for (final address in [
      'https://example.com/year-in-review/2026',
      'https://dashboard.moneko.io.example.com/year-in-review/2026',
      'http://dashboard.moneko.io/year-in-review/2026',
      'https://dashboard.moneko.io/dashboard',
      'about:blank',
    ]) {
      web.page.url = Uri.parse(address);
      expect(await askForSession(tester), isNull, reason: address);
    }
    web.page.url = web.page.address;
    expect(await askForSession(tester), isNotNull);
  });

  testWidgets('closing leads back to Home and asks for the status again', (
    tester,
  ) async {
    await openReview(tester);
    await askForSession(tester);
    final askedBefore = api.asked;
    await web.page.call('yearReviewLeave', ['close']);
    await tester.pumpAndSettle();
    expect(find.byType(YearReviewPage), findsNothing);
    expect(find.text('Home'), findsOneWidget);
    expect(api.asked, greaterThan(askedBefore));
    expect(app.read(mainShellTabIndexProvider), 0);
    expect(app.read(viewModeProvider).mode, ViewMode.household);
  });

  testWidgets('opening Pockets shows those of Personal', (tester) async {
    await openReview(tester);
    await askForSession(tester);
    await web.page.call('yearReviewLeave', ['pockets']);
    await tester.pumpAndSettle();
    expect(find.byType(YearReviewPage), findsNothing);
    expect(app.read(mainShellTabIndexProvider), 2);
    expect(app.read(viewModeProvider).mode, ViewMode.personal);
  });

  testWidgets('the back button leaves', (tester) async {
    await openReview(tester);
    await askForSession(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(YearReviewPage), findsNothing);
    expect(find.text('Home'), findsOneWidget);
  });

  group('a tap that is still on its way when the user leaves', () {
    /// The user has tapped, and closes the review right after.
    Future<void> leaveBusy(WidgetTester tester, {String to = 'close'}) async {
      await openReview(tester);
      await askForSession(tester);
      await web.page.call('yearReviewBusy', [true]);
      await web.page.call('yearReviewLeave', [to]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(YearReviewPage), findsOneWidget);
      expect(loading, findsOneWidget);
    }

    testWidgets('arrives first', (tester) async {
      await leaveBusy(tester, to: 'pockets');
      // The page still has requests to send, and gets the sign-in for them.
      expect(await askForSession(tester), isNotNull);
      await web.page.call('yearReviewBusy', [false]);
      await tester.pumpAndSettle();
      expect(find.byType(YearReviewPage), findsNothing);
      expect(app.read(mainShellTabIndexProvider), 2);
    });

    testWidgets('does not hold the user for long', (tester) async {
      await leaveBusy(tester);
      await tester.pump(YearReviewWebView.patienceToLeave);
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
    });

    testWidgets('does not hold a user who closes again', (tester) async {
      await leaveBusy(tester);
      await tester.tap(find.byTooltip(texts(tester).close));
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);

      // The back button of Android does the same.
      await leaveBusy(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
    });

    testWidgets('ends with a page that breaks down', (tester) async {
      await leaveBusy(tester);
      web.page.moveTo('/login');
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
    });

    testWidgets('no longer matters once it has arrived', (tester) async {
      await openReview(tester);
      await askForSession(tester);
      await web.page.call('yearReviewBusy', [true]);
      await web.page.call('yearReviewBusy', [false]);
      await web.page.call('yearReviewLeave', ['close']);
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
    });
  });

  testWidgets('a change in the review reaches the app', (tester) async {
    await openReview(tester);
    await askForSession(tester);
    await web.page.call('yearReviewChanged');
    expect(pulls, 1);
  });

  testWidgets('the status bar stays readable on the colour of the page', (
    tester,
  ) async {
    await openReview(tester);
    await askForSession(tester);
    Brightness? icons() => tester
        .widget<AnnotatedRegion<SystemUiOverlayStyle>>(
          find
              .descendant(
                of: find.byType(YearReviewPage),
                matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
              )
              .first,
        )
        .value
        .statusBarIconBrightness;
    await web.page.call('yearReviewColor', ['#ddf5eb']);
    await tester.pump();
    expect(icons(), Brightness.dark);
    await web.page.call('yearReviewColor', ['#17122b']);
    await tester.pump();
    expect(icons(), Brightness.light);
    // Anything but a colour changes nothing.
    for (final nonsense in [null, 7, '', 'ffffff', '#fff', '#zzzzzz']) {
      await web.page.call('yearReviewColor', [nonsense]);
      await tester.pump();
      expect(icons(), Brightness.light);
    }
  });

  testWidgets('a page that never starts can be tried again or opened outside', (
    tester,
  ) async {
    await openReview(tester);
    await tester.pump(YearReviewWebView.patience);
    await tester.pumpAndSettle();
    final l10n = texts(tester);
    expect(find.text(l10n.errorLoadingData), findsOneWidget);

    await tester.tap(find.text(l10n.yearReviewOpenInBrowser));
    expect(
      web.openedOutside.single.toString(),
      'https://dashboard.moneko.io/year-in-review/2026?from=home&lang=de',
    );

    await tester.tap(find.text(l10n.retry));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(web.pages, hasLength(2));
    expect(find.text(l10n.errorLoadingData), findsNothing);
    expect(await askForSession(tester), isNotNull);
    await tester.pump(YearReviewWebView.patience);
    expect(find.text(l10n.errorLoadingData), findsNothing);
  });

  testWidgets('a page that asks to sign in counts as failed', (tester) async {
    await openReview(tester);
    await askForSession(tester);
    web.page.moveTo('/login?redirect=%2Fyear-in-review%2F2026');
    await tester.pumpAndSettle();
    expect(find.text(texts(tester).errorLoadingData), findsOneWidget);
    await tester.tap(find.byTooltip(texts(tester).close));
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
  });

  testWidgets('the review never becomes the dashboard or another page', (
    tester,
  ) async {
    await openReview(tester);
    await askForSession(tester);
    web.page.moveTo('/year-in-review/2026?scene=2');
    await tester.pumpAndSettle();
    expect(find.byType(YearReviewPage), findsOneWidget);

    const elsewhere = 'https://moneko.io/help';
    expect(await web.page.follow(elsewhere), isFalse);
    expect(web.openedOutside.single, Uri.parse(elsewhere));
    expect(await web.page.follow(web.page.address.toString()), isTrue);

    web.page.moveTo('/dashboard?tab=home');
    await tester.pumpAndSettle();
    expect(find.byType(YearReviewPage), findsNothing);
    expect(find.text('Home'), findsOneWidget);
  });

  testWidgets('the same link does not open the review twice', (tester) async {
    await openReview(tester);
    await askForSession(tester);
    YearReviewPage.open(
      tester.element(find.byType(YearReviewPage)),
      YearReviewPage.location(2026, from: 'email'),
    );
    await tester.pumpAndSettle();
    expect(web.pages, hasLength(1));
  });

  testWidgets('an address without a year leads to Home', (tester) async {
    await openReview(tester);
    await askForSession(tester);
    router.go('/year-in-review/soon');
    await tester.pumpAndSettle();
    expect(find.byType(YearReviewPage), findsNothing);
    expect(find.text('Home'), findsOneWidget);
  });
}
