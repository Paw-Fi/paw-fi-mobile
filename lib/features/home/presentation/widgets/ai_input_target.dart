import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/home_filter_provider.dart';
import 'package:moneko/features/home/presentation/utils/ai_input_wallet_filter.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';

const String aiInputTargetSpaceTypePreferenceKey = 'ai_input_target.space_type';
const String aiInputTargetSpaceHouseholdPreferenceKey =
    'ai_input_target.space_household_id';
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

  /// The user picked [accountId] in this logging session; a prefilled
  /// remembered or default wallet stays an omission default.
  final bool isWalletExplicit;

  /// The Space is authoritative (Home header or the Pocket's Space). False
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
        isSpaceLocked: target['spaceLocked'] == true,
        isWalletExplicit: target['walletExplicit'] == true,
        pocket: AiInputPocket.fromJson(target['pocket']),
      );
}

class AiInputTargetSelection {
  const AiInputTargetSelection({
    required this.accountType,
    required this.householdId,
    required this.walletId,
    required this.hasManuallySelectedWallet,
  });

  final ActiveWalletType accountType;
  final String? householdId;
  final String? walletId;
  final bool hasManuallySelectedWallet;
}

AiInputTargetSelection resolveInitialAiInputTargetSelection(
  WidgetRef ref, {
  AiInputTarget? initialTarget,
}) {
  if (initialTarget != null) {
    return AiInputTargetSelection(
      accountType: initialTarget.accountType,
      householdId: initialTarget.accountType == ActiveWalletType.personal
          ? null
          : initialTarget.householdId,
      walletId: initialTarget.accountId,
      hasManuallySelectedWallet: initialTarget.accountId != null,
    );
  }

  // The Home header's Space is authoritative for every FAB submission.
  final scope = ref.read(householdScopeProvider);
  final accountType = scope.activeAccountType;
  return AiInputTargetSelection(
    accountType: accountType,
    householdId: accountType == ActiveWalletType.personal
        ? null
        : scope.activeAccountHouseholdId,
    walletId: null,
    hasManuallySelectedWallet: false,
  );
}

String? resolveAiInputTargetSavedWalletId(
  WidgetRef ref, {
  required ActiveWalletType accountType,
  required String? householdId,
}) {
  return ref.read(sharedPreferencesProvider).getString(
        aiInputTargetWalletPreferenceKey(
          accountType: accountType,
          householdId:
              accountType == ActiveWalletType.personal ? null : householdId,
          currency: ref.read(selectedHomeCurrencyCodeProvider),
        ),
      );
}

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
}) {
  if (selectedWalletId != null &&
      wallets.any((wallet) => wallet.id == selectedWalletId)) {
    return selectedWalletId;
  }

  final savedWalletId = resolveAiInputTargetSavedWalletId(
    ref,
    accountType: accountType,
    householdId: householdId,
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
  bool hasManuallySelectedWallet = false,
  AiInputPocket? pocket,
}) {
  final targetHouseholdId =
      accountType == ActiveWalletType.personal ? null : householdId;
  final walletId = resolveAiInputTargetWalletId(
    ref,
    accountType: accountType,
    householdId: targetHouseholdId,
    wallets: wallets,
    selectedWalletId: selectedWalletId,
  );
  final selectedWallet = resolveAiInputTargetWallet(wallets, walletId);
  final isPortfolio = accountType == ActiveWalletType.portfolio ||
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
  final initial = resolveInitialAiInputTargetSelection(ref);
  final selection = pocketContext == null
      ? initial
      : AiInputTargetSelection(
          accountType: pocketContext.accountType,
          householdId: pocketContext.accountType == ActiveWalletType.personal
              ? null
              : pocketContext.householdId,
          walletId: null,
          hasManuallySelectedWallet: false,
        );
  final targetHouseholdId = selection.accountType == ActiveWalletType.personal
      ? null
      : selection.householdId;
  final wallets = filterAiInputTargetWallets(
    ref.read(walletsByHouseholdIdProvider(targetHouseholdId)).valueOrNull ??
        const <WalletEntity>[],
    ref.read(homeFilterProvider),
  );
  final userId = ref.read(authProvider).uid.trim();
  final households = userId.isEmpty
      ? const <Household>[]
      : ref.read(userHouseholdsProvider(userId)).valueOrNull ??
          const <Household>[];

  return buildAiInputTargetFromSelection(
    ref,
    accountType: selection.accountType,
    householdId: selection.householdId,
    selectedWalletId: selection.walletId,
    households: households,
    wallets: wallets,
    pocket: pocketContext?.pocket,
  );
}
