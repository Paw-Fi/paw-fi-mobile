import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/insights/presentation/pages/browse_page.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _TestSubscriptionNotifier extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => null;
}

void main() {
  Widget buildTestApp(Widget child) {
    return ProviderScope(
      overrides: [
        subscriptionNotifierProvider
            .overrideWith(() => _TestSubscriptionNotifier()),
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
}
