import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/pockets/domain/pocket_detail_membership.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/widgets/pocket_detail_membership_widgets.dart';
import 'package:moneko/l10n/app_localizations.dart';

void main() {
  ExpenseEntry entry(String id, {required String type, int? multiplier}) =>
      ExpenseEntry(
        id: id,
        date: DateTime(2026, 12, 10),
        createdAt: DateTime(2026, 12, 10),
        amountCents: 4000,
        currency: 'EUR',
        category: 'shopping',
        type: type,
        analyticsSpendingMultiplier: multiplier,
      );
  final purchase = entry('shoes', type: 'expense', multiplier: 1);
  final refund = entry('refund', type: 'income', multiplier: -1);

  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );

  Text amountText(WidgetTester tester) => tester.widget<Text>(
    find.byWidgetPredicate(
      (widget) => widget is Text && (widget.data ?? '').contains('40'),
    ),
  );

  PocketMemberTransactionRow memberRow(ExpenseEntry expense) =>
      PocketMemberTransactionRow(
        expense: expense,
        member: PocketDetailMember(
          expense: expense,
          membership: PocketMembership.category,
          contributionCents: 4000,
          status: PocketContributionStatus.native,
        ),
        pocketCurrency: 'EUR',
        isLast: true,
      );

  testWidgets('a refund in a Pocket shows as money back', (tester) async {
    await pump(tester, memberRow(refund));
    await tester.pumpAndSettle();
    final text = amountText(tester);
    final colors = Theme.of(tester.element(find.byType(Scaffold))).colorScheme;
    expect(text.data, startsWith('+'));
    expect(text.style?.color, colors.success);

    await pump(tester, memberRow(purchase));
    await tester.pumpAndSettle();
    expect(amountText(tester).data, isNot(startsWith('+')));
  });

  testWidgets('a refund taken out of a Pocket still shows as money back', (
    tester,
  ) async {
    await pump(
      tester,
      PocketRemovedSection(
        rows: [PocketRemovedRow(expense: refund, categoryMatches: true)],
        pocketCurrency: 'EUR',
        onAddBack: null,
      ),
    );
    await tester.tap(find.byType(InkWell).first);
    await tester.pumpAndSettle();
    expect(amountText(tester).data, startsWith('+'));
  });
}
