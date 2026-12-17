import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/pockets_grid_section.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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

  @override
  Future<void> saveChanges() async {
    state = state.copyWith(error: _rejection);
    throw const PostgrestException(message: _rejection, code: 'P0001');
  }
}

void main() {
  Future<ProviderContainer> pumpPockets(
    WidgetTester tester,
    PocketsScopeParams scope, {
    String layout = 'grid',
    double budget = 150,
  }) async {
    SharedPreferences.setMockInitialValues({'pockets_view_mode': layout});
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
                isActiveMonth: false,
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
