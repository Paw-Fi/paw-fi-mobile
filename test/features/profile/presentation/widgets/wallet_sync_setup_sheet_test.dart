import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/profile/presentation/widgets/wallet_sync_setup_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('$locale: the Apple Pay guide connects the currency too', (
      tester,
    ) async {
      // The test font is about twice as wide as the app's.
      tester.view.physicalSize = const Size(1600, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: WalletSyncSetupSheet(onFinish: () {}, isSyncing: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Without this step a payment abroad arrives as a bare number and is
      // saved in the wallet's currency.
      final titles = tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data ?? '')
          .toList();
      final last = titles.indexOf('8');
      expect(last, isNot(-1), reason: 'eight numbered steps');
      final l10n = await AppLocalizations.delegate.load(locale);
      expect(
        titles[titles.indexOf('6') + 1],
        l10n.mapCurrencyFromShortcutInput,
      );
      expect(titles[last + 1], l10n.enableRunImmediately);
      expect(l10n.mapCurrencyFromShortcutInput, isNotEmpty);
      expect(tester.takeException(), isNull);
    });
  }
}
