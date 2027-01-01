import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_questions.dart';
import 'package:moneko/features/bank_payments/presentation/pages/bank_payments_page.dart';
import 'package:moneko/features/bank_payments/presentation/widgets/bank_payment_cards.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/async_data_skeleton.dart';

import '../../../../helpers/fake_ai_consent.dart';
import '../../bank_payment_fixtures.dart';
import '../../bank_screen_harness.dart';

/// [asked] with the fixtures' 2026 dates in the running year: only days of
/// another year are shown with their year.
Object? _inThisYear(Object? asked) => asked is Map<String, dynamic>
    ? jsonDecode(
        jsonEncode(asked).replaceAll('"2026-', '"${DateTime.now().year}-'),
      )
    : asked;

void main() {
  late FakeBankPaymentQuestions questions;

  Future<void> pump(
    WidgetTester tester,
    Object? asked, {
    FakeAiConsent? consent,
    Locale locale = const Locale('en'),
    Size size = const Size(390, 844),
    double textScale = 1,
    ThemeData? theme,
  }) async {
    questions = FakeBankPaymentQuestions(_inThisYear(asked));
    await pumpBankScreen(
      tester,
      const BankPaymentsPage(),
      questions: questions,
      consent: consent,
      wallets: [
        testWallet('wallet_cash', 'Cash'),
        testWallet('wallet_bank', 'Chequing'),
      ],
      locale: locale,
      size: size,
      textScale: textScale,
      theme: theme,
      settle: asked != null,
    );
  }

  final cards = find.byType(BankPaymentQuestionCard);
  Finder inside(Finder card, String text) =>
      find.descendant(of: card, matching: said(text));

  testWidgets('shows what is asked, a payee at a time', (tester) async {
    await pump(
      tester,
      listJson(
        questions: [
          questionJson('rent'),
          questionJson(
            'oma',
            merchant: 'Oma Hildegard',
            rawText: 'Oma Hildegard',
            direction: 'in',
            count: 1,
            totals: const {'EUR': 5000},
            first: '2026-12-24',
            last: '2026-12-24',
            householdId: 'space_1',
          ),
        ],
      ),
    );
    expect(find.text('Payments to check'), findsOneWidget);
    // Nobody has to be here: the payments count.
    expect(
      find.text('They already count. A quick answer makes your numbers exact.'),
      findsOneWidget,
    );
    expect(cards, findsNWidgets(2));
    expect(inside(cards.first, 'PayPal'), findsOneWidget);
    expect(inside(cards.first, 'PAYPAL *RENT 4711'), findsOneWidget);
    expect(inside(cards.first, r'-C$2,401'), findsOneWidget);
    expect(
      inside(cards.first, '2 transactions · Nov 27 – Dec 27'),
      findsOneWidget,
    );
    expect(inside(cards.last, '+€50'), findsOneWidget);
    expect(inside(cards.last, 'Dec 24 · Casa Müller'), findsOneWidget);
    // Only the bank's own words that say more than the name are repeated.
    expect(inside(cards.last, 'Oma Hildegard'), findsOneWidget);
    expect(questions.refreshes, 1);
  });

  testWidgets('one tap answers, another takes it back', (tester) async {
    await pump(
      tester,
      listJson(questions: [questionJson('rent'), questionJson('taxi')]),
    );
    final open = tester.getSize(cards.first).height;
    await tester.tap(inside(cards.first, 'Spending'));
    await tester.pumpAndSettle();
    expect(questions.answers, [('rent', 'consumer_spend')]);
    expect(inside(cards.first, 'PayPal · Spending'), findsOneWidget);
    expect(tester.getSize(cards.first).height, lessThan(open));
    // It stays where it was, so nothing else moves under the finger.
    expect(cards, findsNWidgets(2));

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(questions.answers, [('rent', 'consumer_spend'), ('rent', null)]);
    expect(tester.getSize(cards.first).height, open);
  });

  testWidgets('a double tap is one answer', (tester) async {
    await pump(tester, listJson(questions: [questionJson('rent')]));
    final button = tester.getCenter(find.text('Transfer'));
    await tester.tapAt(button);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(button);
    await tester.pumpAndSettle();
    expect(questions.answers, [('rent', 'transfer_out')]);
  });

  testWidgets('everything else a payment can be is one tap further', (
    tester,
  ) async {
    await pump(tester, listJson(questions: [questionJson('rent')]));
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Card or loan payment'), findsOneWidget);
    expect(find.text('Cash withdrawal'), findsOneWidget);
    // Each says what it does to the numbers.
    expect(find.text('Counts as spending'), findsNWidgets(2));
    expect(find.text("Doesn't count"), findsNWidgets(4));
    await tester.tap(find.text('Something else'));
    await tester.pumpAndSettle();
    expect(questions.answers, [('rent', 'unknown')]);
    expect(said('PayPal · Something else'), findsOneWidget);
  });

  testWidgets('money that came in has its own answers', (tester) async {
    await pump(
      tester,
      listJson(questions: [questionJson('oma', direction: 'in')]),
    );
    expect(find.text('Income'), findsOneWidget);
    expect(find.text('Transfer'), findsOneWidget);
    expect(find.text('Refund'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Lowers your spending'), findsOneWidget);
    await tester.tap(find.text('Money from a loan'));
    await tester.pumpAndSettle();
    expect(questions.answers, [('oma', 'loan_disbursement')]);
  });

  testWidgets('closing the options answers nothing', (tester) async {
    await pump(tester, listJson(questions: [questionJson('rent')]));
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(questions.answers, isEmpty);
    expect(find.text('Spending'), findsOneWidget);
  });

  testWidgets('a possible duplicate comes first and shows both sides', (
    tester,
  ) async {
    await pump(
      tester,
      listJson(
        questions: [questionJson('rent')],
        pairs: [pairJson('dinner', 'kiro')],
      ),
    );
    final pair = find.byType(BankPaymentPairCard);
    expect(tester.getTopLeft(pair).dy, lessThan(tester.getTopLeft(cards).dy));
    expect(inside(pair, 'Is this the same payment?'), findsOneWidget);
    expect(inside(pair, r'-C$45'), findsOneWidget);
    expect(inside(pair, 'Dinner · Dec 19 · Cash'), findsOneWidget);
    expect(inside(pair, 'SQ *KIRO 88 · Dec 20 · Chequing'), findsOneWidget);

    await tester.tap(find.text('Two payments'));
    await tester.pumpAndSettle();
    expect(inside(pair, 'Dinner · Two payments'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Same payment'));
    await tester.pumpAndSettle();
    expect(questions.answers, [
      ('dinner,kiro', BankPaymentAnswer.separate),
      ('dinner,kiro', null),
      ('dinner,kiro', BankPaymentAnswer.same),
    ]);
  });

  testWidgets('an entry without a name is called by its category', (
    tester,
  ) async {
    await pump(
      tester,
      listJson(
        pairs: [
          pairJson('dinner', 'kiro', entryName: null, entryWalletId: null),
        ],
      ),
    );
    expect(said('Restaurants · Dec 19'), findsOneWidget);
  });

  testWidgets('uncounted transfers wait folded below', (tester) async {
    await pump(
      tester,
      listJson(
        questions: [questionJson('rent')],
        transfers: [transferJson('sam'), transferJson('kim')],
      ),
    );
    expect(find.text("2 payments that don't count"), findsOneWidget);
    expect(find.byType(BankTransferRow), findsNothing);
    await tester.tap(find.text("2 payments that don't count"));
    await tester.pumpAndSettle();
    expect(find.byType(BankTransferRow), findsNWidgets(2));
    expect(find.text('Transfer · Dec 20'), findsNWidgets(2));

    await tester.tap(said('E-Transfer Sam').first);
    await tester.pumpAndSettle();
    // What it is taken for is marked.
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.tap(find.text('Counts as spending').first);
    await tester.pumpAndSettle();
    expect(questions.answers, [('sam', 'consumer_spend')]);
    expect(said('E-Transfer Sam · Spending'), findsOneWidget);
  });

  testWidgets('says so when nothing is left, also with transfers', (
    tester,
  ) async {
    await pump(tester, listJson(transfers: [transferJson('sam')]));
    expect(find.text('All sorted'), findsOneWidget);
    expect(find.text("1 payment that doesn't count"), findsOneWidget);
  });

  testWidgets('a repayment says that it is one, and can be counted', (
    tester,
  ) async {
    await pump(
      tester,
      listJson(
        transfers: [
          transferJson(
            'visa',
            merchant: 'OTHER BANK VISA',
            analyticsClass: 'debt_payment',
          ),
          transferJson(
            'lender',
            merchant: 'LENDER',
            direction: 'in',
            analyticsClass: 'loan_disbursement',
          ),
        ],
      ),
    );
    await tester.tap(find.text("2 payments that don't count"));
    await tester.pumpAndSettle();
    expect(find.text('Money from a loan · Dec 20'), findsOneWidget);

    await tester.tap(find.text('Card or loan payment · Dec 20'));
    await tester.pumpAndSettle();
    final option = find.widgetWithText(ListTile, 'Card or loan payment');
    expect(tester.widget<ListTile>(option).selected, isTrue);
    await tester.tap(find.widgetWithText(ListTile, 'Spending'));
    await tester.pumpAndSettle();
    expect(questions.answers, [('visa', 'consumer_spend')]);
    expect(said('OTHER BANK VISA · Spending'), findsOneWidget);
  });

  testWidgets('waits with a skeleton, and offers another try', (tester) async {
    await pump(tester, null);
    await tester.pump();
    expect(find.byType(AsyncDataSkeleton), findsOneWidget);

    questions.asked = Exception('offline');
    await questions.refresh();
    await tester.pumpAndSettle();
    expect(find.byType(AsyncDataSkeleton), findsNothing);
    expect(find.text('All sorted'), findsNothing);
    questions.asked = listJson(questions: [questionJson('rent')]);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(cards, findsOneWidget);
  });

  testWidgets('an answer that cannot be kept opens the card again', (
    tester,
  ) async {
    await pump(tester, listJson(questions: [questionJson('rent')]));
    questions.answerError = StateError('no storage');
    await tester.tap(find.text('Spending'));
    await tester.pumpAndSettle();
    expect(find.text('Spending'), findsOneWidget);
    expect(find.text('Undo'), findsNothing);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });

  group('AI', () {
    final asked = listJson(
      questions: [questionJson('rent')],
      hasUnsorted: true,
    );

    testWidgets('is offered, and asks for consent first', (tester) async {
      final consent = FakeAiConsent();
      await pump(tester, asked, consent: consent);
      expect(
        find.text(
          'Your bank gave no category for some payments. AI can find one.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Sort with AI'));
      // The button turns until the user has decided.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(questions.sortings, 0);
      final l10n = AppLocalizations.of(tester.element(cards))!;
      final allow = find.text(l10n.aiConsentAllow);
      await tester.ensureVisible(allow);
      await tester.pump();
      await tester.tap(allow);
      await tester.pumpAndSettle();
      expect(consent.saves, [true]);
      expect(questions.sortings, 1);
      expect(find.text('Sort with AI'), findsNothing);
    });

    testWidgets('is not mentioned where it runs by itself', (tester) async {
      await pump(tester, asked, consent: FakeAiConsent(true));
      expect(find.text('Sort with AI'), findsNothing);
    });

    testWidgets('is not mentioned when it has nothing to do', (tester) async {
      await pump(tester, listJson(questions: [questionJson('rent')]));
      expect(find.text('Sort with AI'), findsNothing);
    });
  });

  testWidgets('every button names its payee to a screen reader', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, listJson(questions: [questionJson('rent')]));
    for (final label in ['Spending', 'Transfer', 'More Options']) {
      final node = tester.getSemantics(find.bySemanticsLabel('$label, PayPal'));
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      expect(node.rect.height, greaterThanOrEqualTo(44));
    }
    semantics.dispose();
  });

  final everything = listJson(
    hasUnsorted: true,
    questions: [
      questionJson(
        'rent',
        merchant: 'Stadtwerke Oberhausen-Rheinland GmbH & Co. KGaA',
        rawText: 'SEPA-LASTSCHRIFT 2026/12 MANDATSREFERENZ 00000471100815',
        totals: const {'VND': 98765432100, 'KWD': 1234567, 'JPY': 9900000},
        first: '2025-11-27',
        householdId: 'space_1',
      ),
      questionJson('oma', merchant: 'سارہ احمد', rawText: 'سارہ احمد'),
      questionJson('nobody', merchant: null, rawText: null, direction: 'in'),
    ],
    pairs: [pairJson('dinner', 'kiro', amountCents: 123456789)],
    transfers: [transferJson('sam')],
  );
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('fits a small phone with large text in $locale', (
      tester,
    ) async {
      await pump(
        tester,
        everything,
        locale: locale,
        size: smallPhone,
        textScale: 2,
        theme: AppTheme.darkTheme(),
      );
      // Every card is built on the way down; an overflow is an error.
      await tester.dragUntilVisible(
        find.textContaining('1', skipOffstage: false).last,
        find.byType(Scrollable).first,
        const Offset(0, -200),
      );
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -6000));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('reads from right to left in Urdu', (tester) async {
    await pump(
      tester,
      listJson(questions: [questionJson('rent', rawText: null)]),
      locale: const Locale('ur'),
    );
    final name = tester.getRect(said('PayPal'));
    final amount = tester.getRect(find.textContaining('2,401'));
    expect(name.left, greaterThan(amount.right));
    expect(name.right, greaterThan(340));
  });

  for (final (language, name, month) in [
    ('ur', 'Corner bakery', 'دسمبر'),
    ('de', 'محمد احمد', 'Dez'),
  ]) {
    testWidgets('the day stays next to its month after "$name" in $language', (
      tester,
    ) async {
      await pump(
        tester,
        listJson(pairs: [pairJson('dinner', 'kiro', entryName: name)]),
        locale: Locale(language),
        size: const Size(900, 844),
      );
      final line = tester.renderObject<RenderParagraph>(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText().contains(name),
        ),
      );
      double left(String part) {
        final start = line.text.toPlainText().indexOf(part);
        final end = start + part.length;
        return line
            .getBoxesForSelection(
              TextSelection(baseOffset: start, extentOffset: end),
            )
            .first
            .left;
      }

      final read = [left(name), left('19'), left(month)];
      expect(
        language == 'ur' ? read.reversed : read,
        orderedEquals([...read]..sort()),
      );
    });
  }
}
