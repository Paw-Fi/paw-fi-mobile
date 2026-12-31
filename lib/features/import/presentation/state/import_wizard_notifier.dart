import 'dart:async';
import 'dart:convert';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/network/ai_analysis_wake.dart';
import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/import/data/import_preparation.dart';
export 'package:moneko/features/import/data/import_preparation.dart'
    show resolveImportAccountIdForCurrency;
import 'package:moneko/core/services/sse_service.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/outbox_session_recovery.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/util/constants.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/app/locale_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/services/ai_background_execution.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/features/import/data/import_recurring_plan.dart';
import 'package:moneko/features/import/data/import_dedupe.dart';
import 'package:moneko/features/import/data/import_existing_rows.dart';
import 'package:moneko/features/import/data/import_excel_parser.dart';
import 'package:moneko/features/import/data/import_local_parser.dart';
import 'package:moneko/features/import/data/import_mapping.dart';
import 'package:moneko/features/import/data/import_parser.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'package:moneko/features/import/domain/import_source_app.dart';
import 'package:moneko/features/import/presentation/state/import_wizard_state.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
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

  /// Without an answer in this time the rows are normal transactions.
  static const _recurringPlanTimeout = Duration(seconds: 10);

  /// How often a batch is sent while the user waits, before it is left to the
  /// outbox.
  static const _maxSendAttempts = 3;

  /// The target Space's rows dated within the file's dates, read from
  /// SQLite for duplicate marking. Null until a read finishes.
  ({_DuplicateRange range, List<ExpenseEntry> rows, Set<String> queued})?
      _comparisonRows;
  _ComparisonLoad? _comparisonLoad;

  /// The clientMutationId of each wallet create the server has not confirmed,
  /// by its fields. Submitting the same wallet again (a double tap, a retry
  /// after a lost reply) reuses the id, which save-wallet stores once.
  final _walletCreateIds = <String, String>{};

  /// The last request for recurring series.
  _RecurringPlan? _recurringPlan;

  /// The batches of the running import, whose results the wizard shows.
  late final _reports = _ref.read(importBatchReportsProvider);
  Set<String> _awaitedBatches = const {};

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
    _recurringPlan = null;
    state = _initialStateFromScope();
  }

  /// Reads the file somebody picks. AI reads a PDF, so [mayUseAi] is asked
  /// before one is sent.
  Future<void> pickFile({
    List<String>? allowedExtensions,
    required Future<bool> Function() mayUseAi,
  }) async {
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
      if (normalizedAllowedExtensions.contains('pdf')) {
        unawaited(_ref.read(aiAnalysisWakeProvider).wake());
      }

      final file = await FilePickerPlatform.instance.pickFile(
        type: FileType.custom,
        allowedExtensions: normalizedAllowedExtensions,
      );

      if (file == null || !mounted) {
        return;
      }

      await _readFile(
        name: file.name,
        extension: file.extension?.toLowerCase(),
        length: file.length,
        readAsBytes: file.readAsBytes,
        mayUseAi: mayUseAi,
      );
    } catch (e) {
      _showReadError(e);
    }
  }

  /// Reads a spreadsheet somebody picked elsewhere.
  Future<void> openSpreadsheet(ImportSpreadsheet file) async {
    if (state.isParsing || state.isImporting) return;
    try {
      await _readFile(
        name: file.name,
        extension: file.extension,
        length: () async => file.bytes.length,
        readAsBytes: () async => file.bytes,
        mayUseAi: () async => false,
      );
    } catch (e) {
      _showReadError(e);
    }
  }

  void _showReadError(Object error) {
    if (!mounted) return;
    state = state.copyWith(
      isParsing: false,
      clearParsingStatusMessage: true,
      errorMessage: _toImportErrorMessage(error),
    );
  }

  Future<void> _readFile({
    required String name,
    required String? extension,
    required Future<int?> Function() length,
    required Future<Uint8List> Function() readAsBytes,
    required Future<bool> Function() mayUseAi,
  }) async {
    state = state.copyWith(
      isParsing: true,
      parsingStatusMessage: _l10n.importPreparingFile,
    );

    final fileSize = extension == 'pdf' ? await length() : null;
    if (!mounted) return;
    if (fileSize != null && fileSize > _maxPdfImportBytes) {
      throw _ImportBackendException(_l10n.importPdfTooLarge);
    }
    final bytes = await readAsBytes();
    if (!mounted) return;
    ImportTable table;
    List<ImportSheetResult> availableSheets = const [];
    int selectedSheetIndex = -1;

    if (extension == 'pdf') {
      if (bytes.length > _maxPdfImportBytes) {
        throw _ImportBackendException(_l10n.importPdfTooLarge);
      }
      final isAllowed = await mayUseAi();
      if (!mounted) return;
      if (!isAllowed) {
        state = state.copyWith(
          isParsing: false,
          clearParsingStatusMessage: true,
        );
        return;
      }
      table = await _analyzePdfToImportTable(
        bytes: bytes,
        filename: name,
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
          errorMessage: _l10n.importExcelEmpty,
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

    final mappingResult = autoMapFieldsWithConfidence(
      table.headers,
      sampleRows: table.rows,
    );
    final rows = _parseRows(table, mappingResult.mapping,
        answers: noImportAnswers, deletedRowIndices: const {});
    // The preview opens once the rows are compared against the Space's
    // rows for the file's dates.
    final range = _comparisonRangeNeeded(rows, state.targetHouseholdId);
    if (range != null) await _loadComparisonRows(range);
    if (!mounted) return;
    final parsedRows = _markRows(
      rows,
      householdId: state.targetHouseholdId,
      targetAccountId: state.targetAccountId,
    );

    // A column found by its values alone is shown before it is used, and so are
    // the sheets when more than one holds payments.
    final autoSkip = mappingResult.isReady &&
        !mappingResult.hasSuggestedColumns &&
        countReadableImportSheets(availableSheets) <= 1;
    final nextStep = autoSkip ? ImportStep.preview : ImportStep.mapColumns;
    if (!mounted) return;

    // A new file: no duplicate in it has been shown yet.
    _keptDuplicateRows = null;
    _publish(state.copyWith(
      isParsing: false,
      clearParsingStatusMessage: true,
      fileName: name,
      table: table,
      mapping: mappingResult.mapping,
      mappingResult: mappingResult,
      parsedRows: parsedRows,
      step: nextStep,
      didAutoSkipMapping: autoSkip,
      availableSheets: availableSheets,
      selectedSheetIndex: selectedSheetIndex,
      recurringSeries: const [],
      answers: noImportAnswers,
      clearDeletedRowIndices: true,
      clearNonRecurringRowIndices: true,
    ));
  }

  String _toImportErrorMessage(Object error) {
    // The excel package refuses the file, as it does every old .xls.
    if (error is UnsupportedError) return _l10n.importUnreadableExcelMessage;
    if (aiProcessingOffCode ==
        (error is _ImportBackendException
            ? error.code
            : ErrorHandler.backendErrorCode(error))) {
      return _l10n.aiProcessingOff;
    }
    if (error is _ImportBackendException) {
      final code = error.code?.toUpperCase();
      if (code == 'UNAUTHORIZED' ||
          error.status == 401 ||
          error.status == 403) {
        return _l10n.importSessionExpired;
      }
      if (code == 'FILE_TOO_LARGE' || error.status == 413) {
        return _l10n.importFileTooLarge;
      }
      if (code == 'PDF_PAGE_LIMIT') {
        return _l10n.importPdfTooLong;
      }
      if (code == 'PDF_TEXT_EXTRACTION_EMPTY' ||
          code == 'PDF_PARSE_FAILED' ||
          code == 'NO_TRANSACTIONS_FOUND' ||
          code == 'VALIDATION_ERROR') {
        return _l10n.importNothingExtracted;
      }
      if (code == 'SERVER_ERROR' || code == 'AI_TEMPORARILY_UNAVAILABLE') {
        return _l10n.importServiceUnavailable;
      }
      return error.message;
    }

    final message = error.toString();
    final lower = message.toLowerCase();

    if (lower.contains('unauthorized') || lower.contains('401')) {
      return _l10n.importSessionExpired;
    }

    if (lower.contains('server configuration error') ||
        lower.contains('gemini_api_key') ||
        lower.contains('ai_temporarily_unavailable')) {
      return _l10n.importServiceUnavailable;
    }

    if (lower.contains('504') ||
        lower.contains('gateway timeout') ||
        lower.contains('timed out')) {
      return _l10n.importFileTooSlow;
    }

    if (lower.contains('payload too large') ||
        lower.contains('http 413') ||
        lower.contains('too large')) {
      return _l10n.importFileTooLarge;
    }

    if ((lower.contains('pdf') && lower.contains('5 page')) ||
        lower.contains('maximum number of pages') ||
        lower.contains('document exceeds page limit')) {
      return _l10n.importPdfTooLong;
    }

    if (lower.contains('unsupported or unreadable attachment format') ||
        lower.contains('no items extracted') ||
        lower.contains('failed to analyze pdf') ||
        lower.contains('failed to analyze expense') ||
        lower.contains('could not extract valid transactions') ||
        lower.contains('no valid tool call found')) {
      return _l10n.importNothingExtracted;
    }

    if (lower.contains('formatexception') ||
        lower.contains('unexpected extension byte') ||
        lower.contains('malformed')) {
      return _l10n.importEncodingUnreadable;
    }

    if (message.startsWith('Exception: ')) {
      return message.substring('Exception: '.length);
    }

    return message;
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
    final dateOnly = formatDateOnlyYmd(now);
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
        state = state.copyWith(parsingStatusMessage: _l10n.importAnalyzingPdf);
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
              // The server's own progress text is English.
              parsingStatusMessage: formatStreamingProgressMessage(
                _l10n.importAnalyzingPdf,
                currentItem: progress.currentItem,
                totalItems: progress.totalItems,
              ),
            );
          }

          if (event.event == 'complete' && event.data is Map<String, dynamic>) {
            responseData = event.data as Map<String, dynamic>;
          } else if (event.event == 'error') {
            streamReportedBackendError = true;
            if (event.data is Map<String, dynamic>) {
              final data = event.data as Map<String, dynamic>;
              throw _ImportBackendException(
                data['error']?.toString() ?? _l10n.importPdfFailed,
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
        parsingStatusMessage: _l10n.importFinalizingPdf,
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
        responseData['error']?.toString() ?? _l10n.importPdfFailed,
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
    _refreshRecurringSeries();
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
        isAnalyzed: table.isAnalyzed,
        hasHeader: table.hasHeader,
      );
    }
    final newMapping = current.copyWithField(field, columnIndex);
    final parsedRows =
        _parseAndDedupe(table, newMapping, answers: state.answers);
    _publish(state.copyWith(
        table: table,
        mapping: newMapping,
        parsedRows: parsedRows,
        recurringSeries: const []));
  }

  void toggleSplitDebitCredit(bool value) =>
      _updateSplit((mapping) => mapping.copyWithSplitDebitCredit(value));

  /// The user's answer for two amount columns whose direction the file does not
  /// show.
  void setSplitColumns({required int debit, required int credit}) =>
      _updateSplit(
        (mapping) =>
            mapping.copyWithSplitColumns(debit: debit, credit: credit),
      );

  void _updateSplit(ImportMapping Function(ImportMapping mapping) update) {
    final current = state.mapping;
    final table = state.table;
    if (current == null || table == null) return;

    final newMapping = update(current);
    final parsedRows =
        _parseAndDedupe(table, newMapping, answers: state.answers);
    _publish(state.copyWith(
        mapping: newMapping,
        parsedRows: parsedRows,
        recurringSeries: const []));
  }

  /// Switch to a different sheet in a multi-sheet Excel file.
  void selectSheet(int sheetIndex) {
    final sheets = state.availableSheets;
    if (sheetIndex < 0 || sheetIndex >= sheets.length) return;

    final table = sheets[sheetIndex].table;
    final mappingResult = autoMapFieldsWithConfidence(
      table.headers,
      sampleRows: table.rows,
    );
    final parsedRows = _parseAndDedupe(
      table,
      mappingResult.mapping,
      answers: noImportAnswers,
      deletedRowIndices: const {},
    );

    // Another sheet: no duplicate in it has been shown yet.
    _keptDuplicateRows = null;
    _publish(state.copyWith(
      selectedSheetIndex: sheetIndex,
      table: table,
      mapping: mappingResult.mapping,
      mappingResult: mappingResult,
      parsedRows: parsedRows,
      recurringSeries: const [],
      answers: noImportAnswers,
      clearDeletedRowIndices: true,
      clearNonRecurringRowIndices: true,
    ));
  }

  /// The user's answer for the dates the file does not show the order of.
  void setDateOrder(ImportDateOrderHint dateOrder) =>
      _applyAnswers((dateOrder: dateOrder, type: state.answers.type));

  /// The user's answer for the rows whose type the file does not show.
  void setUnknownType(String type) =>
      _applyAnswers((dateOrder: state.answers.dateOrder, type: type));

  /// Reads the file again with [answers]. What the user edited or deleted in
  /// the preview stays.
  void _applyAnswers(ImportAnswers answers) {
    if (state.answers == answers) return;
    final table = state.table;
    final mapping = state.mapping;
    if (table == null || mapping == null || state.isImporting) return;
    final before = {
      for (final row in _parseRows(table, mapping, answers: state.answers))
        row.index: row,
    };
    final after = {
      for (final row in _parseRows(table, mapping, answers: answers))
        row.index: row,
    };
    _publish(state.copyWith(
      answers: answers,
      parsedRows: _markRows(
        [
          for (final row in state.parsedRows)
            applyImportAnswer(row,
                before: before[row.index]!, after: after[row.index]!),
        ],
        householdId: state.targetHouseholdId,
        targetAccountId: state.targetAccountId,
      ),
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
    _refreshRecurringSeries();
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
    _recurringPlan = null;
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
            isAnalyzed: table.isAnalyzed,
            hasHeader: table.hasHeader,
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

  /// Imports the rows of [series] as separate transactions.
  void releaseRecurringSeries(ImportPreviewSeries series) {
    state = state.copyWith(nonRecurringRowIndices: {
      ...state.nonRecurringRowIndices,
      ...series.rows,
    });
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
    if (state.isImporting || state.needsAnswer) return;

    final authUser = _ref.read(authProvider);
    if (authUser.isEmpty || authUser.uid.isEmpty) {
      state = state.copyWith(
        errorMessage: _l10n.importSignInAgain,
      );
      return;
    }

    // What the preview showed when the user confirmed.
    final shownRows = state.parsedRows;
    state = state.copyWith(
      isImporting: true,
      importedCount: 0,
      failedCount: 0,
      alreadyRecordedCount: 0,
      queuedCount: 0,
      clearImportStatusMessage: true,
      clearErrorMessage: true,
    );

    // No row is sent before its duplicate check is final.
    await _settleExistingRows();
    if (!mounted) return;

    final targetHouseholdId = _normalizedHouseholdId(state.targetHouseholdId);
    final rows = _prepareRows(shownRows);
    final total = rows.transactions.length;
    if (total == 0) {
      state = state.copyWith(
        isImporting: false,
        importedCount: 0,
        failedCount: rows.invalid,
        step: ImportStep.preview,
        clearImportStatusMessage: true,
        errorMessage: rows.invalid > 0
            ? _l10n.importNoRowsImported
            : _l10n.importNothingNew,
      );
      return;
    }

    // Nothing of this import is stored or sent.
    void failAll(String message) => state = state.copyWith(
          isImporting: false,
          failedCount: rows.invalid + total,
          step: ImportStep.preview,
          clearImportStatusMessage: true,
          errorMessage: message,
        );

    state = state.copyWith(
      importStatusMessage: _buildImportProgressMessage(
        message: _l10n.importPreparing,
        currentItem: 0,
        totalItems: total,
      ),
    );

    try {
      await _planRecurringSeries(rows);
    } on SessionUnavailableLocalMutationException {
      if (!mounted) return;
      failAll(
        _l10n.importSessionExpired,
      );
      return;
    }
    if (!mounted) return;

    final series = [
      for (final item in state.importedRecurringSeries) item.plan,
    ];
    final transactions = assignRecurringSeries(rows.transactions, series);
    final debugTraceId = _createImportDebugTraceId(authUser.uid);
    final bodies = <Map<String, dynamic>>[];
    for (var offset = 0, end = 0; offset < total; offset = end) {
      // A group of rows that could be the same transaction larger than a
      // batch is sent whole, up to what the server accepts.
      end = importBatchEnd(transactions, offset, _batchSize,
          limit: maxImportRequestSize);
      final chunk = ImportChunk(
        rows: transactions.sublist(offset, end),
        series: [for (final item in series) item.toRequest()],
      );
      bodies.add({
        'userId': authUser.uid,
        'debugTraceId': '$debugTraceId:$offset-$end',
        'manualImportMode': true,
        'skipSemanticDuplicates': state.skipDuplicates,
        'transactions': chunk.rows,
        if (chunk.hasSeries) 'recurringSeries': chunk.requestSeries,
        if (targetHouseholdId != null) 'householdId': targetHouseholdId,
        if (targetHouseholdId != null) 'isPortfolio': state.targetIsPortfolio,
      });
    }

    // The whole import is stored before its first request, so a retry, also
    // after a restart, sends exactly the same rows, keys and series.
    final MonekoDatabase database;
    final SyncCoordinator coordinator;
    final List<String> ids;
    final reports = _reports;
    try {
      database = await _ref.read(localDatabaseProvider.future);
      coordinator =
          await _ref.read(mobileOutboxSyncCoordinatorProvider.future);
      if (!mounted) return;
      _awaitedBatches = {
        for (final body in bodies) 'import:${body['debugTraceId']}',
      };
      reports.awaitAnswers(_awaitedBatches);
      ids = await database.queueImportBatches(bodies);
    } catch (_) {
      _stopAwaitingBatches();
      if (mounted) {
        failAll(_l10n.importCouldNotFinish);
      }
      return;
    }

    var imported = 0, failed = rows.invalid, recorded = 0, queued = 0;
    String? failureMessage;
    String? alreadySavedMessage;
    var isStopped = false;
    final shown = <String>[];
    for (final (index, id) in ids.indexed) {
      final size = (bodies[index]['transactions'] as List).length;
      if (!isStopped) isStopped = !await _sendImportBatch(coordinator, id);
      if (!mounted) return;
      final report = reports[id];
      if (report == null && isStopped) {
        // It stays in the outbox, which goes on by itself.
        queued += size;
        continue;
      }
      shown.add(id);
      final chunk = report?.chunk;
      final settled = (chunk?.count(ImportRowOutcome.imported) ?? 0) +
          (chunk?.count(ImportRowOutcome.skipped) ?? 0) +
          (chunk?.count(ImportRowOutcome.alreadyRecorded) ?? 0);
      imported += chunk?.count(ImportRowOutcome.imported) ?? 0;
      recorded += chunk?.count(ImportRowOutcome.alreadyRecorded) ?? 0;
      final rest = size - settled;
      if (report?.isAlreadySaved ?? false) {
        // An earlier attempt of this request stored every row before the
        // user left the Space: saved, so never sent again.
        imported += rest;
        alreadySavedMessage = _l10n.spaceSaveAlreadySavedMessage;
      } else if (rest > 0) {
        failed += rest;
        final batch = await database.getOutboxMutation(id);
        if (!mounted) return;
        // Held rows wait for the user in the activity list.
        failureMessage ??= switch (batch) {
          LocalMutationOutboxData(
            status: localMutationStatusNeedsReview,
            :final lastError
          ) =>
            lastError == spaceAccessRevokedCode
                ? _l10n.spaceAccessSaveHeldMessage
                : _l10n.importRowsNotSavedMessage,
          _ =>
            _l10n.importSomeRowsFailed,
        };
      }

      // Update progress after each batch for real-time UI feedback.
      state = state.copyWith(
        importedCount: imported,
        failedCount: failed,
        importStatusMessage: _buildImportProgressMessage(
          message: _l10n.importSavingTransactions,
          currentItem: [
            for (final body in bodies.take(index + 1))
              (body['transactions'] as List).length,
          ].fold(0, (sum, size) => sum + size),
          totalItems: total,
        ),
      );
    }
    reports.markShown(shown);
    _stopAwaitingBatches();
    if (queued > 0) {
      unawaited(drainMobileOutbox(_ref).catchError((Object _) => 0));
    }

    state = state.copyWith(
      isImporting: false,
      importedCount: imported,
      failedCount: failed,
      alreadyRecordedCount: recorded,
      queuedCount: queued,
      step: ImportStep.preview,
      clearImportStatusMessage: true,
      errorMessage: failureMessage ??
          (queued > 0 ? _l10n.importStillQueued : alreadySavedMessage),
    );
  }

  /// Sends a stored batch until its answer is final. False when it is left to
  /// the outbox: the server cannot be reached or keeps failing.
  Future<bool> _sendImportBatch(SyncCoordinator coordinator, String id) async {
    var attempts = 0;
    while (mounted) {
      await coordinator.drainOutbox(only: id);
      var batch = await coordinator.database.getOutboxMutation(id);
      // The outbox may be sending it already.
      while (mounted && batch?.status == localMutationStatusSyncing) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        batch = await coordinator.database.getOutboxMutation(id);
      }
      if (batch == null ||
          !const {localMutationStatusQueued, localMutationStatusFailed}
              .contains(batch.status)) {
        return true;
      }
      final retryAfter = batch.retryAfter;
      // Without a time to retry the outbox itself is paused.
      if (retryAfter == null || ++attempts == _maxSendAttempts) return false;
      final wait = retryAfter.difference(DateTime.now());
      if (wait > Duration.zero) await Future<void>.delayed(wait);
    }
    return false;
  }

  /// From here on the outbox reports the batches of this import.
  void _stopAwaitingBatches() {
    if (_awaitedBatches.isEmpty) return;
    _reports.stopAwaiting(_awaitedBatches);
    _awaitedBatches = const {};
  }

  @override
  void dispose() {
    _stopAwaitingBatches();
    super.dispose();
  }

  /// The rows an import sends now, as the server gets them, with the parsed
  /// row each comes from. With duplicates skipped, every row is sent and the
  /// server skips the rows stored before, per occurrence (the marking here is
  /// a preview). Importing duplicates sends only the duplicates the user saw.
  _PreparedRows _prepareRows(List<ImportParsedRow> shownRows) {
    final rows =
        state.skipDuplicates ? _rowsForServer() : _rowsToImport(shownRows);
    final prepared = prepareImportTransactions(rows,
        skipDuplicates: false,
        defaultCurrency: _fallbackImportCurrency(),
        selectedAccountId: state.targetAccountId?.trim(),
        selectedAccountCurrency: state.targetAccountCurrency);
    final valid = rows.where((row) => row.isValid).toList(growable: false);
    final rowOf = Map<Map<String, dynamic>, int>.identity();
    for (final (index, transaction) in prepared.transactions.indexed) {
      rowOf[transaction] = valid[index].index;
    }
    final transactions = groupImportTransactions(prepared.transactions);
    return (
      transactions: transactions,
      rows: [for (final transaction in transactions) rowOf[transaction]!],
      invalid: prepared.invalid,
    );
  }

  /// Looks for recurring series in the rows to import, once they are shown
  /// and compared with the stored ones.
  void _refreshRecurringSeries() {
    if (!mounted ||
        state.step != ImportStep.preview ||
        state.parsedRows.isEmpty ||
        state.isCheckingDuplicates ||
        state.needsAnswer ||
        state.isImporting) {
      return;
    }
    // A session that must be renewed is reported by the import itself.
    unawaited(_planRecurringSeries(_prepareRows(state.parsedRows))
        .catchError((Object _) {}));
  }

  /// Asks the server for the recurring series among [rows], once for the same
  /// rows and target. Without a usable answer every row is a normal
  /// transaction. Throws [SessionUnavailableLocalMutationException].
  Future<void> _planRecurringSeries(_PreparedRows rows) {
    final signature = jsonEncode([
      state.targetHouseholdId,
      for (final row in rows.transactions)
        [
          for (final field in const [
            'type',
            'amount',
            'currency',
            'date',
            'merchant',
            'description',
            'accountId',
          ])
            row[field],
        ],
    ]);
    final current = _recurringPlan;
    if (current != null && current.signature == signature) {
      current.rows = rows.rows;
      _showRecurringSeries(current);
      return current.done;
    }
    final plan = _RecurringPlan(signature, rows.rows);
    _recurringPlan = plan;
    state = state.copyWith(isPlanningRecurring: true);
    return plan.done = () async {
      try {
        plan.series =
            await _requestRecurringSeries(rows.transactions) ?? const [];
      } finally {
        if (mounted && identical(_recurringPlan, plan)) {
          state = state.copyWith(isPlanningRecurring: false);
          _showRecurringSeries(plan);
          // No answer (a session to renew): the import asks again.
          if (plan.series == null) _recurringPlan = null;
        }
      }
    }();
  }

  /// Shows the answer of [plan] at its rows, also after another step or
  /// mapping dropped it from the state.
  void _showRecurringSeries(_RecurringPlan plan) {
    if (state.isPlanningRecurring) return;
    state = state.copyWith(
      recurringSeries: [
        for (final item in plan.series ?? const <ImportRecurringSeries>[])
          (
            plan: item,
            rows: [for (final at in item.rowIndexes) plan.rows[at]],
          ),
      ],
    );
  }

  Future<List<ImportRecurringSeries>?> _requestRecurringSeries(
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty || rows.length > maxRecurringPlanRows) return null;
    try {
      final client = supabase;
      final response = await invokeWithSessionRecovery(
        auth: client.auth,
        ownerId: _ref.read(authProvider).uid,
        invoke: (accessToken) => client.functions.invoke(
          'save-transactions-batch',
          body: {
            'planRecurringSeries': true,
            'householdId': _normalizedHouseholdId(state.targetHouseholdId),
            'rows': rows,
          },
          headers: accessToken == null
              ? null
              : {'Authorization': 'Bearer $accessToken'},
        ),
      ).timeout(_recurringPlanTimeout);
      return readRecurringPlan(response.data, rows.length);
    } on SessionUnavailableLocalMutationException {
      rethrow;
    } catch (_) {
      // Offline, too slow or refused. A Space the user left refuses the save
      // as well, which keeps the rows for review.
      return null;
    }
  }

  AppLocalizations get _l10n => lookupAppLocalizations(
      resolveSupportedAppLocale(_ref.read(localeProvider)));

  List<ImportParsedRow> _parseRows(ImportTable table, ImportMapping mapping,
      {required ImportAnswers answers, Set<int>? deletedRowIndices}) {
    return parseImportTableRows(table, mapping,
        defaultCurrency: _fallbackImportCurrency(),
        accountCurrency:
            state.targetAccountId == null ? null : state.targetAccountCurrency,
        answers: answers,
        userTime: (instant) => toEffectiveWallTime(
            utcOrLocalInstant: instant,
            preferredTimezone: _ref.read(appPreferredTimezoneProvider)),
        deletedRowIndices: deletedRowIndices ?? state.deletedRowIndices);
  }

  List<ImportParsedRow> _parseAndDedupe(
      ImportTable table, ImportMapping mapping,
      {required ImportAnswers answers, Set<int>? deletedRowIndices}) {
    return _markRows(
      _parseRows(table, mapping,
          answers: answers, deletedRowIndices: deletedRowIndices),
      householdId: state.targetHouseholdId,
      targetAccountId: state.targetAccountId,
    );
  }

  /// Marks duplicates against the rows known for the target Space.
  List<ImportParsedRow> _markRows(
    List<ImportParsedRow> rows, {
    required String? householdId,
    required String? targetAccountId,
  }) =>
      markDuplicates(
          rows, _duplicateCandidatesFor(_normalizedHouseholdId(householdId)),
          targetAccountId: targetAccountId);

  /// [next] with what its file leaves open. The answers given for this file
  /// stay when the user maps its columns again.
  ImportWizardState _withQuestions(ImportWizardState next) {
    final table = next.table;
    final mapping = next.mapping;
    if (table == null ||
        mapping == null ||
        (identical(table, state.table) && identical(mapping, state.mapping))) {
      return next;
    }
    final date = ambiguousImportDate(
        table.rows, mapping.fieldToColumnIndex[ImportField.date]);
    final type = unknownImportType(table, mapping);
    return next.copyWith(
      ambiguousDate: date,
      clearAmbiguousDate: date == null,
      unknownType: type,
      clearUnknownType: type == null,
    );
  }

  /// Publishes [next]. Until its rows are compared against the Space's rows
  /// for their dates it is marked as checking and that read runs; after that
  /// the server looks for recurring series in them.
  void _publish(ImportWizardState next) {
    final range =
        _comparisonRangeNeeded(next.parsedRows, next.targetHouseholdId);
    state = _honourDuplicateChoice(
      _withQuestions(next).copyWith(isCheckingDuplicates: range != null),
    );
    if (range != null) {
      unawaited(_loadComparisonRows(range).then((loaded) {
        if (loaded && mounted) _remarkRows();
      }));
    } else {
      _refreshRecurringSeries();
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

  /// Waits until the duplicate marking is final.
  Future<void> _settleExistingRows() async {
    var range =
        _comparisonRangeNeeded(state.parsedRows, state.targetHouseholdId);
    while (range != null) {
      if (await _loadComparisonRows(range) && mounted) _remarkRows();
      if (!mounted) return;
      range = _comparisonRangeNeeded(state.parsedRows, state.targetHouseholdId);
    }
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
    _keptDuplicateRows = null;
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

/// The rows of an import request, the parsed row each comes from, and how many
/// rows cannot be imported.
typedef _PreparedRows = ({
  List<Map<String, dynamic>> transactions,
  List<int> rows,
  int invalid,
});

class _RecurringPlan {
  _RecurringPlan(this.signature, this.rows);

  /// What the server reads of the planned rows and their target.
  final String signature;

  /// The parsed row of each planned one.
  List<int> rows;

  /// Null until answered.
  List<ImportRecurringSeries>? series;
  late final Future<void> done;
}

class _ComparisonLoad {
  _ComparisonLoad(this.range);

  final _DuplicateRange range;
  late final Future<bool> done;
}

/// Top-level function so [compute] can dispatch it to an isolate.
List<ImportSheetResult> _parseExcelSheetsSync(Uint8List bytes) {
  return parseImportExcelSheets(bytes);
}
