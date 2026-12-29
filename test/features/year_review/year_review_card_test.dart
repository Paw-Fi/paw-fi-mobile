import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/year_review/year_review_card.dart';
import 'package:moneko/features/year_review/year_review_status.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/paywall_test_fonts.dart';
import 'year_review_fakes.dart';

/// Also without a height, when there is nothing to find on screen.
final _card = find.byType(YearReviewCard, skipOffstage: false);

void main() {
  late FakeYearReviewApi api;

  setUpAll(loadPaywallTestFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = FakeYearReviewApi(newReview);
  });

  Future<List<String>> pumpHome(
    WidgetTester tester, {
    String language = 'en',
    ThemeData? theme,
    double textScale = 1,
    double width = 390,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <String>[];
    final parts = language.split('_');
    await tester.pumpWidget(
      ProviderScope(
        overrides: await yearReviewOverrides(api),
        child: MaterialApp.router(
          theme: theme ?? AppTheme.lightTheme(),
          locale: Locale(parts.first, parts.elementAtOrNull(1)),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          routerConfig: GoRouter(
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) => const Scaffold(
                  body: CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(child: YearReviewCard()),
                      SliverToBoxAdapter(child: Text('the rest of Home')),
                    ],
                  ),
                ),
              ),
              GoRoute(
                path: '/year-in-review/:year',
                builder: (_, state) {
                  opened.add('${state.uri}');
                  return const Text('the review');
                },
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return opened;
  }

  AppLocalizations texts(WidgetTester tester) =>
      AppLocalizations.of(tester.element(_card))!;

  testWidgets('without a review Home has no gap', (tester) async {
    api.status = null;
    await pumpHome(tester);
    expect(tester.getSize(_card).height, 0);
  });

  testWidgets('the whole card opens the review', (tester) async {
    final opened = await pumpHome(tester);
    expect(find.text(texts(tester).yearReviewTitle('2026')), findsOneWidget);
    await tester.tap(find.text(texts(tester).yearReviewTitle('2026')));
    await tester.pumpAndSettle();
    expect(opened, ['/year-in-review/2026?from=home']);
  });

  testWidgets('it says when the review was opened before', (tester) async {
    api.status = const YearReviewStatus(
      year: 2026,
      isOpened: true,
      isOnHome: true,
    );
    await pumpHome(tester);
    expect(find.text(texts(tester).yearReviewOpenAgain), findsOneWidget);
    expect(find.text(texts(tester).yearReviewOpen), findsNothing);
  });

  testWidgets('put away, it is gone and says where the review is', (
    tester,
  ) async {
    await pumpHome(tester);
    final l10n = texts(tester);
    await tester.tap(find.byTooltip(l10n.yearReviewHide));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(l10n.yearReviewMoved), findsOneWidget);
    expect(tester.getSize(_card).height, 0);
    expect(api.dismissed, [2026]);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text(l10n.yearReviewMoved), findsNothing);
  });

  testWidgets('every language fits, also in large text on a small phone', (
    tester,
  ) async {
    final files = Directory('lib/l10n').listSync().map((file) => file.path);
    final languages = [
      for (final path in files)
        if (path.endsWith('.arb')) path.split('app_').last.split('.').first,
    ];
    expect(languages, hasLength(15));
    for (final language in languages) {
      for (final (theme, scale, width) in [
        (AppTheme.lightTheme(), 1.0, 390.0),
        (AppTheme.darkTheme(), 1.0, 320.0),
        (AppTheme.lightTheme(), 2.0, 320.0),
      ]) {
        await pumpHome(
          tester,
          language: language,
          theme: theme,
          textScale: scale,
          width: width,
        );
        final l10n = texts(tester);
        final title = find.text(l10n.yearReviewTitle('2026'));
        final open = find.text(l10n.yearReviewOpen);
        final card = tester.getRect(_card);
        final hide = tester.getRect(
          find.widgetWithIcon(IconButton, Icons.close_rounded),
        );
        final reason = '$language at $width with text x$scale';
        expect(tester.takeException(), isNull, reason: reason);
        expect(l10n.localeName, language, reason: reason);
        final picture = tester.getRect(find.byType(Image));
        for (final text in [title, open]) {
          final rect = tester.getRect(text);
          expect(card.contains(rect.topLeft), isTrue, reason: reason);
          expect(card.contains(rect.bottomRight), isTrue, reason: reason);
          expect(rect.overlaps(hide), isFalse, reason: reason);
        }
        expect(tester.getRect(open).overlaps(picture), isFalse, reason: reason);
        expect(hide.shortestSide, greaterThanOrEqualTo(44), reason: reason);
        await tester.pumpWidget(const SizedBox());
      }
    }
  });
}
