import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';

void main() {
  test('WalletEntity serializes wallet preferences', () {
    final wallet = WalletEntity(
      id: 'wallet-1',
      userId: 'user-1',
      householdId: null,
      name: 'Main Wallet',
      icon: 'wallet',
      color: '#6B7280',
      logoUrl: 'https://example.com/wallet.jpg',
      openingBalanceCents: 1000,
      goalAmountCents: null,
      isDefault: false,
      isSystem: false,
      isArchived: false,
      currentBalanceCents: 1000,
      hasProviderBalance: true,
      bankHistoryStart: DateTime(2026, 9, 4),
      excludeFromAnalytics: true,
    );

    final json = wallet.toJson();
    final parsed = WalletEntity.fromJson(json);

    expect(json['logo_url'], 'https://example.com/wallet.jpg');
    expect(parsed.logoUrl, 'https://example.com/wallet.jpg');
    expect(json['exclude_from_analytics'], isTrue);
    expect(parsed.excludeFromAnalytics, isTrue);
    expect(json['has_provider_balance'], isTrue);
    expect(parsed.hasProviderBalance, isTrue);
    expect(json['bank_history_start'], '2026-09-04');
    expect(parsed.bankHistoryStart, DateTime(2026, 9, 4));
  });

  test('WalletEntity defaults analytics exclusion to false', () {
    final wallet = WalletEntity.fromJson({
      'id': 'wallet-1',
      'user_id': 'user-1',
      'name': 'Main Wallet',
    });

    expect(wallet.excludeFromAnalytics, isFalse);
    expect(wallet.hasProviderBalance, isFalse);
    expect(wallet.bankHistoryStart, isNull);
  });

  test('WalletEntity copyWith can replace logoUrl', () {
    const wallet = WalletEntity(
      id: 'wallet-1',
      userId: 'user-1',
      householdId: null,
      name: 'Main Wallet',
      icon: 'wallet',
      color: '#6B7280',
      openingBalanceCents: 1000,
      goalAmountCents: null,
      isDefault: false,
      isSystem: false,
      isArchived: false,
      currentBalanceCents: 1000,
    );

    final updated = wallet.copyWith(logoUrl: 'https://example.com/logo.jpg');
    final excluded = updated.copyWith(excludeFromAnalytics: true);

    expect(updated.logoUrl, 'https://example.com/logo.jpg');
    expect(excluded.excludeFromAnalytics, isTrue);
  });

  test('WalletEntity copyWith preserves provider authority and bank linkage',
      () {
    const wallet = WalletEntity(
      id: 'wallet-1',
      userId: 'user-1',
      householdId: null,
      name: 'PayPal',
      icon: 'wallet',
      color: '#6B7280',
      openingBalanceCents: 0,
      goalAmountCents: null,
      isDefault: false,
      isSystem: false,
      isArchived: false,
      currentBalanceCents: 0,
      hasProviderBalance: true,
      linkedBankAccountId: 'bank-account-1',
    );

    final renamed = wallet.copyWith(name: 'PayPal balance');

    expect(renamed.hasProviderBalance, isTrue);
    expect(renamed.linkedBankAccountId, 'bank-account-1');
  });
}
