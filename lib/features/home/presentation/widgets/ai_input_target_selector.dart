import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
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
import 'package:moneko/features/pockets/presentation/state/pocket_feature_hint_provider.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/features/profile/presentation/user_label.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/shared/widgets/moneko_avatar.dart';

/// The Space a FAB input surface saves to.
typedef AiInputSpace = ({ActiveWalletType accountType, String? householdId});

T _get<T>(WidgetRef ref, ProviderListenable<T> provider, bool listen) =>
    listen ? ref.watch(provider) : ref.read(provider);

AiInputSpace _spaceOf(ActiveWalletType accountType, String? householdId) => (
  accountType: accountType,
  householdId: accountType == ActiveWalletType.personal ? null : householdId,
);

AiInputSpace _homeSpace(HouseholdScope scope) =>
    _spaceOf(scope.activeAccountType, scope.activeAccountHouseholdId);

/// Choices for one FAB input session. The Home Space is sampled once, and
/// switching destinations only changes this controller.
class AiInputSelectionController extends ChangeNotifier {
  AiInputSelectionController(
    WidgetRef ref, {
    this.pocketContext,
    AiInputTarget? initialTarget,
  }) : _space = pocketContext != null
           ? _spaceOf(pocketContext.accountType, pocketContext.householdId)
           : initialTarget != null
           ? _spaceOf(initialTarget.accountType, initialTarget.householdId)
           : _homeSpace(ref.read(householdScopeProvider)),
       _walletId = initialTarget?.isWalletExplicit == true
           ? initialTarget!.accountId
           : null,
       _pocket = initialTarget?.pocket;

  final AiInputPocketContext? pocketContext;
  AiInputSpace _space;
  String? _walletId;
  AiInputPocket? _pocket;
  int _spaceRevision = 0;

  AiInputSpace get space => _space;
  AiInputPocket? get fixedPocket => pocketContext?.pocket;

  void selectSpace(AiInputSpaceOption option) {
    final next = _spaceOf(option.accountType, option.householdId);
    if (pocketContext != null || _space == next) return;
    _space = next;
    _spaceRevision++;
    _walletId = null;
    _pocket = null;
    notifyListeners();
  }

  /// The wallet the save uses: the one picked here while it is still
  /// available, otherwise the remembered or default wallet as before.
  String? walletIdFor(
    WidgetRef ref,
    List<WalletEntity> wallets,
    AiInputCurrency currency,
  ) {
    return resolveAiInputTargetWalletId(
      ref,
      accountType: space.accountType,
      householdId: space.householdId,
      wallets: wallets,
      selectedWalletId: _walletId,
      preferenceCurrency: currency.display,
      prefillsWallet: _prefillsWallet(ref, space, currency, listen: false),
    );
  }

  Future<void> selectWallet(
    WidgetRef ref,
    WalletEntity wallet,
    String currency,
  ) async {
    if (wallet.id == _walletId) return;
    _walletId = wallet.id;
    notifyListeners();
    await ref
        .read(sharedPreferencesProvider)
        .setString(
          aiInputTargetWalletPreferenceKey(
            accountType: space.accountType,
            householdId: space.householdId,
            currency: currency,
          ),
          wallet.id,
        );
  }

  /// The explicit Pocket while [options] still offers it. A null result
  /// leaves category-based tracking in effect.
  AiInputPocket? pocketFor(AiInputPocketOptions? options) {
    final fixed = fixedPocket;
    if (fixed != null) return fixed;
    final chosen = _pocket;
    if (chosen == null || options == null) return null;
    for (final pocket in options.pockets) {
      if (pocket.id == chosen.id) return pocket;
    }
    return null;
  }

  void selectPocket(AiInputPocket? pocket) {
    if (fixedPocket != null) return;
    if (_pocket?.id == pocket?.id) return;
    _pocket = pocket;
    notifyListeners();
  }

  /// The immutable selection context for a submission, read at submit.
  AiInputTarget resolveTarget(BuildContext context, WidgetRef ref) {
    final userId = ref.read(authProvider).uid;
    final households = userId.isEmpty
        ? const <Household>[]
        : ref.read(userHouseholdsProvider(userId)).valueOrNull ??
              const <Household>[];
    final currency = _captureCurrency(ref, space, listen: false);
    final wallets = filterAiInputTargetWallets(
      ref.read(_captureWalletProvider(space, currency)).valueOrNull ??
          const <WalletEntity>[],
      currency.filter,
    );
    final options = fixedPocket == null
        ? aiInputPocketOptions(ref, space, listen: false, currency: currency)
        : null;
    return buildAiInputTargetFromSelection(
      ref,
      accountType: space.accountType,
      householdId: space.householdId,
      selectedWalletId: _walletId,
      preferenceCurrency: currency.display,
      prefillsWallet: _prefillsWallet(ref, space, currency, listen: false),
      defaultCurrency: currency.defaultCurrency,
      households: households,
      wallets: wallets,
      spaceLabel: aiInputSpaceLabel(context, ref, space, households),
      hasManuallySelectedWallet: _walletId != null,
      pocket: pocketFor(options),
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
    personalLabel: userLabel(
      user,
      profileFullName: profileFullName,
      shortenEmail: true,
    ),
  );
}

typedef AiInputCurrency = ({
  HomeFilterState filter,
  String display,
  String? defaultCurrency,
  bool isHomeSpace,
});

ProviderListenable<AsyncValue<List<WalletEntity>>> _captureWalletProvider(
  AiInputSpace space,
  AiInputCurrency currency,
) => currency.isHomeSpace
    ? newEntryWalletsProvider(space.householdId)
    : shortcutDestinationWalletsByHouseholdIdProvider(space.householdId);

AiInputCurrency _captureCurrency(
  WidgetRef ref,
  AiInputSpace space, {
  bool listen = true,
}) {
  final scope = _get(ref, householdScopeProvider, listen);
  if (space.householdId == scope.activeAccountHouseholdId) {
    final filter = _get(ref, newEntryCurrencyFilterProvider, listen);
    return (
      filter: filter,
      display:
          filter.selectedCurrency ??
          _get(ref, selectedHomeCurrencyCodeProvider, listen),
      defaultCurrency: _get(ref, chosenHomeCurrencyProvider, listen),
      isHomeSpace: true,
    );
  }

  final userId = _get(ref, authProvider, listen).uid;
  final households = userId.isEmpty
      ? const <Household>[]
      : _get(ref, userHouseholdsProvider(userId), listen).valueOrNull ??
            const <Household>[];
  final household = _householdForSpace(households, space.householdId);
  // Its choices are read again when the filter changes.
  _get(ref, homeFilterProvider, listen);
  final preferences = ref.read(homeFilterProvider.notifier);
  final destination = (userId: userId, spaceId: space.householdId);
  final picked =
      (preferences.pickedCurrencyForSpace(destination) ?? household?.currency)
          ?.trim()
          .toUpperCase();
  final chosen = picked == null || picked.isEmpty
      ? _get(ref, appPreferredCurrencyProvider, listen)
      : picked;
  final selection = preferences.selectionForSpace(
    destination,
    household?.currency,
  );
  final filter =
      selection.hasExplicitCurrency ||
          chosen == null ||
          chosen == selection.selectedCurrency?.trim().toUpperCase()
      ? selection
      : HomeFilterState(selectedCurrency: chosen);
  return (
    filter: filter,
    display: filter.selectedCurrency ?? 'USD',
    defaultCurrency: chosen,
    isHomeSpace: false,
  );
}

/// [prefillsEntryWalletProvider] for the Space picked here.
bool _prefillsWallet(
  WidgetRef ref,
  AiInputSpace space,
  AiInputCurrency currency, {
  bool listen = true,
}) {
  if (currency.defaultCurrency != null) return true;
  if (_get(ref, appUserContactProvider, listen) == null) return false;
  return shareOneCurrency(
    _get(ref, _captureWalletProvider(space, currency), listen).valueOrNull ??
        const <WalletEntity>[],
  );
}

Household? _householdForSpace(List<Household> households, String? id) {
  for (final household in households) {
    if (household.id == id) return household;
  }
  return null;
}

/// The destination Space's current financial cycle. On Home this reuses the
/// period ring's provider instance.
PocketsScopeParams aiInputPocketsScopeParams(
  WidgetRef ref,
  AiInputSpace space, {
  bool listen = true,
  // The cycle of this date instead of the current one.
  DateTime? at,
  AiInputCurrency? currency,
}) {
  final other = currency?.isHomeSpace == true ? null : currency;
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
    currency:
        other?.display ??
        _get(ref, selectedHomeCurrencyCodeProvider, listen),
    selectedCurrencies:
        (other?.filter ??
                _get<HomeFilterState>(ref, homeFilterProvider, listen))
            .normalizedSelectedCurrencies,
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
  AiInputCurrency? currency,
}) {
  final state = _get(
    ref,
    pocketsProvider(
      aiInputPocketsScopeParams(
        ref,
        space,
        listen: listen,
        at: at,
        currency: currency,
      ),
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

const Object _automaticPocketValue = Object();

/// A compact version of the existing adaptive Space menu, scoped to a draft.
class AiInputSpacePicker extends ConsumerWidget {
  const AiInputSpacePicker({
    super.key,
    required this.controller,
    this.enabled = true,
  });

  final AiInputSelectionController controller;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authProvider);
    final profile = user.uid.isEmpty
        ? null
        : ref.watch(userProfileProvider(user.uid)).valueOrNull;
    final households = user.uid.isEmpty
        ? const <Household>[]
        : ref.watch(userHouseholdsProvider(user.uid)).valueOrNull ??
              const <Household>[];
    final personalName = userLabel(
      user,
      profileFullName: profile?.fullName,
      shortenEmail: true,
    );
    final options = buildAiInputSpaceOptions(
      context,
      households: households
          .where((space) => !isOptimisticHouseholdId(space.id))
          .toList(),
      personalLabel: personalName.isEmpty
          ? context.l10n.personal
          : personalName,
    );

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final space = controller.space;
        final household = _householdForSpace(households, space.householdId);
        final label = resolveAiSelectedSpaceLabel(
          context,
          accountType: space.accountType,
          selectedHouseholdId: space.householdId,
          households: households,
          personalLabel: personalName,
        );
        final canChoose = enabled && controller.pocketContext == null;
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final pill = Semantics(
          label: '${context.l10n.space}, $label',
          excludeSemantics: true,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            child: Align(
              widthFactor: 1,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.sheetElementBackground,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: scheme.outlineVariant, width: 0.5),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MonekoAvatar.network(
                        size: 22,
                        fallbackIcon: space.householdId == null
                            ? Icons.person_rounded
                            : Icons.home_rounded,
                        imageUrl: space.householdId == null
                            ? profile?.avatarUrl ?? user.photoUrl
                            : household?.coverImageUrl,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge,
                        ),
                      ),
                      if (controller.pocketContext == null) ...[
                        const SizedBox(width: 2),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 16,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        if (!canChoose) return pill;

        final revision = controller._spaceRevision;
        return AdaptivePopupMenuButton.widget(
          child: pill,
          items: buildAiInputSpaceMenuItems(options),
          onSelected: (index, item) {
            if (!context.mounted ||
                controller._spaceRevision != revision ||
                ref.read(authProvider).uid != user.uid) {
              return;
            }
            final option = item.value;
            if (option is! AiInputSpaceOption) return;
            if (option.householdId != null &&
                _householdForSpace(
                      ref.read(userHouseholdsProvider(user.uid)).valueOrNull ??
                          const <Household>[],
                      option.householdId,
                    ) ==
                    null) {
              return;
            }
            HapticFeedback.selectionClick();
            controller.selectSpace(option);
          },
        );
      },
    );
  }
}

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
    final space = widget.controller.space;
    final currency = _captureCurrency(ref, space);
    final walletChip = _walletChip(context, space, currency);
    final pocketChip = _pocketChip(context, space, currency);
    return AnimatedSwitcher(
      key: ValueKey(widget.controller._spaceRevision),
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

  Widget _walletChip(
    BuildContext context,
    AiInputSpace space,
    AiInputCurrency currency,
  ) {
    final l10n = context.l10n;
    final walletsAsync = ref.watch(_captureWalletProvider(space, currency));
    final wallets = filterAiInputTargetWallets(
      walletsAsync.valueOrNull ?? const <WalletEntity>[],
      currency.filter,
    );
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
    final revision = widget.controller._spaceRevision;
    // Decides whether one of them is preselected.
    _prefillsWallet(ref, space, currency);
    final walletId = widget.controller.walletIdFor(ref, wallets, currency);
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
        if (selected is! WalletEntity || !_isCurrentChoice(revision)) return;
        final currentCurrency = _captureCurrency(ref, space, listen: false);
        final currentWallets = filterAiInputTargetWallets(
          ref
                  .read(_captureWalletProvider(space, currentCurrency))
                  .valueOrNull ??
              const <WalletEntity>[],
          currentCurrency.filter,
        );
        if (!currentWallets.any((wallet) => wallet.id == selected.id)) return;
        HapticFeedback.selectionClick();
        await widget.controller.selectWallet(
          ref,
          selected,
          currentCurrency.display,
        );
      },
    );
  }

  bool _isCurrentChoice(int revision) =>
      mounted && widget.controller._spaceRevision == revision;

  Widget? _pocketChip(
    BuildContext context,
    AiInputSpace space,
    AiInputCurrency currency,
  ) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final fixed = widget.controller.fixedPocket;
    if (fixed != null) {
      return Semantics(
        label: l10n.aiPocketChipSemantics(fixed.name),
        excludeSemantics: true,
        child: widget.chipBuilder(
          context,
          AiInputTargetChipData(
            icon: getPocketIconData(fixed.icon),
            iconColor: getPocketIconColor(fixed.color, scheme),
            value: fixed.name,
            showsChevron: false,
          ),
        ),
      );
    }
    final options = aiInputPocketOptions(ref, space, currency: currency);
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
    final selected = widget.controller.pocketFor(options);
    final revision = widget.controller._spaceRevision;
    final label = selected?.name ?? l10n.aiPocketAutoTrack;
    return AdaptivePopupMenuButton.widget(
      child: Semantics(
        label: l10n.aiPocketChipSemantics(label),
        excludeSemantics: true,
        child: widget.chipBuilder(
          context,
          AiInputTargetChipData(
            icon: getPocketIconData(selected?.icon),
            iconColor: selected == null
                ? null
                : getPocketIconColor(selected.color, scheme),
            value: label,
          ),
        ),
      ),
      items: [
        AdaptivePopupMenuItem(
          label: l10n.aiPocketAutoTrack,
          icon: getPocketIconData(null),
          value: _automaticPocketValue,
        ),
        for (final pocket in options.pockets)
          AdaptivePopupMenuItem(
            label: pocket.name,
            icon: getPocketIconData(pocket.icon),
            value: pocket,
          ),
      ].reversed.toList(growable: false),
      onSelected: (index, item) {
        if (!_isCurrentChoice(revision)) return;
        final value = item.value;
        if (value is AiInputPocket) {
          final current = aiInputPocketOptions(
            ref,
            space,
            listen: false,
            currency: _captureCurrency(ref, space, listen: false),
          );
          if (current?.pockets.any((pocket) => pocket.id == value.id) != true) {
            return;
          }
        }
        HapticFeedback.selectionClick();
        widget.controller.selectPocket(value is AiInputPocket ? value : null);
      },
    );
  }
}
