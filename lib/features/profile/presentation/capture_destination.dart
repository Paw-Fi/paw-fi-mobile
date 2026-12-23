import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';

/// The wallet captured payments are saved to: the chosen one, or the primary
/// one while none was chosen. Nothing stands in for a chosen wallet that was
/// archived or deleted: those payments are saved with no wallet.
WalletEntity? resolveCaptureWallet(
  List<WalletEntity> wallets,
  String? chosenId,
) {
  for (final wallet in wallets) {
    if (chosenId == null ? wallet.isDefault : wallet.id == chosenId) {
      return wallet;
    }
  }
  return null;
}

/// Whether the user is no longer in the chosen Space. Payments captured for it
/// are saved to Personal with no wallet.
bool hasLeftCaptureSpace(List<Household>? households, String? householdId) =>
    householdId != null &&
    households != null &&
    !households.any((household) => household.id == householdId);
