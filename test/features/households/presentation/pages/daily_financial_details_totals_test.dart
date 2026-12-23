import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/currency_rates.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/analytics_data.dart';
import 'package:moneko/features/home/presentation/state/analytics_notifier.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/households/presentation/pages/daily_financial_details_page.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref) {
    state = AnalyticsData(hasLoadedOnce: true);
  }
}

class _Recurring extends RecurringTransactionsNotifier {
  _Recurring(super.ref, super.householdId) {
    state = RecurringTransactionsState(
      data: const AsyncData([]),
      hasLoadedOnce: true,
    );
  }
}

/// A row as the server sends it: a positive amount, the type for the
/// direction, and the counting fields.
ExpenseEntry _row(
  String id,
  int amountCents, {
  required String type,
  required String analyticsClass,
  required int spendingMultiplier,
}) => ExpenseEntry.fromJson({
  'id': id,
  'date': '2026-10-14',
  'created_at': '2026-10-14T10:00:00Z',
  'amount_cents': amountCents,
  'currency': 'EUR',
  'type': type,
  'category': 'groceries',
  'analytics_class': analyticsClass,
  'analytics_is_final': true,
  'analytics_spending_multiplier': spendingMultiplier,
  'analytics_counts_toward_income': false,
});

void main() {
  testWidgets('a calendar day leaves transfers out and a refund lowers it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final transactions = [
      _row(
        'food',
        5000,
        type: 'expense',
        analyticsClass: 'consumer_spend',
        spendingMultiplier: 1,
      ),
      _row(
        'refund',
        2000,
        type: 'income',
        analyticsClass: 'refund',
        spendingMultiplier: -1,
      ),
      _row(
        'transfer:move:out',
        70000,
        type: 'expense',
        analyticsClass: 'transfer_out',
        spendingMultiplier: 0,
      ),
      _row(
        'transfer:move:in',
        70000,
        type: 'income',
        analyticsClass: 'transfer_in',
        spendingMultiplier: 0,
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          analyticsProvider.overrideWith((ref) => _Analytics(ref)),
          homeFilterProvider.overrideWith(
            (ref) => HomeFilterNotifier()..setSelectedCurrency('EUR'),
          ),
          currencyRateTableProvider.overrideWith(
            (ref) async =>
                const CurrencyRateTable(baseCurrency: 'EUR', rates: {'EUR': 1}),
          ),
          dashboardCalendarTransactionsProvider.overrideWith(
            (ref, query) async => transactions,
          ),
          recurringTransactionsProvider.overrideWith(
            (ref, id) => _Recurring(ref, id),
          ),
          recurringOccurrenceProjectionResolutionProvider.overrideWith(
            (ref, query) => const RecurringOccurrenceProjectionResolution(),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DailyFinancialDetailsPage(
            date: DateTime(2026, 10, 14),
            transactions: transactions,
            recurringTransactions: const [],
            currency: 'EUR',
            userId: 'user-1',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('-30'), findsOneWidget);
    expect(find.text('+700'), findsNothing);
    expect(find.text('-750'), findsNothing);
  });
}
