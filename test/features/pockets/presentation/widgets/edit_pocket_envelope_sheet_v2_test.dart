import 'dart:async';

import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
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
import 'package:moneko/features/pockets/presentation/widgets/pocket_currency_tracking_switch.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/l10n/app_localizations_en.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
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
  }) async {
    restored = true;
    state = previousState;
  }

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

  Future<_FakePockets> pumpSheet(
    WidgetTester tester, {
    required PocketFeatures features,
    PocketEnvelope? existing,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final notifier = _FakePockets(
      PocketsState.initial().copyWith(
        features: features,
        saved: [?existing],
        editing: [?existing],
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
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: EditPocketEnvelopeSheet(
              scopeParams: scope,
              existingEnvelope: existing,
              totalBudget: 1000,
              unallocatedBudget: 1000,
              budgetId: 'budget',
              allPockets: [?existing],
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
    expect(find.text(l10n.pocketIncludeOtherCurrencies), findsNothing);
    expect(find.text(l10n.tapToSelectCategories), findsOneWidget);

    await enterNameAndAmount(tester);
    await confirm(tester);
    expect(find.text(l10n.pleaseSelectCategory), findsOneWidget);
    expect(notifier.dispatched, isFalse);
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('new Pockets need no category and track every currency by '
      'default', (tester) async {
    final notifier = await pumpSheet(tester, features: allFeatures);
    expect(find.text(l10n.pocketCategoriesOptionalHint), findsOneWidget);
    final switchFinder = find.descendant(
      of: find.byType(PocketCurrencyTrackingSwitch),
      matching: find.byType(AdaptiveSwitch),
    );
    expect(tester.widget<AdaptiveSwitch>(switchFinder).value, isTrue);

    await enterNameAndAmount(tester);
    await confirm(tester);
    expect(notifier.dispatched, isTrue);
    final created = notifier.state.saved.single;
    expect(created.currencyTracking, 'all');
    expect(payloadFor(created)['currencyTracking'], 'all');
    expect(payloadFor(created)['categories'], isEmpty);
  });

  testWidgets('turning the switch off saves a base-currency Pocket', (
    tester,
  ) async {
    final notifier = await pumpSheet(tester, features: allFeatures);
    await tester.ensureVisible(find.byType(PocketCurrencyTrackingSwitch));
    await tester.tap(find.text(l10n.pocketIncludeOtherCurrencies));
    await tester.pumpAndSettle();
    await enterNameAndAmount(tester);
    await confirm(tester);
    expect(notifier.state.saved.single.currencyTracking, 'base');
    expect(payloadFor(notifier.state.saved.single)['currencyTracking'], 'base');
  });

  testWidgets('existing Pockets reflect their current currency policy', (
    tester,
  ) async {
    await pumpSheet(
      tester,
      features: allFeatures,
      existing: PocketEnvelope(
        id: 'env',
        name: 'Holiday',
        budgetAmountCents: 10000,
        spent: 0,
        currency: 'EUR',
        lastUpdated: DateTime(2026, 12),
        rolloverGroupId: 'lineage',
        currencyTracking: 'base',
      ),
    );
    final switchFinder = find.descendant(
      of: find.byType(PocketCurrencyTrackingSwitch),
      matching: find.byType(AdaptiveSwitch),
    );
    expect(tester.widget<AdaptiveSwitch>(switchFinder).value, isFalse);
  });

  testWidgets('admission errors show a clear message and roll back', (
    tester,
  ) async {
    final notifier = await pumpSheet(tester, features: allFeatures);
    await enterNameAndAmount(tester);
    await confirm(tester);
    notifier.pending.completeError(
      const PocketMonthWriteRejected('POCKET_CLIENT_UPGRADE_REQUIRED'),
    );
    await tester.pump();
    await tester.pump();
    expect(notifier.restored, isTrue);
    expect(find.text(l10n.pocketClientUpgradeRequiredError), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
  });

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
