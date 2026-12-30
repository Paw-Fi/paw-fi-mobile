import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/plaid/widgets/plaid_sync_walkthrough_footer.dart';
import 'package:moneko/l10n/app_localizations.dart';

import '../../../helpers/paywall_test_fonts.dart';

void main() {
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('says what it is doing on one phone width in $locale', (
      tester,
    ) async {
      await tester.runAsync(loadPaywallTestFonts);
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final l10n = lookupAppLocalizations(locale);
      for (final message in [
        l10n.plaidSyncPreparing,
        l10n.plaidSyncConnecting,
        l10n.plaidSyncRetrieving,
        l10n.plaidSyncSyncing,
        l10n.plaidSyncFinalizing,
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: PlaidSyncWalkthroughFooter(
                connectLabel: '',
                isLastPage: true,
                isConnecting: true,
                loadingMessage: message,
                providerName: 'Plaid',
                onContinue: () {},
                onConnect: () {},
              ),
            ),
          ),
        );
        final text = tester.renderObject<RenderParagraph>(find.text(message));
        expect(text.didExceedMaxLines, isFalse, reason: message);
        expect(tester.takeException(), isNull);
      }
    });
  }
}
