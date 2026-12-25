import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/ui/widgets/custom_text_field.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/state/user_categories_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/edit_pocket_envelope_sheet.dart';
import 'package:moneko/features/pockets/presentation/widgets/pocket_editor_form_parts.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/l10n/app_localizations_de.dart';
import 'package:moneko/l10n/app_localizations_en.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/moneko_tab_bar_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user', email: 'user@example.com');
}

class _FakePockets extends StateNotifier<PocketsState>
    implements PocketsNotifier {
  _FakePockets(PocketsState initial) : super(initial);

  final pending = Completer<PocketMonthWriteResult>();
  bool dispatched = false;
  bool restored = false;

  @override
  void applyOptimisticPockets({
    required List<PocketEnvelope> pockets,
    double? totalBudget,
    String? budgetId,
    Map<String, List<String>>? envelopeCategories,
  }) {
    state = state.copyWith(saved: pockets, editing: pockets);
  }

  @override
  Future<PocketsMutationHandle> queueCurrentPocketsSnapshotForSync({
    List<String> deletedPocketIds = const [],
    PocketsState? rollbackState,
    bool replaceCategories = true,
    List<Map>? carryOverrides,
    bool onlyIfNoWaitingChange = false,
    bool resolvesReview = false,
  }) async => const PocketsMutationHandle(
    clientMutationId: 'mutation',
    revision: 'revision',
  );

  @override
  Future<PocketMonthWriteResult> persistQueuedPocketsSnapshotNow(
    PocketsMutationHandle mutation,
  ) {
    dispatched = true;
    return pending.future;
  }

  @override
  Future<void> cancelQueuedPocketsSnapshot(
    PocketsMutationHandle mutation,
    Object error,
  ) async {}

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

  // This rollback reports nothing app-wide, so the sheet shows the error.
  @override
  bool get hasReportedFailure => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final scope = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    currency: 'EUR',
    periodMonth: DateTime(2026, 12),
  );
  final l10n = AppLocalizationsEn();
  const allFeatures = PocketFeatures(
    persistentPockets: true,
    transactionAssignments: true,
    multiCurrencyPockets: true,
    membersCapable: true,
  );
  PocketEnvelope pocketTracking(String? currencyTracking) => PocketEnvelope(
    id: 'env',
    name: 'Holiday',
    budgetAmountCents: 10000,
    spent: 0,
    currency: 'EUR',
    lastUpdated: DateTime(2026, 12),
    rolloverGroupId: 'lineage',
    currencyTracking: currencyTracking,
  );
  final baseCurrencyPocket = pocketTracking('base');
  final otherPocket = PocketEnvelope(
    id: 'other',
    name: 'Rent',
    budgetAmountCents: 20000,
    spent: 0,
    currency: 'EUR',
    lastUpdated: DateTime(2026, 12),
    rolloverGroupId: 'other-lineage',
  );

  Future<_FakePockets> pumpSheet(
    WidgetTester tester, {
    required PocketFeatures features,
    PocketEnvelope? existing,
    List<PocketEnvelope> others = const [],
    Map<String, Object> storedPreferences = const {},
    Locale? locale,
  }) async {
    SharedPreferences.setMockInitialValues(storedPreferences);
    final prefs = await SharedPreferences.getInstance();
    final notifier = _FakePockets(
      PocketsState.initial().copyWith(
        features: features,
        saved: [?existing, ...others],
        editing: [?existing, ...others],
      ),
    );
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
    // The Pockets page always owns this provider before opening the sheet.
    container.read(pocketsProvider(scope));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: EditPocketEnvelopeSheet(
              scopeParams: scope,
              existingEnvelope: existing,
              totalBudget: 1000,
              unallocatedBudget: 1000,
              budgetId: 'budget',
              allPockets: [?existing, ...others],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return notifier;
  }

  Future<void> enterNameAndAmount(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField).first, 'Holiday');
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
  }

  Future<void> toggleOtherCurrencies(WidgetTester tester) async {
    final label = find.text(l10n.pocketAutoAddOtherCurrencies);
    await tester.ensureVisible(label);
    await tester.tap(label);
    await tester.pumpAndSettle();
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.ensureVisible(find.byType(MonekoSheetConfirmButton));
    await tester.tap(find.byType(MonekoSheetConfirmButton));
    await tester.pump();
  }

  Map<String, dynamic> payloadFor(PocketEnvelope pocket) =>
      (buildPocketsMonthMutationPayload(
                    userId: 'user',
                    scopeType: PocketsScopeType.personal,
                    householdId: null,
                    periodMonth: '2026-12-01',
                    currency: 'EUR',
                    budgetId: 'budget',
                    totalBudgetCents: 100000,
                    pockets: [pocket],
                    envelopeCategories: const {},
                  )['pockets']
                  as List)
              .single
          as Map<String, dynamic>;

  testWidgets('inactive features keep the sheet and validation unchanged', (
    tester,
  ) async {
    final notifier = await pumpSheet(tester, features: PocketFeatures.none);
    expect(find.text(l10n.pocketAutoAddOtherCurrencies), findsNothing);
    expect(find.text(l10n.tapToSelectCategories), findsOneWidget);

    await enterNameAndAmount(tester);
    await confirm(tester);
    expect(find.text(l10n.pleaseSelectCategory), findsOneWidget);
    expect(notifier.dispatched, isFalse);
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('every surface shares the name field edges', (tester) async {
    await pumpSheet(tester, features: allFeatures, others: [otherPocket]);
    Rect around(Finder child, Type surface) => tester.getRect(
      find.ancestor(of: child, matching: find.byType(surface)),
    );
    final name = tester.getRect(find.byType(CustomTextField).first);
    final avatar = tester.getRect(
      find.byKey(const ValueKey('pocket_avatar_button')),
    );
    final categories = around(
      find.text(l10n.pocketCategoriesOptionalHint),
      PocketEditorFieldSurface,
    );
    final amount = tester.getRect(
      find.byKey(const ValueKey('pocket_budget_amount_card')),
    );
    final modes = tester.getRect(find.byType(MonekoSegmentedControl));
    final settings = around(
      find.text(l10n.pocketRolloverSettingsTitle),
      PocketEditorGroup,
    );

    expect(name.left, greaterThan(avatar.right));
    expect(avatar.height, name.height);
    expect(categories.height, name.height);
    for (final rect in [categories, amount, modes, settings]) {
      expect(rect.left, avatar.left);
      expect(rect.right, name.right);
    }
  });

  testWidgets('color and icon stay behind the avatar until asked for', (
    tester,
  ) async {
    await pumpSheet(tester, features: allFeatures);
    expect(find.text(l10n.pocketColorLabel), findsNothing);
    expect(find.text(l10n.pocketIconLabel), findsNothing);

    await tester.tap(find.byKey(const ValueKey('pocket_avatar_button')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.pocketColorLabel), findsOneWidget);
    expect(find.text(l10n.pocketIconLabel), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('pocket_avatar_button')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.pocketColorLabel), findsNothing);
  });

  testWidgets(
    'the allocation bar always shows; the mode control needs others',
    (tester) async {
      await pumpSheet(tester, features: allFeatures);
      expect(find.text(l10n.budgetImpactTitle), findsOneWidget);
      expect(find.byType(MonekoSegmentedControl), findsNothing);
      expect(find.text(l10n.balancedMode), findsNothing);

      await pumpSheet(tester, features: allFeatures, others: [otherPocket]);
      expect(find.text(l10n.budgetImpactTitle), findsOneWidget);
      expect(find.byType(MonekoSegmentedControl), findsOneWidget);
    },
  );

  testWidgets('budget mode is a two-option control with stable labels', (
    tester,
  ) async {
    await pumpSheet(tester, features: allFeatures, others: [otherPocket]);
    Future<void> pickMode(String label) async {
      final option = find.text(label);
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
    }

    // Both options are always visible; only the explanation follows the
    // selection. There is no switch whose title changes with its value.
    expect(find.text(l10n.balancedMode), findsOneWidget);
    expect(find.text(l10n.manualMode), findsOneWidget);
    expect(find.text(l10n.manualAdjustSubtitle), findsOneWidget);
    expect(find.text(l10n.autoAdjustSubtitle), findsNothing);
    // Manual is the default and sits on the left.
    expect(
      tester.getCenter(find.text(l10n.manualMode)).dx,
      lessThan(tester.getCenter(find.text(l10n.balancedMode)).dx),
    );

    await pickMode(l10n.balancedMode);
    expect(find.text(l10n.balancedMode), findsOneWidget);
    expect(find.text(l10n.manualMode), findsOneWidget);
    expect(find.text(l10n.autoAdjustSubtitle), findsOneWidget);
    expect(find.text(l10n.manualAdjustSubtitle), findsNothing);

    await pickMode(l10n.manualMode);
    expect(find.text(l10n.manualAdjustSubtitle), findsOneWidget);
  });

  testWidgets(
    'every edit opens in Manual, even after an old Balanced setting',
    (tester) async {
      // The old switch stored its value; that must not decide the mode now.
      await pumpSheet(
        tester,
        features: allFeatures,
        others: [otherPocket],
        storedPreferences: {'pockets_auto_adjust_other_pockets': true},
      );
      expect(find.text(l10n.manualAdjustSubtitle), findsOneWidget);
      expect(find.text(l10n.autoAdjustSubtitle), findsNothing);
    },
  );

  testWidgets('rollover switches keep their title and description', (
    tester,
  ) async {
    await pumpSheet(tester, features: allFeatures);
    Future<void> tapRow(String title) async {
      final row = find.text(title);
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
    }

    expect(find.text(l10n.pocketRolloverCarryOverspendingLabel), findsNothing);
    await tapRow(l10n.pocketRolloverSettingsTitle);
    expect(find.text(l10n.pocketRolloverSettingsTitle), findsOneWidget);
    expect(find.text(l10n.pocketRolloverSettingsDescription), findsOneWidget);
    expect(
      find.text(l10n.pocketRolloverCarryOverspendingLabel),
      findsOneWidget,
    );
    expect(find.text(l10n.pocketRolloverOpeningLabel), findsOneWidget);
    expect(find.text(l10n.pocketNextCycleCarryLimit), findsOneWidget);

    for (var toggle = 0; toggle < 2; toggle++) {
      await tapRow(l10n.pocketRolloverCarryOverspendingLabel);
      expect(
        find.text(l10n.pocketRolloverCarryOverspendingLabel),
        findsOneWidget,
      );
      expect(
        find.text(l10n.pocketRolloverOverspendingEnabledDescription),
        findsOneWidget,
      );
      expect(
        find.text(l10n.pocketRolloverOverspendingDisabledDescription),
        findsNothing,
      );
    }
  });

  testWidgets('a thousands dot typed in German keeps the thousands', (
    tester,
  ) async {
    final de = AppLocalizationsDe();
    final notifier = await pumpSheet(
      tester,
      features: allFeatures,
      existing: baseCurrencyPocket,
      locale: const Locale('de'),
    );
    final settings = find.text(de.pocketRolloverSettingsTitle);
    await tester.ensureVisible(settings);
    await tester.tap(settings);
    await tester.pumpAndSettle();
    for (final (label, typed) in [
      (de.pocketRolloverOpeningLabel, '2.500'),
      (de.pocketNextCycleCarryLimit, '1.234'),
    ]) {
      final field = find.descendant(
        of: find.byWidgetPredicate(
          (widget) => widget is PocketEditorValueRow && widget.label == label,
        ),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(field);
      await tester.enterText(field, typed);
    }
    await confirm(tester);

    final saved = notifier.state.saved.single;
    expect(saved.openingRolloverCents, 250000);
    expect(saved.rolloverCapCents, 123400);
  });

  testWidgets(
    'new Pockets track every currency by default, without a category',
    (tester) async {
      final notifier = await pumpSheet(tester, features: allFeatures);
      expect(find.text(l10n.pocketCategoriesOptionalHint), findsOneWidget);
      expect(find.text(l10n.pocketAutoAddOtherCurrencies), findsOneWidget);
      // The long explanation is a tap-to-read hint, not a paragraph in the row.
      expect(
        find.byTooltip(l10n.pocketAutoAddOtherCurrenciesHint('EUR')),
        findsOneWidget,
      );
      expect(
        find.text(l10n.pocketAutoAddOtherCurrenciesHint('EUR')),
        findsNothing,
      );

      await enterNameAndAmount(tester);
      await confirm(tester);
      expect(notifier.dispatched, isTrue);
      final created = notifier.state.saved.single;
      expect(created.currencyTracking, 'all');
      expect(payloadFor(created)['currencyTracking'], 'all');
      expect(payloadFor(created)['categories'], isEmpty);
    },
  );

  testWidgets('a new Pocket can keep to its own currency', (tester) async {
    final notifier = await pumpSheet(tester, features: allFeatures);
    await enterNameAndAmount(tester);
    await toggleOtherCurrencies(tester);
    await confirm(tester);
    expect(notifier.dispatched, isTrue);
    final created = notifier.state.saved.single;
    expect(created.currencyTracking, 'base');
    expect(payloadFor(created)['currencyTracking'], 'base');
  });

  testWidgets('editing a native-only Pocket keeps it native-only', (
    tester,
  ) async {
    final notifier = await pumpSheet(
      tester,
      features: allFeatures,
      existing: baseCurrencyPocket,
    );
    expect(find.text(l10n.pocketAutoAddOtherCurrencies), findsOneWidget);
    await confirm(tester);
    expect(notifier.dispatched, isTrue);
    final edited = notifier.state.saved.single;
    expect(edited.id, baseCurrencyPocket.id);
    expect(edited.currencyTracking, 'base');
    expect(payloadFor(edited)['currencyTracking'], 'base');
  });

  testWidgets('editing a Pocket without a stored policy sends none', (
    tester,
  ) async {
    final notifier = await pumpSheet(
      tester,
      features: allFeatures,
      existing: pocketTracking(null),
    );
    await confirm(tester);
    expect(notifier.dispatched, isTrue);
    final edited = notifier.state.saved.single;
    expect(edited.currencyTracking, isNull);
    expect(payloadFor(edited).containsKey('currencyTracking'), isFalse);
  });

  testWidgets('editing an all-currency Pocket keeps every currency', (
    tester,
  ) async {
    final notifier = await pumpSheet(
      tester,
      features: allFeatures,
      existing: pocketTracking('all'),
    );
    await confirm(tester);
    expect(notifier.dispatched, isTrue);
    expect(payloadFor(notifier.state.saved.single)['currencyTracking'], 'all');
  });

  testWidgets('only the switch adds other currencies to an existing Pocket', (
    tester,
  ) async {
    final notifier = await pumpSheet(
      tester,
      features: allFeatures,
      existing: baseCurrencyPocket,
    );
    await toggleOtherCurrencies(tester);
    await confirm(tester);
    expect(notifier.dispatched, isTrue);
    expect(payloadFor(notifier.state.saved.single)['currencyTracking'], 'all');
  });

  testWidgets('saving preserves the Pocket policy without currency admission', (
    tester,
  ) async {
    final notifier = await pumpSheet(
      tester,
      features: const PocketFeatures(
        transactionAssignments: true,
        membersCapable: true,
      ),
      existing: baseCurrencyPocket,
    );
    await confirm(tester);
    expect(notifier.dispatched, isTrue);
    expect(payloadFor(notifier.state.saved.single)['currencyTracking'], 'base');
  });

  testWidgets('admission errors show a clear message and roll back', (
    tester,
  ) async {
    final notifier = await pumpSheet(
      tester,
      features: allFeatures,
      existing: baseCurrencyPocket,
    );
    await toggleOtherCurrencies(tester);
    await confirm(tester);
    expect(notifier.state.saved.single.currencyTracking, 'all');
    notifier.pending.completeError(
      const PocketMonthWriteRejected('POCKET_CLIENT_UPGRADE_REQUIRED'),
    );
    await tester.pump();
    await tester.pump();
    expect(notifier.restored, isTrue);
    expect(notifier.state.saved.single.currencyTracking, 'base');
    expect(find.text(l10n.pocketClientUpgradeRequiredError), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
  });

  test(
    'a currency policy is sent only for new Pockets or a changed switch',
    () {
      String? sent({
        required bool available,
        required bool isNew,
        String? existing,
        required bool on,
      }) => pocketEditorCurrencyTracking(
        switchAvailable: available,
        isNew: isNew,
        existingTracking: existing,
        includeOtherCurrencies: on,
      );
      expect(sent(available: true, isNew: true, on: true), 'all');
      expect(sent(available: true, isNew: true, on: false), 'base');
      expect(sent(available: false, isNew: true, on: true), isNull);
      expect(
        sent(available: true, isNew: false, existing: null, on: false),
        isNull,
      );
      expect(
        sent(available: true, isNew: false, existing: 'base', on: false),
        'base',
      );
      expect(
        sent(available: true, isNew: false, existing: 'all', on: true),
        'all',
      );
      expect(
        sent(available: true, isNew: false, existing: null, on: true),
        'all',
      );
      expect(
        sent(available: true, isNew: false, existing: 'all', on: false),
        'base',
      );
      expect(
        sent(available: false, isNew: false, existing: 'base', on: true),
        'base',
      );
      expect(
        sent(available: false, isNew: false, existing: 'all', on: false),
        'all',
      );
    },
  );

  test('maps both admission codes and ignores other errors', () {
    expect(
      pocketFeatureErrorMessage(
        l10n,
        const PocketMonthWriteRejected('POCKET_FEATURE_NOT_ACTIVE'),
      ),
      l10n.pocketFeatureNotActiveError,
    );
    expect(pocketFeatureErrorMessage(l10n, StateError('boom')), isNull);
  });
}
