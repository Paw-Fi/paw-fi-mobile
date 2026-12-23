import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/profile/presentation/capture_destination.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';

WalletEntity _wallet(String id, {bool isDefault = false}) =>
    WalletEntity.fromJson({
      'id': id,
      'user_id': 'user',
      'name': id,
      'currency': 'EUR',
      'is_default': isDefault,
    });

void main() {
  final wallets = [_wallet('holiday'), _wallet('primary', isDefault: true)];

  test(
    'the chosen wallet is used, and the primary one while none is chosen',
    () {
      expect(resolveCaptureWallet(wallets, 'holiday')?.id, 'holiday');
      expect(resolveCaptureWallet(wallets, null)?.id, 'primary');
      expect(resolveCaptureWallet([_wallet('holiday')], null), isNull);
    },
  );

  test('no wallet stands in for a chosen one that is gone', () {
    expect(resolveCaptureWallet(wallets, 'archived'), isNull);
  });

  test('a Space is left only when the loaded list no longer has it', () {
    final space = Household(
      id: 'space',
      name: 'Family',
      currency: 'EUR',
      ownerId: 'user',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    expect(hasLeftCaptureSpace([space], 'space'), isFalse);
    expect(hasLeftCaptureSpace([], 'space'), isTrue);
    expect(hasLeftCaptureSpace(null, 'space'), isFalse, reason: 'not loaded');
    expect(hasLeftCaptureSpace([], null), isFalse, reason: 'Personal');
  });
}
