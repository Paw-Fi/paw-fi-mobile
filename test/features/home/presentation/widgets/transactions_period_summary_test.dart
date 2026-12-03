import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/widgets/transactions_period_summary.dart';
import 'package:moneko/l10n/app_localizations.dart';

const _mixed = TransactionsFeedSummary(
  transactionCount: 14,
  expenseTotal: 83.20,
  incomeTotal: 1250.75,
  hasMultipleCurrencies: false,
  categorySummaries: [],
  yearlyPeriodTotals: {},
);

Widget _view({
  String selectedType = 'all',
  TransactionsFeedSummary? summary = _mixed,
  bool hasError = false,
  Locale locale = const Locale('en'),
  String currencyCode = 'USD',
  double width = 390,
  double scale = 1,
  bool dark = false,
  bool reduceMotion = true,
}) =>
    MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Center(
            child: SizedBox(
              width: width,
              child: MediaQuery(
                data: MediaQueryData(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: reduceMotion,
                ),
                child: TransactionsPeriodSummary(
                  selectedType: selectedType,
                  periodLabel: 'Mar 1 – Mar 7',
                  summary: summary,
                  hasError: hasError,
                  currencyCode: currencyCode,
                ),
              ),
            ),
          ),
        ),
      ),
    );

void main() {
  testWidgets('labels and announces exact income and spending independently',
      (tester) async {
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(_view());
    expect(find.text('Mar 1 – Mar 7'), findsOneWidget);
    expect(find.text(r'$1,250.75'), findsOneWidget);
    expect(find.text(r'$83.20'), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Total Income')).value,
      '1,250.75 USD',
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Total Spent')).value,
      '83.20 USD',
    );
    expect(find.bySemanticsLabel(r'$1,250.75'), findsNothing);

    await tester.pumpWidget(_view(selectedType: 'income'));
    expect(find.text(r'$1,250.75'), findsOneWidget);
    expect(find.text('Total Spent'), findsNothing);

    await tester.pumpWidget(_view(selectedType: 'expense'));
    expect(find.text(r'$83.20'), findsOneWidget);
    expect(find.text('Total Income'), findsNothing);
    semantics.dispose();
  });

  testWidgets('distinguishes unresolved and failed totals from a real zero',
      (tester) async {
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(_view(selectedType: 'income', summary: null));
    expect(find.text(r'$0'), findsNothing);
    final height =
        tester.getSize(find.byType(TransactionsPeriodSummary)).height;
    expect(tester.getSemantics(find.bySemanticsLabel('Total Income')).value,
        startsWith('Loading'));

    await tester.pumpWidget(
      _view(selectedType: 'income', summary: null, hasError: true),
    );
    expect(find.text(r'$0'), findsNothing);
    expect(find.text('Failed to load'), findsOneWidget);

    await tester.pumpWidget(_view(
      selectedType: 'income',
      summary: const TransactionsFeedSummary.empty(),
    ));
    expect(find.text(r'$0'), findsOneWidget);
    expect(tester.getSize(find.byType(TransactionsPeriodSummary)).height,
        closeTo(height, 2));
    semantics.dispose();
  });

  testWidgets('animates in a resolved amount without keeping old totals',
      (tester) async {
    await tester.pumpWidget(_view(reduceMotion: false));
    await tester.pumpWidget(
      _view(selectedType: 'income', summary: null, reduceMotion: false),
    );
    expect(find.text(r'$1,250.75'), findsNothing);
    expect(find.text(r'$83.20'), findsNothing);
    await tester.pumpAndSettle();

    await tester.pumpWidget(_view(selectedType: 'income', reduceMotion: false));
    await tester.pumpAndSettle();
    expect(find.text(r'$1,250.75'), findsOneWidget);
  });

  testWidgets('lays out large negative RTL amounts without truncating',
      (tester) async {
    const large = TransactionsFeedSummary(
      transactionCount: 2,
      expenseTotal: -9876543210.25,
      incomeTotal: 12345678901.98,
      hasMultipleCurrencies: false,
      categorySummaries: [],
      yearlyPeriodTotals: {},
    );
    await tester.pumpWidget(
      _view(
        summary: large,
        width: 288,
        scale: 2.0,
        locale: const Locale('ur'),
        currencyCode: 'USD',
      ),
    );
    final urduNumber = NumberFormat.decimalPatternDigits(
      locale: 'ur',
      decimalDigits: 2,
    );
    final negative = find.byKey(const ValueKey((-9876543210.25, 'USD')));
    final positive = find.byKey(const ValueKey((12345678901.98, 'USD')));
    expect(negative, findsOneWidget);
    expect(positive, findsOneWidget);
    final negativeText = tester.widget<Text>(negative);
    expect(
      negativeText.data,
      contains(urduNumber.format(large.expenseTotal.abs())),
    );
    expect(negativeText.data, contains(urduNumber.symbols.MINUS_SIGN));
    expect(
      tester.widget<Text>(positive).data,
      contains(urduNumber.format(large.incomeTotal)),
    );
    expect(negativeText.maxLines, isNull);
    expect(
      tester.getRect(negative).overlaps(tester.getRect(positive)),
      isFalse,
    );
    expect(tester.getRect(negative).width, lessThanOrEqualTo(256));
    expect(tester.takeException(), isNull);
  });

  testWidgets('uses locale currency placement and native precision',
      (tester) async {
    await tester
        .pumpWidget(_view(locale: const Locale('de'), currencyCode: 'EUR'));
    expect(find.text('1.250,75\u00a0€'), findsOneWidget);
    await tester.pumpWidget(_view(currencyCode: 'JPY'));
    expect(find.text('¥1,251'), findsOneWidget);
    await tester.pumpWidget(_view(currencyCode: 'KWD'));
    expect(find.textContaining('1,250.750'), findsOneWidget);
  });

  for (final dark in [false, true]) {
    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('totals fit a narrow viewport at ${scale}x (dark: $dark)',
          (tester) async {
        await tester.pumpWidget(_view(
          width: 288,
          scale: scale,
          dark: dark,
          locale: const Locale('de'),
          currencyCode: 'EUR',
        ));

        final income = tester.getRect(find.text('1.250,75\u00a0€'));
        final expenses = tester.getRect(find.text('83,20\u00a0€'));
        expect(income.overlaps(expenses), isFalse);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
