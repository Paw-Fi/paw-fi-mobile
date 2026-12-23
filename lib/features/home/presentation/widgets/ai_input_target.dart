import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/utils/ai_input_wallet_filter.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';

const String aiInputTargetWalletPreferencePrefix = 'ai_input_target.wallet';

String aiInputTargetAccountTypeToStorage(ActiveWalletType type) => type.name;

ActiveWalletType? aiInputTargetAccountTypeFromStorage(String? value) {
  for (final type in ActiveWalletType.values) {
    if (type.name == value) return type;
  }
  return null;
}

String aiInputTargetWalletPreferenceKey({
  required ActiveWalletType accountType,
  required String? householdId,
  required String currency,
}) {
  final scope = accountType == ActiveWalletType.personal
      ? 'personal'
      : '${accountType.name}:${householdId ?? ''}';
  return '$aiInputTargetWalletPreferencePrefix.$scope.${currency.trim().toUpperCase()}';
}

/// A Pocket the logged expenses are explicitly added to (stable Pocket id,
/// `rollover_group_id`). Never matched by name.
class AiInputPocket {
  const AiInputPocket({
    required this.id,
    required this.name,
    this.icon,
    this.color,
    this.isFixed = false,
  });

  final String id;
  final String name;
  final String? icon;
  final String? color;

  /// Opened from the Pocket itself: shown, but not changeable.
  final bool isFixed;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (icon != null) 'icon': icon,
    if (color != null) 'color': color,
    'isFixed': isFixed,
  };

  static AiInputPocket? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final name = value['name'];
    if (id is! String || id.trim().isEmpty || name is! String) return null;
    return AiInputPocket(
      id: id.trim(),
      name: name,
      icon: value['icon'] as String?,
      color: value['color'] as String?,
      isFixed: value['isFixed'] == true,
    );
  }
}

/// Logging started from one Pocket: its Space and the Pocket are fixed.
class AiInputPocketContext {
  const AiInputPocketContext({
    required this.pocket,
    required this.accountType,
    required this.householdId,
  });

  final AiInputPocket pocket;
  final ActiveWalletType accountType;
  final String? householdId;
}

class AiInputTarget {
  const AiInputTarget({
    required this.accountType,
    required this.householdId,
    required this.isPortfolio,
    required this.accountId,
    required this.accountCurrency,
    this.spaceLabel,
    this.defaultCurrency,
    this.isWalletExplicit = false,
    this.isSpaceLocked = false,
    this.pocket,
  });

  final ActiveWalletType accountType;
  final String? householdId;
  final bool isPortfolio;
  final String? accountId;
  final String? accountCurrency;
  final String? spaceLabel;

  /// The currency its user chose for the Space, or the Space's own; null while
  /// none is known, never the app's fallback.
  final String? defaultCurrency;

  /// The user picked [accountId] in this logging session; a prefilled
  /// remembered or default wallet stays an omission default.
  final bool isWalletExplicit;

  /// The selected Space is authoritative. False
  /// only for captures saved before this existed, which keep omission
  /// defaults.
  final bool isSpaceLocked;

  /// Explicit Pocket for every eligible expense; null keeps automatic
  /// category membership only.
  final AiInputPocket? pocket;

  /// `destinationPolicy` for analyze-expense, or null to keep the previous
  /// omission-default behaviour.
  Map<String, dynamic>? get destinationPolicy => isSpaceLocked
      ? {
          'version': 1,
          'spaceLocked': true,
          'walletLocked': isWalletExplicit && accountId != null,
          'pocketLocked': pocket != null,
        }
      : null;

  /// Immutable selection context persisted with a capture.
  Map<String, dynamic> toCaptureJson() => {
    'accountType': aiInputTargetAccountTypeToStorage(accountType),
    'householdId': householdId,
    'isPortfolio': isPortfolio,
    'accountId': accountId,
    'accountCurrency': accountCurrency,
    'spaceLabel': spaceLabel,
    if (defaultCurrency != null) 'defaultCurrency': defaultCurrency,
    if (isSpaceLocked) 'spaceLocked': true,
    if (isWalletExplicit) 'walletExplicit': true,
    if (pocket != null) 'pocket': pocket!.toJson(),
  };

  factory AiInputTarget.fromCaptureJson(Map<String, dynamic> target) =>
      AiInputTarget(
        accountType:
            aiInputTargetAccountTypeFromStorage(
              target['accountType'] as String?,
            ) ??
            ActiveWalletType.personal,
        householdId: target['householdId'] as String?,
        isPortfolio: target['isPortfolio'] == true,
        accountId: target['accountId'] as String?,
        accountCurrency: target['accountCurrency'] as String?,
        spaceLabel: target['spaceLabel'] as String?,
        defaultCurrency: target['defaultCurrency'] as String?,
        isSpaceLocked: target['spaceLocked'] == true,
        isWalletExplicit: target['walletExplicit'] == true,
        pocket: AiInputPocket.fromJson(target['pocket']),
      );
}

String? resolveAiInputTargetSavedWalletId(
  WidgetRef ref, {
  required ActiveWalletType accountType,
  required String? householdId,
  String? preferenceCurrency,
}) {
  return ref
      .read(sharedPreferencesProvider)
      .getString(
        aiInputTargetWalletPreferenceKey(
          accountType: accountType,
          householdId: accountType == ActiveWalletType.personal
              ? null
              : householdId,
          currency:
              preferenceCurrency ??
              ref.read(newEntryCurrencyFilterProvider).selectedCurrency ??
              ref.read(selectedHomeCurrencyCodeProvider),
        ),
      );
}

/// The wallets a new entry can use in the Space Home shows. Home's own list has
/// only the currencies shown there, which are not the entry's while no currency
/// is known or a synced bank account decides what is shown.
final newEntryWalletsProvider =
    Provider.family<AsyncValue<List<WalletEntity>>, String?>((
      ref,
      householdId,
    ) {
      final isShownCurrency =
          ref.watch(chosenHomeCurrencyProvider) != null &&
          identical(
            ref.watch(newEntryCurrencyFilterProvider),
            ref.watch(homeFilterProvider),
          );
      return ref.watch(
        isShownCurrency
            ? walletsByHouseholdIdProvider(householdId)
            : shortcutDestinationWalletsByHouseholdIdProvider(householdId),
      );
    });

/// Whether a new entry in the Space gets its remembered or default wallet. The
/// server takes the wallet's currency as chosen, so while none is known only a
/// Space whose wallets all share one gets it, as the server decides without a
/// wallet. A profile that is not loaded may still name another currency.
final prefillsEntryWalletProvider = Provider.family<bool, String?>((
  ref,
  householdId,
) {
  if (ref.watch(chosenHomeCurrencyProvider) != null) return true;
  if (ref.watch(appUserContactProvider) == null) return false;
  return shareOneCurrency(
    ref.watch(newEntryWalletsProvider(householdId)).valueOrNull ??
        const <WalletEntity>[],
  );
});

bool shareOneCurrency(Iterable<WalletEntity> wallets) =>
    {
      for (final wallet in wallets) wallet.currency.trim().toUpperCase(),
    }.length ==
    1;

String? resolveAiInputTargetDefaultWalletId(Iterable<WalletEntity> wallets) {
  for (final wallet in wallets) {
    if (wallet.isDefault) return wallet.id;
  }
  return null;
}

String? resolveAiInputTargetWalletId(
  WidgetRef ref, {
  required ActiveWalletType accountType,
  required String? householdId,
  required Iterable<WalletEntity> wallets,
  required String? selectedWalletId,
  String? preferenceCurrency,
  bool? prefillsWallet,
}) {
  if (selectedWalletId != null &&
      wallets.any((wallet) => wallet.id == selectedWalletId)) {
    return selectedWalletId;
  }
  final bool prefills =
      prefillsWallet ??
      ref.read(
        prefillsEntryWalletProvider(
          accountType == ActiveWalletType.personal ? null : householdId,
        ),
      );
  if (!prefills) {
    return null;
  }

  final savedWalletId = resolveAiInputTargetSavedWalletId(
    ref,
    accountType: accountType,
    householdId: householdId,
    preferenceCurrency: preferenceCurrency,
  );
  if (savedWalletId != null &&
      wallets.any((wallet) => wallet.id == savedWalletId)) {
    return savedWalletId;
  }

  return resolveAiInputTargetDefaultWalletId(wallets);
}

WalletEntity? resolveAiInputTargetWallet(
  Iterable<WalletEntity> wallets,
  String? walletId,
) {
  for (final wallet in wallets) {
    if (wallet.id == walletId) return wallet;
  }
  return null;
}

AiInputTarget buildAiInputTargetFromSelection(
  WidgetRef ref, {
  required ActiveWalletType accountType,
  required String? householdId,
  required String? selectedWalletId,
  required List<Household> households,
  required List<WalletEntity> wallets,
  String? spaceLabel,
  String? defaultCurrency,
  String? preferenceCurrency,
  bool? prefillsWallet,
  bool hasManuallySelectedWallet = false,
  AiInputPocket? pocket,
}) {
  final targetHouseholdId = accountType == ActiveWalletType.personal
      ? null
      : householdId;
  final walletId = resolveAiInputTargetWalletId(
    ref,
    accountType: accountType,
    householdId: targetHouseholdId,
    wallets: wallets,
    selectedWalletId: selectedWalletId,
    preferenceCurrency: preferenceCurrency,
    prefillsWallet: prefillsWallet,
  );
  final selectedWallet = resolveAiInputTargetWallet(wallets, walletId);
  final isPortfolio =
      accountType == ActiveWalletType.portfolio ||
      households.any(
        (household) =>
            household.id == targetHouseholdId && household.isPortfolio,
      );

  return AiInputTarget(
    accountType: accountType,
    householdId: targetHouseholdId,
    isPortfolio: isPortfolio,
    accountId: walletId,
    accountCurrency: selectedWallet?.currency.trim().toUpperCase(),
    spaceLabel: spaceLabel,
    defaultCurrency: defaultCurrency,
    isSpaceLocked: true,
    isWalletExplicit:
        hasManuallySelectedWallet &&
        walletId != null &&
        walletId == selectedWalletId,
    pocket: pocket,
  );
}

/// Target for FAB paths without a selection surface (gallery, files, hold to
/// record, shared files): the Home Space, or the Pocket's Space and the
/// Pocket when started from a Pocket, with the default wallet.
AiInputTarget resolveDefaultAiInputTarget(
  WidgetRef ref, {
  AiInputPocketContext? pocketContext,
}) {
  // The Home header's Space is authoritative unless logging from a Pocket.
  final scope = ref.read(householdScopeProvider);
  final accountType = pocketContext?.accountType ?? scope.activeAccountType;
  final targetHouseholdId = accountType == ActiveWalletType.personal
      ? null
      : pocketContext == null
      ? scope.activeAccountHouseholdId
      : pocketContext.householdId;
  final wallets = filterAiInputTargetWallets(
    ref.read(newEntryWalletsProvider(targetHouseholdId)).valueOrNull ??
        const <WalletEntity>[],
    ref.read(newEntryCurrencyFilterProvider),
  );
  final userId = ref.read(authProvider).uid.trim();
  final households = userId.isEmpty
      ? const <Household>[]
      : ref.read(userHouseholdsProvider(userId)).valueOrNull ??
            const <Household>[];

  return buildAiInputTargetFromSelection(
    ref,
    accountType: accountType,
    householdId: targetHouseholdId,
    selectedWalletId: null,
    households: households,
    wallets: wallets,
    pocket: pocketContext?.pocket,
  );
}
