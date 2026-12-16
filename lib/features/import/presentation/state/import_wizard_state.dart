import 'package:moneko/features/import/domain/import_models.dart';

enum ImportStep {
  selectFile,
  mapColumns,
  preview,
}

class ImportWizardState {
  final ImportStep step;
  final String? fileName;
  final ImportTable? table;
  final ImportMapping? mapping;

  /// Full mapping result with confidence scores. Null before auto-mapping runs.
  final MappingResult? mappingResult;

  final List<ImportParsedRow> parsedRows;

  /// True while the rows are compared against the target Space's rows for
  /// their dates. Until then no row is confirmed as new and nothing imports.
  final bool isCheckingDuplicates;

  final bool skipDuplicates;
  final bool isParsing;
  final String? parsingStatusMessage;
  final bool isImporting;
  final String? importStatusMessage;
  final String? errorMessage;
  final int importedCount;
  final int failedCount;

  /// Rows of the last import left out as later occurrences of a recurring
  /// series (not duplicates).
  final int groupedCount;
  final String? targetHouseholdId;
  final bool targetIsPortfolio;
  final String? targetAccountId;
  final String? targetAccountCurrency;
  final Set<int> deletedRowIndices;
  final Set<int> nonRecurringRowIndices;

  /// True when the map step was auto-skipped due to high confidence.
  final bool didAutoSkipMapping;

  /// All sheets detected from an Excel file. Empty for CSV files.
  final List<ImportSheetResult> availableSheets;

  /// The index into [availableSheets] currently selected. -1 means no sheet.
  final int selectedSheetIndex;

  const ImportWizardState({
    this.step = ImportStep.selectFile,
    this.fileName,
    this.table,
    this.mapping,
    this.mappingResult,
    this.parsedRows = const [],
    this.isCheckingDuplicates = false,
    this.skipDuplicates = true,
    this.isParsing = false,
    this.parsingStatusMessage,
    this.isImporting = false,
    this.importStatusMessage,
    this.errorMessage,
    this.importedCount = 0,
    this.failedCount = 0,
    this.groupedCount = 0,
    this.targetHouseholdId,
    this.targetIsPortfolio = false,
    this.targetAccountId,
    this.targetAccountCurrency,
    this.deletedRowIndices = const {},
    this.nonRecurringRowIndices = const {},
    this.didAutoSkipMapping = false,
    this.availableSheets = const [],
    this.selectedSheetIndex = -1,
  });

  ImportWizardState copyWith({
    ImportStep? step,
    String? fileName,
    ImportTable? table,
    ImportMapping? mapping,
    MappingResult? mappingResult,
    bool clearMappingResult = false,
    List<ImportParsedRow>? parsedRows,
    bool? isCheckingDuplicates,
    bool? skipDuplicates,
    bool? isParsing,
    String? parsingStatusMessage,
    bool clearParsingStatusMessage = false,
    bool? isImporting,
    String? importStatusMessage,
    bool clearImportStatusMessage = false,
    String? errorMessage,
    bool clearErrorMessage = false,
    int? importedCount,
    int? failedCount,
    int? groupedCount,
    String? targetHouseholdId,
    bool? targetIsPortfolio,
    String? targetAccountId,
    String? targetAccountCurrency,
    Set<int>? deletedRowIndices,
    Set<int>? nonRecurringRowIndices,
    bool clearTargetHouseholdId = false,
    bool clearTargetAccountId = false,
    bool clearTargetAccountCurrency = false,
    bool clearDeletedRowIndices = false,
    bool clearNonRecurringRowIndices = false,
    bool? didAutoSkipMapping,
    List<ImportSheetResult>? availableSheets,
    int? selectedSheetIndex,
  }) {
    return ImportWizardState(
      step: step ?? this.step,
      fileName: fileName ?? this.fileName,
      table: table ?? this.table,
      mapping: mapping ?? this.mapping,
      mappingResult:
          clearMappingResult ? null : (mappingResult ?? this.mappingResult),
      parsedRows: parsedRows ?? this.parsedRows,
      isCheckingDuplicates: isCheckingDuplicates ?? this.isCheckingDuplicates,
      skipDuplicates: skipDuplicates ?? this.skipDuplicates,
      isParsing: isParsing ?? this.isParsing,
      parsingStatusMessage: clearParsingStatusMessage
          ? null
          : (parsingStatusMessage ?? this.parsingStatusMessage),
      isImporting: isImporting ?? this.isImporting,
      importStatusMessage: clearImportStatusMessage
          ? null
          : (importStatusMessage ?? this.importStatusMessage),
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      importedCount: importedCount ?? this.importedCount,
      failedCount: failedCount ?? this.failedCount,
      groupedCount: groupedCount ?? this.groupedCount,
      targetHouseholdId: clearTargetHouseholdId
          ? null
          : (targetHouseholdId ?? this.targetHouseholdId),
      targetIsPortfolio: targetIsPortfolio ?? this.targetIsPortfolio,
      targetAccountId: clearTargetAccountId
          ? null
          : (targetAccountId ?? this.targetAccountId),
      targetAccountCurrency: clearTargetAccountCurrency
          ? null
          : (targetAccountCurrency ?? this.targetAccountCurrency),
      deletedRowIndices: clearDeletedRowIndices
          ? const {}
          : (deletedRowIndices ?? this.deletedRowIndices),
      nonRecurringRowIndices: clearNonRecurringRowIndices
          ? const {}
          : (nonRecurringRowIndices ?? this.nonRecurringRowIndices),
      didAutoSkipMapping: didAutoSkipMapping ?? this.didAutoSkipMapping,
      availableSheets: availableSheets ?? this.availableSheets,
      selectedSheetIndex: selectedSheetIndex ?? this.selectedSheetIndex,
    );
  }

  bool get hasMultipleSheets => availableSheets.length > 1;

  int get totalRows => parsedRows.length;
  int get errorRows => parsedRows.where((row) => row.errors.isNotEmpty).length;
  int get duplicateRows => parsedRows.where((row) => row.isDuplicate).length;
  int get validRows => parsedRows.where((row) => row.isValid).length;
}
