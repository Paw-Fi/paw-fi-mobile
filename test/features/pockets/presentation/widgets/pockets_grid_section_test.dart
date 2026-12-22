import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/pockets_grid_section.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/toast_counting.dart';

const _rejection = 'Pocket does not belong to this budget scope';

class _TestPockets extends PocketsNotifier {
  _TestPockets(super.ref, super.params, {required double budget}) {
    state = state.copyWith(
      isLoading: false,
      currency: 'EUR',
      periodMonth: params.periodMonth,
      totalBudget: budget,
      savedTotalBudget: budget,
    );
  }

  @override
  Future<void> load({bool bypassCache = false, bool force = false}) async {}

  void replacePockets(List<PocketEnvelope> pockets) {
    state = state.copyWith(editing: pockets, saved: pockets);
  }

  void recordFailure(String message) {
    state = state.copyWith(error: message);
  }

  @override
  Future<void> saveChanges({bool allowQueue = true}) async {
    state = state.copyWith(error: _rejection);
    throw const PostgrestException(message: _rejection, code: 'P0001');
  }
}

/// The production save, with only the server write replaced by an offline
/// failure.
class _OfflineSave extends PocketsNotifier {
  _OfflineSave(super.ref, super.params) {
    state = state.copyWith(
      isLoading: false,
      currency: 'EUR',
      periodMonth: params.periodMonth,
      totalBudget: 150,
      savedTotalBudget: 150,
    );
  }

  @override
  Future<void> load({bool bypassCache = false, bool force = false}) async {}

  @override
  Future<PocketMonthWriteResult> persistQueuedPocketsSnapshotNow(
    PocketsMutationHandle mutation,
  ) async {
    await SchedulerBinding.instance.endOfFrame;
    throw TimeoutException('offline');
  }
}

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'actor', email: '');
}

/// Runs the production rejection of a queued save: queue, cancel, restore
/// (which reports the failure app-wide), then a real frame passes before the
/// error reaches the editor's catch.
class _RejectedSave extends _TestPockets {
  _RejectedSave(super.ref, super.params) : super(budget: 150);

  @override
  Future<void> saveChanges({bool allowQueue = true}) async {
    final previous = state;
    final mutation = await queueCurrentPocketsSnapshotForSync(
      rollbackState: previous,
    );
    const error = PostgrestException(message: _rejection, code: 'P0001');
    await cancelQueuedPocketsSnapshot(mutation, error);
    await restoreOptimisticPockets(
      previous.copyWith(error: _rejection),
      mutation: mutation,
    );
    // As the production save does for a failure its rollback reported.
    markPocketsFailureReported(error);
    await SchedulerBinding.instance.endOfFrame;
    throw error;
  }
}

void main() {
  Future<ProviderContainer> pumpPockets(
    WidgetTester tester,
    PocketsScopeParams scope, {
    String layout = 'grid',
    double budget = 150,
    bool isActiveMonth = false,
  }) async {
    SharedPreferences.setMockInitialValues({
      'pockets_view_mode': layout,
      'onboarding_tour_completed_pockets_budget_header_v1': true,
    });
    final theme = ThemeData.light();
    final container = ProviderContainer(
      overrides: [
        localTransactionRevisionProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        pocketsProvider(
          scope,
        ).overrideWith((ref) => _TestPockets(ref, scope, budget: budget)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: theme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: PocketsGridSection(
                scopeParams: scope,
                colorScheme: theme.colorScheme,
                isPersonalMode: true,
                isActiveMonth: isActiveMonth,
                showSwipeHint: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  final scope = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    currency: 'EUR',
    periodMonth: DateTime(2026, 12),
  );
  List<PocketEnvelope> samplePockets() => [
    for (final id in ['food', 'fuel', 'coffee'])
      PocketEnvelope(
        id: id,
        name: id,
        budgetAmountCents: 5000,
        spent: 0,
        currency: 'EUR',
        lastUpdated: DateTime(2026, 12),
      ),
  ];

  testWidgets(
    'a rejected budget save reports the error without escaping the editor',
    (tester) async {
      final container = await pumpPockets(tester, scope);

      final editButton = find.byKey(const ValueKey('budget_edit_button'));
      await tester.ensureVisible(editButton);
      await tester.tap(editButton);
      await tester.pumpAndSettle();
      tester
          .widget<CalculatorKeypad>(find.byType(CalculatorKeypad))
          .onConfirm('200');
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(_rejection), findsOneWidget);
      final state = container.read(pocketsProvider(scope));
      expect(state.savedTotalBudget, 150);
      expect(state.totalBudget, 200);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
    },
  );

  for (final layout in ['grid', 'list']) {
    testWidgets(
      'empty budget guides the $layout Add Pocket tap to Edit Budget',
      (tester) async {
        await pumpPockets(tester, scope, layout: layout, budget: 0);
        // ReorderableGridView repeats an item's key on its wrapper.
        final add = find.byKey(const ValueKey('add_button')).last;
        await tester.ensureVisible(add);
        await tester.tap(add);
        await tester.pumpAndSettle();

        final edit = find.byKey(const ValueKey('budget_edit_button'));
        expect(edit.hitTestable(), findsOneWidget);
        expect(find.text('Set a budget here first.'), findsOneWidget);
        expect(find.byType(CalculatorKeypad), findsNothing);

        await tester.tap(edit);
        await tester.pumpAndSettle();
        expect(find.byType(CalculatorKeypad), findsOneWidget);
        expect(find.text('Set a budget here first.'), findsNothing);
      },
    );

    testWidgets(
      'a pending drag cancels when its Pocket disappears in $layout',
      (tester) async {
        final container = await pumpPockets(tester, scope, layout: layout);
        final notifier =
            container.read(pocketsProvider(scope).notifier) as _TestPockets;
        notifier.replacePockets(samplePockets());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        final pocket = find.byKey(const ValueKey('coffee'));
        await tester.ensureVisible(pocket.last);
        await tester.pump();
        final gesture = await tester.startGesture(
          tester.getCenter(pocket.last),
        );
        await tester.pump(const Duration(milliseconds: 100));
        notifier.replacePockets([]);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await gesture.up();
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(pocket, findsNothing);
      },
    );
  }

  group('a failure recorded over visible Pockets', () {
    const failure = 'Something went wrong. Please try again.';

    testWidgets(
      'stays quiet in a hidden Pockets tab and is not replayed on return',
      (tester) async {
        final container = await pumpPockets(tester, scope, isActiveMonth: true);
        container.read(mainShellTabIndexProvider.notifier).state = 0;
        await tester.pumpAndSettle();

        final notifier =
            container.read(pocketsProvider(scope).notifier) as _TestPockets;
        notifier.recordFailure(failure);
        await tester.pumpAndSettle();
        expect(find.text(failure), findsNothing);

        container.read(mainShellTabIndexProvider.notifier).state = 2;
        await tester.pumpAndSettle();
        expect(find.text(failure), findsNothing);
      },
    );

    testWidgets('stays quiet for a month that is not on screen', (
      tester,
    ) async {
      final container = await pumpPockets(tester, scope);
      container.read(mainShellTabIndexProvider.notifier).state = 2;
      await tester.pumpAndSettle();

      (container.read(pocketsProvider(scope).notifier) as _TestPockets)
          .recordFailure(failure);
      await tester.pumpAndSettle();
      expect(find.text(failure), findsNothing);
    });

    testWidgets('is reported once by the month on screen', (tester) async {
      final container = await pumpPockets(
        tester,
        scope,
        layout: 'list',
        isActiveMonth: true,
      );
      container.read(mainShellTabIndexProvider.notifier).state = 2;
      await tester.pumpAndSettle();

      final notifier =
          container.read(pocketsProvider(scope).notifier) as _TestPockets;
      notifier.recordFailure(failure);
      await tester.pump();
      await tester.pump();
      expect(find.text(failure), findsOneWidget);

      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
      notifier.replacePockets(samplePockets());
      await tester.pumpAndSettle();
      expect(find.text(failure), findsNothing);
    });
  });

  Future<
    ({
      ProviderContainer container,
      ToastCounter toasts,
      MonekoDatabase database,
    })
  >
  saveBudgetOnScreen(
    WidgetTester tester,
    PocketsNotifier Function(Ref ref) create,
  ) async {
    SharedPreferences.setMockInitialValues({
      'pockets_view_mode': 'list',
      'onboarding_tour_completed_pockets_budget_header_v1': true,
    });
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final theme = ThemeData.light();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedIn.new),
        localDatabaseProvider.overrideWith((ref) async => database),
        localTransactionRevisionProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        pocketsProvider(scope).overrideWith(create),
      ],
    );
    addTearDown(container.dispose);
    container.read(mainShellTabIndexProvider.notifier).state = 2;
    final toasts = ToastCounter();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: theme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: toasts.builder,
          home: MutationErrorHost(
            child: Scaffold(
              body: SingleChildScrollView(
                child: PocketsGridSection(
                  scopeParams: scope,
                  colorScheme: theme.colorScheme,
                  isPersonalMode: true,
                  isActiveMonth: true,
                  showSwipeHint: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final editButton = find.byKey(const ValueKey('budget_edit_button'));
    await tester.ensureVisible(editButton);
    await tester.tap(editButton);
    await tester.pumpAndSettle();
    toasts.count = 0;
    tester
        .widget<CalculatorKeypad>(find.byType(CalculatorKeypad))
        .onConfirm('200');
    // A toast replaces the one before it, possibly before it was ever built,
    // so count the toasts inserted rather than the ones on screen.
    for (var frame = 0; frame < 40; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    return (container: container, toasts: toasts, database: database);
  }

  testWidgets('a rejected save on screen is reported exactly once', (
    tester,
  ) async {
    final (:container, :toasts, :database) = await saveBudgetOnScreen(
      tester,
      (ref) => _RejectedSave(ref, scope),
    );
    expect(tester.takeException(), isNull);
    expect(toasts.count, 1);
    // Translated text, never the raw English server message.
    expect(find.text(_rejection), findsNothing);
    expect(find.text('Failed to update budget'), findsOneWidget);
    final state = container.read(pocketsProvider(scope));
    expect(state.savedTotalBudget, 150);
    expect(
      (await tester.runAsync(database.getOutboxMutations))!.single.status,
      localMutationStatusCancelled,
    );
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();

    // The mark covers only that rejection: a later failure with the same
    // text, e.g. a refresh, is shown again.
    final notifier = container.read(pocketsProvider(scope).notifier);
    expect(notifier.hasReportedFailure, isTrue);
    (notifier as _TestPockets).recordFailure('Something else');
    await tester.pump();
    await tester.pump();
    notifier.recordFailure(_rejection);
    expect(notifier.hasReportedFailure, isFalse);
    toasts.count = 0;
    await tester.pump();
    await tester.pump();
    expect(toasts.count, 1);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  });

  testWidgets('an offline save stays pending without an error', (tester) async {
    final (:container, :toasts, :database) = await saveBudgetOnScreen(
      tester,
      (ref) => _OfflineSave(ref, scope),
    );
    expect(tester.takeException(), isNull);
    expect(toasts.count, 0);
    final state = container.read(pocketsProvider(scope));
    expect(state.totalBudget, 200);
    expect(state.savedTotalBudget, 200);
    expect(state.error, isNull);
    final queued = (await tester.runAsync(database.getOutboxMutations))!;
    expect(queued.single.status, isNot(localMutationStatusCancelled));
    expect(queued.single.status, isNot(localMutationStatusSynced));
  });

  testWidgets('a long press can still reorder visible Pockets', (tester) async {
    tester.view.physicalSize = const Size(520, 1150);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = await pumpPockets(tester, scope, layout: 'list');
    final notifier =
        container.read(pocketsProvider(scope).notifier) as _TestPockets;
    notifier.replacePockets(samplePockets());
    await tester.pumpAndSettle();

    final source = find.byKey(const ValueKey('coffee')).last;
    final destination = find.byKey(const ValueKey('food')).last;
    final gesture = await tester.startGesture(tester.getCenter(source));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(destination));
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.up();
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('pockets_order'), ['coffee', 'food', 'fuel']);
    expect(tester.takeException(), isNull);
  });
}
