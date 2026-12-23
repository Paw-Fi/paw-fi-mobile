import 'dart:async';

import 'package:moneko/core/network/network_request_evidence.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum BackendErrorContext {
  generic,
  analyzeExpense,
  scenarioPlanner,
  updateExpense,
  deleteExpense,
  deleteWallet,
  saveRecurring,
  recording,
  emailImportSettings,
}

class _NormalizedBackendError {
  final String? code;
  final int? status;
  final String? message;

  const _NormalizedBackendError({
    this.code,
    this.status,
    this.message,
  });
}

/// Centralized error handling utility for user-friendly error messages
class ErrorHandler {
  /// Maps technical errors to user-friendly messages
  static String getUserFriendlyMessage(
    dynamic error, {
    BackendErrorContext context = BackendErrorContext.generic,
  }) {
    if (error == null) {
      return 'An unexpected error occurred. Please try again.';
    }

    final normalized = _normalizeBackendError(error);
    final mappedBackend = _mapBackendError(normalized, context);
    if (mappedBackend != null) {
      return mappedBackend;
    }

    if (error is TimeoutException) {
      if (context == BackendErrorContext.analyzeExpense) {
        return 'This took too long. Please try again.';
      }
      if (context == BackendErrorContext.scenarioPlanner) {
        return 'Scenario analysis timed out. Please try again.';
      }
      return 'Request timed out. Please try again.';
    }

    if (context == BackendErrorContext.emailImportSettings &&
        error is FormatException) {
      return 'We couldn\'t read your email import settings. Please try again.';
    }

    final errorString = error.toString().toLowerCase();

    if (errorString.contains('transaction is still syncing')) {
      return 'This transaction is still syncing. Please try again in a moment.';
    }

    // Network errors
    if (_looksLikeTransportFailure(errorString)) {
      return 'No internet connection. Please check your network and try again.';
    }

    // Supabase specific errors
    if (error is AuthException) {
      return _handleAuthException(error);
    }

    if (error is PostgrestException) {
      return _handlePostgrestException(error);
    }

    if (error is StorageException) {
      return _handleStorageException(error);
    }

    // Supabase Edge Function errors
    if (error is FunctionException) {
      if (error.status == 401 || error.status == 403) {
        return 'You don\'t have permission to perform this action.';
      }
      return 'Something went wrong. Please try again.';
    }

    // Invitation-specific errors
    if (errorString.contains('expired')) {
      return 'This invitation has expired. Please request a new one.';
    }

    if (errorString.contains('revoked')) {
      return 'This invitation has been revoked.';
    }

    if (errorString.contains('already') && errorString.contains('member')) {
      return 'You are already a member of this household.';
    }

    if (errorString.contains('invalid') && errorString.contains('token')) {
      return 'Invalid invitation link. Please check the link and try again.';
    }

    // HTTP status codes
    if (errorString.contains('400')) {
      return 'Invalid request. Please check your input and try again.';
    }

    if (errorString.contains('401') || errorString.contains('403')) {
      return 'You don\'t have permission to perform this action.';
    }

    if (errorString.contains('404')) {
      return 'The requested resource was not found.';
    }

    if (errorString.contains('409')) {
      return 'This action conflicts with existing data.';
    }

    if (errorString.contains('429')) {
      return 'Too many requests. Please wait a moment and try again.';
    }

    if (errorString.contains('500') || errorString.contains('503')) {
      return 'Server error. Please try again later.';
    }

    // File upload errors
    if (errorString.contains('file') && errorString.contains('large')) {
      return 'File is too large. Please choose a smaller image (max 5MB).';
    }

    if (errorString.contains('format') || errorString.contains('type')) {
      return 'Unsupported file format. Please use JPG, PNG, or WebP.';
    }

    // Default fallback
    return 'Something went wrong. Please try again.';
  }

  /// Returns whether [error] represents a backend-enforced Plus feature limit.
  ///
  /// Frontend entitlement checks are intentionally backed by server limits, so
  /// callers should use this to recover from stale client counts and races by
  /// opening the relevant Plus sheet instead of displaying a generic error.
  static bool isPlusFeatureLimitError(dynamic error) {
    final normalized = _normalizeBackendError(error);
    final code = normalized.code?.trim().toUpperCase() ?? '';
    if (code == 'WALLET_LIMIT_REACHED' ||
        code == 'SPACE_LIMIT_REACHED' ||
        code == 'SUBSCRIPTION_REQUIRED') {
      return true;
    }

    final message = [
      normalized.message,
      error?.toString(),
    ].whereType<String>().join(' ').toLowerCase();

    return message.contains('moneko plus is required') ||
        message.contains('plus is required') ||
        message.contains('subscription required') ||
        message.contains('more than 2 wallets');
  }

  /// The upper-case backend refusal code carried by [error] (an Edge Function
  /// `code`/`errorCode`, a Postgrest code or a response map), or null.
  static String? backendErrorCode(Object? error) =>
      _normalizeBackendError(error).code;

  static _NormalizedBackendError _normalizeBackendError(dynamic error) {
    String? code;
    int? status;
    String? message;

    if (error is FunctionException) {
      status = error.status;
      final details = error.details;
      if (details is Map) {
        code = details['reason'] == walletUnavailableCode
            ? walletUnavailableCode
            : (details['errorCode'] ?? details['code'])?.toString();
        final statusValue = details['status'];
        if (statusValue is int) {
          status = statusValue;
        }
        final rawMessage = details['error'] ?? details['message'];
        if (rawMessage is String && rawMessage.trim().isNotEmpty) {
          message = rawMessage.trim();
        }
      } else if (details is String && details.trim().isNotEmpty) {
        message = details.trim();
      }
    }

    if (error is PostgrestException) {
      code ??= error.code;
      if (error.message.trim().isNotEmpty) {
        message ??= error.message.trim();
      }
    }

    if (error is Map) {
      code ??= (error['errorCode'] ?? error['code'])?.toString();
      final statusValue = error['status'];
      if (statusValue is int) {
        status ??= statusValue;
      }
      final rawMessage = error['error'] ?? error['message'];
      if (rawMessage is String && rawMessage.trim().isNotEmpty) {
        message ??= rawMessage.trim();
      }
    }

    final raw = error.toString();
    if (error is String && error.trim().isNotEmpty) {
      message ??= error.trim();
    }

    if ((message == null || message.isEmpty) &&
        raw.contains('details:') &&
        raw.contains('{')) {
      final detailsMatch = RegExp(r'details:\s*\{([^}]+)\}').firstMatch(raw);
      final detailsText = detailsMatch?.group(1);
      if (detailsText != null) {
        final codeMatch = RegExp(r'code:\s*([^,}]+)').firstMatch(detailsText);
        final messageMatch =
            RegExp(r'error:\s*([^,}]+)').firstMatch(detailsText);
        if (codeMatch != null && code == null) {
          code = codeMatch.group(1)?.trim();
        }
        if (messageMatch != null && (message == null || message.isEmpty)) {
          final extracted = messageMatch.group(1)?.replaceAll("'", '').trim();
          if (extracted != null && extracted.isNotEmpty) {
            message = extracted;
          }
        }
      }
    }

    if (status == null) {
      final statusMatch = RegExp(r'status:\s*(\d{3})').firstMatch(raw);
      final statusText = statusMatch?.group(1);
      if (statusText != null) {
        status = int.tryParse(statusText);
      }
    }

    return _NormalizedBackendError(
      code: code?.toUpperCase(),
      status: status,
      message: message,
    );
  }

  static String? _mapBackendError(
    _NormalizedBackendError error,
    BackendErrorContext context,
  ) {
    final originalMessage = error.message?.trim() ?? '';
    final message = originalMessage.toLowerCase();
    final code = error.code ?? '';

    if (context == BackendErrorContext.emailImportSettings &&
        error.message?.trim().isNotEmpty == true &&
        _isSafeUserMessage(error.message!)) {
      return error.message!.trim();
    }

    if (context == BackendErrorContext.analyzeExpense &&
        code == 'CURRENCY_UNRESOLVED') {
      return fileCurrencyMismatchMessage;
    }

    if (message.contains('timeout') ||
        message.contains('timed out') ||
        message.contains('bad gateway') ||
        message.contains('gateway timeout')) {
      if (context == BackendErrorContext.analyzeExpense) {
        return 'This took too long. Try a smaller file.';
      }
      if (context == BackendErrorContext.scenarioPlanner) {
        return 'Scenario analysis timed out. Please try again.';
      }
      return 'Request timed out. Please try again.';
    }

    if (message.contains('api key not valid') ||
        message.contains('invalid api key') ||
        code == 'API_KEY_INVALID') {
      return 'Invalid API key.';
    }

    if (message.contains('googlegenerativeai') ||
        message.contains('generativelanguage.googleapis.com') ||
        message.contains('aiplatform.googleapis.com') ||
        message.contains('vertex ai') ||
        message.contains('gemini')) {
      if (context == BackendErrorContext.scenarioPlanner) {
        return 'Could not analyze this scenario. Please try again.';
      }
      if (context == BackendErrorContext.analyzeExpense) {
        return 'Could not analyze this input. Please try again.';
      }
      return 'AI service is temporarily unavailable. Please try again.';
    }

    if (context == BackendErrorContext.recording) {
      return 'Could not process recording. Please try again.';
    }

    // A wallet holding a settled Space expense cannot be deleted either.
    if (context == BackendErrorContext.deleteWallet &&
        code == 'SETTLED_EXPENSE_LOCKED') {
      return settledWalletLockedMessage;
    }
    final refusal = transactionWriteRefusalMessage(code);
    if (refusal != null) return refusal;

    // Answered with 403, but a rule rather than a permission.
    if (code == 'RECURRING_HAS_HISTORY') return recurringHasHistoryMessage;

    if (code == 'UNAUTHORIZED' || error.status == 401 || error.status == 403) {
      return 'You don\'t have permission to do that.';
    }

    if (code == 'PLAID_ITEM_CONTROL_FAILED' ||
        message.contains('failed to execute plaid item action')) {
      return 'Could not update this bank connection right now. Please try again in a moment.';
    }

    if (code == 'MANUAL_SYNC_COOLDOWN' ||
        message.contains('manual sync is available once every 24 hours')) {
      return 'Bank sync was updated recently. New transactions will refresh automatically.';
    }

    if (code == 'PGRST202' ||
        message.contains('schema cache') ||
        message.contains('could not find the function')) {
      return 'This feature is temporarily unavailable. Please try again later.';
    }

    if (code == 'NOT_FOUND' || error.status == 404) {
      if (context == BackendErrorContext.deleteExpense ||
          context == BackendErrorContext.updateExpense) {
        return 'This transaction is no longer available.';
      }
      return 'That item was not found.';
    }

    if (code == 'VALIDATION_ERROR' || error.status == 400) {
      if (message.contains('amount_cents must be less than') ||
          message.contains('amount must be less than')) {
        return 'Amount is too large. Please enter a smaller value.';
      }
      if (context == BackendErrorContext.generic &&
          message.isNotEmpty &&
          _isSafeUserMessage(message)) {
        return _capitalizeFirst(originalMessage);
      }
      if (context == BackendErrorContext.saveRecurring) {
        return 'Please check the recurring details and try again.';
      }
      if (context == BackendErrorContext.updateExpense) {
        return 'Please check your changes and try again.';
      }
      if (context == BackendErrorContext.analyzeExpense) {
        return 'Could not analyze this input. Please try again.';
      }
      if (context == BackendErrorContext.scenarioPlanner) {
        return 'Could not analyze this scenario. Please try again.';
      }
      return 'Please check your input and try again.';
    }

    if ((code == 'DEFAULT_EMAIL_ALREADY_INCLUDED' ||
            code == 'EMAIL_ALREADY_CLAIMED') &&
        error.message?.trim().isNotEmpty == true &&
        _isSafeUserMessage(error.message!)) {
      return error.message!.trim();
    }

    if (error.status == 409 || code == 'CONFLICT') {
      return 'This item changed recently. Please refresh and try again.';
    }

    if (error.status == 429 || code == 'RATE_LIMIT') {
      return 'Too many requests. Please try again in a moment.';
    }

    if (error.status != null && error.status! >= 500 ||
        code == 'SERVER_ERROR') {
      if (message.isNotEmpty && _isSafeUserMessage(message)) {
        return _capitalizeFirst(originalMessage);
      }
      return 'Something went wrong on our side. Please try again.';
    }

    if (message.isNotEmpty && _isSafeUserMessage(message)) {
      return _capitalizeFirst(originalMessage);
    }

    return null;
  }

  static bool _isSafeUserMessage(String message) {
    final lowered = message.toLowerCase();
    if (lowered.contains('functionexception') ||
        lowered.contains('stack') ||
        lowered.contains('status:') ||
        lowered.contains('details:') ||
        lowered.contains('failed to execute')) {
      return false;
    }
    return !lowered.contains('{') && !lowered.contains('}');
  }

  static String _capitalizeFirst(String value) {
    if (value.isEmpty) return value;
    return value[0].toUpperCase() + value.substring(1);
  }

  static String _handleAuthException(AuthException error) {
    switch (error.statusCode) {
      case '400':
        return 'Invalid credentials. Please check your information.';
      case '401':
        return 'Authentication failed. Please sign in again.';
      case '422':
        return 'Invalid email or password format.';
      default:
        return error.message.isNotEmpty
            ? error.message
            : 'Authentication error. Please try again.';
    }
  }

  static String _handlePostgrestException(PostgrestException error) {
    if (error.code == '23505') {
      return 'This record already exists.';
    }
    if (error.code == '23503') {
      return 'Cannot perform this action due to related data.';
    }
    if (error.code == 'PGRST116') {
      return 'No data found.';
    }
    return error.message.isNotEmpty
        ? 'Database error: ${error.message}'
        : 'A database error occurred.';
  }

  static String _handleStorageException(StorageException error) {
    if (error.statusCode == '404') {
      return 'File not found.';
    }
    if (error.statusCode == '413') {
      return 'File is too large (max 5MB).';
    }
    return error.message.isNotEmpty ? error.message : 'Storage error occurred.';
  }

  /// Extracts error code from error object if available
  static String? getErrorCode(dynamic error) {
    if (error is PostgrestException) {
      return error.code;
    }
    if (error is StorageException) {
      return error.statusCode;
    }
    if (error is AuthException) {
      return error.statusCode;
    }
    return null;
  }

  /// English fallback of `recurringHasHistoryCannotDelete`, for callers
  /// without localizations.
  static const recurringHasHistoryMessage =
      "This schedule has history, so it can't be deleted. Stop it instead.";

  /// English fallback of `recurringSharedSplitReviewRequired`.
  static const recurringSharedSplitReviewMessage =
      'This recurring payment\'s shared split needs a review in the series editor before its future amount can change. You can still record this payment without updating future payments.';

  /// English fallback of `aiFileCurrencyMismatch`.
  static const fileCurrencyMismatchMessage =
      "This file shows a currency that doesn't match the one it was read in. "
      "Choose the file's currency to read it again.";

  /// English fallback of `transactionWalletArchived`.
  static const walletUnavailableMessage =
      'This wallet is archived. Choose another wallet.';

  static const settledWalletLockedMessage =
      'This wallet holds shared expenses that are part of a recorded settlement, so it can\'t be deleted. Contact support if that settlement needs to be reversed.';

  /// Copy for a final refusal of a Space expense edit or delete
  /// (see core/sync/transaction_write_refusal.dart), or null.
  static String? transactionWriteRefusalMessage(String? code) {
    switch (code?.trim().toUpperCase()) {
      // A settled Space expense stays until its settlement is reversed.
      case 'SETTLED_EXPENSE_LOCKED':
        return 'This expense is part of a recorded settlement, so it can\'t be deleted. Contact support if that settlement needs to be reversed.';
      case 'SPACE_ROLE_REQUIRED':
        return 'Only the person who added this expense, the Space owner or a Space admin can change it.';
      case 'RECURRING_SPACE_ROLE_REQUIRED':
      case 'OCCURRENCE_SPACE_ROLE_REQUIRED':
        return 'Only the person who added this recurring payment, the Space owner or a Space admin can change it.';
      case 'OCCURRENCE_SHARED_SPLIT_REVIEW_REQUIRED':
        return recurringSharedSplitReviewMessage;
      case walletUnavailableCode:
        return walletUnavailableMessage;
    }
    return null;
  }

  /// Whether the same request can succeed later: no answer arrived (offline,
  /// DNS, TLS, a dropped connection, a timeout), or the server could not
  /// finish it (408/425/429/5xx, a transient database or PostgREST code).
  /// Any other server answer is a decision about the request and is final,
  /// whatever its text says.
  static bool isRetryable(dynamic error) {
    if (error is TimeoutException ||
        error is FunctionsFetchException ||
        error is AuthRetryableFetchException ||
        isNetworkConnectionFailure(error)) {
      return true;
    }
    final normalized = _normalizeBackendError(error);
    final code = normalized.code?.trim().toUpperCase() ?? '';
    // postgrest-dart keeps the HTTP status only when the body is not JSON,
    // and then reports it as the code.
    final status =
        normalized.status ??
        (error is PostgrestException && code.length == 3
            ? int.tryParse(code)
            : null);
    if (status == 408 ||
        status == 425 ||
        status == 429 ||
        (status != null && status >= 500)) {
      return true;
    }
    if (code == 'RATE_LIMIT' ||
        code == 'SERVER_ERROR' ||
        isTransientDatabaseCode(code)) {
      return true;
    }
    if (code.isNotEmpty ||
        (status != null && status > 0) ||
        error is FunctionException) {
      return false;
    }

    // Last resort for uncoded errors only: transport failures that arrive as
    // plain text (for example wrapped by another layer).
    final errorString = error.toString().toLowerCase();
    return _looksLikeTransportFailure(errorString) ||
        errorString.contains('service is temporarily unavailable') ||
        errorString.contains('supabase_edge_runtime_error');
  }

  /// A database answer that reports the server could not finish rather than
  /// a refusal: PostgreSQL classes 08 (connection), 40 (rollback, such as
  /// serialization failure 40001 and deadlock 40P01), 53 (insufficient
  /// resources), 57 (operator intervention, such as statement timeout 57014),
  /// XX (internal), a lock or idle-transaction timeout (55P03, 25P03), and
  /// PostgREST failing to reach its database (PGRST000-003).
  static bool isTransientDatabaseCode(String? code) {
    final normalized = code?.trim().toUpperCase() ?? '';
    return const {
          'PGRST000',
          'PGRST001',
          'PGRST002',
          'PGRST003',
          '55P03',
          '25P03',
        }.contains(normalized) ||
        (normalized.length == 5 &&
            const {
              '08',
              '40',
              '53',
              '57',
              'XX',
            }.contains(normalized.substring(0, 2)));
  }

  /// True when the request most likely never reached a server response, such
  /// as an offline device or a dropped connection.
  static bool isTransportFailure(Object? error) =>
      error != null &&
      _looksLikeTransportFailure(error.toString().toLowerCase());

  static bool _looksLikeTransportFailure(String errorString) {
    return errorString.contains('socketexception') ||
        errorString.contains('timeoutexception') ||
        errorString.contains('networkerror') ||
        errorString.contains('network request failed') ||
        errorString.contains('network is unreachable') ||
        errorString.contains('failed to fetch') ||
        errorString.contains('xmlhttprequest error') ||
        errorString.contains('failed host lookup') ||
        errorString.contains('temporary failure in name resolution') ||
        errorString.contains('no route to host') ||
        errorString.contains('host is unreachable') ||
        errorString.contains('connection refused') ||
        errorString.contains('connection reset') ||
        errorString.contains('connection terminated') ||
        errorString.contains('connection aborted') ||
        errorString.contains('connection closed') ||
        errorString.contains('connection timed out') ||
        errorString.contains('broken pipe') ||
        errorString.contains('bad file descriptor') ||
        errorString.contains('timed out') ||
        errorString.contains('timeout');
  }
}
