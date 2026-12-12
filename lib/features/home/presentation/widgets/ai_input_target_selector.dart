import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/utils/financial_period.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';
import 'package:moneko/features/home/presentation/utils/ai_input_wallet_filter.dart';
import 'package:moneko/features/home/presentation/widgets/ai_input_target.dart';
import 'package:moneko/features/home/presentation/widgets/ai_space_label_utils.dart';
import 'package:moneko/features/home/presentation/widgets/home_period_selector.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/presentation/pocket_picker_labels.dart';
import 'package:moneko/features/pockets/presentation/constants/pocket_icon_constants.dart';
import 'package:moneko/features/pockets/presentation/constants/pocket_style_constants.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
import 'package:moneko/features/pockets/presentation/state/pocket_feature_hint_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';

/// The Space a FAB input surface saves to.
typedef AiInputSpace = ({ActiveWalletType accountType, String? householdId});

T _get<T>(WidgetRef ref, ProviderListenable<T> provider, bool listen) =>
    listen ? ref.watch(provider) : ref.read(provider);

String _spaceKey(AiInputSpace space) =>
    '${space.accountType.name}:${space.householdId ?? ''}';

AiInputSpace _spaceOf(ActiveWalletType accountType, String? householdId) => (
  accountType: accountType,
  householdId: accountType == ActiveWalletType.personal ? null : householdId,
);

/// Wallet and Pocket choices of one FAB input surface (text and voice
/// drawer, camera). Created and disposed with the surface, so a choice is
/// never reused by another logging session.
///
/// The Space is not a choice: it is the Pocket's Space when logging from a
/// Pocket, the Space the surface was opened with, or the Home header's Space.
class AiInputSelectionController extends ChangeNotifier {
  AiInputSelectionController({this.pocketContext, this.initialTarget})
    : _walletId = initialTarget?.isWalletExplicit == true
          ? initialTarget!.accountId
          : null,
      _hasManuallySelectedWallet =
          initialTarget?.isWalletExplicit == true &&
          initialTarget!.accountId != null,
      _pocket = initialTarget?.pocket,
      _choiceSpaceKey = initialTarget == null
          ? null
          : _spaceKey(
              _spaceOf(initialTarget.accountType, initialTarget.householdId),
            );

  /// Logging started from a Pocket: its Space and the Pocket are fixed.
  final AiInputPocketContext? pocketContext;

  /// A Space (and earlier explicit choices) the surface was opened with.
  final AiInputTarget? initialTarget;

  String? _walletId;
  bool _hasManuallySelectedWallet;
  AiInputPocket? _pocket;
  String? _choiceSpaceKey;

  AiInputPocket? get fixedPocket => pocketContext?.pocket;

  AiInputSpace space(WidgetRef ref, {bool listen = true}) {
    final fixed = pocketContext;
    if (fixed != null) return _spaceOf(fixed.accountType, fixed.householdId);
    final seeded = initialTarget;
    if (seeded != null) return _spaceOf(seeded.accountType, seeded.householdId);
    final scope = _get(ref, householdScopeProvider, listen);
    return _spaceOf(scope.activeAccountType, scope.activeAccountHouseholdId);
  }

  /// Choices belong to the Space they were made in; a Space change (the
  /// header moved, membership was revoked) drops them.
  void _adoptSpace(AiInputSpace space) {
    final key = _spaceKey(space);
    if (key == _choiceSpaceKey) return;
    _choiceSpaceKey = key;
    _walletId = null;
    _hasManuallySelectedWallet = false;
    _pocket = null;
  }

  /// The wallet the save uses: the one picked here while it is still
  /// available, otherwise the remembered or default wallet as before.
  String? walletIdFor(
    WidgetRef ref,
    AiInputSpace space,
    List<WalletEntity> wallets,
  ) {
    _adoptSpace(space);
    return resolveAiInputTargetWalletId(
      ref,
      accountType: space.accountType,
      householdId: space.householdId,
      wallets: wallets,
      selectedWalletId: _hasManuallySelectedWallet ? _walletId : null,
    );
  }

  Future<void> selectWallet(
    WidgetRef ref,
    AiInputSpace space,
    WalletEntity wallet,
  ) async {
    _adoptSpace(space);
    if (_hasManuallySelectedWallet && wallet.id == _walletId) return;
    _walletId = wallet.id;
    _hasManuallySelectedWallet = true;
    notifyListeners();
    await ref
        .read(sharedPreferencesProvider)
        .setString(
          aiInputTargetWalletPreferenceKey(
            accountType: space.accountType,
            householdId: space.householdId,
            currency: ref.read(selectedHomeCurrencyCodeProvider),
          ),
          wallet.id,
        );
  }

  /// The chosen Pocket while [options] still offers it (fresh name and
  /// style), otherwise none.
  AiInputPocket? pocketFor(AiInputSpace space, AiInputPocketOptions? options) {
    final fixed = fixedPocket;
    if (fixed != null) return fixed;
    _adoptSpace(space);
    final chosen = _pocket;
    if (chosen == null || options == null) return null;
    for (final pocket in options.pockets) {
      if (pocket.id == chosen.id) return pocket;
    }
    return null;
  }

  void selectPocket(AiInputSpace space, AiInputPocket? pocket) {
    if (fixedPocket != null) return;
    _adoptSpace(space);
    if (_pocket?.id == pocket?.id) return;
    _pocket = pocket;
    notifyListeners();
  }

  /// The immutable selection context for a submission, read at submit.
  AiInputTarget resolveTarget(BuildContext context, WidgetRef ref) {
    final space = this.space(ref, listen: false);
    final userId = ref.read(authProvider).uid;
    final households = userId.isEmpty
        ? const <Household>[]
        : ref.read(userHouseholdsProvider(userId)).valueOrNull ??
              const <Household>[];
    final wallets = aiInputWallets(ref, space, listen: false);
    final options = fixedPocket == null
        ? aiInputPocketOptions(ref, space, listen: false)
        : null;
    _adoptSpace(space);
    return buildAiInputTargetFromSelection(
      ref,
      accountType: space.accountType,
      householdId: space.householdId,
      selectedWalletId: _hasManuallySelectedWallet ? _walletId : null,
      households: households,
      wallets: wallets,
      spaceLabel: aiInputSpaceLabel(context, ref, space, households),
      hasManuallySelectedWallet: _hasManuallySelectedWallet,
      pocket: pocketFor(space, options),
    );
  }
}

String aiInputSpaceLabel(
  BuildContext context,
  WidgetRef ref,
  AiInputSpace space,
  List<Household> households,
) {
  final user = ref.read(authProvider);
  final profileFullName = user.uid.isEmpty
      ? null
      : ref.read(userProfileProvider(user.uid)).valueOrNull?.fullName;
  return resolveAiSelectedSpaceLabel(
    context,
    accountType: space.accountType,
    selectedHouseholdId: space.householdId,
    households: households,
    personalLabel: resolveAiPersonalSpaceLabel(
      user,
      profileFullName: profileFullName,
    ),
  );
}

List<WalletEntity> aiInputWallets(
  WidgetRef ref,
  AiInputSpace space, {
  bool listen = true,
}) {
  return filterAiInputTargetWallets(
    _get(
          ref,
          walletsByHouseholdIdProvider(space.householdId),
          listen,
        ).valueOrNull ??
        const <WalletEntity>[],
    _get(ref, homeFilterProvider, listen),
  );
}

/// The Pocket month the Home FAB offers Pockets from: the Space's current
/// financial cycle under Home's currency settings, the same provider
/// instance Home's period ring loads, so offering Pockets adds no request.
PocketsScopeParams aiInputPocketsScopeParams(
  WidgetRef ref,
  AiInputSpace space, {
  bool listen = true,
  // The cycle of this date instead of the current one.
  DateTime? at,
}) {
  final startDay = _get(ref, homePeriodFinancialMonthStartDayProvider, listen);
  final DateTime now = at ?? _get(ref, homePeriodNowProvider, listen);
  final scopeType = switch (space.accountType) {
    ActiveWalletType.personal => PocketsScopeType.personal,
    ActiveWalletType.portfolio => PocketsScopeType.portfolio,
    ActiveWalletType.household => PocketsScopeType.household,
  };
  return buildHomePeriodPocketsScopeParams(
    scopeType: scopeType,
    householdId: space.householdId,
    period: financialCycleStartForDate(
      normalizeHomePeriodDate(now),
      startDay: startDay,
    ),
    currency: _get(ref, selectedHomeCurrencyCodeProvider, listen),
    selectedCurrencies: _get(
      ref,
      homeFilterProvider,
      listen,
    ).normalizedSelectedCurrencies,
    financialMonthStartDay: startDay,
    includeUpcomingRecurring: _get(
      ref,
      includeUpcomingRecurringInPocketsProvider,
      listen,
    ),
    isBootstrapCurrency: false,
  );
}

/// Pockets a FAB surface can offer.
class AiInputPocketOptions {
  const AiInputPocketOptions({required this.isLoading, required this.pockets});

  /// Nothing trustworthy is loaded yet.
  final bool isLoading;
  final List<AiInputPocket> pockets;
}

/// Pockets of [space] that can take explicit expenses, by stable Pocket id;
/// null when Pocket selection is unavailable there (not activated, client
/// not supported, or nothing could be read).
AiInputPocketOptions? aiInputPocketOptions(
  WidgetRef ref,
  AiInputSpace space, {
  bool listen = true,
  DateTime? at,
}) {
  final state = _get(
    ref,
    pocketsProvider(
      aiInputPocketsScopeParams(ref, space, listen: listen, at: at),
    ),
    listen,
  );
  if (!state.features.canAssignTransactions) {
    // Before the first read the rollout state is unknown. Reserve the slot
    // only when this session has already seen Pocket decisions available.
    final hinted = _get(ref, pocketAssignmentsAvailableHintProvider, listen);
    return state.isLoading && hinted
        ? const AiInputPocketOptions(isLoading: true, pockets: [])
        : null;
  }
  // One choice per Pocket, named so that Pockets of different currencies or
  // with the same name can be told apart.
  final seen = <String>{};
  final pockets = [
    for (final pocket in state.saved)
      if (pocket.rolloverGroupId != null && seen.add(pocket.rolloverGroupId!))
        pocket,
  ];
  final labels = pocketPickerLabels(pockets);
  return AiInputPocketOptions(
    isLoading: state.isLoading && state.saved.isEmpty,
    pockets: [
      for (final pocket in pockets)
        AiInputPocket(
          id: pocket.rolloverGroupId!,
          name: labels[pocket.id] ?? pocket.name,
          icon: pocket.icon,
          color: pocket.color,
        ),
    ],
  );
}

/// What a surface draws for one target chip.
class AiInputTargetChipData {
  const AiInputTargetChipData({
    required this.icon,
    required this.value,
    this.iconColor,
    this.isPlaceholder = false,
    this.isEnabled = true,
    this.showsChevron = true,
  });

  final IconData icon;
  final String value;
  final Color? iconColor;
  final bool isPlaceholder;
  final bool isEnabled;
  final bool showsChevron;
}

typedef AiInputTargetChipBuilder =
    Widget Function(BuildContext context, AiInputTargetChipData data);

const Object _noPocketValue = Object();

/// Wallet and Pocket pickers shared by every FAB input surface. Each surface
/// supplies its own chip style.
class AiInputTargetSelector extends ConsumerStatefulWidget {
  const AiInputTargetSelector({
    super.key,
    required this.controller,
    required this.chipBuilder,
    this.spacing = 8,
  });

  final AiInputSelectionController controller;
  final AiInputTargetChipBuilder chipBuilder;
  final double spacing;

  @override
  ConsumerState<AiInputTargetSelector> createState() =>
      _AiInputTargetSelectorState();
}

class _AiInputTargetSelectorState extends ConsumerState<AiInputTargetSelector> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant AiInputTargetSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_onChanged);
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final userId = ref.watch(authProvider.select((user) => user.uid));
    if (userId.isNotEmpty) {
      // Keep the Space label inputs loaded for the submission.
      ref.watch(userProfileProvider(userId));
      ref.watch(userHouseholdsProvider(userId));
    }
    final space = widget.controller.space(ref);
    final walletChip = _walletChip(context, space);
    final pocketChip = _pocketChip(context, space);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      child: Row(
        key: ValueKey(pocketChip != null),
        children: [
          Expanded(child: walletChip),
          if (pocketChip != null) ...[
            SizedBox(width: widget.spacing),
            Expanded(child: pocketChip),
          ],
        ],
      ),
    );
  }

  Widget _walletChip(BuildContext context, AiInputSpace space) {
    final l10n = context.l10n;
    final walletsAsync = ref.watch(
      walletsByHouseholdIdProvider(space.householdId),
    );
    final wallets = aiInputWallets(ref, space);
    if (wallets.isEmpty) {
      return widget.chipBuilder(
        context,
        AiInputTargetChipData(
          icon: Icons.account_balance_wallet_rounded,
          value: walletsAsync.when(
            data: (_) => l10n.noWallet,
            loading: () => l10n.loading,
            error: (_, __) => l10n.tapToSet,
          ),
          isPlaceholder: true,
          isEnabled: false,
        ),
      );
    }
    final walletId = widget.controller.walletIdFor(ref, space, wallets);
    final walletName = resolveAiInputTargetWallet(wallets, walletId)?.name;
    return AdaptivePopupMenuButton.widget(
      child: widget.chipBuilder(
        context,
        AiInputTargetChipData(
          icon: Icons.account_balance_wallet_rounded,
          value: walletsAsync.when(
            data: (_) => walletName ?? l10n.tapToSet,
            loading: () => l10n.loading,
            error: (_, __) => l10n.tapToSet,
          ),
        ),
      ),
      items: wallets.reversed
          .map(
            (wallet) => AdaptivePopupMenuItem(
              label: wallet.name,
              icon: Icons.account_balance_wallet_rounded,
              value: wallet,
            ),
          )
          .toList(growable: false),
      onSelected: (index, item) async {
        final selected = item.value;
        if (selected is! WalletEntity) return;
        HapticFeedback.selectionClick();
        await widget.controller.selectWallet(ref, space, selected);
      },
    );
  }

  Widget? _pocketChip(BuildContext context, AiInputSpace space) {
    final l10n = context.l10n;
    final primary = Theme.of(context).colorScheme.primary;
    final fixed = widget.controller.fixedPocket;
    if (fixed != null) {
      return Semantics(
        label: l10n.aiPocketChipSemantics(fixed.name),
        excludeSemantics: true,
        child: widget.chipBuilder(
          context,
          AiInputTargetChipData(
            icon: getPocketIconData(fixed.icon),
            iconColor: getPocketColor(fixed.color, primary),
            value: fixed.name,
            showsChevron: false,
          ),
        ),
      );
    }
    final options = aiInputPocketOptions(ref, space);
    if (options == null) return null;
    if (options.pockets.isEmpty) {
      return widget.chipBuilder(
        context,
        AiInputTargetChipData(
          icon: getPocketIconData(null),
          value: options.isLoading ? l10n.loading : l10n.aiNoPockets,
          isPlaceholder: true,
          isEnabled: false,
        ),
      );
    }
    final selected = widget.controller.pocketFor(space, options);
    return AdaptivePopupMenuButton.widget(
      child: Semantics(
        label: l10n.aiPocketChipSemantics(selected?.name ?? l10n.aiPocketNone),
        excludeSemantics: true,
        child: widget.chipBuilder(
          context,
          AiInputTargetChipData(
            icon: getPocketIconData(selected?.icon),
            iconColor: selected == null
                ? null
                : getPocketColor(selected.color, primary),
            value: selected?.name ?? l10n.aiPocketOptional,
            isPlaceholder: selected == null,
          ),
        ),
      ),
      items: [
        AdaptivePopupMenuItem(
          label: l10n.aiPocketNone,
          icon: Icons.remove_circle_outline_rounded,
          value: _noPocketValue,
        ),
        for (final pocket in options.pockets)
          AdaptivePopupMenuItem(
            label: pocket.name,
            icon: getPocketIconData(pocket.icon),
            value: pocket,
          ),
      ].reversed.toList(growable: false),
      onSelected: (index, item) {
        final value = item.value;
        HapticFeedback.selectionClick();
        widget.controller.selectPocket(
          space,
          value is AiInputPocket ? value : null,
        );
      },
    );
  }
}
