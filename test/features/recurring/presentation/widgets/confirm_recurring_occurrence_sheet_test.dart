import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/utils/date_formatter.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/bank_payments/presentation/providers/stored_transaction_provider.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/households/presentation/providers/space_transaction_permissions_provider.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/recurring/presentation/widgets/confirm_recurring_occurrence_sheet.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/moneko_disclosure_row.dart';

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'o@x.test');
}

void main() {
  for (final isEditing in [false, true]) {
    for (final failsFirst in [false, true]) {
      testWidgets(
          'preserves ${isEditing ? 'actual' : 'template'} wallet through '
          '${failsFirst ? 'failed read and retry' : 'initial loading and refresh'}',
          (tester) async {
        const query = WalletsCurrencyQuery(householdId: null, currency: 'USD');
        var request = Completer<List<WalletEntity>>();
        final container = ProviderContainer(overrides: [
          walletsByCurrencyProvider(query)
              .overrideWith((ref) => request.future),
        ]);
        addTearDown(container.dispose);
        final date = DateTime(2026, 10, 14);
        final transaction = RecurringTransaction(
          id: 'recurring-id',
          date: date,
          category: 'housing',
          amount: 253.24,
          currency: 'USD',
          ownerType: 'me',
          privacyScope: 'full',
          type: 'expense',
          attachments: const [],
          createdAt: date,
          accountId: 'bank-wallet',
        );
        await tester.pumpWidget(UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
                builder: (context) => Scaffold(
                      body: FilledButton(
                        onPressed: () => showConfirmRecurringOccurrenceSheet(
                          context: context,
                          recurringTransaction: transaction,
                          scheduledOccurrenceDate: date,
                          existingOccurrence: isEditing
                              ? RecurringOccurrenceTimelineItem(
                                  scheduledOccurrenceDate: date,
                                  status: 'confirmed',
                                  amountCents: 25324,
                                  actualTransaction: ExpenseEntry(
                                    id: 'actual-id',
                                    date: date,
                                    amountCents: 25324,
                                    currency: 'USD',
                                    createdAt: date,
                                    walletId: 'actual-wallet',
                                  ),
                                )
                              : null,
                        ),
                        child: const Text('Open'),
                      ),
                    )),
          ),
        ));
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(find.text('Spending'), findsNothing);
        if (failsFirst) {
          request.completeError(StateError('Wallet read failed'));
          await tester.pumpAndSettle();
          request = Completer<List<WalletEntity>>();
          container.invalidate(walletsByCurrencyProvider(query));
          await tester.pumpAndSettle();
        }
        final wallets = [
          _wallet('spending', 'Spending'),
          _wallet('bank-wallet', 'Linked bank'),
          _wallet('actual-wallet', 'Actual payment wallet'),
        ];
        request.complete(wallets);
        await tester.pumpAndSettle();
        final selectedName =
            isEditing ? 'Actual payment wallet' : 'Linked bank';
        expect(find.text(selectedName), findsOneWidget);
        expect(find.text('Spending'), findsNothing);

        request = Completer<List<WalletEntity>>();
        container.invalidate(walletsByCurrencyProvider(query));
        await tester.pumpAndSettle();
        expect(find.text(selectedName), findsOneWidget);
        request.complete(wallets.reversed.toList());
        await tester.pumpAndSettle();
        expect(find.text(selectedName), findsOneWidget);
      });
    }
  }

  for (final available in [false, true]) {
    testWidgets(
        'an unassigned payment can use a wallet when available=$available',
        (tester) async {
      const walletQuery =
          WalletsCurrencyQuery(householdId: null, currency: 'USD');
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
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            walletsByCurrencyProvider(walletQuery).overrideWith(
              (ref) async => available ? [_wallet('spending', 'Spending')] : [],
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: FilledButton(
                  onPressed: () => showConfirmRecurringOccurrenceSheet(
                    context: context,
                    recurringTransaction: recurringTransaction,
                    scheduledOccurrenceDate: DateTime(2026, 7, 1),
                    existingOccurrence: RecurringOccurrenceTimelineItem(
                      scheduledOccurrenceDate: recurringTransaction.date,
                      status: 'confirmed',
                      amountCents: 10000,
                      actualTransaction: ExpenseEntry(
                        id: 'actual-id',
                        date: recurringTransaction.date,
                        amountCents: 10000,
                        currency: 'USD',
                        createdAt: recurringTransaction.date,
                      ),
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final walletRow = find.ancestor(
        of: find.text('No wallet'),
        matching: find.byType(MonekoDisclosureRow),
      );
      expect(walletRow, findsOneWidget);
      if (available) {
        await tester.ensureVisible(walletRow);
        await tester.tap(walletRow);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Spending'));
        await tester.pumpAndSettle();
        expect(find.text('Spending'), findsOneWidget);
        expect(find.text('No wallet'), findsNothing);
        return;
      }
      expect(
        find.descendant(
            of: walletRow, matching: find.byIcon(Icons.chevron_right)),
        findsNothing,
      );
      expect(
        tester
            .widget<InkWell>(
              find.descendant(of: walletRow, matching: find.byType(InkWell)),
            )
            .onTap,
        isNull,
      );
    });
  }

  for (final (source, canUndo) in [('user', true), ('linked', false)]) {
    testWidgets(
        '"Unconfirm payment" is ${canUndo ? '' : 'not '}offered for a $source '
        'payment', (tester) async {
      final day = DateTime(2026, 7, 1);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          walletsByCurrencyProvider.overrideWith((ref, query) async => []),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => showConfirmRecurringOccurrenceSheet(
                  context: context,
                  recurringTransaction: RecurringTransaction(
                    id: 'recurring-id',
                    date: day,
                    category: 'housing',
                    amount: 100,
                    currency: 'USD',
                    ownerType: 'me',
                    privacyScope: 'full',
                    type: 'expense',
                    attachments: const [],
                    createdAt: day,
                  ),
                  scheduledOccurrenceDate: day,
                  existingOccurrence: RecurringOccurrenceTimelineItem(
                    scheduledOccurrenceDate: day,
                    status: 'confirmed',
                    confirmationSource: source,
                    amountCents: 10000,
                    actualTransaction: ExpenseEntry(
                      id: 'actual-id',
                      date: day,
                      amountCents: 10000,
                      currency: 'USD',
                      createdAt: day,
                    ),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(
        find.text('Unconfirm payment'),
        canUndo ? findsOneWidget : findsNothing,
      );
    });
  }

  for (final hasBankMatch in [true, false]) {
    testWidgets(
        'a bill the bank paid ${hasBankMatch ? 'can' : 'cannot'} be told apart '
        'when it is ${hasBankMatch ? '' : 'not '}matched', (tester) async {
      final day = DateTime(2026, 7, 1);
      ExpenseEntry payment({bool? hasBankMatch}) => ExpenseEntry(
            id: 'actual-id',
            date: day,
            amountCents: 10000,
            currency: 'USD',
            createdAt: day,
            userId: 'owner',
            hasBankMatch: hasBankMatch,
          );
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authProvider.overrideWith(_SignedIn.new),
          walletsByCurrencyProvider.overrideWith((ref, query) async => []),
          // The series does not say it, this device's own copy does.
          storedTransactionProvider('actual-id').overrideWith(
            (ref) async => payment(hasBankMatch: hasBankMatch),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => showConfirmRecurringOccurrenceSheet(
                  context: context,
                  recurringTransaction: RecurringTransaction(
                    id: 'recurring-id',
                    date: day,
                    category: 'housing',
                    amount: 100,
                    currency: 'USD',
                    ownerType: 'me',
                    privacyScope: 'full',
                    type: 'expense',
                    attachments: const [],
                    createdAt: day,
                  ),
                  scheduledOccurrenceDate: day,
                  existingOccurrence: RecurringOccurrenceTimelineItem(
                    scheduledOccurrenceDate: day,
                    status: 'confirmed',
                    confirmationSource: 'user',
                    amountCents: 10000,
                    actualTransaction: payment(),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(
        find.text('Not the same payment'),
        hasBankMatch ? findsOneWidget : findsNothing,
      );
      // Undoing the confirmation alone would match the same two again.
      expect(find.text('Unconfirm payment'), findsOneWidget);
    });
  }

  testWidgets('an untouched paid date follows the profile zone that loads',
      (tester) async {
    final zone = StateProvider<String?>((ref) => null);
    final container = ProviderContainer(overrides: [
      appPreferredTimezoneProvider.overrideWith((ref) => ref.watch(zone)),
      walletsByCurrencyProvider.overrideWith((ref, query) async => []),
    ]);
    addTearDown(container.dispose);
    final scheduled = DateTime(2100, 1, 1);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showConfirmRecurringOccurrenceSheet(
                context: context,
                recurringTransaction: RecurringTransaction(
                  id: 'recurring-id',
                  date: scheduled,
                  category: 'housing',
                  amount: 100,
                  currency: 'USD',
                  ownerType: 'me',
                  privacyScope: 'full',
                  type: 'expense',
                  attachments: const [],
                  createdAt: scheduled,
                ),
                scheduledOccurrenceDate: scheduled,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final row = find.byWidgetPredicate(
        (widget) => widget is MonekoDisclosureRow && widget.label == 'Date paid');
    String shown() => tester.widget<MonekoDisclosureRow>(row).value;
    String day(String? timezone) => formatLocalizedDate(
        tester.element(row), effectiveToday(preferredTimezone: timezone));
    expect(shown(), day(null));
    // 26 hours apart: never the same date.
    for (final timezone in ['UTC+14:00', 'UTC-12:00']) {
      container.read(zone.notifier).state = timezone;
      await tester.pumpAndSettle();
      expect(shown(), day(timezone));
    }
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    container.read(zone.notifier).state = 'UTC+14:00';
    await tester.pumpAndSettle();
    expect(shown(), day('UTC-12:00'), reason: 'the user chose it');

    // A day the new zone has not reached: the picker opens on its today.
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    container.read(zone.notifier).state = 'UTC-12:00';
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(shown(), day('UTC-12:00'));
  });

  testWidgets('locks the amount for a confirmed shared occurrence',
      (tester) async {
    const walletQuery =
        WalletsCurrencyQuery(householdId: 'household-id', currency: 'USD');
    final recurringTransaction = RecurringTransaction(
      id: 'recurring-id',
      date: DateTime(2026, 7, 1),
      category: 'housing',
      amount: 100,
      currency: 'USD',
      ownerType: 'household',
      privacyScope: 'full',
      householdId: 'household-id',
      splitGroupId: 'split-group-id',
      type: 'expense',
      attachments: const [],
      createdAt: DateTime(2026, 7, 1),
    );
    final occurrence = RecurringOccurrenceTimelineItem(
      scheduledOccurrenceDate: DateTime(2026, 7, 1),
      status: 'confirmed',
      amountCents: 10000,
      actualTransaction: ExpenseEntry(
        id: 'actual-id',
        date: DateTime(2026, 7, 1),
        amountCents: 10000,
        currency: 'USD',
        createdAt: DateTime(2026, 7, 1),
        splitGroupId: 'split-group-id',
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          walletsByCurrencyProvider(walletQuery).overrideWith(
            (ref) async => [],
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => showConfirmRecurringOccurrenceSheet(
                  context: context,
                  recurringTransaction: recurringTransaction,
                  scheduledOccurrenceDate: DateTime(2026, 7, 1),
                  existingOccurrence: occurrence,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Actual amount'), findsOneWidget);
    expect(find.text('Tap to edit amount'), findsNothing);
    final amountTapTarget = find.ancestor(
      of: find.text('Actual amount'),
      matching: find.byType(GestureDetector),
    );
    expect(amountTapTarget, findsOneWidget);
    expect(tester.widget<GestureDetector>(amountTapTarget).onTap, isNull);
  });

  for (final (type, paymentSplit, locked) in [
    ('income', null, false),
    ('income', 'payment-split', true),
    ('expense', null, true),
  ]) {
    testWidgets(
        'a confirmed shared $type with payment split $paymentSplit: '
        'amount ${locked ? 'locked' : 'editable'}', (tester) async {
      const walletQuery =
          WalletsCurrencyQuery(householdId: 'household-id', currency: 'USD');
      final day = DateTime(2026, 7, 1);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            walletsByCurrencyProvider(walletQuery).overrideWith(
              (ref) async => [],
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: FilledButton(
                  onPressed: () => showConfirmRecurringOccurrenceSheet(
                    context: context,
                    recurringTransaction: RecurringTransaction(
                      id: 'recurring-id',
                      date: day,
                      category: 'salary',
                      amount: 100,
                      currency: 'USD',
                      ownerType: 'household',
                      privacyScope: 'full',
                      householdId: 'household-id',
                      splitGroupId: 'series-split',
                      type: type,
                      attachments: const [],
                      createdAt: day,
                    ),
                    scheduledOccurrenceDate: day,
                    existingOccurrence: RecurringOccurrenceTimelineItem(
                      scheduledOccurrenceDate: day,
                      status: 'confirmed',
                      amountCents: 10000,
                      actualTransaction: ExpenseEntry(
                        id: 'actual-id',
                        date: day,
                        amountCents: 10000,
                        currency: 'USD',
                        createdAt: day,
                        type: type,
                        splitGroupId: paymentSplit,
                      ),
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final label = find.text(locked ? 'Actual amount' : 'Tap to edit amount');
      expect(label, findsOneWidget);
      final target = tester.widget<GestureDetector>(
        find.ancestor(of: label, matching: find.byType(GestureDetector)),
      );
      expect(target.onTap, locked ? isNull : isNotNull);
    });
  }

  testWidgets('preconfirmation defaults paid date to the scheduled date',
      (tester) async {
    const walletQuery =
        WalletsCurrencyQuery(householdId: null, currency: 'USD');
    final scheduledDate = DateTime.now().add(const Duration(days: 30));
    final recurringTransaction = RecurringTransaction(
      id: 'recurring-id',
      date: scheduledDate,
      category: 'housing',
      amount: 100,
      currency: 'USD',
      ownerType: 'me',
      privacyScope: 'full',
      type: 'expense',
      attachments: const [],
      createdAt: DateTime.now(),
      serverNextOccurrenceDate: scheduledDate,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          walletsByCurrencyProvider(walletQuery).overrideWith(
            (ref) async => [],
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => showConfirmRecurringOccurrenceSheet(
                  context: context,
                  recurringTransaction: recurringTransaction,
                  scheduledOccurrenceDate: scheduledDate,
                  allowNextPreconfirmation: true,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    final paidDateRow = tester
        .widgetList<MonekoDisclosureRow>(find.byType(MonekoDisclosureRow))
        .firstWhere((row) => row.label == 'Date paid');
    expect(
      paidDateRow.value,
      formatLocalizedDate(
          tester.element(find.text('Date paid')), scheduledDate),
    );

    paidDateRow.onTap!();
    await tester.pumpAndSettle();
    expect(
        tester.widget<DatePickerDialog>(find.byType(DatePickerDialog)).lastDate,
        DateTime(2100, 12, 31));
  });

  _futureAmountTests();
}

// Owner decision 2026-12-22: a new future amount changes another member's
// Space series, so only its creator, the Space owner or an admin is offered it.
void _futureAmountTests() {
  for (final canManage in [false, true]) {
    testWidgets(
      'the future-amount option is ${canManage ? 'offered' : 'hidden'} '
      'when the user ${canManage ? 'may' : 'may not'} change the series',
      (tester) async {
        const walletQuery = WalletsCurrencyQuery(
          householdId: 'h1',
          currency: 'USD',
        );
        final date = DateTime(2026, 7, 1);
        final recurringTransaction = RecurringTransaction(
          id: 'recurring-id',
          userId: 'other-member',
          date: date,
          category: 'housing',
          amount: 100,
          currency: 'USD',
          ownerType: 'household',
          privacyScope: 'full',
          householdId: 'h1',
          type: 'expense',
          attachments: const [],
          createdAt: date,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              walletsByCurrencyProvider(
                walletQuery,
              ).overrideWith((ref) async => []),
              canManageSpaceTransactionProvider((
                householdId: 'h1',
                transactionUserId: 'other-member',
              )).overrideWith((ref) => canManage),
            ],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Builder(
                builder: (context) => Scaffold(
                  body: FilledButton(
                    onPressed: () => showConfirmRecurringOccurrenceSheet(
                      context: context,
                      recurringTransaction: recurringTransaction,
                      scheduledOccurrenceDate: date,
                      existingOccurrence: RecurringOccurrenceTimelineItem(
                        scheduledOccurrenceDate: date,
                        status: 'confirmed',
                        amountCents: 10000,
                        actualTransaction: ExpenseEntry(
                          id: 'actual-id',
                          date: date,
                          amountCents: 10000,
                          currency: 'USD',
                          createdAt: date,
                        ),
                      ),
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        // Change the payment's own amount: always allowed.
        await tester.tap(find.text('Tap to edit amount'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.refresh));
        await tester.tap(find.text('2'));
        await tester.tap(find.byIcon(Icons.check));
        await tester.pumpAndSettle();

        expect(
          find.text('Update future default amount'),
          canManage ? findsOneWidget : findsNothing,
        );
      },
    );
  }
}

WalletEntity _wallet(String id, String name) => WalletEntity(
      id: id,
      userId: 'user-id',
      householdId: null,
      name: name,
      icon: 'wallet',
      color: '#6B7280',
      openingBalanceCents: 0,
      goalAmountCents: null,
      isDefault: id == 'spending',
      isSystem: id == 'spending',
      isArchived: false,
      currentBalanceCents: 0,
    );
