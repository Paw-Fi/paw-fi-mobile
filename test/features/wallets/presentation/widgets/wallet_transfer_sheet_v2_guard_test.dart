import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/domain/entities/wallet_transfer.dart';
import 'package:moneko/features/wallets/presentation/widgets/wallet_transfer_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';

WalletEntity _wallet(String id, String currency) => WalletEntity(
  id: id,
  userId: 'user',
  householdId: null,
  name: id,
  icon: 'wallet',
  color: '#112233',
  currency: currency,
  openingBalanceCents: 10000,
  goalAmountCents: null,
  isDefault: false,
  isSystem: false,
  isArchived: false,
  currentBalanceCents: 10000,
);

final _wallets = [
  _wallet('euros', 'EUR'),
  _wallet('dollars', 'USD'),
  _wallet('savings', 'EUR'),
];

/// Opens the editor for [stored] and saves it without changes.
Future<List<WalletTransferResult>> _saveUnchanged(
  WidgetTester tester,
  Map<String, dynamic> stored,
) async {
  final submitted = <WalletTransferResult>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appPreferredTimezoneProvider.overrideWithValue('Asia/Tokyo')],
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showWalletTransferSheet(
                context,
                wallets: _wallets,
                initialTransfer: WalletTransfer.fromJson({
                  'id': 'transfer',
                  'from_account_id': 'euros',
                  'currency': 'EUR',
                  'date': '2026-09-15',
                  ...stored,
                }),
                onSubmit: (result) async => submitted.add(result),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  await tester.tap(find.byIcon(Icons.check));
  await tester.pumpAndSettle();
  return submitted;
}

void main() {
  testWidgets(
    'a cross-currency transfer opens with its received amount, rate and fee and keeps them',
    (tester) async {
      final submitted = await _saveUnchanged(tester, {
        'to_account_id': 'dollars',
        'amount_cents': 10000,
        'to_amount_cents': 10825,
        'to_currency': 'USD',
        'exchange_rate': '1.0825',
        'fee_amount_cents': 250,
        'fee_expense_id': 'fee-1',
        'transfer_contract_version': 2,
      });
      final result = submitted.single;
      expect(
        [
          result.amountCents,
          result.currency,
          result.toAmountCents,
          result.toCurrency,
          result.exchangeRate,
          result.feeAmountCents,
        ],
        [10000, 'EUR', 10825, 'USD', '1.0825', 250],
      );
    },
  );

  testWidgets('a same-currency transfer with a fee keeps rate 1 and its fee', (
    tester,
  ) async {
    final submitted = await _saveUnchanged(tester, {
      'to_account_id': 'savings',
      'amount_cents': 1000,
      'to_amount_cents': 1000,
      'to_currency': 'EUR',
      'exchange_rate': '1',
      'fee_amount_cents': 150,
      'transfer_contract_version': 2,
    });
    final result = submitted.single;
    expect(
      [
        result.amountCents,
        result.toAmountCents,
        result.exchangeRate,
        result.feeAmountCents,
      ],
      [1000, 1000, '1', 150],
    );
  });

  testWidgets('a version 1 transfer is still saved as before', (tester) async {
    final submitted = await _saveUnchanged(tester, {
      'to_account_id': 'savings',
      'amount_cents': 1000,
    });
    final result = submitted.single;
    expect(
      [
        result.amountCents,
        result.currency,
        result.toAmountCents,
        result.feeAmountCents,
      ],
      [1000, 'EUR', 1000, 0],
    );
  });
}
