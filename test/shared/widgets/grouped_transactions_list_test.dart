import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/grouped_transactions_list.dart';
import 'package:moneko/shared/widgets/transaction_list_tile.dart';

ExpenseEntry _entry({
  required String id,
  required int amountCents,
  required String currency,
  String? bankAccountId,
  bool analyticsIsFinal = true,
  bool providerRecurring = false,
}) {
  final date = DateTime(2026, 5, 22);
  return ExpenseEntry(
    id: id,
    date: date,
    amountCents: amountCents,
    currency: currency,
    category: 'food',
    rawText: 'Lunch',
    bankAccountId: bankAccountId,
    analyticsIsFinal: analyticsIsFinal,
    providerRecurring: providerRecurring,
    createdAt: date,
  );
}

/// The list as the pages show it.
Widget _list(
  List<ExpenseEntry> transactions, {
  required String currency,
  Map<String, ExpenseEntry>? rowDisplayTransactionsById,
}) {
  return CustomScrollView(
    slivers: [
      SliverGroupedTransactionsList(
        items: buildGroupedTransactionRenderItems(transactions),
        currency: currency,
        rowDisplayTransactionsById: rowDisplayTransactionsById,
      ),
    ],
  );
}

void main() {
  testWidgets(
    'keeps converted group totals while rows use source-currency entries',
    (tester) async {
      final convertedEntry = _entry(
        id: 'tx-1',
        amountCents: 500,
        currency: 'USD',
      );
      final originalEntry = _entry(
        id: 'tx-1',
        amountCents: 2000,
        currency: 'EUR',
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: _list(
                [convertedEntry],
                currency: 'USD',
                rowDisplayTransactionsById: {'tx-1': originalEntry},
              ),
            ),
          ),
        ),
      );

      expect(find.text('-\$5'), findsWidgets);
      expect(find.text('-€20'), findsOneWidget);
    },
  );

  testWidgets('shows pending tag for non-final bank transactions',
      (tester) async {
    final pendingEntry = _entry(
      id: 'pending-tx',
      amountCents: 500,
      currency: 'USD',
      bankAccountId: 'bank-account-1',
      analyticsIsFinal: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: _list(
              [pendingEntry],
              currency: 'USD',
            ),
          ),
        ),
      ),
    );

    expect(find.text('Pending'), findsOneWidget);
  });

  testWidgets('supports the shared left-swipe delete action for actual rows',
      (tester) async {
    final entry = _entry(id: 'deletable-tx', amountCents: 500, currency: 'USD');
    var deletedId = '';

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                SliverGroupedTransactionsList(
                  items: buildGroupedTransactionRenderItems([entry]),
                  currency: 'USD',
                  onTransactionDelete: (expense) => deletedId = expense.id,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.byType(Slidable), findsOneWidget);
    await tester.drag(find.byType(Slidable), const Offset(-400, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.delete));
    expect(deletedId, entry.id);
  });

  testWidgets('shows pending tag alongside a custom subtitle', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: TransactionListTile(
              category: 'food',
              title: 'Food',
              amount: 5,
              currency: 'USD',
              isIncome: false,
              subtitleWidget: Text('Personal'),
              showPendingChip: true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Personal'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
  });

  testWidgets('shows recurring tag for projected recurring occurrences',
      (tester) async {
    final projectedEntry = _entry(
      id: 'recurring_template-1_20260522',
      amountCents: 500,
      currency: 'USD',
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: _list(
              [projectedEntry],
              currency: 'USD',
            ),
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.repeat), findsOneWidget);
  });

  testWidgets('shows recurring tag for provider-confirmed ledger transactions',
      (tester) async {
    final providerRecurringEntry = _entry(
      id: 'posted-bank-transaction',
      amountCents: 500,
      currency: 'USD',
      providerRecurring: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: _list(
              [providerRecurringEntry],
              currency: 'USD',
            ),
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.repeat), findsOneWidget);
  });
}
