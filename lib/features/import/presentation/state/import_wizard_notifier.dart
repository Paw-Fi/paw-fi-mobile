import 'dart:async';
import 'dart:convert';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
export 'package:moneko/features/import/data/import_preparation.dart'
    show resolveImportAccountIdForCurrency;
import 'package:moneko/core/services/sse_service.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/util/constants.dart';
import 'package:moneko/core/app/locale_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/services/ai_background_execution.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;
import 'package:moneko/features/import/data/import_batch_results.dart';
import 'package:moneko/features/import/data/import_dedupe.dart';
import 'package:moneko/features/import/data/import_existing_rows.dart';
import 'package:moneko/features/import/data/import_excel_parser.dart';
import 'package:moneko/features/import/data/import_local_parser.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'package:moneko/features/import/domain/import_source_app.dart';
import 'package:moneko/features/import/presentation/import_l10n.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_state.dart';
import 'package:moneko/features/households/presentation/providers/cached_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';

String resolveImportTargetWalletCurrency({
  required Iterable<ImportParsedRow> rows,
  required String primaryCurrency,
}) {
  final rowCurrencies = rows
      .map((row) => row.currency?.trim().toUpperCase())
      .whereType<String>()
      .where((currency) => currency.isNotEmpty)
      .toSet();
  if (rowCurrencies.length == 1) return rowCurrencies.single;
  return primaryCurrency.trim().toUpperCase();
}

final importWizardProvider =
    StateNotifierProvider.autoDispose<ImportWizardNotifier, ImportWizardState>(
        (ref) {
  ref.listen(authProvider.select((user) => user.uid), (previous, next) {
    if (previous != next) ref.invalidateSelf();
  });
  return ImportWizardNotifier(ref);
});

class ImportWizardNotifier extends StateNotifier<ImportWizardState> {
  ImportWizardNotifier(this._ref) : super(_initialStateFromRef(_ref));

  final Ref _ref;
  static const int _maxPdfImportBytes = 20 * 1024 * 1024;
  static const int _batchSize = 250;

  /// The target Space's rows dated within the file's dates, read from
  /// SQLite for duplicate marking. Null until a read finishes.
  ({_DuplicateRange range, List<ExpenseEntry> rows, Set<String> queued})?
      _comparisonRows;
  _ComparisonLoad? _comparisonLoad;

  /// The Personal Space history, for recurring inference only. Read from
  /// SQLite once per wizard session, after the duplicate check; null until
  /// that read finishes.
  List<ExpenseEntry>? _personalHistory;
  Future<void>? _personalHistoryLoad;
  int _personalHistoryGeneration = 0;

  /// The clientMutationId of each wallet create the server has not confirmed,
  /// by its fields. Submitting the same wallet again (a double tap, a retry
  /// after a lost reply) reuses the id, which save-wallet stores once.
  final _walletCreateIds = <String, String>{};

  /// The duplicates shown when the user chose to import duplicates.
  Set<int>? _keptDuplicateRows;

  static ImportWizardState _initialStateFromRef(Ref ref) {
    final scope = ref.read(householdScopeProvider);
    return ImportWizardState(
      targetHouseholdId: scope.activeAccountHouseholdId,
      targetIsPortfolio: scope.activeAccountType == ActiveWalletType.portfolio,
    );
  }

  ImportWizardState _initialStateFromScope() {
    return _initialStateFromRef(_ref);
  }

  ImportWizardState _initialStateForTarget({
    String? householdId,
    required bool isPortfolio,
    String? accountId,
    String? accountCurrency,
  }) {
    final trimmed = householdId?.trim();
    final normalized = trimmed != null && trimmed.isNotEmpty ? trimmed : null;
    final normalizedAccountId =
        (accountId?.trim().isEmpty ?? true) ? null : accountId!.trim();
    return ImportWizardState(
      targetHouseholdId: normalized,
      targetIsPortfolio: normalized == null ? false : isPortfolio,
      targetAccountId: normalizedAccountId,
      targetAccountCurrency: accountCurrency?.trim().toUpperCase(),
    );
  }

  void reset() {
    _forgetExistingRows();
    state = _initialStateFromScope();
  }

  Future<void> pickFile({List<String>? allowedExtensions}) async {
    if (state.isParsing || state.isImporting) return;

    state = state.copyWith(
      clearErrorMessage: true,
      clearParsingStatusMessage: true,
    );
    try {
      final normalizedAllowedExtensions =
          (allowedExtensions != null && allowedExtensions.isNotEmpty)
              ? allowedExtensions
              : supportedImportExtensions;

      final file = await FilePickerPlatform.instance.pickFile(
        type: FileType.custom,
        allowedExtensions: normalizedAllowedExtensions,
      );

      if (file == null || !mounted) {
        return;
      }

      state = state.copyWith(
        isParsing: true,
        parsingStatusMessage: 'Preparing file...',
      );

      final extension = file.extension?.toLowerCase();
      final fileSize = extension == 'pdf' ? await file.length() : null;
      if (!mounted) return;
      if (fileSize != null && fileSize > _maxPdfImportBytes) {
        throw Exception(
          'PDF is too large to import. Keep it under 20MB or split into smaller files.',
        );
      }
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      ImportTable table;
      List<ImportSheetResult> availableSheets = const [];
      int selectedSheetIndex = -1;

      if (extension == 'pdf') {
        if (bytes.length > _maxPdfImportBytes) {
          throw Exception(
            'PDF is too large to import. Keep it under 20MB or split into smaller files.',
          );
        }
        table = await _analyzePdfToImportTable(
          bytes: bytes,
          filename: file.name,
        );
      } else if (extension == 'xlsx' || extension == 'xls') {
        // Parse all sheets; let the user pick if there are multiple.
        availableSheets = await compute(
          _parseExcelSheetsSync,
          bytes,
        );
        if (availableSheets.isEmpty) {
          state = state.copyWith(
            isParsing: false,
            clearParsingStatusMessage: true,
            errorMessage: 'No data found in Excel file.',
          );
          return;
        }
        // Default: sheet with the most rows.
        availableSheets.sort(
          (a, b) => b.table.rows.length.compareTo(a.table.rows.length),
        );
        selectedSheetIndex = 0;
        table = availableSheets[selectedSheetIndex].table;
      } else {
        table = await parseLocalImportTable(
          LocalImportParseRequest(bytes: bytes, extension: extension),
        );
      }

      final sampleRows =
          table.rows.length > 10 ? table.rows.sublist(0, 10) : table.rows;
      final mappingResult = autoMapFieldsWithConfidence(
        table.headers,
        sampleRows: sampleRows,
      );
      final rows = _parseRows(table, mappingResult.mapping,
          deletedRowIndices: const {});
      // The preview opens once the rows are compared against the Space's
      // rows for the file's dates.
      final range = _comparisonRangeNeeded(rows, state.targetHouseholdId);
      if (range != null) await _loadComparisonRows(range);
      if (!mounted) return;
      final parsedRows = _markRows(
        rows,
        householdId: state.targetHouseholdId,
        targetAccountId: state.targetAccountId,
        nonRecurringRowIndices: const {},
      );

      // High confidence AND most sample rows parsed → skip mapping step.
      // Without the sampleValidRate check, confident header matches on
      // bad data would skip mapping and show garbage in the preview.
      final sampleValid = mappingResult.sampleValidRate ?? 0.0;
      final autoSkip = mappingResult.confidence == MappingConfidence.high &&
          sampleValid >= 0.7;
      final nextStep = autoSkip ? ImportStep.preview : ImportStep.mapColumns;
      if (!mounted) return;

      // A new file: no duplicate in it has been shown yet.
      _keptDuplicateRows = null;
      _publish(state.copyWith(
        isParsing: false,
        clearParsingStatusMessage: true,
        fileName: file.name,
        table: table,
        mapping: mappingResult.mapping,
        mappingResult: mappingResult,
        parsedRows: parsedRows,
        step: nextStep,
        didAutoSkipMapping: autoSkip,
        availableSheets: availableSheets,
        selectedSheetIndex: selectedSheetIndex,
        clearDeletedRowIndices: true,
        clearNonRecurringRowIndices: true,
      ));
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        isParsing: false,
        clearParsingStatusMessage: true,
        errorMessage: _toImportErrorMessage(e),
      );
    }
  }

  String _toImportErrorMessage(Object error) {
    // The excel package refuses the file, as it does every old .xls.
    if (error is UnsupportedError) return _l10n.importUnreadableExcelMessage;
    if (error is _ImportBackendException) {
      final code = error.code?.toUpperCase();
      if (code == 'UNAUTHORIZED' ||
          error.status == 401 ||
          error.status == 403) {
        return 'Your session has expired. Please sign in again and retry the import.';
      }
      if (code == 'FILE_TOO_LARGE' || error.status == 413) {
        return 'File is too large to import. Please reduce the file size and try again.';
      }
      if (code == 'PDF_PAGE_LIMIT') {
        return 'This PDF is too long for one pass. Please split it into smaller files (1-5 pages each) and import again.';
      }
      if (code == 'PDF_TEXT_EXTRACTION_EMPTY' ||
          code == 'PDF_PARSE_FAILED' ||
          code == 'NO_TRANSACTIONS_FOUND' ||
          code == 'VALIDATION_ERROR') {
        return 'We could not extract transactions from this file. For PDF imports, use a digital statement or a clearer scan.';
      }
      if (code == 'SERVER_ERROR') {
        return 'Import service is temporarily unavailable. Please try again shortly.';
      }
      return error.message;
    }

    final message = error.toString();
    final lower = message.toLowerCase();

    if (lower.contains('unauthorized') || lower.contains('401')) {
      return 'Your session has expired. Please sign in again and retry the import.';
    }

    if (lower.contains('server configuration error') ||
        lower.contains('gemini_api_key')) {
      return 'Import service is temporarily unavailable. Please try again shortly.';
    }

    if (lower.contains('504') ||
        lower.contains('gateway timeout') ||
        lower.contains('timed out')) {
      return 'This file is taking too long to process. Please split large PDFs into smaller parts (for example 1-5 pages each) and try again.';
    }

    if (lower.contains('payload too large') ||
        lower.contains('http 413') ||
        lower.contains('too large')) {
      return 'File is too large to import. Please reduce the file size and try again.';
    }

    if ((lower.contains('pdf') && lower.contains('5 page')) ||
        lower.contains('maximum number of pages') ||
        lower.contains('document exceeds page limit')) {
      return 'This PDF is too long for one pass. Please split it into smaller files (1-5 pages each) and import again.';
    }

    if (lower.contains('unsupported or unreadable attachment format') ||
        lower.contains('no items extracted') ||
        lower.contains('failed to analyze pdf') ||
        lower.contains('failed to analyze expense') ||
        lower.contains('could not extract valid transactions') ||
        lower.contains('no valid tool call found')) {
      return 'We could not extract transactions from this file. For PDF imports, use a digital statement or a clearer scan.';
    }

    if (lower.contains('formatexception') ||
        lower.contains('unexpected extension byte') ||
        lower.contains('malformed')) {
      return 'Unable to read file text encoding. Please export your CSV as UTF-8 and try again.';
    }

    if (message.startsWith('Exception: ')) {
      return message.substring('Exception: '.length);
    }

    return message;
  }

  String _toImportSaveErrorMessage(Object error) {
    if (error is _ImportBackendException) {
      final code = error.code?.toUpperCase();
      if (code == 'UNAUTHORIZED' ||
          error.status == 401 ||
          error.status == 403) {
        return 'Your session expired while importing. Please sign in again and retry.';
      }
      if (code == 'SERVER_ERROR') {
        return 'We could not finish importing right now. Please try again in a moment.';
      }
      if (code == 'VALIDATION_ERROR' || error.status == 400) {
        return 'Some rows could not be imported. Please review your file and try again.';
      }
      return 'We imported what we could, but some rows could not be saved. Please review and try again.';
    }

    final message = error.toString().toLowerCase();

    if (message.contains('unauthorized') || message.contains('401')) {
      return 'Your session expired while importing. Please sign in again and retry.';
    }

    if (message.contains('timeout') ||
        message.contains('timed out') ||
        message.contains('gateway')) {
      return 'Import is taking longer than expected. Please retry in a moment.';
    }

    if (message.contains('network') ||
        message.contains('socket') ||
        message.contains('connection')) {
      return 'Your connection was interrupted during import. Please check your internet and try again.';
    }

    return 'We could not finish importing all rows. Please try again.';
  }

  bool _isRetryableBatchFailure({
    required Object? error,
    required int? status,
  }) {
    if (status != null) {
      if (status == 408 || status == 429) return true;
      if (status >= 500) return true;
    }

    if (error == null) return false;

    final message = error.toString().toLowerCase();
    return message.contains('timeout') ||
        message.contains('timed out') ||
        message.contains('gateway') ||
        message.contains('network') ||
        message.contains('socket') ||
        message.contains('connection') ||
        message.contains('runmicrotasks');
  }

  String _buildImportProgressMessage({
    required String message,
    required int currentItem,
    required int totalItems,
  }) {
    final normalizedCurrent = currentItem < 0
        ? 0
        : (currentItem > totalItems ? totalItems : currentItem);
    return formatStreamingProgressMessage(
      message,
      currentItem: normalizedCurrent,
      totalItems: totalItems,
    );
  }

  String _createImportDebugTraceId(String userId) {
    final suffix = userId.length >= 8 ? userId.substring(0, 8) : userId;
    return 'import-${DateTime.now().millisecondsSinceEpoch}-$suffix';
  }

  Future<dynamic> _invokeSaveTransactionsBatchWithRetry({
    required Map<String, dynamic> body,
    int maxAttempts = 3,
  }) async {
    Object? lastError;
    int? lastStatus;

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        final response = await supabase.functions.invoke(
          'save-transactions-batch',
          body: body,
        );

        lastStatus = response.status;
        final data = response.data;

        final shouldRetry = _isRetryableBatchFailure(
          error: null,
          status: response.status,
        );
        if (shouldRetry && attempt < maxAttempts) {
          await Future<void>.delayed(Duration(milliseconds: 350 * attempt));
          continue;
        }

        return data;
      } catch (error) {
        lastError = error;
        final shouldRetry = _isRetryableBatchFailure(
          error: error,
          status: null,
        );
        if (shouldRetry && attempt < maxAttempts) {
          await Future<void>.delayed(Duration(milliseconds: 350 * attempt));
          continue;
        }
        rethrow;
      }
    }

    if (lastError != null) {
      throw lastError;
    }

    throw Exception(
      'save-transactions-batch failed after retries (status: ${lastStatus ?? 'unknown'})',
    );
  }

  Future<dynamic> _streamSaveTransactionsBatch({
    required Map<String, dynamic> body,
    required void Function(StreamingProgressEvent event) onProgress,
    int maxAttempts = 2,
  }) async {
    final session = supabase.auth.currentSession;
    if (session == null) {
      throw Exception('No auth session');
    }

    final supabaseUrl = Constants.supabaseUrl;
    if (supabaseUrl.isEmpty) {
      return _invokeSaveTransactionsBatchWithRetry(body: body);
    }

    Object? lastError;

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      var receivedAnyEvent = false;
      try {
        final sseUrl = Uri.parse(
          '$supabaseUrl/functions/v1/save-transactions-batch?stream=true',
        );
        Map<String, dynamic>? responseData;

        await for (final event in SSEService.streamRequest(
          url: sseUrl,
          body: body,
          headers: <String, String>{
            'Authorization': 'Bearer ${session.accessToken}',
          },
          timeout: const Duration(minutes: 10),
        )) {
          receivedAnyEvent = true;

          if (event.event == 'progress' && event.data is Map<String, dynamic>) {
            onProgress(
              StreamingProgressEvent.fromJson(
                Map<String, dynamic>.from(event.data as Map),
              ),
            );
            continue;
          }

          if (event.event == 'complete' && event.data is Map<String, dynamic>) {
            responseData = Map<String, dynamic>.from(event.data as Map);
            continue;
          }

          if (event.event == 'error') {
            if (event.data is Map<String, dynamic>) {
              final data = Map<String, dynamic>.from(event.data as Map);
              throw _ImportBackendException(
                data['error']?.toString() ??
                    'Failed to save imported transactions',
                code: data['code']?.toString(),
                status: (data['status'] as num?)?.toInt(),
              );
            }
            throw Exception(
              event.data?.toString() ?? 'Failed to save imported transactions',
            );
          }
        }

        if (responseData != null) {
          return responseData;
        }

        if (receivedAnyEvent) {
          return _invokeSaveTransactionsBatchWithRetry(body: body);
        }

        throw Exception(
          'We received an unexpected response while saving your import.',
        );
      } catch (error) {
        lastError = error;
        final status = error is _ImportBackendException ? error.status : null;
        final shouldConfirmWithDirectInvoke = receivedAnyEvent &&
            error is! _ImportBackendException &&
            _isRetryableBatchFailure(error: error, status: status);
        if (shouldConfirmWithDirectInvoke) {
          return _invokeSaveTransactionsBatchWithRetry(body: body);
        }
        final shouldRetry = !receivedAnyEvent &&
            _isRetryableBatchFailure(error: error, status: status);
        if (shouldRetry && attempt < maxAttempts) {
          await Future<void>.delayed(Duration(milliseconds: 350 * attempt));
          continue;
        }
        rethrow;
      }
    }

    if (lastError != null) {
      throw lastError;
    }

    throw Exception('save-transactions-batch streaming failed unexpectedly');
  }

  ({int succeeded, int failed, int skipped, String? errorMessage})
      _countChunkResults({
    required dynamic data,
    required int expectedCount,
  }) {
    final counted = countImportBatchResults(
      data: data,
      expectedCount: expectedCount,
    );
    return (
      succeeded: counted.succeeded,
      failed: counted.failed,
      skipped: counted.skipped,
      errorMessage: counted.errorMessage,
    );
  }

  Future<ImportTable> _analyzePdfToImportTable({
    required Uint8List bytes,
    required String filename,
  }) async {
    final actor = _ref.read(authProvider).uid;
    if (actor.isEmpty) throw Exception('User not authenticated');
    final keepAlive = _ref.keepAlive();
    final owner = _ref.read(aiBackgroundExecutionProvider);
    final locale = resolveSupportedAppLocale(_ref.read(localeProvider));
    final messages = aiExecutionMessages(lookupAppLocalizations(locale));
    final lease = await owner.start('import-pdf:$actor',
        userId: actor, messages: messages);
    var outcome = AiExecutionOutcome.paused;
    try {
      if (!mounted || _ref.read(authProvider).uid != actor) {
        throw StateError(messages['paused']!);
      }
      final table = await lease.untilInterrupted(_readPdfAnalysis(
          bytes: bytes,
          filename: filename,
          isActive: () => !lease.isInterrupted));
      if (!mounted || _ref.read(authProvider).uid != actor) {
        throw StateError(messages['paused']!);
      }
      // Import remains a preview workflow; analysis never auto-confirms rows.
      outcome = AiExecutionOutcome.review;
      return table;
    } finally {
      if (lease.isCancelled) outcome = AiExecutionOutcome.cancelled;
      await owner.finish(lease, outcome);
      keepAlive.close();
    }
  }

  Future<ImportTable> _readPdfAnalysis(
      {required Uint8List bytes,
      required String filename,
      required bool Function() isActive}) async {
    final authUser = _ref.read(authProvider);
    bool ownsAnalysis() =>
        mounted && isActive() && _ref.read(authProvider).uid == authUser.uid;
    if (authUser.isEmpty || authUser.uid.isEmpty) {
      throw Exception('User not authenticated');
    }

    final session = supabase.auth.currentSession;
    if (session == null) {
      throw Exception('No auth session');
    }

    final now = DateTime.now();
    final dateOnly = DateFormat('yyyy-MM-dd').format(now);
    final base64Data = base64Encode(bytes);

    final filterState = _ref.read(homeFilterProvider);
    final selectedCurrency = filterState.selectedCurrency;

    final language = _resolveLanguageTag();

    final body = <String, dynamic>{
      'userId': authUser.uid,
      'date': dateOnly,
      'typeHint': 'mixed',
      'language': language,
      'attachments': [
        {
          'filename': filename,
          'contentType': 'application/pdf',
          'data': base64Data,
        },
      ],
      if (selectedCurrency != null && selectedCurrency.isNotEmpty)
        'currency': selectedCurrency.toUpperCase(),
    };

    Map<String, dynamic>? responseData;

    final supabaseUrl = Constants.supabaseUrl;
    if (supabaseUrl.isNotEmpty) {
      var streamReportedBackendError = false;
      try {
        final sseUrl =
            Uri.parse('$supabaseUrl/functions/v1/analyze-expense?stream=true');
        state = state.copyWith(parsingStatusMessage: 'Analyzing PDF...');
        await for (final event in SSEService.streamRequest(
          url: sseUrl,
          body: body,
          headers: <String, String>{
            'Authorization': 'Bearer ${session.accessToken}',
          },
          timeout: const Duration(minutes: 4),
        )) {
          if (!ownsAnalysis()) throw const AiExecutionInterrupted();
          if (event.event == 'progress' && event.data is Map<String, dynamic>) {
            final progress = AnalysisProgressEvent.fromJson(
              event.data as Map<String, dynamic>,
            );
            state = state.copyWith(
              parsingStatusMessage: progress.displayMessage,
            );
          }

          if (event.event == 'complete' && event.data is Map<String, dynamic>) {
            responseData = event.data as Map<String, dynamic>;
          } else if (event.event == 'error') {
            streamReportedBackendError = true;
            if (event.data is Map<String, dynamic>) {
              final data = event.data as Map<String, dynamic>;
              throw _ImportBackendException(
                data['error']?.toString() ?? 'Failed to analyze PDF',
                code: data['code']?.toString(),
                status: (data['status'] as num?)?.toInt(),
              );
            }
            throw _ImportBackendException(event.data.toString());
          }
        }
      } catch (error) {
        if (error is AiExecutionInterrupted || !ownsAnalysis()) rethrow;
        if (streamReportedBackendError) {
          rethrow;
        }
        responseData = null;
      }
    }

    if (responseData == null) {
      if (!ownsAnalysis()) throw const AiExecutionInterrupted();
      state = state.copyWith(
        parsingStatusMessage: 'Finalizing PDF analysis...',
      );
      final response = await supabase.functions.invoke(
        'analyze-expense',
        body: body,
        headers: <String, String>{
          'Authorization': 'Bearer ${session.accessToken}',
        },
      );
      final data = response.data;
      if (data is! Map<String, dynamic>) {
        throw Exception('Unexpected response from analyze-expense');
      }
      responseData = data;
    }

    if (!ownsAnalysis()) throw const AiExecutionInterrupted();
    if (responseData['success'] != true) {
      throw _ImportBackendException(
        responseData['error']?.toString() ?? 'Failed to analyze PDF',
        code: responseData['code']?.toString(),
        status: (responseData['status'] as num?)?.toInt(),
      );
    }

    final resultData = responseData['data'];
    final items = resultData is Map ? resultData['items'] : null;
    if (items is! List) {
      throw Exception('No items extracted');
    }

    return analyzedItemsToImportTable(items);
  }

  String _resolveLanguageTag() {
    final selected = _ref.read(localeProvider);
    final locale =
        selected ?? WidgetsBinding.instance.platformDispatcher.locale;
    final languageCode = locale.languageCode;
    final country = (locale.countryCode ?? '').trim();
    if (country.isEmpty) return languageCode;
    return '$languageCode-${country.toUpperCase()}';
  }

  void setStep(ImportStep step) {
    state = state.copyWith(step: step);
  }

  /// Navigate back to the map-columns step. Used when the mapping step was
  /// auto-skipped and the user wants to review/adjust column assignments.
  void goBackToMapColumns() {
    state = state.copyWith(
      step: ImportStep.mapColumns,
      didAutoSkipMapping: false,
    );
  }

  void updateMapping(ImportField field, int? columnIndex) {
    final current = state.mapping;
    var table = state.table;
    if (current == null || table == null) return;

    if (field == ImportField.merchant &&
        current.fieldToColumnIndex[field] != columnIndex &&
        table.merchantAutoResolutionBlockedRowIndices.isNotEmpty) {
      table = ImportTable(
        headers: table.headers,
        rows: table.rows,
        detectedDelimiter: table.detectedDelimiter,
        formatHint: table.formatHint,
        numericCells: table.numericCells,
      );
    }
    final newMapping = current.copyWithField(field, columnIndex);
    final parsedRows = _parseAndDedupe(table, newMapping);
    _publish(state.copyWith(
        table: table, mapping: newMapping, parsedRows: parsedRows));
  }

  void toggleSplitDebitCredit(bool value) {
    final current = state.mapping;
    final table = state.table;
    if (current == null || table == null) return;

    final newMapping = current.copyWithSplitDebitCredit(value);
    final parsedRows = _parseAndDedupe(table, newMapping);
    _publish(state.copyWith(mapping: newMapping, parsedRows: parsedRows));
  }

  /// Switch to a different sheet in a multi-sheet Excel file.
  void selectSheet(int sheetIndex) {
    final sheets = state.availableSheets;
    if (sheetIndex < 0 || sheetIndex >= sheets.length) return;

    final table = sheets[sheetIndex].table;
    final sampleRows =
        table.rows.length > 10 ? table.rows.sublist(0, 10) : table.rows;
    final mappingResult = autoMapFieldsWithConfidence(
      table.headers,
      sampleRows: sampleRows,
    );
    final parsedRows = _parseAndDedupe(
      table,
      mappingResult.mapping,
      deletedRowIndices: const {},
      nonRecurringRowIndices: const {},
    );

    // Another sheet: no duplicate in it has been shown yet.
    _keptDuplicateRows = null;
    _publish(state.copyWith(
      selectedSheetIndex: sheetIndex,
      table: table,
      mapping: mappingResult.mapping,
      mappingResult: mappingResult,
      parsedRows: parsedRows,
      clearDeletedRowIndices: true,
      clearNonRecurringRowIndices: true,
    ));
  }

  void setSkipDuplicates(bool value) {
    // Importing duplicates is a choice made on the final marking only.
    if (!value && state.isCheckingDuplicates) return;
    _keptDuplicateRows = value
        ? null
        : {
            for (final row in state.parsedRows)
              if (row.isDuplicate) row.index,
          };
    state = state.copyWith(skipDuplicates: value);
  }

  void setTargetWallet({String? householdId, required bool isPortfolio}) {
    final trimmed = householdId?.trim();
    final normalized = trimmed != null && trimmed.isNotEmpty ? trimmed : null;
    final previous = state.targetHouseholdId?.trim();
    final previousTarget =
        previous == null || previous.isEmpty ? null : previous;
    if (normalized != previousTarget) {
      // A new target reads its existing rows again.
      _forgetExistingRows();
    }
    final updatedRows = _markRows(
      _retargetCurrencyMarkerRows(state.parsedRows, accountCurrency: null),
      householdId: normalized,
      targetAccountId: null,
    );
    _publish(state.copyWith(
      targetHouseholdId: normalized,
      targetIsPortfolio: normalized == null ? false : isPortfolio,
      clearTargetHouseholdId: normalized == null,
      clearTargetAccountId: true,
      clearTargetAccountCurrency: true,
      parsedRows: updatedRows,
    ));
    if (normalized != null) {
      _prefetchHouseholdExpensesForDedupe(normalized);
    }
  }

  void setTargetFinancialWallet(
    String? accountId, {
    String? currency,
  }) {
    final normalized =
        (accountId?.trim().isEmpty ?? true) ? null : accountId!.trim();
    final normalizedCurrency = currency?.trim().toUpperCase();
    final updatedRows = _markRows(
      _retargetCurrencyMarkerRows(state.parsedRows,
          accountCurrency: normalized == null ? null : normalizedCurrency),
      householdId: state.targetHouseholdId,
      targetAccountId: normalized,
    );
    _publish(state.copyWith(
      targetAccountId: normalized,
      targetAccountCurrency: normalizedCurrency,
      clearTargetAccountId: normalized == null,
      clearTargetAccountCurrency:
          normalized == null || normalizedCurrency == null,
      parsedRows: updatedRows,
    ));
    final householdId = state.targetHouseholdId;
    if (householdId != null && householdId.isNotEmpty) {
      _prefetchHouseholdExpensesForDedupe(householdId);
    }
  }

  Future<String?> createWalletForTarget({
    required String name,
    required String icon,
    required String color,
    required String currency,
    required int openingBalanceCents,
    required int? goalAmountCents,
    required bool isDefault,
  }) async {
    final targetHouseholdId = state.targetHouseholdId;
    final body = {
      'name': name,
      'icon': icon,
      'color': color,
      'currency': currency.trim().toUpperCase(),
      'openingBalanceCents': openingBalanceCents,
      'goalAmountCents': goalAmountCents,
      'isDefault': isDefault,
      if (targetHouseholdId != null && targetHouseholdId.isNotEmpty)
        'householdId': targetHouseholdId,
    };
    final wallet = jsonEncode(body);
    final clientMutationId =
        _walletCreateIds.putIfAbsent(wallet, () => const Uuid().v4());
    final response = await supabase.functions.invoke(
      'save-wallet',
      body: {...body, 'clientMutationId': clientMutationId},
    );

    final payload = response.data as Map<String, dynamic>?;
    if (payload == null || payload['success'] != true) {
      final message =
          payload?['error']?.toString() ?? 'Failed to create wallet';
      throw Exception(message);
    }
    // Creating the same wallet again from here on is a new wallet.
    _walletCreateIds.removeWhere((_, id) => id == clientMutationId);

    final accountData = payload['data'] as Map<String, dynamic>?;
    final accountId = (accountData?['id'] as String?)?.trim();

    _ref.invalidate(walletsByHouseholdIdProvider(targetHouseholdId));
    _ref.invalidate(
        shortcutDestinationWalletsByHouseholdIdProvider(targetHouseholdId));
    _ref.invalidate(
      walletsByCurrencyProvider(
        WalletsCurrencyQuery(
          householdId: targetHouseholdId,
          currency: currency,
        ),
      ),
    );

    if (accountId != null && accountId.isNotEmpty) {
      state = state.copyWith(
        targetAccountId: accountId,
        targetAccountCurrency: currency.trim().toUpperCase(),
      );
      return accountId;
    }

    return null;
  }

  void resetAfterImport() {
    // The import added rows; the next file must be compared against them.
    _forgetExistingRows();
    state = _initialStateForTarget(
      householdId: state.targetHouseholdId,
      isPortfolio: state.targetIsPortfolio,
      accountId: state.targetAccountId,
      accountCurrency: state.targetAccountCurrency,
    );
  }

  void updateParsedRow(ImportParsedRow updated) {
    final rows = [...state.parsedRows];
    final pos = rows.indexWhere((r) => r.index == updated.index);
    if (pos < 0) return;
    if ((updated.merchant ?? '').trim() != (rows[pos].merchant ?? '').trim()) {
      updated = updated.copyWith(merchantAutoResolutionBlocked: false);
    }
    if (updated.currency != rows[pos].currency) {
      // The currency the user picked no longer follows a marker.
      updated = updated.copyWith(currencyMarker: null);
    }
    rows[pos] = applyImportDefaults(updated, _fallbackImportCurrency());
    final deduped = _markRows(
      rows,
      householdId: state.targetHouseholdId,
      targetAccountId: state.targetAccountId,
    );
    final table = state.table;
    final updatedTable = table != null &&
            !updated.merchantAutoResolutionBlocked &&
            table.merchantAutoResolutionBlockedRowIndices
                .contains(updated.index)
        ? ImportTable(
            headers: table.headers,
            rows: table.rows,
            detectedDelimiter: table.detectedDelimiter,
            formatHint: table.formatHint,
            numericCells: table.numericCells,
            merchantAutoResolutionBlockedRowIndices: Set<int>.unmodifiable(
              table.merchantAutoResolutionBlockedRowIndices
                  .where((index) => index != updated.index),
            ),
          )
        : table;
    _publish(state.copyWith(table: updatedTable, parsedRows: deduped));
  }

  void deleteParsedRow(int index) {
    final rows = [...state.parsedRows];
    if (!rows.any((r) => r.index == index)) return;
    final updatedRows = rows.where((r) => r.index != index).toList();
    final deduped = _markRows(
      updatedRows,
      householdId: state.targetHouseholdId,
      targetAccountId: state.targetAccountId,
    );

    final deleted = {...state.deletedRowIndices, index};
    _publish(state.copyWith(parsedRows: deduped, deletedRowIndices: deleted));
  }

  void releaseRecurringSeries(int rowIndex) {
    ImportParsedRow? selectedRow;
    for (final row in state.parsedRows) {
      if (row.index == rowIndex && row.isRecurring) {
        selectedRow = row;
        break;
      }
    }
    if (selectedRow == null) return;
    final selected = selectedRow;

    final seriesKey = selected.recurringSeriesKey;
    final releasedIndices = state.parsedRows
        .where(
          (row) =>
              row.isRecurring &&
              (seriesKey == null
                  ? row.index == selected.index
                  : row.recurringSeriesKey == seriesKey),
        )
        .map((row) => row.index)
        .toSet();
    if (releasedIndices.isEmpty) return;

    final nonRecurringRowIndices = {
      ...state.nonRecurringRowIndices,
      ...releasedIndices,
    };
    _publish(state.copyWith(
      nonRecurringRowIndices: nonRecurringRowIndices,
      parsedRows: _markRows(
        state.parsedRows,
        householdId: state.targetHouseholdId,
        targetAccountId: state.targetAccountId,
        nonRecurringRowIndices: nonRecurringRowIndices,
      ),
    ));
  }

  /// Apply a new category to all parsed rows that currently have [fromCategory].
  /// This is used when the user edits one row's category and wants to apply
  /// the same change to all matching rows in the import.
  void applyCategoryToAllRows(String fromCategory, String toCategory) {
    final normalizedFrom = (fromCategory.trim().isEmpty)
        ? 'uncategorized'
        : fromCategory.trim().toLowerCase();
    final normalizedTo =
        (toCategory.trim().isEmpty) ? 'uncategorized' : toCategory.trim();

    if (normalizedFrom == normalizedTo) return;

    final rows = [...state.parsedRows];
    var changedCount = 0;

    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final rowCategory = (row.category?.trim().isEmpty ?? true)
          ? 'uncategorized'
          : row.category!.trim().toLowerCase();
      if (rowCategory == normalizedFrom) {
        rows[i] = row.copyWith(category: normalizedTo);
        changedCount++;
      }
    }

    if (changedCount == 0) return;

    final deduped = _markRows(
      rows,
      householdId: state.targetHouseholdId,
      targetAccountId: state.targetAccountId,
    );
    _publish(state.copyWith(parsedRows: deduped));
  }

  Future<void> importRows() async {
    final table = state.table;
    final mapping = state.mapping;
    if (table == null || mapping == null) return;
    if (state.isImporting) return;

    final authUser = _ref.read(authProvider);
    if (authUser.isEmpty || authUser.uid.isEmpty) {
      state = state.copyWith(
        errorMessage: 'Please sign in again, then try importing your file.',
      );
      return;
    }

    // What the preview showed when the user confirmed.
    final shownRows = state.parsedRows;
    state = state.copyWith(
      isImporting: true,
      importedCount: 0,
      failedCount: 0,
      groupedCount: 0,
      clearImportStatusMessage: true,
      clearErrorMessage: true,
    );

    // No row is sent before its duplicate check is final and, in the
    // Personal Space, before recurring series are inferred from its history.
    await _settleExistingRows();
    if (!mounted) return;

    final defaultCurrency = _fallbackImportCurrency();
    final targetHouseholdId = state.targetHouseholdId;
    final targetIsPortfolio = state.targetIsPortfolio;
    final selectedAccountId = state.targetAccountId?.trim();
    final selectedAccountCurrency = state.targetAccountCurrency;

    // With duplicates skipped, every row is sent and the server skips the
    // rows stored before, per occurrence (the marking here is a preview).
    // Importing duplicates sends only the duplicates the user saw.
    final plan = prepareImportTransactions(
        state.skipDuplicates ? _rowsForServer() : _rowsToImport(shownRows),
        skipDuplicates: false,
        defaultCurrency: defaultCurrency,
        selectedAccountId: selectedAccountId,
        selectedAccountCurrency: selectedAccountCurrency);
    final transactions = groupImportTransactions(plan.transactions);
    final preFilterFailed = plan.invalid;
    if (transactions.isEmpty) {
      state = state.copyWith(
        isImporting: false,
        importedCount: 0,
        failedCount: preFilterFailed,
        groupedCount: plan.grouped,
        step: ImportStep.preview,
        clearImportStatusMessage: true,
        errorMessage: preFilterFailed > 0
            ? 'We could not import any rows from this file. Please review and fix the highlighted rows, then try again.'
            : 'There is nothing new to import. All selected rows are duplicates.',
      );
      return;
    }

    final totalTransactions = transactions.length;
    final debugTraceId = _createImportDebugTraceId(authUser.uid);

    state = state.copyWith(
      importStatusMessage: _buildImportProgressMessage(
        message: 'Preparing import...',
        currentItem: 0,
        totalItems: totalTransactions,
      ),
    );

    // 3. Chunk into manageable batches and call save-transactions-batch.
    int totalSucceeded = 0;
    int totalFailed = preFilterFailed;
    int totalSkipped = 0;
    String? firstBatchFailureMessage;
    String? alreadySavedMessage;

    try {
      for (var offset = 0, end = 0;
          offset < transactions.length;
          offset = end) {
        // A group of rows that could be the same transaction larger than a
        // batch is sent whole, up to what the server accepts.
        end = importBatchEnd(transactions, offset, _batchSize,
            limit: maxImportRequestSize);
        final chunk = transactions.sublist(offset, end);

        final body = <String, dynamic>{
          'userId': authUser.uid,
          'debugTraceId': '$debugTraceId:$offset-$end',
          'manualImportMode': true,
          'progressOffset': offset,
          'progressTotal': totalTransactions,
          'skipSemanticDuplicates': state.skipDuplicates,
          'transactions': chunk,
          if (targetHouseholdId != null && targetHouseholdId.isNotEmpty)
            'householdId': targetHouseholdId,
          if (targetHouseholdId != null && targetHouseholdId.isNotEmpty)
            'isPortfolio': targetIsPortfolio,
        };

        try {
          final data = await _streamSaveTransactionsBatch(
            body: body,
            onProgress: (event) {
              state = state.copyWith(
                importStatusMessage: event.displayMessage,
              );
            },
          );
          final counted = _countChunkResults(
            data: data,
            expectedCount: chunk.length,
          );

          totalSucceeded += counted.succeeded;
          totalFailed += counted.failed;
          totalSkipped += counted.skipped;
          firstBatchFailureMessage ??= counted.errorMessage;
        } catch (error) {
          if (_isSavedNotAccessible(error)) {
            // An earlier attempt of this request stored every row before the
            // user left the Space: saved, so never sent again.
            totalSucceeded += chunk.length;
            alreadySavedMessage = _l10n.spaceSaveAlreadySavedMessage;
          } else {
            totalFailed += chunk.length;
            final held = await _holdIfSpaceRefused(error, body);
            firstBatchFailureMessage ??= held
                ? _l10n.spaceAccessSaveHeldMessage
                : _toImportSaveErrorMessage(error);
          }
        }

        // Update progress after each batch for real-time UI feedback.
        state = state.copyWith(
          importedCount: totalSucceeded,
          failedCount: totalFailed,
          importStatusMessage: _buildImportProgressMessage(
            message: 'Saving transactions...',
            currentItem: totalSucceeded + totalFailed + totalSkipped,
            totalItems: totalTransactions,
          ),
        );
      }
    } catch (error) {
      firstBatchFailureMessage ??= _toImportSaveErrorMessage(error);
    }

    state = state.copyWith(
      isImporting: false,
      importedCount: totalSucceeded,
      failedCount: totalFailed,
      groupedCount: plan.grouped,
      step: ImportStep.preview,
      clearImportStatusMessage: true,
      errorMessage: firstBatchFailureMessage ?? alreadySavedMessage,
    );
  }

  AppLocalizations get _l10n => lookupAppLocalizations(
      resolveSupportedAppLocale(_ref.read(localeProvider)));

  ({int? status, Object? code}) _reply(Object error) => switch (error) {
        _ImportBackendException(:final status, :final code) => (
            status: status,
            code: code
          ),
        FunctionException(:final status, details: {'code': final code}) => (
            status: status,
            code: code
          ),
        _ => (status: null, code: null),
      };

  /// The user left the Space: nothing of this batch was reported saved. The
  /// wizard closes after an import, so the batch is kept in the outbox for
  /// the user to save to Personal or discard.
  Future<bool> _holdIfSpaceRefused(
      Object error, Map<String, dynamic> body) async {
    final reply = _reply(error);
    if (!isSpaceAccessSaveRefusal(
        reply.status ?? 0, reply.code?.toString(), body)) {
      return false;
    }
    try {
      final database = await _ref.read(localDatabaseProvider.future);
      await database.holdImportBatch(
          requestBody: body, reason: spaceAccessRevokedCode);
      return true;
    } catch (_) {
      return false;
    }
  }

  bool _isSavedNotAccessible(Object error) {
    final reply = _reply(error);
    return isSavedNotAccessibleReply(reply.status, reply.code);
  }

  List<ImportParsedRow> _parseRows(ImportTable table, ImportMapping mapping,
      {Set<int>? deletedRowIndices}) {
    return parseImportTableRows(table, mapping,
        defaultCurrency: _fallbackImportCurrency(),
        accountCurrency:
            state.targetAccountId == null ? null : state.targetAccountCurrency,
        deletedRowIndices: deletedRowIndices ?? state.deletedRowIndices);
  }

  List<ImportParsedRow> _parseAndDedupe(
      ImportTable table, ImportMapping mapping,
      {Set<int>? deletedRowIndices, Set<int>? nonRecurringRowIndices}) {
    return _markRows(
      _parseRows(table, mapping, deletedRowIndices: deletedRowIndices),
      householdId: state.targetHouseholdId,
      targetAccountId: state.targetAccountId,
      nonRecurringRowIndices: nonRecurringRowIndices,
    );
  }

  /// Marks duplicates against the rows known for the target Space and, once
  /// the history recurring series come from is known, infers those series.
  List<ImportParsedRow> _markRows(
    List<ImportParsedRow> rows, {
    required String? householdId,
    required String? targetAccountId,
    Set<int>? nonRecurringRowIndices,
  }) {
    final target = _normalizedHouseholdId(householdId);
    final duplicateCandidates = _duplicateCandidatesFor(target);
    final history = _recurringHistoryFor(target);
    if (history == null) {
      // Recurring series wait for the Personal Space history. Duplicates
      // do not need it.
      return markDuplicates(rows, duplicateCandidates,
          targetAccountId: targetAccountId);
    }
    return inferAndDedupeImportRows(rows, history,
        duplicateCandidates: duplicateCandidates,
        targetAccountId: targetAccountId,
        nonRecurringRowIndices:
            nonRecurringRowIndices ?? state.nonRecurringRowIndices);
  }

  /// Publishes [next]. Until its rows are compared against the Space's rows
  /// for their dates it is marked as checking and that read runs; after
  /// that, the Personal Space history is read for recurring series.
  void _publish(ImportWizardState next) {
    final range =
        _comparisonRangeNeeded(next.parsedRows, next.targetHouseholdId);
    state = _honourDuplicateChoice(
      next.copyWith(isCheckingDuplicates: range != null),
    );
    if (range != null) {
      unawaited(_loadComparisonRows(range).then((loaded) {
        if (loaded && mounted) _remarkRows();
      }));
    } else if (_targetIsPersonal &&
        state.parsedRows.isNotEmpty &&
        _personalHistory == null) {
      unawaited(_loadPersonalHistory());
    }
  }

  void _remarkRows() {
    _publish(state.copyWith(
      parsedRows: _markRows(
        state.parsedRows,
        householdId: state.targetHouseholdId,
        targetAccountId: state.targetAccountId,
      ),
    ));
  }

  /// Duplicates are imported only by a choice made on the marking the user
  /// saw. When a row not shown as a duplicate at that choice becomes one,
  /// duplicates are skipped again until the user chooses again.
  ImportWizardState _honourDuplicateChoice(ImportWizardState next) {
    if (next.skipDuplicates) return next;
    final kept = _keptDuplicateRows ?? const <int>{};
    final hasUnseenDuplicate = next.parsedRows
        .any((row) => row.isDuplicate && !kept.contains(row.index));
    if (!hasUnseenDuplicate) return next;
    _keptDuplicateRows = null;
    return next.copyWith(skipDuplicates: true);
  }

  /// Waits until the duplicate marking is final and, in the Personal Space,
  /// until recurring series are inferred from its history.
  Future<void> _settleExistingRows() async {
    var range =
        _comparisonRangeNeeded(state.parsedRows, state.targetHouseholdId);
    while (range != null) {
      if (await _loadComparisonRows(range) && mounted) _remarkRows();
      if (!mounted) return;
      range = _comparisonRangeNeeded(state.parsedRows, state.targetHouseholdId);
    }
    if (_targetIsPersonal) await _loadPersonalHistory();
  }

  /// The rows marked once more against the rows read. A row the preview
  /// showed as a duplicate stays one. A duplicate the preview did not show
  /// is left out: only a duplicate the user saw can be imported.
  List<ImportParsedRow> _rowsToImport(List<ImportParsedRow> shownRows) {
    final shownDuplicates = {
      for (final row in shownRows)
        if (row.isDuplicate) row.index: row.duplicateReason,
    };
    final marked = markDuplicates(
      state.parsedRows,
      _duplicateCandidatesFor(_normalizedHouseholdId(state.targetHouseholdId)),
      targetAccountId: state.targetAccountId,
    );
    final rows = <ImportParsedRow>[];
    for (final row in marked) {
      final shownReason = shownDuplicates[row.index];
      if (shownReason == null) {
        if (!row.isDuplicate) rows.add(row);
      } else if (row.isDuplicate) {
        rows.add(row);
      } else {
        rows.add(row.copyWith(isDuplicate: true, duplicateReason: shownReason));
      }
    }
    return rows;
  }

  /// Every row known so far that an imported row can duplicate: this
  /// device's pending rows, the rows read for the file's dates and, in a
  /// shared Space, the rows its transaction list holds.
  /// The rows sent when the server decides stored duplicates: all of them
  /// except one per transaction only pending on this device (written here,
  /// not yet on the server), which syncs by itself.
  List<ImportParsedRow> _rowsForServer() {
    final target = _normalizedHouseholdId(state.targetHouseholdId);
    final loaded = _comparisonRows;
    final queued = loaded != null && loaded.range.householdId == target
        ? loaded.queued
        : const <String>{};
    final pending = [
      ..._pendingRowsFor(target),
      if (loaded != null && loaded.range.householdId == target)
        for (final row in loaded.rows)
          if (queued.contains(row.id)) row,
    ];
    final pendingIds = {for (final row in pending) row.id};
    return withoutPendingMatches(
      state.parsedRows,
      pending: pending,
      synced: [
        for (final row in _duplicateCandidatesFor(target))
          if (!pendingIds.contains(row.id)) row,
      ],
      targetAccountId: state.targetAccountId,
    );
  }

  List<ExpenseEntry> _duplicateCandidatesFor(String? householdId) {
    final loaded = _comparisonRows;
    final stored = loaded != null && loaded.range.householdId == householdId
        ? loaded.rows
        : const <ExpenseEntry>[];
    final known = _preferById(_pendingRowsFor(householdId), stored);
    if (householdId == null) return known;
    return _preferById(known, _cachedHouseholdRows(householdId) ?? const []);
  }

  /// The rows recurring series are inferred from: a shared Space's
  /// transaction list (or, while it is empty, its pending rows), or the
  /// Personal Space history. Null until that history is read.
  List<ExpenseEntry>? _recurringHistoryFor(String? householdId) {
    if (householdId != null) {
      final cached = _cachedHouseholdRows(householdId);
      if (cached != null && cached.isNotEmpty) return cached;
      return _pendingRowsFor(householdId);
    }
    final history = _personalHistory;
    if (history == null) return null;
    return _preferById(_pendingRowsFor(null), history);
  }

  /// Rows this device wrote that SQLite may not hold yet.
  List<ExpenseEntry> _pendingRowsFor(String? householdId) {
    return _ref
        .read(analyticsProvider)
        .pendingExpenses
        .where(
          (expense) => householdId == null
              ? (expense.householdId?.isEmpty ?? true)
              : expense.householdId == householdId,
        )
        .toList();
  }

  List<ExpenseEntry>? _cachedHouseholdRows(String householdId) {
    return _ref
        .read(
          cachedHouseholdExpensesProvider(
            HouseholdExpensesParams(householdId: householdId),
          ),
        )
        .valueOrNull;
  }

  static List<ExpenseEntry> _preferById(
    List<ExpenseEntry> preferred,
    List<ExpenseEntry> others,
  ) {
    if (preferred.isEmpty) return others;
    final ids = {for (final expense in preferred) expense.id};
    return [
      ...preferred,
      for (final expense in others)
        if (!ids.contains(expense.id)) expense,
    ];
  }

  static String? _normalizedHouseholdId(String? householdId) {
    final trimmed = householdId?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  bool get _targetIsPersonal => state.targetHouseholdId?.isEmpty ?? true;

  /// The dates the rows still have to be compared over, or null when the
  /// rows read so far cover them. The duplicate key includes the date, so
  /// only the Space's rows dated from the rows' first to last date can match.
  _DuplicateRange? _comparisonRangeNeeded(
    List<ImportParsedRow> rows,
    String? householdId,
  ) {
    DateTime? first;
    DateTime? last;
    for (final row in rows) {
      final date = row.date;
      if (date == null) continue;
      final day = DateTime(date.year, date.month, date.day);
      if (first == null || day.isBefore(first)) first = day;
      if (last == null || day.isAfter(last)) last = day;
    }
    if (first == null || last == null) return null;
    final needed = (
      householdId: _normalizedHouseholdId(householdId),
      first: first,
      last: last,
    );
    final loaded = _comparisonRows?.range;
    final isCovered = loaded != null &&
        loaded.householdId == needed.householdId &&
        !needed.first.isBefore(loaded.first) &&
        !needed.last.isAfter(loaded.last);
    return isCovered ? null : needed;
  }

  /// Reads the Space's rows dated within [range] from SQLite. True when they
  /// are now the rows duplicates are marked against; false when a newer read
  /// or a new target replaced this one.
  Future<bool> _loadComparisonRows(_DuplicateRange range) {
    final current = _comparisonLoad;
    if (current != null && current.range == range) return current.done;
    final load = _ComparisonLoad(range);
    _comparisonLoad = load;
    return load.done = () async {
      var rows = const <ExpenseEntry>[];
      var queued = const <String>{};
      try {
        final userId = _ref.read(authProvider).uid;
        if (userId.isNotEmpty) {
          final existing = _ref.read(importExistingRowsProvider);
          rows = await existing.datedBetween(
            userId: userId,
            householdId: range.householdId,
            first: range.first,
            last: range.last,
          );
          queued = await existing.queuedIdsDatedBetween(
            userId: userId,
            householdId: range.householdId,
            first: range.first,
            last: range.last,
          );
        }
      } catch (_) {
        // SQLite is unavailable: only the pending rows are known.
        rows = const <ExpenseEntry>[];
        queued = const <String>{};
      }
      if (!mounted || !identical(_comparisonLoad, load)) return false;
      _comparisonLoad = null;
      _comparisonRows = (range: range, rows: rows, queued: queued);
      return true;
    }();
  }

  void _forgetExistingRows() {
    _comparisonRows = null;
    _comparisonLoad = null;
    _personalHistoryGeneration++;
    _personalHistory = null;
    _personalHistoryLoad = null;
    _keptDuplicateRows = null;
  }

  /// Reads the Personal Space history from SQLite, then marks the rows again
  /// with their recurring series. This is the one full read of the history
  /// left in the app. It only runs while the import wizard has rows, after
  /// their duplicate check.
  Future<void> _loadPersonalHistory() {
    return _personalHistoryLoad ??= () async {
      final generation = _personalHistoryGeneration;
      var rows = const <ExpenseEntry>[];
      try {
        final userId = _ref.read(authProvider).uid;
        if (userId.isNotEmpty) {
          rows = await _ref.read(importExistingRowsProvider).personalHistory(
                userId: userId,
                isCurrent: () =>
                    mounted && generation == _personalHistoryGeneration,
              );
        }
      } catch (_) {
        // SQLite is unavailable: only the pending rows are known.
        rows = const <ExpenseEntry>[];
      }
      if (!mounted || generation != _personalHistoryGeneration) return;
      _personalHistory = rows;
      if (_targetIsPersonal && state.parsedRows.isNotEmpty) _remarkRows();
    }();
  }

  void _prefetchHouseholdExpensesForDedupe(String householdId) {
    unawaited(
      _ref
          .read(
        cachedHouseholdExpensesProvider(
          HouseholdExpensesParams(householdId: householdId),
        ).future,
      )
          .then((_) {
        if (!mounted || state.targetHouseholdId != householdId) return;
        _remarkRows();
      }).catchError((_) {}),
    );
  }

  List<ImportParsedRow> _retargetCurrencyMarkerRows(List<ImportParsedRow> rows,
          {required String? accountCurrency}) =>
      [
        for (final row in rows)
          retargetCurrencyMarkerRow(row,
              accountCurrency: accountCurrency,
              importCurrency: _fallbackImportCurrency()),
      ];

  /// The user's currency choice for this import (the wallet's currency, else
  /// the import currency), or null when there is none.
  String? get chosenImportCurrency {
    final chosen = importChosenCurrency(
        accountCurrency:
            state.targetAccountId == null ? null : state.targetAccountCurrency,
        importCurrency: _fallbackImportCurrency());
    return chosen.isEmpty ? null : chosen;
  }

  String _fallbackImportCurrency() {
    final filterState = _ref.read(homeFilterProvider);
    final selectedCurrency = filterState.selectedCurrency?.trim().toUpperCase();
    if (selectedCurrency != null && selectedCurrency.isNotEmpty) {
      return selectedCurrency;
    }

    final preferredCurrency =
        _ref.read(analyticsProvider).preferredCurrency?.trim().toUpperCase();
    if (preferredCurrency != null && preferredCurrency.isNotEmpty) {
      return preferredCurrency;
    }

    // No currency chosen: rows that state none need the user's choice.
    return '';
  }
}

class _ImportBackendException implements Exception {
  const _ImportBackendException(
    this.message, {
    this.code,
    this.status,
  });

  final String message;
  final String? code;
  final int? status;

  @override
  String toString() => message;
}

/// A Space and the first and last dates of the rows compared against it.
typedef _DuplicateRange = ({
  String? householdId,
  DateTime first,
  DateTime last,
});

class _ComparisonLoad {
  _ComparisonLoad(this.range);

  final _DuplicateRange range;
  late final Future<bool> done;
}

/// Top-level function so [compute] can dispatch it to an isolate.
List<ImportSheetResult> _parseExcelSheetsSync(Uint8List bytes) {
  return parseImportExcelSheets(bytes);
}
