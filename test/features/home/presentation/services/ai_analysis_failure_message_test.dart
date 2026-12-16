import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Release QA: what the AI retry dialog shows for analyze-expense failures.
// The backend answers an entry it can never record (an own-wallet transfer,
// a wallet that is not in Moneko, a reminder) with 422
// AI_INPUT_NOT_RECORDABLE; installed apps must show that text instead of the
// retry-only "couldn't check" message, and must not treat it as transient.
void main() {
  const notRecordable =
      "Part of this entry can't be recorded automatically, such as a transfer "
      "between your own wallets, a wallet that isn't in Moneko, or a reminder. "
      'Remove or change that part, then try again.';

  test('an unrecordable entry shows the server explanation', () {
    const error = FunctionException(
      status: 422,
      details: {
        'success': false,
        'code': 'AI_INPUT_NOT_RECORDABLE',
        'error': notRecordable,
      },
    );
    expect(
      ErrorHandler.getUserFriendlyMessage(
        error,
        context: BackendErrorContext.analyzeExpense,
      ),
      notRecordable,
    );
    expect(ErrorHandler.isRetryable(error), isFalse);
  });

  test('a passing disagreement keeps the retryable check failure', () {
    const error = FunctionException(
      status: 503,
      details: {
        'success': false,
        'code': 'AI_CLARIFICATION_FAILED',
        'error': "We couldn't check the transaction details. Please try again.",
      },
    );
    expect(
      ErrorHandler.getUserFriendlyMessage(
        error,
        context: BackendErrorContext.analyzeExpense,
      ),
      "We couldn't check the transaction details. Please try again.",
    );
    expect(ErrorHandler.isRetryable(error), isTrue);
  });
}
