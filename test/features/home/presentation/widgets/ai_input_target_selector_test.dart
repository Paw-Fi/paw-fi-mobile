import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target_selector.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/domain/pocket_membership.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => AppUser.empty;
}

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
      currency: 'EUR',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    ),
  ),
  portfolioHouseholdIds: const {},
);

final _scope = StateProvider<HouseholdScope>((ref) => _personal);

WalletEntity _wallet(String id, String name, {bool isDefault = false}) =>
    WalletEntity(
      id: id,
      userId: 'u1',
      householdId: null,
      name: name,
      icon: 'wallet',
      color: '#000000',
      currency: 'EUR',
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
  late List<AiInputTarget> targets;

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    PocketsState? state,
    AiInputPocketContext? pocketContext,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final seed = state ?? _pockets();
    pockets = [];
    targets = [];
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_TestAuth.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        householdScopeProvider.overrideWith((ref) => ref.watch(_scope)),
        selectedHomeCurrencyCodeProvider.overrideWithValue('EUR'),
        homePeriodNowProvider.overrideWithValue(DateTime(2026, 12, 10)),
        homePeriodFinancialMonthStartDayProvider.overrideWithValue(1),
        walletsByHouseholdIdProvider(null).overrideWith(
          (ref) => [
            _wallet('main', 'Main', isDefault: true),
            _wallet('card', 'Card'),
          ],
        ),
        walletsByHouseholdIdProvider('family').overrideWith((ref) => []),
        pocketsProvider.overrideWith((ref, params) {
          final notifier = _FakePockets(seed);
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
    expect(find.text('Track automatically'), findsNothing);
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

  testWidgets('a picked Pocket and wallet are explicit for this session only', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Track automatically'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Pocket: Track automatically'),
      findsOneWidget,
    );
    final automatic = await submit(tester);
    expect(automatic.pocket, isNull);
    expect(automatic.destinationPolicy?['pocketLocked'], isFalse);

    await choose(tester, 'Track automatically', 'Travel');
    await choose(tester, 'Main', 'Card');
    final target = await submit(tester);
    expect(target.pocket?.id, 'lineage-t', reason: 'stable Pocket identity');
    expect(target.pocket?.name, 'Travel');
    expect(target.accountId, 'card');
    expect(target.isWalletExplicit, isTrue);
    expect(target.destinationPolicy?['walletLocked'], isTrue);
    expect(target.destinationPolicy?['pocketLocked'], isTrue);

    await choose(tester, 'Travel', 'Track automatically');
    expect(find.text('Track automatically'), findsOneWidget);
    expect((await submit(tester)).pocket, isNull);
  });

  testWidgets('a Space without Pockets shows the empty state', (tester) async {
    await pump(tester, state: _pockets().copyWith(saved: []));
    expect(find.text('No Pockets'), findsOneWidget);
    expect(find.text('Track automatically'), findsNothing);
    expect((await submit(tester)).pocket, isNull);
  });

  testWidgets('a Pocket that disappears is never submitted', (tester) async {
    await pump(tester);
    await choose(tester, 'Track automatically', 'Travel');
    for (final notifier in pockets) {
      notifier.replace(
        _pockets().copyWith(
          saved: [_pocket('env-g', 'lineage-g', 'Groceries')],
        ),
      );
    }
    await tester.pumpAndSettle();
    expect(find.text('Track automatically'), findsOneWidget);
    expect((await submit(tester)).pocket, isNull);
  });

  testWidgets('the Space follows the header and a change drops the choices', (
    tester,
  ) async {
    final container = await pump(tester);
    await choose(tester, 'Track automatically', 'Travel');
    await choose(tester, 'Main', 'Card');

    container.read(_scope.notifier).state = _family;
    await tester.pumpAndSettle();
    expect(find.text('Track automatically'), findsOneWidget);
    final target = await submit(tester);
    expect(target.householdId, 'family');
    expect(target.accountType, ActiveWalletType.household);
    expect(target.pocket, isNull);
    expect(target.accountId, isNull);
    expect(target.isWalletExplicit, isFalse);
  });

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
    expect(find.text('Track automatically'), findsNothing);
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
        isSpaceLocked: true,
        isWalletExplicit: true,
        pocket: AiInputPocket(id: 'lineage-g', name: 'Groceries'),
      );
      final restored = AiInputTarget.fromCaptureJson(target.toCaptureJson());
      expect(restored.isSpaceLocked, isTrue);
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
