import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/widgets/pocket_detail_membership_widgets.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  PocketEnvelope pocket({
    int missing = 0,
    int estimated = 0,
    int provisional = 0,
  }) => PocketEnvelope(
    id: 'travel',
    name: 'Travel',
    budgetAmountCents: 50000,
    spent: 0,
    currency: 'EUR',
    currencyTracking: 'all',
    fxMissingCount: missing,
    fxEstimatedCount: estimated,
    fxProvisionalCount: provisional,
    lastUpdated: DateTime(2026, 12, 1),
  );

  Future<void> pump(WidgetTester tester, PocketEnvelope? value) =>
      tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: PocketConversionNotice(pocket: value)),
        ),
      );

  const estimatedText = 'Includes estimated currency conversions';

  testWidgets('hidden when every amount converted exactly', (tester) async {
    await pump(tester, pocket());
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.info_outline_rounded), findsNothing);
  });

  testWidgets('hidden while the Pocket is unknown', (tester) async {
    await pump(tester, null);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.info_outline_rounded), findsNothing);
  });

  testWidgets('uncounted expenses take precedence over estimates', (
    tester,
  ) async {
    await pump(tester, pocket(missing: 2, estimated: 1));
    await tester.pumpAndSettle();
    expect(
      find.text("2 expenses aren't counted — no exchange rate"),
      findsOneWidget,
    );
    expect(find.text(estimatedText), findsNothing);
  });

  testWidgets('a single uncounted expense uses the singular', (tester) async {
    await pump(tester, pocket(missing: 1));
    await tester.pumpAndSettle();
    expect(
      find.text("1 expense isn't counted — no exchange rate"),
      findsOneWidget,
    );
  });

  testWidgets('estimated and provisional conversions are flagged', (
    tester,
  ) async {
    await pump(tester, pocket(provisional: 1));
    await tester.pumpAndSettle();
    expect(find.text(estimatedText), findsOneWidget);

    await pump(tester, pocket(estimated: 3));
    await tester.pumpAndSettle();
    expect(find.text(estimatedText), findsOneWidget);
  });

  testWidgets('appears and disappears with a transition', (tester) async {
    await pump(tester, pocket());
    await tester.pumpAndSettle();

    await pump(tester, pocket(estimated: 1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(estimatedText), findsOneWidget);
    await tester.pumpAndSettle();

    await pump(tester, pocket());
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.text(estimatedText),
      findsOneWidget,
      reason: 'the outgoing notice fades instead of vanishing',
    );
    await tester.pumpAndSettle();
    expect(find.text(estimatedText), findsNothing);
  });
}
