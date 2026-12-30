import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/plaid/models/connected_bank.dart';

/// The reply of plaid-exchange-public-token and plaid-item-control.
void main() {
  Map<String, dynamic> account(
    String id, {
    String type = 'depository',
    num? balanceCents = 125050,
    Map<String, dynamic>? wallet = const {},
  }) => {
    'id': id,
    'name': 'Account $id',
    'type': type,
    'currency': 'CAD',
    'provider_balance_current_cents': balanceCents,
    'linkedWallet': wallet == null
        ? null
        : {
            'id': 'wallet_$id',
            'name': 'Wallet $id',
            'icon': 'bank',
            'color': '#336699',
            'currency': 'CAD',
            'opening_balance_cents': 0,
            'household_id': 'space_1',
            'linked_bank_account_id': id,
            'is_default': false,
            'is_archived': false,
            'logo_url': 'https://logo.example/bank.png',
            ...wallet,
          },
  };

  ConnectedBank read(List<Map<String, dynamic>>? accounts) =>
      ConnectedBank.fromJson(
        {
          'connectionId': 'bank_1',
          'targetHouseholdId': 'space_1',
          'accounts': ?accounts,
        },
        userId: 'owner',
        name: 'Royal Bank',
      );

  test('has a wallet with the balance of the bank for each account', () {
    final bank = read([
      account('chequing'),
      account('card', type: 'credit', balanceCents: 30000),
      account('overpaid', type: 'credit', balanceCents: -500),
      account('car', type: 'loan', balanceCents: 900000),
    ]);
    expect((bank.connectionId, bank.householdId), ('bank_1', 'space_1'));
    expect(bank.name, 'Royal Bank');
    expect(bank.accountIds, {'chequing', 'card', 'overpaid', 'car'});
    expect(
      {
        for (final wallet in bank.wallets)
          wallet.name: wallet.currentBalanceCents,
      },
      {
        'Wallet chequing': 125050,
        // What is owed is less money, what was overpaid is more.
        'Wallet card': -30000,
        'Wallet overpaid': 500,
        'Wallet car': -900000,
      },
    );
    final wallet = bank.wallets.first;
    expect(wallet.userId, 'owner');
    expect(wallet.householdId, 'space_1');
    expect(wallet.linkedBankAccountId, 'chequing');
    expect(wallet.hasProviderBalance, isTrue);
    expect(wallet.logoUrl, 'https://logo.example/bank.png');
  });

  test('does not make up a balance the bank did not send', () {
    final wallet = read([account('chequing', balanceCents: null)]).wallets;
    expect(wallet.single.hasProviderBalance, isFalse);
  });

  test('keeps the accounts whose wallet the first sync will make', () {
    final bank = read([account('chequing', wallet: null), account('card')]);
    expect(bank.wallets.map((wallet) => wallet.id), ['wallet_card']);
    expect(bank.accountIds, {'chequing', 'card'});
  });

  test('is no error without accounts', () {
    expect(read(const []).wallets, isEmpty);
    expect(read(null).accountIds, isEmpty);
  });
}
