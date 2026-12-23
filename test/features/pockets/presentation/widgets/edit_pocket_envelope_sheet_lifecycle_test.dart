import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/edit_pocket_envelope_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user', email: 'user@example.com');
}

class _PendingPockets extends StateNotifier<PocketsState>
    implements PocketsNotifier {
  _PendingPockets(PocketEnvelope existing)
    : super(
        PocketsState.initial().copyWith(saved: [existing], editing: [existing]),
      );

  final pending = Completer<PocketMonthWriteResult>();
  List<String>? deletedPocketIds;
  bool dispatched = false;
  bool synced = false;
  bool cancelled = false;
  bool restored = false;
  bool reloaded = false;

  @override
  void applyOptimisticPockets({
    required List<PocketEnvelope> pockets,
    double? totalBudget,
    String? budgetId,
    Map<String, List<String>>? envelopeCategories,
  }) {
    state = state.copyWith(
      saved: pockets,
      editing: pockets,
      totalBudget: totalBudget,
    );
  }

  @override
  Future<PocketsMutationHandle> queueCurrentPocketsSnapshotForSync({
    List<String> deletedPocketIds = const [],
    PocketsState? rollbackState,
    bool replaceCategories = true,
    List<Map>? carryOverrides,
    bool onlyIfNoWaitingChange = false,
    bool resolvesReview = false,
  }) async {
    this.deletedPocketIds = deletedPocketIds;
    return const PocketsMutationHandle(
      clientMutationId: 'mutation',
      revision: 'revision',
    );
  }

  @override
  Future<PocketMonthWriteResult> persistQueuedPocketsSnapshotNow(
    PocketsMutationHandle mutation,
  ) {
    dispatched = true;
    return pending.future;
  }

  @override
  Future<void> markQueuedPocketsSnapshotSynced(
    PocketsMutationHandle mutation,
  ) async {
    synced = true;
  }

  @override
  Future<void> load({bool bypassCache = false, bool force = false}) async {
    reloaded = true;
  }

  @override
  Future<void> cancelQueuedPocketsSnapshot(
    PocketsMutationHandle mutation,
    Object error,
  ) async {
    cancelled = true;
  }

  @override
  Future<void> restoreOptimisticPockets(
    PocketsState previousState, {
    PocketsMutationHandle? mutation,
    bool useDurableRollback = false,
    String? reportMessage,
  }) async {
    restored = true;
    state = previousState;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('The budget amount pencil opens the calculator', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          userCategoryListsProvider.overrideWith(
            (ref) async => const UserCategoryLists(
              expenseCategories: [],
              incomeCategories: [],
            ),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: EditPocketEnvelopeSheet(
              scopeParams: PocketsScopeParams(
                scope: PocketsScopeType.personal,
                currency: 'USD',
                periodMonth: DateTime(2026, 10),
              ),
              totalBudget: 100,
              unallocatedBudget: 100,
              budgetId: 'budget',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final pencil = find.byIcon(Icons.edit_outlined);
    expect(pencil, findsOneWidget);
    await tester.ensureVisible(pencil);
    await tester.tap(pencil);
    await tester.pumpAndSettle();
    expect(find.byType(CalculatorKeypad), findsOneWidget);
  });

  final scope = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    currency: 'USD',
    periodMonth: DateTime(2026, 10),
  );

  /// The sheet for Food (450.07) next to Coffee (400.04), of 1000.09.
  Future<_PendingPockets> pumpFoodSheet(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    PocketEnvelope pocket(String name, int cents) => PocketEnvelope(
      id: name.toLowerCase(),
      name: name,
      budgetAmountCents: cents,
      spent: 0,
      currency: 'USD',
      lastUpdated: DateTime(2026, 10),
    );
    final food = pocket('Food', 45007);
    final all = [food, pocket('Coffee', 40004)];
    final notifier = _PendingPockets(food)
      ..state = PocketsState.initial().copyWith(saved: all, editing: all);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          sharedPreferencesProvider.overrideWithValue(prefs),
          userCategoryListsProvider.overrideWith(
            (ref) async => const UserCategoryLists(
              expenseCategories: ['groceries'],
              incomeCategories: [],
            ),
          ),
          pocketsProvider(scope).overrideWith((ref) => notifier),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: EditPocketEnvelopeSheet(
              scopeParams: scope,
              existingEnvelope: food,
              totalBudget: 1000.09,
              unallocatedBudget: 149.98,
              budgetId: 'budget',
              initialCategories: const ['groceries'],
              allPockets: all,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return notifier;
  }

  testWidgets('saving a Pocket keeps the cents of its amount', (tester) async {
    final notifier = await pumpFoodSheet(tester);
    await tester.enterText(find.byType(TextField).at(0), 'Groceries');
    await tester.ensureVisible(find.byType(MonekoSheetConfirmButton));
    await tester.tap(find.byType(MonekoSheetConfirmButton));
    await tester.pump();

    expect(
      notifier.state.saved.map(
        (pocket) => (pocket.name, pocket.budgetAmountCents),
      ),
      [('Groceries', 45007), ('Coffee', 40004)],
    );
  });

  for (final balanced in [false, true]) {
    testWidgets(
      'deleting a Pocket leaves the others and the total as they are '
      '(${balanced ? 'Balanced' : 'Manual'})',
      semanticsEnabled: false,
      (tester) async {
        final notifier = await pumpFoodSheet(tester);
        final l10n = lookupAppLocalizations(const Locale('en'));
        if (balanced) {
          await tester.ensureVisible(find.text(l10n.balancedMode));
          await tester.tap(find.text(l10n.balancedMode));
          await tester.pumpAndSettle();
        }
        final delete = find.text(l10n.delete);
        await tester.ensureVisible(delete.first);
        await tester.tap(delete.first);
        await tester.pumpAndSettle();
        await tester.tap(find.text(l10n.delete).last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(notifier.dispatched, isTrue);
        expect(notifier.deletedPocketIds, ['food']);
        expect(
          notifier.state.saved.map(
            (pocket) => (pocket.id, pocket.budgetAmountCents),
          ),
          [('coffee', 40004)],
        );
        expect(notifier.state.totalBudget, 1000.09);
      },
    );
  }

  for (final outcome in ['success', 'terminal failure', 'offline']) {
    testWidgets('Pocket $outcome reconciles after the sheet is disposed', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final scope = PocketsScopeParams(
        scope: PocketsScopeType.household,
        householdId: 'household',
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
      final notifier = _PendingPockets(existing);
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          sharedPreferencesProvider.overrideWithValue(prefs),
          userCategoryListsProvider.overrideWith(
            (ref) async => const UserCategoryLists(
              expenseCategories: ['groceries'],
              incomeCategories: [],
            ),
          ),
          pocketsProvider(scope).overrideWith((ref) => notifier),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: EditPocketEnvelopeSheet(
                scopeParams: scope,
                totalBudget: 1500,
                unallocatedBudget: 700,
                budgetId: 'budget',
                initialCategories: const ['groceries'],
                allPockets: [existing],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Groceries');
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
      await tester.tap(find.byType(MonekoSheetConfirmButton));
      await tester.pump();
      expect(notifier.dispatched, isTrue);
      expect(notifier.state.saved.map((pocket) => pocket.budgetAmountCents), [
        80000,
        10000,
      ]);

      // Keep the app's provider container alive while removing the route.
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const SizedBox.shrink(),
        ),
      );
      if (outcome == 'success') {
        notifier.pending.complete(
          PocketMonthWriteResult(
            budgetId: 'budget',
            revision: 1,
            canonicalPocketIds: {notifier.state.saved.last.id: 'saved-pocket'},
          ),
        );
      } else {
        notifier.pending.completeError(
          outcome == 'offline'
              ? TimeoutException('offline')
              : const PostgrestException(message: 'duplicate', code: '23505'),
        );
      }
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(notifier.synced, outcome == 'success');
      expect(notifier.reloaded, outcome == 'success');
      expect(notifier.cancelled, outcome == 'terminal failure');
      expect(notifier.restored, outcome == 'terminal failure');
      expect(
        notifier.state.saved,
        hasLength(outcome == 'terminal failure' ? 1 : 2),
      );
    });
  }
}
