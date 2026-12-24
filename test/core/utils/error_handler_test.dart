import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:moneko/core/app/locale_provider.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('ErrorHandler.getUserFriendlyMessage', () {
    test('preserves safe clarification failure and keeps it retryable', () {
      const message =
          "We couldn't check the transaction details. Please try again.";
      final error = {
        'success': false,
        'code': 'AI_CLARIFICATION_FAILED',
        'status': 503,
        'error': message,
      };
      expect(
        ErrorHandler.getUserFriendlyMessage(error,
            context: BackendErrorContext.analyzeExpense),
        message,
      );
      expect(ErrorHandler.isRetryable(error), isTrue);
    });

    test('maps validation amount limit to short user message', () {
      final message = ErrorHandler.getUserFriendlyMessage(
        {
          'success': false,
          'error':
              'amount_cents must be less than 100,000,000, code: VALIDATION_ERROR',
          'code': 'VALIDATION_ERROR',
          'status': 400,
        },
        context: BackendErrorContext.updateExpense,
      );

      expect(
        message,
        'Amount is too large. Please enter a smaller value.',
      );
    });

    test('maps analyze timeout to concise action message', () {
      final message = ErrorHandler.getUserFriendlyMessage(
        {'error': 'Analysis timed out after 140 seconds', 'status': 504},
        context: BackendErrorContext.analyzeExpense,
      );

      expect(message, 'This took too long. Try a smaller file.');
    });

    test('a 403 refusing a series with history is not a permission error', () {
      const refused = FunctionException(
        status: 403,
        details: {
          'success': false,
          'code': 'RECURRING_HAS_HISTORY',
          'error': 'A recurring series with history cannot be deleted. Stop it instead.',
        },
      );
      for (final context in [
        BackendErrorContext.generic,
        BackendErrorContext.deleteExpense,
      ]) {
        expect(
          ErrorHandler.getUserFriendlyMessage(refused, context: context),
          currentAppLocalizations().recurringHasHistoryCannotDelete,
        );
      }
      expect(ErrorHandler.backendErrorCode(refused), 'RECURRING_HAS_HISTORY');
      expect(
        ErrorHandler.getUserFriendlyMessage(
          const FunctionException(
            status: 403,
            details: {'success': false, 'code': 'UNAUTHORIZED'},
          ),
        ),
        "You don't have permission to do that.",
      );
    });

    test('does not leak FunctionException dump text', () {
      const rawError =
          'FunctionException(status: 400, details: {success: false, error: amount_cents must be less than 100,000,000, code: VALIDATION_ERROR}, reasonPhrase: Bad Request)';

      final message = ErrorHandler.getUserFriendlyMessage(
        rawError,
        context: BackendErrorContext.updateExpense,
      );

      expect(message.toLowerCase(), isNot(contains('functionexception')));
      expect(message.toLowerCase(), isNot(contains('details:')));
      expect(message, 'Amount is too large. Please enter a smaller value.');
    });
  });

  group('ErrorHandler.isRetryable', () {
    PostgrestException postgrest(String code, [String message = '']) =>
        PostgrestException(message: message, code: code);

    test('a database that could not finish is retried, by code', () {
      for (final code in [
        '40001', // serialization failure
        '40P01', // deadlock
        '57014', // statement timeout
        '08006', // connection failure
        '53300', // too many connections
        'XX000', // internal error
        '55P03', // lock timeout
        'PGRST000',
        'PGRST001',
        'PGRST002',
        'PGRST003',
      ]) {
        expect(ErrorHandler.isRetryable(postgrest(code)), isTrue, reason: code);
      }
    });

    test('a gateway answer without a JSON body keeps its HTTP status', () {
      // postgrest-dart reports the status as the code for a non-JSON body.
      for (final code in ['502', '503', '504', '429', '408']) {
        expect(
          ErrorHandler.isRetryable(postgrest(code, '<html>Bad gateway</html>')),
          isTrue,
          reason: code,
        );
      }
      expect(ErrorHandler.isRetryable(postgrest('404')), isFalse);
    });

    test('a refusal is final whatever its text says', () {
      for (final error in <Object>[
        postgrest('P0001', 'connection timeout while checking network'),
        postgrest('22023', 'invalid parameter value'),
        postgrest('23505', 'duplicate key value'),
        postgrest('42501', 'permission denied'),
        postgrest('PGRST202', 'Could not find the function'),
        postgrest('PGRST303', 'JWT expired'),
        const FunctionException(
          status: 422,
          details: {'code': 'VALIDATION_ERROR', 'error': 'Request timed out'},
        ),
        const FunctionException(
          status: 400,
          details: 'connection reset while reading the request',
        ),
        {'code': 'POCKET_NOT_FOUND', 'error': 'Network pocket not found'},
      ]) {
        expect(ErrorHandler.isRetryable(error), isFalse, reason: '$error');
      }
    });

    test('a request that got no answer is retried, by type', () {
      for (final error in <Object>[
        const HandshakeException('Handshake error in client'),
        const TlsException('CERTIFICATE_VERIFY_FAILED'),
        const SocketException('Failed host lookup'),
        http.ClientException('Connection closed before full header'),
        TimeoutException('No reply'),
        const FunctionsFetchException(
          details: HandshakeException('Handshake error in client'),
        ),
        AuthRetryableFetchException(message: 'fetch failed'),
      ]) {
        expect(ErrorHandler.isRetryable(error), isTrue, reason: '$error');
      }
    });

    test('server faults and throttling stay retryable', () {
      for (final error in <Object>[
        const FunctionException(status: 503),
        const FunctionsRelayException(status: 502),
        const FunctionException(status: 429),
        const FunctionException(status: 400, details: {'code': 'RATE_LIMIT'}),
        const FunctionException(status: 400, details: {'code': 'SERVER_ERROR'}),
        // Uncoded transport text from another layer: last resort.
        Exception('Connection reset by peer'),
      ]) {
        expect(ErrorHandler.isRetryable(error), isTrue, reason: '$error');
      }
    });
  });
}
