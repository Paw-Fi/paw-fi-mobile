import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/wallets/domain/entities/wallet_transfer.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';

// Transfer contract version 2 as Mobile reads it: each wallet's row stays in
// that wallet's own currency, principals are never spending or income, and a
// transfer with a rate or fee is recognised as one this app must not edit
// with a single amount.
void main() {
  Map<String, dynamic> crossCurrency({int fee = 250}) => {
    'id': 'transfer-1',
    'from_account_id': 'euros',
    'to_account_id': 'dollars',
    'amount_cents': 10000,
    'currency': 'EUR',
    'to_amount_cents': 10825,
    'to_currency': 'usd',
    'exchange_rate': 1.0825,
    'fee_amount_cents': fee,
    'fee_expense_id': fee > 0 ? 'fee-1' : null,
    'transfer_contract_version': 2,
    'date': '2026-12-15',
    'time': '08:30:00',
    'created_by_user_id': 'user-1',
  };

  test('a version 2 row keeps both principals, the rate and the fee', () {
    final transfer = WalletTransfer.fromJson(crossCurrency());
    expect(transfer.amountCents, 10000);
    expect(transfer.currency, 'EUR');
    expect(transfer.receivedAmountCents, 10825);
    expect(transfer.receivedCurrency, 'USD');
    expect(transfer.exchangeRate, '1.0825');
    expect(transfer.feeAmountCents, 250);
    expect(transfer.feeExpenseId, 'fee-1');
    expect(transfer.transferContractVersion, 2);
    expect(transfer.requiresTransferContractV2, isTrue);
  });

  test('a version 1 row receives what it sent and stays editable here', () {
    final transfer = WalletTransfer.fromJson({
      'id': 'transfer-1',
      'from_account_id': 'a',
      'to_account_id': 'b',
      'amount_cents': 1234,
      'currency': 'EUR',
      'date': '2026-12-15',
    });
    expect(transfer.receivedAmountCents, 1234);
    expect(transfer.receivedCurrency, 'EUR');
    expect(transfer.feeAmountCents, 0);
    expect(transfer.transferContractVersion, 1);
    expect(transfer.requiresTransferContractV2, isFalse);
  });

  test(
    'a same-currency version 2 transfer with a fee still needs version 2',
    () {
      final transfer = WalletTransfer.fromJson({
        ...crossCurrency(),
        'to_account_id': 'savings',
        'to_amount_cents': 10000,
        'to_currency': 'EUR',
        'exchange_rate': '1',
      });
      expect(transfer.requiresTransferContractV2, isTrue);
      expect(
        WalletTransfer.fromJson({
          ...crossCurrency(fee: 0),
          'to_amount_cents': 10000,
          'to_currency': 'EUR',
          'exchange_rate': '1',
        }).requiresTransferContractV2,
        isFalse,
      );
    },
  );

  test(
    'each leg is native to its wallet and never spending or income; the fee is spending',
    () {
      final rows = buildWalletTransferFeedEntries(
        transferJson: crossCurrency(),
        fallbackUserId: 'user-1',
      );
      final outgoing = rows.singleWhere((row) => row.id.endsWith(':out'));
      final incoming = rows.singleWhere((row) => row.id.endsWith(':in'));
      expect(
        [
          outgoing.walletId,
          outgoing.amountCents,
          outgoing.currency,
          outgoing.type,
        ],
        ['euros', 10000, 'EUR', 'expense'],
      );
      expect(
        [
          incoming.walletId,
          incoming.amountCents,
          incoming.currency,
          incoming.type,
        ],
        ['dollars', 10825, 'USD', 'income'],
      );
      for (final row in [outgoing, incoming]) {
        expect(row.analyticsSpendingMultiplier, 0);
        expect(row.analyticsCountsTowardIncome, isFalse);
      }
      final fee = rows.singleWhere((row) => row.transferFeeTransferId != null);
      expect(
        [fee.id, fee.walletId, fee.amountCents, fee.currency, fee.type],
        ['fee-1', 'euros', 250, 'EUR', 'expense'],
      );
      expect([fee.category, fee.analyticsSpendingMultiplier], ['bank fees', 1]);
      expect(
        buildWalletTransferFeedEntries(
          transferJson: crossCurrency(fee: 0),
          fallbackUserId: 'user-1',
        ),
        hasLength(2),
      );
    },
  );
}
