import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_questions.dart';
import 'package:moneko/features/bank_payments/presentation/providers/stored_transaction_provider.dart';
import 'package:moneko/features/bank_payments/presentation/widgets/bank_payment_match_row.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/l10n/app_localizations.dart';

import '../../bank_payment_fixtures.dart';
import '../../bank_screen_harness.dart';

/// "Matched with your bank" in the details of a transaction.
void main() {
  late FakeBankPaymentQuestions questions;

  Future<void> pump(
    WidgetTester tester, {
    bool? hasBankMatch = true,
    String userId = 'owner',
    bool isEnabled = true,
    Locale locale = const Locale('en'),
    double textScale = 1,
    ThemeData? theme,
  }) async {
    questions = FakeBankPaymentQuestions(listJson());
    await pumpBankScreen(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              // The details of a transaction scroll.
              builder: (_) => Dialog(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('details'),
                      BankPaymentMatchRow(
                        expenseId: 'dinner',
                        isEnabled: isEnabled,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
      questions: questions,
      overrides: [
        storedTransactionProvider.overrideWith(
          (ref, id) async => id != 'dinner'
              ? null
              : ExpenseEntry.fromJson({
                  'id': 'dinner',
                  'user_id': userId,
                  'date': '2026-12-20',
                  'amount_cents': 4500,
                  'currency': 'CAD',
                  'type': 'expense',
                  'created_at': '2026-12-20T09:00:00Z',
                  'has_bank_match': hasBankMatch,
                }),
        ),
      ],
      locale: locale,
      size: smallPhone,
      textScale: textScale,
      theme: theme,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  double height(WidgetTester tester) =>
      tester.getSize(find.byType(BankPaymentMatchRow)).height;
  Future<void> letNoticeGo(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  }

  for (final hasBankMatch in [false, null]) {
    testWidgets('takes no space when the match is $hasBankMatch', (
      tester,
    ) async {
      await pump(tester, hasBankMatch: hasBankMatch);
      expect(height(tester), 0);
    });
  }

  testWidgets('leaves the match of another member to them', (tester) async {
    await pump(tester, userId: 'partner');
    expect(height(tester), 0);
  });

  testWidgets('takes the two apart, and back together', (tester) async {
    await pump(tester);
    expect(find.text('Matched with your bank'), findsOneWidget);
    questions.separated = 'dinner,kiro';
    await tester.tap(find.text('Not the same payment'));
    await tester.pumpAndSettle();
    // What the details show is no longer true.
    expect(find.text('details'), findsNothing);
    expect(find.text('Two payments'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(questions.answers, [('dinner,kiro', BankPaymentAnswer.same)]);
    await letNoticeGo(tester);
  });

  testWidgets('says nothing when they were two already', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Not the same payment'));
    await tester.pumpAndSettle();
    expect(find.text('details'), findsNothing);
    expect(find.text('Undo'), findsNothing);
  });

  testWidgets('keeps the details open when it fails', (tester) async {
    await pump(tester);
    questions.separated = Exception('offline');
    await tester.tap(find.text('Not the same payment'));
    await tester.pumpAndSettle();
    expect(find.text('details'), findsOneWidget);
    // And can be tried again.
    questions.separated = 'dinner,kiro';
    await letNoticeGo(tester);
    await tester.tap(find.text('Not the same payment'));
    await tester.pumpAndSettle();
    expect(find.text('details'), findsNothing);
    await letNoticeGo(tester);
  });

  testWidgets('waits while something else is unsaved', (tester) async {
    await pump(tester, isEnabled: false);
    questions.separated = 'dinner,kiro';
    await tester.tap(find.text('Not the same payment'));
    await tester.pumpAndSettle();
    expect(find.text('details'), findsOneWidget);
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('fits a small phone with large text in $locale', (
      tester,
    ) async {
      await pump(
        tester,
        locale: locale,
        textScale: 2,
        theme: AppTheme.darkTheme(),
      );
      expect(height(tester), greaterThan(44));
      expect(tester.takeException(), isNull);
    });
  }
}
