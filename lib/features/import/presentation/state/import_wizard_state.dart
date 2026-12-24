import 'package:moneko/features/import/data/import_parser.dart';
import 'package:moneko/features/import/data/import_recurring_plan.dart';
import 'package:moneko/features/import/domain/import_models.dart';

/// A planned recurring series and the parsed rows ([ImportParsedRow.index])
/// of its payments, by date.
typedef ImportPreviewSeries = ({ImportRecurringSeries plan, List<int> rows});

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

  /// A date of the file that reads two ways ("05/01/2026"), or null when the
  /// file shows the order of its dates. The user is asked for it.
  final String? ambiguousDate;

  /// A type of the file that is not known, or '' without a type column, while
  /// no amount has a minus; null when each row shows its direction. The user is
  /// asked for it.
  final String? unknownType;

  /// What the user answered about this file.
  final ImportAnswers answers;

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

  /// Payments of the last import their recurring series already records.
  final int alreadyRecordedCount;

  /// Rows of the last import that are stored on this device and still to be
  /// sent.
  final int queuedCount;

  /// The recurring series the server found in the rows to import.
  final List<ImportPreviewSeries> recurringSeries;

  /// True while the server looks for recurring series. Nothing imports until
  /// the user can see them.
  final bool isPlanningRecurring;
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
    this.ambiguousDate,
    this.unknownType,
    this.answers = noImportAnswers,
    this.isCheckingDuplicates = false,
    this.skipDuplicates = true,
    this.isParsing = false,
    this.parsingStatusMessage,
    this.isImporting = false,
    this.importStatusMessage,
    this.errorMessage,
    this.importedCount = 0,
    this.failedCount = 0,
    this.alreadyRecordedCount = 0,
    this.queuedCount = 0,
    this.recurringSeries = const [],
    this.isPlanningRecurring = false,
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
    String? ambiguousDate,
    bool clearAmbiguousDate = false,
    String? unknownType,
    bool clearUnknownType = false,
    ImportAnswers? answers,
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
    int? alreadyRecordedCount,
    int? queuedCount,
    List<ImportPreviewSeries>? recurringSeries,
    bool? isPlanningRecurring,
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
      ambiguousDate:
          clearAmbiguousDate ? null : (ambiguousDate ?? this.ambiguousDate),
      unknownType: clearUnknownType ? null : (unknownType ?? this.unknownType),
      answers: answers ?? this.answers,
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
      alreadyRecordedCount: alreadyRecordedCount ?? this.alreadyRecordedCount,
      queuedCount: queuedCount ?? this.queuedCount,
      recurringSeries: recurringSeries ?? this.recurringSeries,
      isPlanningRecurring: isPlanningRecurring ?? this.isPlanningRecurring,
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

  /// The series that will be imported as such. One with a payment the user
  /// released is imported as separate transactions.
  List<ImportPreviewSeries> get importedRecurringSeries => [
        for (final series in recurringSeries)
          if (!series.rows.any(nonRecurringRowIndices.contains)) series,
      ];

  /// The file leaves something open that only the user can tell. Nothing
  /// imports until it is answered.
  bool get needsAnswer =>
      (ambiguousDate != null && answers.dateOrder == null) ||
      (unknownType != null && answers.type == null);

  /// Nothing of the last import was saved or is still to be sent.
  bool get hasImportFailed =>
      failedCount > 0 &&
      importedCount == 0 &&
      alreadyRecordedCount == 0 &&
      queuedCount == 0;

  bool get hasMultipleSheets => availableSheets.length > 1;

  int get totalRows => parsedRows.length;
  int get errorRows => parsedRows.where((row) => row.errors.isNotEmpty).length;
  int get duplicateRows => parsedRows.where((row) => row.isDuplicate).length;
  int get validRows => parsedRows.where((row) => row.isValid).length;
}
