import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/wallet_delete_l10n.dart';
import 'package:moneko/l10n/app_localizations_en.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The delete-wallet / archive-wallet Edge Function refusal body.
FunctionException _refusal(String code, String error, int status) =>
    FunctionException(
      status: status,
      details: {
        'success': false,
        'error': error,
        'message': error,
        'code': code,
        'errorCode': code,
        'status': status,
      },
      reasonPhrase: 'Bad Request',
    );

void main() {
  final l10n = AppLocalizationsEn();
  // Owner decision 2026-12-22: in a Shared Space only the wallet's creator,
  // the Space owner or a Space admin may delete or archive it.
  final spaceRoleRequired = _refusal(
    'SPACE_ROLE_REQUIRED',
    'Only the person who added this wallet, the Space owner or a Space admin '
        'can delete it',
    403,
  );

  group('walletDeleteRefusalMessage', () {
    test('a protected wallet says it cannot be deleted', () {
      final error = _refusal(
        'SYSTEM_WALLET_PROTECTED',
        'This wallet is protected and cannot be deleted',
        400,
      );

      expect(
        walletDeleteRefusalMessage(l10n, error),
        l10n.walletDeleteProtected,
      );
    });

    test('another member\'s Space wallet says who may delete it', () {
      final message = walletDeleteRefusalMessage(l10n, spaceRoleRequired);

      expect(message, l10n.walletSpaceManageRestricted);
      expect(message, contains('Space owner'));
    });

    test('unsynced changes on this device ask to wait for sync', () {
      const error = WalletDeletePendingChangesException();

      expect(
        walletDeleteRefusalMessage(l10n, error),
        l10n.walletDeletePendingChanges,
      );
      // Before: the shared mapping fell through to a generic failure.
      expect(
        ErrorHandler.getUserFriendlyMessage(
          error,
          context: BackendErrorContext.deleteWallet,
        ),
        'Something went wrong. Please try again.',
      );
    });

    test('other failures keep the shared error mapping', () {
      final settled = _refusal('SETTLED_EXPENSE_LOCKED', 'locked', 422);
      expect(walletDeleteRefusalMessage(l10n, settled), null);
      expect(
        ErrorHandler.getUserFriendlyMessage(
          settled,
          context: BackendErrorContext.deleteWallet,
        ),
        ErrorHandler.settledWalletLockedMessage,
      );

      for (final error in <Object?>[
        _refusal('VALIDATION_ERROR', 'Valid accountId is required', 400),
        _refusal('UNAUTHORIZED', 'Forbidden', 403),
        _refusal('SERVER_ERROR', 'Failed to delete wallet', 500),
        Exception('offline'),
        null,
      ]) {
        expect(walletDeleteRefusalMessage(l10n, error), null);
      }
    });
  });

  group('walletArchiveRefusalMessage', () {
    test('another member\'s Space wallet says who may archive it', () {
      expect(
        walletArchiveRefusalMessage(l10n, spaceRoleRequired),
        l10n.walletSpaceManageRestricted,
      );
    });

    test('other failures keep the shared error mapping', () {
      for (final error in <Object?>[
        _refusal('VALIDATION_ERROR', 'Account is already archived', 400),
        _refusal('UNAUTHORIZED', 'Forbidden', 403),
        _refusal('SERVER_ERROR', 'Failed to archive wallet', 500),
        Exception('offline'),
        null,
      ]) {
        expect(walletArchiveRefusalMessage(l10n, error), null);
      }
    });
  });
}
