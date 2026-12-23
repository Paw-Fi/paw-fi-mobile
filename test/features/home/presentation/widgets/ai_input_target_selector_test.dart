import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/user_contact.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target_selector.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() =>
      const AppUser(uid: 'u1', email: 'alex@sample.test', displayName: 'Alex');
}

class _HouseholdRepository extends Mock implements HouseholdRepository {}

class _FakePockets extends StateNotifier<PocketsState>
    implements PocketsNotifier {
  _FakePockets(super.state);

  void replace(PocketsState next) => state = next;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _personal = HouseholdScope(
  viewMode: ViewMode.personal,
  selected: SelectedHouseholdState(),
  portfolioHouseholdIds: {},
);
final _family = HouseholdScope(
  viewMode: ViewMode.household,
  selected: SelectedHouseholdState(
    householdId: 'family',
    household: Household(
      id: 'family',
      name: 'Family',
      ownerId: 'owner',
      currency: 'USD',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    ),
  ),
  portfolioHouseholdIds: const {},
);

final _scope = StateProvider<HouseholdScope>((ref) => _personal);

WalletEntity _wallet(
  String id,
  String name, {
  bool isDefault = false,
  String? householdId,
  String currency = 'EUR',
}) => WalletEntity(
  id: id,
  userId: 'u1',
  householdId: householdId,
  name: name,
  icon: 'wallet',
  color: '#000000',
  currency: currency,
  openingBalanceCents: 0,
  goalAmountCents: null,
  isDefault: isDefault,
  isSystem: false,
  isArchived: false,
  currentBalanceCents: 0,
);

PocketEnvelope _pocket(String id, String lineage, String name) =>
    PocketEnvelope(
      id: id,
      name: name,
      budgetAmountCents: 10000,
      spent: 0,
      currency: 'EUR',
      rolloverGroupId: lineage,
      lastUpdated: DateTime(2026, 12),
      calculationMode: 'v2',
    );

const _admitted = PocketFeatures(
  transactionAssignments: true,
  membersCapable: true,
);

PocketsState _pockets({PocketFeatures features = _admitted}) =>
    PocketsState.initial().copyWith(
      isLoading: false,
      currency: 'EUR',
      features: features,
      saved: [
        _pocket('env-g', 'lineage-g', 'Groceries'),
        _pocket('env-t', 'lineage-t', 'Travel'),
      ],
    );

class _Harness extends ConsumerStatefulWidget {
  const _Harness({this.pocketContext, required this.onTarget});

  final AiInputPocketContext? pocketContext;
  final ValueChanged<AiInputTarget> onTarget;

  @override
  ConsumerState<_Harness> createState() => _HarnessState();
}

class _HarnessState extends ConsumerState<_Harness> {
  late final controller = AiInputSelectionController(
    ref,
    pocketContext: widget.pocketContext,
  );

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      AiInputSpacePicker(controller: controller),
      AiInputTargetSelector(
        controller: controller,
        chipBuilder: (context, data) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(data.icon, color: data.iconColor),
            Text(data.value),
            if (data.isEnabled && data.showsChevron)
              const Icon(Icons.keyboard_arrow_down_rounded),
          ],
        ),
      ),
      TextButton(
        onPressed: () =>
            widget.onTarget(controller.resolveTarget(context, ref)),
        child: const Text('Submit'),
      ),
    ],
  );
}

void main() {
  late List<_FakePockets> pockets;
  late List<PocketsScopeParams> pocketScopes;
  late List<AiInputTarget> targets;

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    PocketsState? state,
    AiInputPocketContext? pocketContext,
    HouseholdScope homeScope = _personal,
    Future<List<WalletEntity>>? delayedFamilyWallets,
    String? preferred = 'EUR',
    bool isProfileLoaded = true,
    List<WalletEntity>? wallets,
    // Those in the currency Home shows; null: all of them.
    List<WalletEntity>? homeWallets,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final seed = state ?? _pockets();
    pockets = [];
    pocketScopes = [];
    targets = [];
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_TestAuth.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        _scope.overrideWith((_) => homeScope),
        appUserContactProvider.overrideWithValue(
          isProfileLoaded
              ? UserContact(
                  id: 'contact',
                  verified: true,
                  preferredCurrency: preferred,
                )
              : null,
        ),
        appPreferredCurrencyProvider.overrideWithValue(preferred),
        householdScopeProvider.overrideWith((ref) => ref.watch(_scope)),
        userProfileProvider('u1').overrideWith((_) async => null),
        userHouseholdsProvider('u1').overrideWith(
          (ref) => UserHouseholdsNotifier(
            _HouseholdRepository(),
            'u1',
            ref,
            initialHouseholds: [_family.selected.household!],
          ),
        ),
        selectedHomeCurrencyCodeProvider.overrideWithValue('EUR'),
        homePeriodNowProvider.overrideWithValue(DateTime(2026, 12, 10)),
        homePeriodFinancialMonthStartDayProvider.overrideWithValue(1),
        walletsByHouseholdIdProvider(null).overrideWith(
          (ref) =>
              homeWallets ??
              wallets ??
              [
                _wallet('main', 'Main', isDefault: true),
                _wallet('card', 'Card'),
              ],
        ),
        shortcutDestinationWalletsByHouseholdIdProvider('family').overrideWith(
          (ref) async =>
              await delayedFamilyWallets ??
              [
                _wallet(
                  'family-wallet',
                  'Family card',
                  householdId: 'family',
                  currency: 'USD',
                  isDefault: true,
                ),
              ],
        ),
        shortcutDestinationWalletsByHouseholdIdProvider(null).overrideWith(
          (ref) =>
              wallets ??
              [
                _wallet('main', 'Main', isDefault: true),
                _wallet('card', 'Card'),
              ],
        ),
        walletsByHouseholdIdProvider('family').overrideWith((ref) => []),
        pocketsProvider.overrideWith((ref, params) {
          pocketScopes.add(params);
          final notifier = _FakePockets(
            params.householdId == 'family' && pocketContext == null
                ? seed.copyWith(
                    saved: [_pocket('env-f', 'lineage-f', 'Family food')],
                  )
                : seed,
          );
          pockets.add(notifier);
          return notifier;
        }),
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
            body: _Harness(pocketContext: pocketContext, onTarget: targets.add),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Future<AiInputTarget> submit(WidgetTester tester) async {
    await tester.tap(find.text('Submit'));
    await tester.pump();
    return targets.last;
  }

  Future<void> choose(WidgetTester tester, String chip, String item) async {
    await tester.tap(find.text(chip));
    await tester.pumpAndSettle();
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  testWidgets('without admission there is no Pocket picker and the save '
      'keeps the header Space and default wallet', (tester) async {
    await pump(tester, state: _pockets(features: PocketFeatures.none));
    expect(find.text('Auto-track'), findsNothing);
    expect(find.text('Main'), findsOneWidget);

    final target = await submit(tester);
    expect(target.householdId, isNull);
    expect(target.accountId, 'main');
    expect(target.isWalletExplicit, isFalse);
    expect(target.pocket, isNull);
    expect(target.destinationPolicy, {
      'version': 1,
      'spaceLocked': true,
      'walletLocked': false,
      'pocketLocked': false,
    });
  });

  // The server takes the currency of a sent wallet as chosen.
  for (final (preferred, isLoaded, other, wallet) in [
    ('EUR', true, 'USD', 'main'),
    (null, false, 'EUR', null),
    (null, true, 'USD', null),
    (null, true, 'EUR', 'main'),
  ]) {
    testWidgets('a wallet nobody picked never decides the currency '
        '(preferred: $preferred, profile loaded: $isLoaded, wallets: EUR and '
        '$other)', (tester) async {
      await pump(
        tester,
        preferred: preferred,
        isProfileLoaded: isLoaded,
        wallets: [
          _wallet('main', 'Main', isDefault: true),
          _wallet('card', 'Card', currency: other),
        ],
      );
      final target = await submit(tester);
      expect(target.accountId, wallet);
      expect(target.defaultCurrency, preferred, reason: 'never a guess');
      expect(find.text('Main'), wallet == null ? findsNothing : findsOneWidget);
    });
  }

  // A synced USD bank account shows USD on Home without being chosen.
  for (final (chosen, wallet) in [(null, null), ('EUR', 'main')]) {
    testWidgets('a USD that Home only shows never picks the wallet (chosen: '
        '$chosen)', (tester) async {
      final container = await pump(
        tester,
        preferred: null,
        wallets: [
          _wallet('main', 'Main', isDefault: true),
          _wallet('dollars', 'Dollars', currency: 'USD', isDefault: true),
        ],
        homeWallets: [
          _wallet('dollars', 'Dollars', currency: 'USD', isDefault: true),
        ],
      );
      container.read(homeFilterProvider.notifier)
        ..setAccountDefaults(
          HomeFilterState(
            selectedCurrency: chosen ?? 'USD',
            hasExplicitCurrency: chosen != null,
          ),
        )
        ..bootstrapSelectedCurrency('USD');
      await tester.pumpAndSettle();
      final target = await submit(tester);
      expect(target.defaultCurrency, chosen);
      expect(target.accountId, wallet);
      expect(find.text('Main'), wallet == null ? findsNothing : findsOneWidget);
    });
  }

  for (final (picked, wallet) in [(null, null), ('EUR', 'main')]) {
    testWidgets('Personal picked from another Space never uses a guessed '
        'currency (chosen: $picked)', (tester) async {
      final container = await pump(
        tester,
        homeScope: _family,
        preferred: null,
        wallets: [
          _wallet('main', 'Main', isDefault: true),
          _wallet('card', 'Card', currency: 'USD'),
        ],
      );
      // What the app shows as long as nothing was chosen.
      container
          .read(homeFilterProvider.notifier)
          .setAccountDefaults(
            HomeFilterState(
              selectedCurrency: picked ?? 'USD',
              hasExplicitCurrency: picked != null,
            ),
          );
      await tester.pumpAndSettle();
      await choose(tester, 'Family', 'Alex');
      final target = await submit(tester);
      expect(target.householdId, isNull);
      expect(target.defaultCurrency, picked);
      expect(target.accountId, wallet);
    });
  }

  testWidgets('a picked wallet decides it, also when no currency is known', (
    tester,
  ) async {
    await pump(tester, preferred: null, isProfileLoaded: false);
    await choose(tester, 'Tap to set', 'Card');
    final target = await submit(tester);
    expect(target.accountId, 'card');
    expect(target.accountCurrency, 'EUR');
    expect(target.isWalletExplicit, isTrue);
  });

  testWidgets('a picked Pocket and wallet are explicit for this session only', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Auto-track'), findsOneWidget);
    expect(find.bySemanticsLabel('Pocket: Auto-track'), findsOneWidget);
    final automatic = await submit(tester);
    expect(automatic.pocket, isNull);
    expect(automatic.destinationPolicy?['pocketLocked'], isFalse);

    await choose(tester, 'Auto-track', 'Travel');
    await choose(tester, 'Main', 'Card');
    final target = await submit(tester);
    expect(target.pocket?.id, 'lineage-t', reason: 'stable Pocket identity');
    expect(target.pocket?.name, 'Travel');
    expect(target.accountId, 'card');
    expect(target.isWalletExplicit, isTrue);
    expect(target.destinationPolicy?['walletLocked'], isTrue);
    expect(target.destinationPolicy?['pocketLocked'], isTrue);

    await choose(tester, 'Travel', 'Auto-track');
    expect(find.text('Auto-track'), findsOneWidget);
    expect((await submit(tester)).pocket, isNull);
  });

  testWidgets('a Space without Pockets shows the empty state', (tester) async {
    await pump(tester, state: _pockets().copyWith(saved: []));
    expect(find.text('No Pockets'), findsOneWidget);
    expect(find.text('Auto-track'), findsNothing);
    expect((await submit(tester)).pocket, isNull);
  });

  testWidgets('a Pocket that disappears is never submitted', (tester) async {
    await pump(tester);
    await choose(tester, 'Auto-track', 'Travel');
    for (final notifier in pockets) {
      notifier.replace(
        _pockets().copyWith(
          saved: [_pocket('env-g', 'lineage-g', 'Groceries')],
        ),
      );
    }
    await tester.pumpAndSettle();
    expect(find.text('Auto-track'), findsOneWidget);
    expect((await submit(tester)).pocket, isNull);
  });

  testWidgets(
    'switching destination keeps Home and resets wallet and Pocket choices',
    (tester) async {
      final container = await pump(tester);
      container.read(homeFilterProvider.notifier).setSelectedCurrency('EUR');
      await tester.pumpAndSettle();
      await choose(tester, 'Auto-track', 'Travel');
      await choose(tester, 'Main', 'Card');

      await choose(tester, 'Alex', 'Family · Shared Space');
      expect(
        container.read(householdScopeProvider).activeAccountHouseholdId,
        isNull,
      );
      expect(container.read(homeFilterProvider).selectedCurrency, 'EUR');
      expect(find.text('Family card'), findsOneWidget);
      expect(find.text('Travel'), findsNothing);
      expect(find.text('Auto-track'), findsOneWidget);
      final target = await submit(tester);
      expect(target.householdId, 'family');
      expect(target.accountType, ActiveWalletType.household);
      expect(target.pocket, isNull);
      expect(target.accountId, 'family-wallet');
      expect(target.defaultCurrency, 'USD');
      expect(
        pocketScopes
            .firstWhere((params) => params.householdId == 'family')
            .currency,
        'USD',
      );
      expect(target.isWalletExplicit, isFalse);

      await choose(tester, 'Auto-track', 'Family food');
      expect((await submit(tester)).pocket?.id, 'lineage-f');
      await choose(tester, 'Family', 'Alex');
      final restored = await submit(tester);
      expect(restored.householdId, isNull);
      expect(restored.accountId, 'card', reason: 'remembered Personal wallet');
      expect(restored.isWalletExplicit, isFalse);
      expect(restored.pocket, isNull);
    },
  );

  testWidgets(
    'a late wallet load cannot replace the options after switching back',
    (tester) async {
      final familyWallets = Completer<List<WalletEntity>>();
      await pump(tester, delayedFamilyWallets: familyWallets.future);
      await choose(tester, 'Alex', 'Family · Shared Space');
      expect(find.text('Loading...'), findsOneWidget);
      await choose(tester, 'Family', 'Alex');
      familyWallets.complete([
        _wallet(
          'family-wallet',
          'Family card',
          householdId: 'family',
          currency: 'USD',
          isDefault: true,
        ),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Family card'), findsNothing);
      final target = await submit(tester);
      expect(target.householdId, isNull);
      expect(target.accountId, 'main');
    },
  );

  testWidgets(
    'a new session starts in Home and does not follow later changes',
    (tester) async {
      final container = await pump(tester, homeScope: _family);
      expect(find.text('Family'), findsOneWidget);
      container.read(_scope.notifier).state = _personal;
      await tester.pumpAndSettle();
      expect((await submit(tester)).householdId, 'family');
    },
  );

  testWidgets('logging from a Pocket fixes its Space and the Pocket', (
    tester,
  ) async {
    await pump(
      tester,
      pocketContext: const AiInputPocketContext(
        pocket: AiInputPocket(
          id: 'lineage-g',
          name: 'Groceries',
          color: '#22AA44',
          isFixed: true,
        ),
        accountType: ActiveWalletType.household,
        householdId: 'family',
      ),
    );
    expect(find.text('Groceries'), findsOneWidget);
    expect(find.text('Auto-track'), findsNothing);
    expect(
      find.descendant(
        of: find.bySemanticsLabel('Pocket: Groceries'),
        matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
      ),
      findsNothing,
      reason: 'not editable',
    );
    final target = await submit(tester);
    expect(target.householdId, 'family');
    expect(target.pocket?.id, 'lineage-g');
    expect(target.destinationPolicy?['pocketLocked'], isTrue);
  });

  group('AiInputTarget capture context', () {
    test('round-trips the selection and keeps old captures unlocked', () {
      const target = AiInputTarget(
        accountType: ActiveWalletType.household,
        householdId: 'family',
        isPortfolio: false,
        accountId: 'card',
        accountCurrency: 'EUR',
        spaceLabel: 'Family',
        defaultCurrency: 'USD',
        isSpaceLocked: true,
        isWalletExplicit: true,
        pocket: AiInputPocket(id: 'lineage-g', name: 'Groceries'),
      );
      final restored = AiInputTarget.fromCaptureJson(target.toCaptureJson());
      expect(restored.isSpaceLocked, isTrue);
      expect(restored.defaultCurrency, 'USD');
      expect(restored.isWalletExplicit, isTrue);
      expect(restored.pocket?.id, 'lineage-g');
      expect(restored.destinationPolicy, target.destinationPolicy);

      final legacy = AiInputTarget.fromCaptureJson({
        'accountType': 'household',
        'householdId': 'family',
        'accountId': 'card',
      });
      expect(legacy.destinationPolicy, isNull, reason: 'omission defaults');
      expect(legacy.pocket, isNull);
      expect(AiInputPocket.fromJson({'id': ' ', 'name': 'x'}), isNull);
    });
  });
}
