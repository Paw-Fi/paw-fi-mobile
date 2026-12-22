import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/edit_pocket_envelope_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/toast_counting.dart';

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user', email: '');
}

/// The production notifier; only the server write fails, a frame later.
class _FailingWrite extends PocketsNotifier {
  _FailingWrite(super.ref, super.params, this.existing, this.failure) {
    state = state.copyWith(
      isLoading: false,
      currency: 'USD',
      periodMonth: params.periodMonth,
      budgetId: 'budget',
      totalBudget: 1500,
      savedTotalBudget: 1500,
      saved: [existing],
      editing: [existing],
    );
  }

  final PocketEnvelope existing;
  final Object failure;

  @override
  Future<void> load({bool bypassCache = false, bool force = false}) async {}

  @override
  Future<PocketMonthWriteResult> persistQueuedPocketsSnapshotNow(
    PocketsMutationHandle mutation,
  ) async {
    await SchedulerBinding.instance.endOfFrame;
    throw failure;
  }
}

void main() {
  final scope = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    currency: 'USD',
    periodMonth: DateTime(2026, 10),
  );
  final existing = PocketEnvelope(
    id: 'existing',
    name: 'Existing Pocket',
    budgetAmountCents: 80000,
    spent: 0,
    currency: 'USD',
    lastUpdated: DateTime(2026, 10),
  );
  const offlineNotice =
      "You can keep logging expenses offline, and everything will sync once "
      "you're back online.";

  for (final offline in [false, true]) {
    testWidgets(
      offline
          ? 'an offline Pocket save stays pending without an error'
          : 'a rejected Pocket save is reported exactly once',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final database = MonekoDatabase.inMemory();
        addTearDown(database.close);
        final failure = offline
            ? TimeoutException('offline')
            : const PostgrestException(message: 'duplicate', code: '23505');
        final container = ProviderContainer(
          overrides: [
            authProvider.overrideWith(_SignedIn.new),
            sharedPreferencesProvider.overrideWithValue(prefs),
            localDatabaseProvider.overrideWith((ref) async => database),
            localTransactionRevisionProvider.overrideWith(
              (ref) => const Stream.empty(),
            ),
            userCategoryListsProvider.overrideWith(
              (ref) async => const UserCategoryLists(
                expenseCategories: ['groceries'],
                incomeCategories: [],
              ),
            ),
            pocketsProvider(scope).overrideWith(
              (ref) => _FailingWrite(ref, scope, existing, failure),
            ),
          ],
        );
        addTearDown(container.dispose);
        final toasts = ToastCounter();
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: toasts.builder,
              home: MutationErrorHost(
                child: Scaffold(
                  body: Builder(
                    builder: (context) => TextButton(
                      onPressed: () => EditPocketEnvelopeSheet.show(
                        context: context,
                        scopeParams: scope,
                        totalBudget: 1500,
                        unallocatedBudget: 700,
                        budgetId: 'budget',
                        initialCategories: const ['groceries'],
                        allPockets: [existing],
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).at(0), 'Groceries');
        final pencil = find.byIcon(Icons.edit_outlined);
        await tester.ensureVisible(pencil);
        await tester.tap(pencil);
        await tester.pumpAndSettle();
        final keypad = find.byType(CalculatorKeypad);
        for (final digit in ['1', '0', '0']) {
          await tester.tap(
            find.descendant(of: keypad, matching: find.text(digit)).last,
          );
          await tester.pump();
        }
        await tester.tap(
          find.descendant(of: keypad, matching: find.byIcon(Icons.check)),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byType(MonekoSheetConfirmButton));
        toasts.count = 0;
        await tester.tap(find.byType(MonekoSheetConfirmButton));
        for (var frame = 0; frame < 40; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
        }

        expect(tester.takeException(), isNull);
        expect(toasts.count, 1);
        final outbox = (await tester.runAsync(database.getOutboxMutations))!;
        final saved = container.read(pocketsProvider(scope)).saved;
        if (offline) {
          // Queued and shown, with a sync notice instead of an error.
          expect(find.text(offlineNotice), findsOneWidget);
          expect(find.text('Failed to update budget'), findsNothing);
          expect(outbox.single.status, isNot(localMutationStatusCancelled));
          expect(saved, hasLength(2));
          expect(find.byType(EditPocketEnvelopeSheet), findsNothing);
        } else {
          // One message from the app-level report of the rollback, in the
          // user's language rather than the raw English server text.
          expect(find.text(offlineNotice), findsNothing);
          expect(find.text('Failed to update budget'), findsOneWidget);
          expect(outbox.single.status, localMutationStatusCancelled);
          expect(saved, [existing]);
        }
        await tester.pump(const Duration(seconds: 8));
        await tester.pumpAndSettle();
      },
    );
  }
}
