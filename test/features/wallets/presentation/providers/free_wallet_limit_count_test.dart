import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';

WalletEntity _wallet(
  String id, {
  String currency = 'EUR',
  String? householdId,
  bool isArchived = false,
}) => WalletEntity(
  id: id,
  userId: 'owner',
  householdId: householdId,
  name: id,
  icon: 'wallet',
  color: '#6B7280',
  currency: currency,
  openingBalanceCents: 0,
  goalAmountCents: null,
  isDefault: false,
  isSystem: false,
  isArchived: isArchived,
  currentBalanceCents: 0,
);

/// The free-plan pre-check counts what the server counts
/// (`free-wallet-limit.ts`): every active wallet of the scope, whatever the
/// currency filter shows.
void main() {
  test('counts every currency in the scope and a queued create', () {
    final count = countWalletsForFreeLimit(
      scopeWallets: [
        _wallet('eur'),
        _wallet('usd', currency: 'USD'),
      ],
      optimisticOverrides: {
        '${localWalletIdPrefix}1': _wallet(
          '${localWalletIdPrefix}1',
          currency: 'JPY',
        ),
      },
      householdId: null,
    );

    expect(count, 3);
  });

  test('ignores another scope and applies a pending archive', () {
    final count = countWalletsForFreeLimit(
      scopeWallets: [
        _wallet('eur'),
        _wallet('usd', currency: 'USD'),
      ],
      optimisticOverrides: {
        'usd': _wallet('usd', currency: 'USD', isArchived: true),
        '${localWalletIdPrefix}space': _wallet(
          '${localWalletIdPrefix}space',
          householdId: 'space-1',
        ),
      },
      householdId: null,
    );

    expect(count, 1);
  });
}
