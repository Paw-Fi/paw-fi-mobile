import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/app/locale_provider.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('transactionWriteRefusalCode', () {
    test('a settled expense refused by delete-expense is final', () {
      expect(
        transactionWriteRefusalCode(
          'delete-expense',
          422,
          'SETTLED_EXPENSE_LOCKED',
        ),
        settledExpenseLockedCode,
      );
    });

    test('a missing Space role is final for every edit and delete path', () {
      for (final name in [
        'update-expense',
        'delete-expense',
        'update-transactions-batch',
      ]) {
        expect(
          transactionWriteRefusalCode(name, 403, 'SPACE_ROLE_REQUIRED'),
          spaceRoleRequiredCode,
          reason: name,
        );
      }
    });

    test("another member's recurring series is refused with its own code", () {
      for (final name in [
        'delete-recurring-template',
        'recurring-lifecycle',
        'confirm-recurring-occurrence',
        'update-recurring-occurrence',
        'save-recurring-occurrence-override',
      ]) {
        // The database's code, and the one the occurrence and lifecycle
        // endpoints answer so installed apps treat it as final.
        for (final code in [
          'SPACE_ROLE_REQUIRED',
          'OCCURRENCE_SPACE_ROLE_REQUIRED',
        ]) {
          expect(
            transactionWriteRefusalCode(name, 403, code),
            recurringSpaceRoleRequiredCode,
            reason: '$name $code',
          );
        }
        expect(
          transactionWriteRefusalCode(name, 403, 'OCCURRENCE_UNAUTHORIZED'),
          isNull,
          reason: name,
        );
      }
      expect(
        isTransactionWriteRefusalCode(recurringSpaceRoleRequiredCode),
        isTrue,
      );
    });

    test('other answers keep their existing handling', () {
      expect(
        transactionWriteRefusalCode('delete-expense', 403, 'UNAUTHORIZED'),
        isNull,
      );
      expect(
        transactionWriteRefusalCode(
          'delete-expense',
          500,
          'SETTLED_EXPENSE_LOCKED',
        ),
        isNull,
      );
      expect(
        transactionWriteRefusalCode(
          'delete-expense',
          409,
          'SETTLED_EXPENSE_LOCKED',
        ),
        isNull,
      );
      expect(
        transactionWriteRefusalCode('save-expense', 403, 'SPACE_ROLE_REQUIRED'),
        isNull,
      );
      expect(
        transactionWriteRefusalCode(null, 403, 'SPACE_ROLE_REQUIRED'),
        isNull,
      );
    });

    test('a future amount the shared split cannot follow is final', () {
      for (final name in [
        'confirm-recurring-occurrence',
        'update-recurring-occurrence',
        'save-recurring-occurrence-override',
      ]) {
        expect(
          transactionWriteRefusalCode(
            name,
            400,
            'OCCURRENCE_SHARED_SPLIT_REVIEW_REQUIRED',
          ),
          recurringSharedSplitReviewCode,
          reason: name,
        );
      }
      expect(
        transactionWriteRefusalCode(
          'update-expense',
          400,
          'OCCURRENCE_SHARED_SPLIT_REVIEW_REQUIRED',
        ),
        isNull,
      );
      expect(
        isTransactionWriteRefusalCode(recurringSharedSplitReviewCode),
        isTrue,
      );
    });

    test('a newly chosen archived wallet is known by its reason', () {
      for (final name in ['update-expense', 'update-transactions-batch']) {
        String? refusal(int status, String? reason) =>
            transactionWriteRefusalCode(
              name,
              status,
              'VALIDATION_ERROR',
              reason: reason,
            );
        expect(refusal(400, 'WALLET_UNAVAILABLE'), walletUnavailableCode);
        expect(refusal(400, 'SPLIT_LINES_SETTLED'), isNull);
        expect(refusal(400, null), isNull);
        expect(refusal(500, 'WALLET_UNAVAILABLE'), isNull);
      }
      expect(isTransactionWriteRefusalCode(walletUnavailableCode), isTrue);
    });

    test('recognises refusal codes carried by a cancelled mutation', () {
      expect(isTransactionWriteRefusalCode(settledExpenseLockedCode), isTrue);
      expect(isTransactionWriteRefusalCode(spaceRoleRequiredCode), isTrue);
      expect(isTransactionWriteRefusalCode('VALIDATION_ERROR'), isFalse);
      expect(isTransactionWriteRefusalCode(null), isFalse);
    });
  });

  group('refusal copy', () {
    test('a settled expense explains what to do, not a generic conflict', () {
      final message = ErrorHandler.getUserFriendlyMessage(
        const FunctionException(
          status: 422,
          details: {
            'success': false,
            'code': 'SETTLED_EXPENSE_LOCKED',
            'error': 'server text',
          },
        ),
        context: BackendErrorContext.deleteExpense,
      );
      expect(message, contains('recorded settlement'));
      expect(message, contains('Contact support'));
      expect(
        ErrorHandler.isRetryable(
          const FunctionException(
            status: 422,
            details: {'code': 'SETTLED_EXPENSE_LOCKED'},
          ),
        ),
        isFalse,
      );
    });

    test('a wallet holding a settled expense says so, and is final', () {
      const refusal = FunctionException(
        status: 422,
        details: {
          'success': false,
          'code': 'SETTLED_EXPENSE_LOCKED',
          'error': 'server text',
        },
      );
      final message = ErrorHandler.getUserFriendlyMessage(
        refusal,
        context: BackendErrorContext.deleteWallet,
      );
      expect(message, currentAppLocalizations().settledWalletDeleteLocked);
      expect(message, contains('This wallet'));
      expect(message, contains('Contact support'));
      expect(ErrorHandler.isRetryable(refusal), isFalse);
    });

    test('an archived wallet says to choose another one', () {
      expect(
        ErrorHandler.getUserFriendlyMessage(
          const FunctionException(
            status: 400,
            details: {
              'success': false,
              'code': 'VALIDATION_ERROR',
              'reason': 'WALLET_UNAVAILABLE',
              'error': 'server text',
            },
          ),
          context: BackendErrorContext.updateExpense,
        ),
        'This wallet is archived. Choose another wallet.',
      );
    });

    test('a missing Space role names who may change the expense', () {
      final message = ErrorHandler.getUserFriendlyMessage(
        const FunctionException(
          status: 403,
          details: {'success': false, 'code': 'SPACE_ROLE_REQUIRED'},
        ),
        context: BackendErrorContext.updateExpense,
      );
      expect(message, contains('Space admin'));
      expect(
        ErrorHandler.transactionWriteRefusalMessage('space_role_required'),
        message,
      );
      expect(ErrorHandler.transactionWriteRefusalMessage('NOT_FOUND'), isNull);
    });

    test('a future amount the shared split cannot follow says what to do', () {
      final message = ErrorHandler.getUserFriendlyMessage(
        const FunctionException(
          status: 400,
          details: {
            'success': false,
            'code': 'OCCURRENCE_SHARED_SPLIT_REVIEW_REQUIRED',
          },
        ),
      );
      expect(message, contains('series editor'));
      expect(message, contains('without updating future payments'));
    });
  });
}
