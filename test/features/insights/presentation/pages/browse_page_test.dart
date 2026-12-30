import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/insights/presentation/pages/browse_page.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/features/year_review/year_review_status.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _TestSubscriptionNotifier extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => null;
}

class _TestYearReview extends YearReviewStatusNotifier {
  _TestYearReview(this._status);
  final YearReviewStatus? _status;

  @override
  YearReviewStatus? build() => _status;
}

void main() {
  Widget buildTestApp(Widget child, {YearReviewStatus? yearReview}) {
    return ProviderScope(
      overrides: [
        subscriptionNotifierProvider
            .overrideWith(() => _TestSubscriptionNotifier()),
        yearReviewStatusProvider.overrideWith(
          () => _TestYearReview(yearReview),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: child,
      ),
    );
  }

  testWidgets(
      'BrowsePage renders original categorized cards without description',
      (tester) async {
    await tester.pumpWidget(buildTestApp(const BrowsePage()));
    await tester.pumpAndSettle();

      // Verify category header
      expect(find.text('Account'), findsOneWidget);
      expect(find.text('Account Overview'), findsOneWidget);

      final pageScroll = find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      );
      final l10n = AppLocalizations.of(
        tester.element(find.byType(BrowsePage)),
      )!;
      final healthHeader = find.byElementPredicate((element) {
        final widget = element.widget;
        return widget is Text &&
            widget.data == l10n.financialHealth &&
            element.findAncestorWidgetOfExactType<InkWell>() == null;
      });
      await tester.scrollUntilVisible(
        healthHeader,
        120,
        scrollable: pageScroll,
      );
      expect(healthHeader.hitTestable(), findsOneWidget);
      final healthCard = find.descendant(
        of: find.byType(InkWell),
        matching: find.text(l10n.healthReport),
      );
      await tester.scrollUntilVisible(healthCard, 100, scrollable: pageScroll);
      expect(healthCard.hitTestable(), findsOneWidget);
      expect(find.text('See your financial health at a glance.'), findsNothing);
    },
  );

  testWidgets(
      'BrowsePage search filters tools dynamically and shows empty state',
      (tester) async {
    await tester.pumpWidget(buildTestApp(const BrowsePage()));
    await tester.pumpAndSettle();

    // Search for Telegram
    await tester.enterText(find.byType(TextField), 'telegram');
    await tester.pumpAndSettle();

    expect(find.textContaining('Telegram'), findsWidgets);

    // Search for non-existent tool
    await tester.enterText(find.byType(TextField), 'nonexistenttool123');
    await tester.pumpAndSettle();

    expect(find.text('No tools match your search.'), findsOneWidget);

    // Clear search
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();

    expect(find.text('No tools match your search.'), findsNothing);
    expect(find.text('Account'), findsOneWidget);
  });

  testWidgets('BrowsePage keeps the review of the year, new until opened', (
    tester,
  ) async {
    final title = find.text('Your 2026 in review');
    for (final isOpened in [false, true]) {
      await tester.pumpWidget(
        buildTestApp(
          const BrowsePage(),
          yearReview: YearReviewStatus(
            year: 2026,
            isOpened: isOpened,
            isOnHome: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'review');
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(
        tester.element(find.byType(BrowsePage)),
      )!;
      expect(title, findsOneWidget);
      expect(
        find.text(l10n.newBadge),
        isOpened ? findsNothing : findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    }

    // Without a review there is nothing to open.
    await tester.pumpWidget(buildTestApp(const BrowsePage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'review');
    await tester.pumpAndSettle();
    expect(title, findsNothing);
  });

  testWidgets('BrowsePage opens the review with the banner on top', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          subscriptionNotifierProvider.overrideWith(
            () => _TestSubscriptionNotifier(),
          ),
          yearReviewStatusProvider.overrideWith(
            () => _TestYearReview(
              const YearReviewStatus(
                year: 2026,
                isOpened: false,
                isOnHome: true,
              ),
            ),
          ),
        ],
        child: MaterialApp.router(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: GoRouter(
            routes: [
              GoRoute(path: '/', builder: (_, _) => const BrowsePage()),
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
    final banner = find.text('View 2026 review');
    expect(
      tester.getRect(banner).bottom,
      lessThan(tester.getRect(find.byType(TextField)).top),
    );
    // A tile in its group would open the same again. Only the search has it.
    expect(find.byIcon(Icons.health_and_safety_rounded), findsOneWidget);
    expect(find.text('Your 2026 in review'), findsNothing);
    await tester.tap(banner);
    await tester.pumpAndSettle();
    expect(opened, ['/year-in-review/2026?from=insights']);
  });
}
