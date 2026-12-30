import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_kind.dart';
import 'package:moneko/features/bank_payments/presentation/widgets/bank_payment_kind_sheet.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/l10n/app_localizations.dart';

import '../../../../helpers/paywall_test_fonts.dart';
import '../../../../helpers/small_screen_sheet_harness.dart';
import '../../bank_payment_fixtures.dart';
import '../../bank_screen_harness.dart';

void main() {
  for (final MapEntry(key: name, value: theme) in sheetThemes.entries) {
    testWidgets('looks like every sheet in the $name theme', (tester) async {
      final result = await openSheetOnSmallScreen<BankPaymentChoice>(
        tester,
        theme: theme(),
        open: (context) => showBankPaymentKindSheet(
          context,
          isIncome: false,
          selected: BankPaymentKind.debt,
        ),
      );
      expectSheetBackground(tester, theme());
      // What it is taken for is marked; whom it is for is not a choice here.
      final selected = find.widgetWithText(ListTile, 'Card or loan payment');
      expect(
        find.descendant(
          of: selected,
          matching: find.byIcon(Icons.check_rounded),
        ),
        findsOneWidget,
      );
      expect(find.byType(AdaptiveSwitch), findsNothing);
      await tester.tap(selected);
      await tester.pumpAndSettle();
      expect(await result, (kind: BankPaymentKind.debt, isForSimilar: false));
    });
  }

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('fits a small phone with large text in $locale', (
      tester,
    ) async {
      await tester.runAsync(loadPaywallTestFonts);
      await pumpBankScreen(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showBankPaymentKindSheet(
                context,
                isIncome: true,
                isForSimilar: false,
                canReset: true,
              ),
              child: const Text('open'),
            ),
          ),
        ),
        questions: FakeBankPaymentQuestions(listJson()),
        locale: locale,
        size: smallPhone,
        textScale: 2,
        theme: AppTheme.darkTheme(),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final l10n = lookupAppLocalizations(locale);
      final last = find.text(l10n.bankPaymentLetMonekoDecide);
      await tester.scrollUntilVisible(
        last,
        120,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('bank-payment-kinds')),
          matching: find.byType(Scrollable),
        ),
      );
      // The switch below stays in reach while the list is scrolled.
      expect(find.byType(AdaptiveSwitch).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
