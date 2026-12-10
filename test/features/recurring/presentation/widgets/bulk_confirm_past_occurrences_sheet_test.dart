import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/widgets/bulk_confirm_past_occurrences_sheet.dart';
import 'package:moneko/features/recurring/presentation/widgets/confirm_recurring_occurrence_sheet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';

void main() {
  for (final fields in [
    {'is_reminder': true},
    {'has_dated_terms': true},
  ]) {
    testWidgets('refuses to open legacy bulk flow for $fields', (tester) async {
      final date = DateTime(2026, 7, 1);
      final series = RecurringTransaction(
        id: 'series',
        date: date,
        category: 'housing',
        amount: 100,
        currency: 'USD',
        ownerType: 'me',
        privacyScope: 'full',
        type: 'expense',
        attachments: const [],
        createdAt: date,
        recurrenceRule: RecurrenceRule.fromJson({
          'frequency': 'monthly',
          'anchor_date': '2026-07-01',
          ...fields,
        }),
      );
      bool? result;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            walletsByCurrencyProvider(
              const WalletsCurrencyQuery(householdId: null, currency: 'USD'),
            ).overrideWith((ref) async => []),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () async {
                    result = await showBulkConfirmPastOccurrencesSheet(
                      context: context,
                      recurringTransaction: series,
                      occurrences: [date],
                    );
                  },
                  child: const Text('Open bulk'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open bulk'));
      await tester.pumpAndSettle();
      expect(find.byType(MonekoSheetCloseButton), findsNothing);
      expect(result, isFalse);
    });
  }

  for (final bulk in [false, true]) {
    testWidgets(
      'close dismisses the confirmation after caller is disposed (bulk=$bulk)',
      (tester) async {
        const walletQuery = WalletsCurrencyQuery(
          householdId: null,
          currency: 'USD',
        );
        final showCaller = ValueNotifier(true);
        addTearDown(showCaller.dispose);
        bool? result;
        var dismissed = false;
        final recurringTransaction = RecurringTransaction(
          id: 'recurring-id',
          date: DateTime(2026, 7, 1),
          category: 'housing',
          amount: 100,
          currency: 'USD',
          ownerType: 'me',
          privacyScope: 'full',
          type: 'expense',
          attachments: const [],
          createdAt: DateTime(2026, 7, 1),
          recurrenceRule: RecurrenceRule(
            frequency: 'monthly',
            anchorDate: DateTime(2026, 7, 1),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              walletsByCurrencyProvider(
                walletQuery,
              ).overrideWith((ref) async => []),
            ],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: ValueListenableBuilder<bool>(
                valueListenable: showCaller,
                builder: (context, isVisible, child) => Scaffold(
                  body: isVisible
                      ? Builder(
                          builder: (callerContext) => FilledButton(
                            onPressed: () async {
                              if (bulk) {
                                result =
                                    await showBulkConfirmPastOccurrencesSheet(
                                      context: callerContext,
                                      recurringTransaction:
                                          recurringTransaction,
                                      occurrences: [DateTime(2026, 7, 1)],
                                    );
                              } else {
                                await showConfirmRecurringOccurrenceSheet(
                                  context: callerContext,
                                  recurringTransaction: recurringTransaction,
                                  scheduledOccurrenceDate: DateTime(2026, 7, 1),
                                );
                              }
                              dismissed = true;
                            },
                            child: const Text('Open'),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        showCaller.value = false;
        await tester.pump();

        final close = find.byType(MonekoSheetCloseButton);
        await tester.ensureVisible(close);
        await tester.tap(close);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(dismissed, isTrue);
        if (bulk) expect(result, isFalse);
      },
    );
  }
}
