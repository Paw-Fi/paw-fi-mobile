import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/bank_payments/presentation/pages/bank_payments_page.dart';
import 'package:moneko/features/bank_payments/presentation/widgets/bank_payments_to_check.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';

import '../../bank_payment_fixtures.dart';
import '../../bank_screen_harness.dart';

void main() {
  late FakeBankPaymentQuestions questions;

  Map<String, dynamic> asks(int personal, {int space = 0}) => listJson(
    questions: [
      for (var i = 0; i < personal; i++) questionJson('personal_$i'),
      for (var i = 0; i < space; i++)
        questionJson('space_$i', householdId: 'space_1'),
    ],
    // Only listed, never asked.
    transfers: [transferJson('sam')],
  );

  Future<void> pump(
    WidgetTester tester,
    Map<String, dynamic>? asked,
    Widget child, {
    Locale locale = const Locale('en'),
    double textScale = 1,
    ThemeData? theme,
  }) async {
    questions = FakeBankPaymentQuestions(asked);
    await pumpBankScreen(
      tester,
      Scaffold(body: ListView(children: [child, const Text('below')])),
      questions: questions,
      locale: locale,
      size: smallPhone,
      textScale: textScale,
      theme: theme,
    );
  }

  Future<void> ask(WidgetTester tester, Map<String, dynamic> asked) async {
    questions.asked = asked;
    await questions.refresh();
    await tester.pumpAndSettle();
  }

  double top(WidgetTester tester) => tester.getTopLeft(find.text('below')).dy;

  group('the card', () {
    testWidgets('takes no space while there is nothing', (tester) async {
      await pump(tester, null, const BankPaymentsToCheckCard());
      expect(top(tester), 0);
      await ask(tester, asks(0));
      expect(top(tester), 0);
    });

    testWidgets('counts Personal and every Space and leads there', (
      tester,
    ) async {
      await pump(tester, asks(2, space: 3), const BankPaymentsToCheckCard());
      expect(find.text('5 payments to check'), findsOneWidget);
      expect(find.byIcon(Icons.close_rounded), findsNothing);
      await tester.tap(find.text('5 payments to check'));
      await tester.pumpAndSettle();
      expect(find.byType(BankPaymentsPage), findsOneWidget);
    });
  });

  group('the banner', () {
    const personal = BankPaymentsBanner(householdId: null);

    testWidgets('counts its own Space only', (tester) async {
      await pump(tester, asks(1, space: 3), personal);
      expect(find.text('1 payment to check'), findsOneWidget);
      await pump(
        tester,
        asks(1, space: 3),
        const BankPaymentsBanner(key: Key('s'), householdId: 'space_1'),
      );
      expect(find.text('3 payments to check'), findsOneWidget);
    });

    testWidgets('closed, it comes back only when there is more', (
      tester,
    ) async {
      await pump(tester, asks(3, space: 1), personal);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(top(tester), 0);
      final container = ProviderScope.containerOf(
        tester.element(find.text('below')),
      );
      // Its own Space, and only for this account.
      expect(container.read(bankPaymentsBannerProvider('space_1')), 1);
      expect(container.read(sharedPreferencesProvider).getKeys(), {
        'bank_payments_banner_closed_owner_personal',
      });

      await ask(tester, asks(3));
      expect(top(tester), 0);
      // Two were answered, so a third one is news again.
      await ask(tester, asks(1));
      expect(top(tester), 0);
      await ask(tester, asks(2));
      expect(find.text('2 payments to check'), findsOneWidget);
    });
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('fits a small phone with large text in $locale', (
      tester,
    ) async {
      await pump(
        tester,
        asks(100),
        const BankPaymentsBanner(householdId: null),
        locale: locale,
        textScale: 2,
        theme: AppTheme.darkTheme(),
      );
      expect(find.textContaining('100'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
