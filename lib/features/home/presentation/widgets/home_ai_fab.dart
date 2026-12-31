import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' as foundation;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:crypto/crypto.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/entry_refresh.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/app/router.dart' show rootNavigatorKey;
import 'package:moneko/core/config/storage_config.dart';
import 'package:moneko/core/core.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/monitoring/ai_capture_diagnostics.dart';
import 'package:moneko/core/network/ai_analysis_wake.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/network/network_request_evidence.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart' show isSpaceSaveRefusal;
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/services/sse_service.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/core/ui/widgets/transaction_currency_picker.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/core/utils/image_compressor.dart';
import 'package:moneko/core/utils/image_picker_guard.dart';
import 'package:moneko/core/utils/text_sanitizer.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/home/presentation/constants/custom_category_style_overrides.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_dialog.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_provider.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/preview/preview_data.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/models/parsed_expense.dart';
import 'package:moneko/features/home/presentation/services/interactive_ai_analysis.dart';
import 'package:moneko/features/home/presentation/ai_document_currency_l10n.dart';
import 'package:moneko/features/home/presentation/services/ai_document_currency.dart';
import 'package:moneko/features/home/presentation/services/ai_image_preparation.dart';
import 'package:moneko/features/home/presentation/services/ai_background_execution.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_cancellation_provider.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/home/presentation/widgets/ai_correction_sheet.dart';
import 'package:moneko/features/home/presentation/widgets/ai_document_currency_sheet.dart';
import 'package:moneko/features/home/presentation/widgets/expense_activity_pill.dart';
import 'package:moneko/features/home/presentation/widgets/ai_transaction_receipt.dart';
import 'package:moneko/features/home/presentation/state/ai_hold_quick_action_preference.dart';
import 'package:moneko/features/home/presentation/state/ai_quick_log.dart';
import 'package:moneko/features/home/presentation/state/expense_save_providers.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_config_codec.dart';
import 'package:moneko/features/home/presentation/widgets/hold_recording_indicator.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_entry_menu.dart';
import 'package:moneko/features/home/presentation/widgets/widgets.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/households/presentation/utils/optimistic_split_group_builder.dart';
import 'package:moneko/features/import/data/import_local_parser.dart';
import 'package:moneko/features/import/domain/import_models.dart';
import 'package:moneko/features/import/presentation/pages/import_wizard_page.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';
import 'package:moneko/shared/widgets/blocking_processing_dialog.dart';
import 'package:moneko/shared/widgets/merchant_entry_sheet.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Shared helpers and widgets for the unified transaction FAB / AI expense capture.

const String _holdQuickActionReminderShownKey =
    'hold_quick_action_reminder_shown';
const String _holdQuickActionReminderExpenseCountKey =
    'hold_quick_action_reminder_expense_count';
const int _holdQuickActionReminderFirstPromptAt = 2;
const int _maxBatchSize = 400;
const int _maxAiFileUploadBytes = 20 * 1024 * 1024;
const double _recordCancelDragThreshold = 110;
const Duration _holdAmplitudeSampleInterval = Duration(milliseconds: 60);
const Duration _holdCancelFeedbackDuration = Duration(milliseconds: 900);
const int _minimumHoldRecordingMs = 1000;
const double _silentRecordingPeakDb = -160.0;
const double _minimumVoicePeakDb = -55.0;
const String _pendingAiInputDirectoryName = 'pending_ai_inputs';
const Duration _kAiRequestTimeout = Duration(minutes: 1);

/// How long an interactive analysis request may take; shortened in tests.
@foundation.visibleForTesting
Duration aiInteractiveAnalysisTimeout = const Duration(seconds: 150);

/// The analysis request could not reach the server: offline is confirmed, or
/// it failed to connect with nothing reaching the server since its previous
/// connection failure. The capture waits for an automatic retry, without a
/// limit, instead of being marked failed.
class _AnalysisAwaitingConnection implements Exception {
  const _AnalysisAwaitingConnection();
}

/// Automatic attempts that may fail on a reachable network (a timeout, or a
/// connection that keeps failing while other requests are answered) before
/// the input waits for a manual retry.
const int _kMaxFailedAutomaticAnalyses = 3;

final ImagePicker _imagePicker = ImagePicker();

String _friendlyProgressMessage(
  AnalysisProgressEvent event,
  BuildContext context,
) {
  final l10n = context.l10n;
  final stageFallback = <String, String>{
    'started': l10n.aiProgressGettingThingsReady,
    'extracting_text': l10n.aiProgressReadingTheDetails,
    'processing_vision': l10n.aiProgressLookingThroughReceipt,
    'analyzing_chunk': l10n.aiProgressReviewingTransactions,
    'complete': l10n.aiProgressFinishingUp,
  };

  final stage = event.stage.trim().toLowerCase();
  final raw = event.message.trim();
  final lowered = raw.toLowerCase();

  final hasJargon = [
    'gemini',
    'model',
    'llm',
    'token',
    'json',
    'function call',
    'retry',
    'timeout',
    'api',
    'ocr',
  ].any(lowered.contains);

  String baseMessage;
  if (raw.isEmpty || hasJargon) {
    baseMessage = stageFallback[stage] ?? l10n.aiProgressWorkingOnIt;
  } else if (lowered.contains('extracting text')) {
    baseMessage = l10n.aiProgressReadingTheDetails;
  } else if (lowered.contains('processing vision')) {
    baseMessage = l10n.aiProgressLookingThroughReceipt;
  } else {
    baseMessage = raw;
  }

  if (event.currentItem != null && event.totalItems != null) {
    return '$baseMessage (${event.currentItem}/${event.totalItems})';
  }
  return baseMessage;
}

class _AiParsedItem {
  final ParsedExpense transaction;
  final String optimisticId;
  final ExpenseEntry optimisticEntry;
  final Map<String, dynamic> raw;
  final AiAnalysisDestination? destination;

  const _AiParsedItem({
    required this.transaction,
    required this.optimisticId,
    required this.optimisticEntry,
    required this.raw,
    this.destination,
  });
}

class _AiPreparedMutation {
  final _AiParsedItem item;
  final TransactionMutationMetadata metadata;
  final String functionName;
  final Map<String, dynamic> individualRequestBody;
  final Map<String, dynamic> batchRequestBody;

  const _AiPreparedMutation({
    required this.item,
    required this.metadata,
    required this.functionName,
    required this.individualRequestBody,
    required this.batchRequestBody,
  });
}

class _AiMerchantReview {
  const _AiMerchantReview({
    required this.transactionId,
    required this.query,
    required this.candidates,
  });

  final String transactionId;
  final String query;
  final List<Map<String, String>> candidates;
}

class _AutoSplitContext {
  final Household household;
  final List<HouseholdMember> members;

  const _AutoSplitContext({required this.household, required this.members});
}

class AiLogSuccess {
  final int count;
  final String targetLabel;
  final List<ParsedExpense> items;

  /// The local id of each of [items].
  final List<String> localIds;

  const AiLogSuccess({
    required this.count,
    required this.targetLabel,
    required this.items,
    this.localIds = const [],
  });
}

class AiSharedInputFile {
  final String path;
  final String? name;
  final String? mimeType;

  const AiSharedInputFile({required this.path, this.name, this.mimeType});
}

Map<String, dynamic>? _asStringDynamicMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return value.map((key, entry) => MapEntry(key.toString(), entry));
  }
  return null;
}

List<Map<String, dynamic>> _asMapList(Object? value) {
  if (value is! List) return const [];
  return value
      .map(_asStringDynamicMap)
      .whereType<Map<String, dynamic>>()
      .toList(growable: false);
}

Map<String, dynamic> _unwrapFunctionData(Object? responseData) {
  final payload = _asStringDynamicMap(responseData);
  if (payload == null) {
    throw Exception('Unexpected response shape from Edge Function');
  }
  return payload;
}

Map<String, dynamic>? _extractSavedEntryPayload(Object? responseData) {
  final payload = _asStringDynamicMap(responseData);
  if (payload == null) return null;

  final nested = _asStringDynamicMap(payload['data']);
  if (nested != null) return nested;

  if (payload.containsKey('id') && payload['id'] != null) {
    return payload;
  }

  return null;
}

double? _parseAmountValue(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim());
  return null;
}

String? _resolveHouseholdIdForAi(ProviderContainer ref) {
  final scope = ref.read(householdScopeProvider);
  return scope.activeAccountHouseholdId;
}

String _resolveLogTargetLabel(BuildContext context, ProviderContainer ref) {
  final householdId = _resolveHouseholdIdForAi(ref);
  if (householdId == null) return context.l10n.personalScope;

  final selected = ref.read(selectedHouseholdProvider);
  return selected.household?.name ?? context.l10n.forUs;
}

String _resolveLogTargetLabelFromInputTarget(
  BuildContext context,
  ProviderContainer ref, {
  required AiInputTarget? inputTarget,
}) {
  if (inputTarget == null) {
    return _resolveLogTargetLabel(context, ref);
  }

  final explicitLabel = inputTarget.spaceLabel?.trim();
  if (explicitLabel != null && explicitLabel.isNotEmpty) {
    return explicitLabel;
  }

  final householdId = inputTarget.householdId?.trim();
  if (householdId == null || householdId.isEmpty) {
    return context.l10n.personalScope;
  }

  final selected = ref.read(selectedHouseholdProvider);
  if (selected.household?.id == householdId) {
    final selectedName = selected.household?.name.trim();
    if (selectedName != null && selectedName.isNotEmpty) return selectedName;
  }

  final userId = ref.read(authProvider).uid.trim();
  if (userId.isNotEmpty) {
    final households =
        ref.read(userHouseholdsProvider(userId)).valueOrNull ??
        const <Household>[];
    for (final household in households) {
      if (household.id == householdId) {
        final name = household.name.trim();
        if (name.isNotEmpty) return name;
      }
    }
  }

  return context.l10n.forUs;
}

String _truncateForToast(String? value, {int maxLen = 28}) {
  final s = (value ?? '').trim();
  if (s.isEmpty) return '';
  if (s.length <= maxLen) return s;
  return '${s.substring(0, maxLen - 1)}…';
}

String _formatAiLoggedToastMessage(
  BuildContext context, {
  required List<_AiParsedItem> items,
  required String targetLabel,
}) {
  if (items.isEmpty) return context.l10n.failedToAnalyzeNoData;

  final target = targetLabel;
  final count = items.length;
  final allIncome = items.every((e) => e.transaction.isIncome);
  final allExpense = items.every((e) => !e.transaction.isIncome);

  if (count == 1) {
    final tx = items.first.transaction;
    final savedLabel = tx.isIncome
        ? context.l10n.incomeSaved
        : context.l10n.expenseSaved;
    final desc = _truncateForToast(tx.description);
    final detail = desc.isEmpty ? '' : ' • $desc';
    final normalizedCurrency = tx.currency.trim().toUpperCase();
    final canonicalCurrency = canonicalizeCurrencyCode(normalizedCurrency);
    final amountDisplay = canonicalCurrency == null
        ? (normalizedCurrency.isEmpty
              ? formatAmount(tx.amount)
              : '$normalizedCurrency ${formatAmount(tx.amount)}')
        : formatCurrency(tx.amount, canonicalCurrency, context: context);
    return '$savedLabel $amountDisplay$detail → $target';
  }

  if (allIncome) {
    return '${context.l10n.incomeSaved} ($count) → $target';
  }
  if (allExpense) {
    return '${context.l10n.expenseSaved} ($count) → $target';
  }
  return '${context.l10n.transactions} ($count) → $target';
}

List<Map<String, dynamic>> _buildHouseholdMemberContext(
  ProviderContainer ref,
  String householdId,
) {
  final membersAsync = ref.read(householdMembersProvider(householdId));
  final members = membersAsync.valueOrNull;
  if (members == null || members.isEmpty) return const [];

  return members
      .map(
        (m) => {
          'userId': m.userId,
          if (m.userName != null && m.userName!.trim().isNotEmpty)
            'userName': m.userName,
          if (m.userEmail != null && m.userEmail!.trim().isNotEmpty)
            'userEmail': m.userEmail,
        },
      )
      .toList(growable: false);
}

Household? _resolveHouseholdForAutoSplit(
  ProviderContainer container,
  String householdId,
) {
  final providerHousehold = container
      .read(householdProvider(householdId))
      .valueOrNull;
  if (providerHousehold?.id == householdId) return providerHousehold;

  final userId = container.read(authProvider).uid;
  if (userId.isNotEmpty) {
    final households =
        container.read(userHouseholdsProvider(userId)).valueOrNull ??
        const <Household>[];
    for (final household in households) {
      if (household.id == householdId) return household;
    }
  }

  return null;
}

String resolveAiParsedCategory({
  required Object? rawCategory,
  required Object? rawDescription,
  required bool isIncome,
  bool isInteractive = false,
}) {
  if (isInteractive) {
    if (rawCategory is! String || rawCategory.trim().isEmpty) {
      throw const FormatException('Missing verified category');
    }
    return rawCategory;
  }
  final fallback = isIncome ? 'income' : 'other';
  final category = rawCategory?.toString().trim() ?? '';
  final normalizedCategory = normalizeCategory(category);
  // The user's own category is kept (owner rule 2026-12-16).
  if (getUserCustomCategoryNames().contains(normalizedCategory)) {
    return normalizedCategory;
  }
  final builtinCategory = resolveBuiltinCategoryKeyAcrossLocales(
    normalizedCategory,
  );
  if (builtinCategory != null &&
      builtinCategory != 'other' &&
      builtinCategory != 'uncategorized') {
    return builtinCategory;
  }

  final description = rawDescription?.toString().trim() ?? '';
  final normalizedDescription = normalizeCategory(description);
  final descriptionCategory = resolveBuiltinCategoryKeyAcrossLocales(
    normalizedDescription,
  );
  if (descriptionCategory != null &&
      descriptionCategory != 'other' &&
      descriptionCategory != 'uncategorized') {
    return descriptionCategory;
  }

  return builtinCategory ?? fallback;
}

Future<_AutoSplitContext?> _loadAutoSplitContext(
  ProviderContainer container, {
  required String householdId,
}) {
  final selectedHousehold = _resolveHouseholdForAutoSplit(
    container,
    householdId,
  );

  if (container.read(networkReachabilityProvider).valueOrNull == false) {
    final members = container
        .read(householdMembersProvider(householdId))
        .valueOrNull;
    return Future.value(
      selectedHousehold != null && members != null && members.isNotEmpty
          ? _AutoSplitContext(household: selectedHousehold, members: members)
          : null,
    );
  }

  Future<Household?> resolveHousehold() async {
    try {
      final fresh = await container
          .read(householdRepositoryProvider)
          .getHousehold(householdId);
      if (fresh != null) {
        if (selectedHousehold != null &&
            selectedHousehold.updatedAt.isAfter(fresh.updatedAt)) {
          return selectedHousehold;
        }
        return fresh;
      }
    } catch (error) {}
    if (selectedHousehold != null) return selectedHousehold;
    return await container.read(householdProvider(householdId).future);
  }

  Future<List<HouseholdMember>> resolveMembers() async {
    final cached = container
        .read(householdMembersProvider(householdId))
        .valueOrNull;
    if (cached != null) return cached;
    return await container
        .read(householdRepositoryProvider)
        .getHouseholdMembers(householdId);
  }

  return Future.wait<Object?>([resolveHousehold(), resolveMembers()])
      .then((results) {
        final household = results[0] as Household?;
        final members = results[1] as List<HouseholdMember>?;
        if (household == null || members == null || members.isEmpty)
          return null;
        return _AutoSplitContext(household: household, members: members);
      })
      .catchError((_) => null);
}

Future<void> _persistAiTransactions(
  ProviderContainer container, {
  required String userId,
  required String? householdId,
  required bool isPortfolio,
  required List<_AiParsedItem> transactions,
  required String? accountId,
  required List<String> receiptIdempotencyKeys,
  String? accountCurrency,
  _AutoSplitContext? autoSplitContext,
  String? localImagePath,
  BuildContext? candidateReviewContext,
  AiInputCapture? capturedInput,
  String? captureDestinationKey,
  bool Function()? isCaptureActive,
  AiInputPocket? pocket,
}) async {
  final pocketId = pocket?.id;
  if (transactions.isEmpty) return;

  final clientCreatedAtIso = DateTime.now().toUtc().toIso8601String();
  final batchTraceBase = sha256
      .convert(
        utf8.encode(
          [
            userId,
            householdId ?? '',
            clientCreatedAtIso,
            ...transactions.map((item) => item.optimisticId),
          ].join('|'),
        ),
      )
      .toString();
  MonekoDatabase? localDatabase;
  var queuedLocally = false;
  final merchantReviews = <_AiMerchantReview>[];
  void queueMerchantReview(
    _AiPreparedMutation prepared,
    ExpenseEntry savedEntry,
  ) {
    final transaction = prepared.item.transaction;
    final query = transaction.merchant?.trim();
    if (query == null ||
        query.isEmpty ||
        transaction.merchantCandidates.isEmpty) {
      return;
    }
    merchantReviews.add(
      _AiMerchantReview(
        transactionId: savedEntry.id,
        query: query,
        candidates: transaction.merchantCandidates
            .map(
              (candidate) => {
                'name': candidate.name,
                'domain': candidate.domain,
              },
            )
            .toList(growable: false),
      ),
    );
  }

  void showNextMerchantReview() {
    final reviewContext = candidateReviewContext;
    if (merchantReviews.isEmpty ||
        reviewContext == null ||
        !reviewContext.mounted) {
      return;
    }
    final review = merchantReviews.first;
    unawaited(
      showAnalyzedMerchantCandidateSheet(
        context: reviewContext,
        transactionId: review.transactionId,
        query: review.query,
        candidates: review.candidates,
      ),
    );
  }

  final fallbackAccountId = accountId?.trim();
  String? resolveAccountIdForCurrency(String currency) {
    final normalizedCurrency = currency.trim().toUpperCase();
    if (fallbackAccountId != null &&
        accountCurrency != null &&
        normalizedCurrency == accountCurrency.trim().toUpperCase()) {
      return fallbackAccountId;
    }
    return null;
  }

  Future<void> cacheSavedEntriesAndRefresh(
    List<ExpenseEntry> savedEntries,
  ) async {
    final cacheable = savedEntries
        .where((entry) => entry.userId?.trim().isNotEmpty == true)
        .map(
          (entry) => isCanonicalHouseholdSplitGroupId(entry.splitGroupId)
              ? entry
              : entry.copyWith(clearSplitGroupId: true),
        )
        .toList(growable: false);
    if (cacheable.isEmpty) return;

    try {
      final MonekoDatabase database =
          localDatabase ?? await container.read(localDatabaseProvider.future);
      localDatabase = database;
      await database.upsertTransactions(
        cacheable,
        syncStatus: localSyncStatusSynced,
      );
    } catch (error) {}

    container.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
    container
            .read(dashboardCurrencySummariesRefreshSignalProvider.notifier)
            .state +=
        1;
  }

  Future<void> replaceLocalOptimisticTransaction({
    required String optimisticId,
    required ExpenseEntry savedEntry,
    required TransactionMutationMetadata metadata,
  }) async {
    try {
      await localDatabase?.replaceOptimisticTransaction(
        optimisticId: optimisticId,
        savedEntry: savedEntry,
        clientMutationId: metadata.clientMutationId,
      );
    } catch (error) {}
  }

  String? normalizeBucketId(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  Map<String, dynamic>? normalizeRecurrenceRule(
    Map<String, dynamic> raw,
    String fallbackAnchorDate,
  ) {
    String? normalizeCalendarDateString(dynamic value) {
      final parsed = parseCalendarDateFromFlexibleInput(value?.toString());
      return parsed == null ? null : formatDateOnlyYmd(parsed);
    }

    final sourceRule = raw['recurrence_rule'] ?? raw['recurrenceRule'];
    final sourceMap = sourceRule is Map
        ? Map<String, dynamic>.from(sourceRule)
        : <String, dynamic>{};

    final rawFrequency = sourceMap['frequency'] ?? raw['frequency'];
    final frequency = rawFrequency is String
        ? rawFrequency.trim().toLowerCase()
        : '';
    const allowedFrequencies = <String>{
      'daily',
      'weekly',
      'biweekly',
      'monthly',
      'yearly',
      'custom',
    };
    if (!allowedFrequencies.contains(frequency)) {
      return null;
    }

    final rawAnchorDate = sourceMap['anchor_date'] ?? sourceMap['anchorDate'];
    final anchorDate =
        normalizeCalendarDateString(rawAnchorDate) ?? fallbackAnchorDate;

    final normalizedRule = <String, dynamic>{
      'frequency': frequency,
      'anchor_date': anchorDate,
    };

    final rawEndDate = sourceMap['end_date'] ?? sourceMap['endDate'];
    final normalizedEndDate = normalizeCalendarDateString(rawEndDate);
    if (normalizedEndDate != null) {
      normalizedRule['end_date'] = normalizedEndDate;
    }

    final rawInterval = sourceMap['interval'];
    if (rawInterval is num && rawInterval > 0) {
      normalizedRule['interval'] = rawInterval.toInt();
    }

    final rawReminder = sourceMap['reminder'];
    if (rawReminder is Map) {
      final reminder = Map<String, dynamic>.from(rawReminder);
      final rawEnabled = reminder['enabled'];
      final rawValue = reminder['value'];
      final rawUnit = reminder['unit'];
      if (rawEnabled is bool &&
          rawValue is num &&
          rawValue > 0 &&
          rawUnit is String) {
        final unit = rawUnit.trim().toLowerCase();
        if (unit == 'days' || unit == 'hours') {
          normalizedRule['reminder'] = <String, dynamic>{
            'enabled': rawEnabled,
            'value': rawValue,
            'unit': unit,
          };
        }
      }
    }

    return normalizedRule;
  }

  Future<ExpenseEntry> upsertSavedEntry({
    required _AiPreparedMutation prepared,
    required ExpenseEntry savedEntry,
  }) async {
    final optimisticId = prepared.item.optimisticId;
    final savedReceiptImageUrl = savedEntry.receiptImageUrl?.trim();
    final optimisticLocalReceiptPath = prepared
        .item
        .optimisticEntry
        .localReceiptImagePath
        ?.trim();
    var entryToStore = savedEntry.copyWith(
      clientRecordId: prepared.metadata.clientRecordId,
      clientMutationId: prepared.metadata.clientMutationId,
      idempotencyKey: prepared.metadata.idempotencyKey,
      merchantId: savedEntry.merchantId ?? prepared.item.transaction.merchantId,
      merchantDomain:
          savedEntry.merchantDomain ?? prepared.item.transaction.merchantDomain,
      merchantLogoUrl: savedEntry.merchantLogoUrl,
      merchantStructuredName:
          savedEntry.merchantStructuredName ??
          prepared.item.transaction.merchantStructuredName,
      localReceiptImagePath:
          !prepared.item.transaction.isIncome &&
              (savedReceiptImageUrl == null || savedReceiptImageUrl.isEmpty) &&
              optimisticLocalReceiptPath != null &&
              optimisticLocalReceiptPath.isNotEmpty
          ? optimisticLocalReceiptPath
          : savedEntry.localReceiptImagePath,
    );
    if (savedEntry.id.isNotEmpty) {
      container
          .read(householdOptimisticExpensesProvider.notifier)
          .removeExpenseByIdAcrossHouseholds(savedEntry.id);
    }
    final fromBucket = normalizeBucketId(householdId);
    entryToStore = replaceOptimisticTransactionWithContainer(
      container: container,
      optimisticId: optimisticId,
      savedEntry: entryToStore,
      householdId: fromBucket,
    );
    // The UI may temporarily use an `optimistic_split_*` ID to keep its
    // in-memory transaction/split pair coherent. That identifier is not
    // queryable after a restart, so never persist it as a synced relationship.
    // The canonical split fetch below replaces this row once the backend UUID
    // is available.
    final durableEntryToStore =
        isCanonicalHouseholdSplitGroupId(entryToStore.splitGroupId)
        ? entryToStore
        : entryToStore.copyWith(clearSplitGroupId: true);

    await replaceLocalOptimisticTransaction(
      optimisticId: optimisticId,
      savedEntry: durableEntryToStore,
      metadata: prepared.metadata,
    );
    return entryToStore;
  }

  Future<Map<String, ExpenseEntry>> attachOptimisticSplitsForSavedExpenses(
    Map<String, ExpenseEntry> savedExpensesById,
  ) async {
    bool ownsCapture() => container.read(authProvider).uid == userId;
    if (!ownsCapture()) return const <String, ExpenseEntry>{};
    if (savedExpensesById.isEmpty) return const <String, ExpenseEntry>{};
    final targetHouseholdId = householdId?.trim();
    if (targetHouseholdId == null || targetHouseholdId.isEmpty) {
      return const <String, ExpenseEntry>{};
    }
    if (isPortfolio) return const <String, ExpenseEntry>{};

    try {
      final repository = container.read(householdRepositoryProvider);
      const maxAttempts = 5;
      const delay = Duration(milliseconds: 250);

      List<ExpenseSplitGroup> splits = const <ExpenseSplitGroup>[];
      Map<String, ExpenseSplitGroup> splitsByExpenseId =
          const <String, ExpenseSplitGroup>{};

      for (var attempt = 1; attempt <= maxAttempts; attempt++) {
        if (!ownsCapture()) return const <String, ExpenseEntry>{};
        splits = await repository.getHouseholdSplits(
          householdId: targetHouseholdId,
        );
        if (!ownsCapture()) return const <String, ExpenseEntry>{};

        splitsByExpenseId = {
          for (final group in splits) group.expenseId: group,
        };

        final missing = savedExpensesById.keys
            .where((id) => !splitsByExpenseId.containsKey(id))
            .toList(growable: false);

        if (missing.isEmpty || attempt == maxAttempts) break;
        await Future.delayed(delay);
      }

      if (splitsByExpenseId.isEmpty) return const <String, ExpenseEntry>{};
      await cacheHouseholdSplitsSnapshot(
        userId: userId,
        params: HouseholdSplitsParams(householdId: targetHouseholdId),
        splits: splits,
      );
      if (!ownsCapture()) return const <String, ExpenseEntry>{};

      final splitsNotifier = container.read(
        householdOptimisticSplitsProvider.notifier,
      );
      final expensesNotifier = container.read(
        householdOptimisticExpensesProvider.notifier,
      );
      final updatedEntries = <String, ExpenseEntry>{};

      for (final entry in savedExpensesById.values) {
        final group = splitsByExpenseId[entry.id];
        if (group == null) continue;
        splitsNotifier.addSplitGroup(targetHouseholdId, group);

        final splitGroupId = entry.splitGroupId?.trim();
        if (splitGroupId != group.id) {
          final updated = entry.copyWith(splitGroupId: group.id);
          updatedEntries[updated.id] = updated;
          expensesNotifier.replaceExpense(targetHouseholdId, entry.id, updated);
        }
      }

      if (updatedEntries.isNotEmpty) {
        try {
          final MonekoDatabase database =
              localDatabase ??
              await container.read(localDatabaseProvider.future);
          localDatabase = database;
          await database.upsertTransactions(
            updatedEntries.values.toList(growable: false),
            syncStatus: localSyncStatusSynced,
            preserveLocalPending: false,
          );
        } catch (error) {}
      }

      return updatedEntries;
    } catch (error) {}
    return const <String, ExpenseEntry>{};
  }

  // Upload receipt image first (if any) - shared across all transactions
  String? receiptUrl;
  final hasReceiptExpense =
      localImagePath != null &&
      localImagePath.isNotEmpty &&
      transactions.any((item) => !item.transaction.isIncome);
  Object? receiptUploadError;
  if (capturedInput == null &&
      localImagePath != null &&
      localImagePath.isNotEmpty) {
    try {
      receiptUrl = await _uploadReceiptImageForAiQueue(
        File(localImagePath),
        userId,
      );
    } catch (error) {
      receiptUploadError = error;
    }
  }
  var shouldDeferForReceiptUpload =
      hasReceiptExpense &&
      (capturedInput != null ||
          (receiptUrl == null &&
              receiptUploadError != null &&
              _shouldKeepQueuedLocalMutation(receiptUploadError)));
  String? durableReceiptImagePath;
  if (shouldDeferForReceiptUpload) {
    try {
      durableReceiptImagePath = await _copyPendingAiInputFile(
        source: File(localImagePath),
        prefix: 'receipt',
        fallbackExtension: 'jpg',
      );
    } catch (error) {
      if (capturedInput != null) rethrow;
      shouldDeferForReceiptUpload = false;
    }
  }

  // Build both the batch payload and individual outbox payloads. The outbox
  // makes AI saves survive weak/offline network and app restarts.
  final preparedMutations = transactions
      .map((item) {
        final tx = item.transaction;
        final isIncome = tx.isIncome;
        final isRecurring = resolveAiIsRecurring(item.raw);
        final mutationMetadata = buildTransactionMutationMetadata(
          item.optimisticId,
        );
        final recurrenceRule = normalizeRecurrenceRule(
          item.raw,
          formatDateOnlyYmd(tx.date),
        );

        // Extract payer and splits for household transactions.
        final rawPayerUserId = item.raw['payerUserId'];
        final payerUserId =
            rawPayerUserId is String && rawPayerUserId.trim().isNotEmpty
            ? rawPayerUserId.trim()
            : null;

        final autoSplitEnabled =
            autoSplitContext?.household.autoSplitEnabled != false;
        final explicitCustomSplits = normalizeExplicitCustomSplitsPayload(
          item.raw['customSplits'],
        );
        // Stored defaults stay server-resolved. Sending one back as an explicit
        // request would let a stale client override a newly disabled household
        // setting.
        final effectiveCustomSplits = explicitCustomSplits;

        final resolvedAccountIdForTransaction = resolveAccountIdForCurrency(
          tx.currency,
        );
        final actorNotification = buildAiActorNotificationRequest(
          isRecurring: isRecurring,
          idempotencyKey: mutationMetadata.idempotencyKey,
          receiptIdempotencyKeys: receiptIdempotencyKeys,
        );

        final commonRequestBody = <String, dynamic>{
          'amount': tx.amount,
          'category': tx.category,
          'categoryAlreadyResolved': true,
          'currency': tx.currency,
          'date': formatDateOnlyYmd(tx.date),
          // Interactive destinations are already resolved. An explicit null must
          // survive the outbox so saving cannot silently bind a primary wallet.
          if (item.destination != null ||
              (resolvedAccountIdForTransaction != null &&
                  resolvedAccountIdForTransaction.isNotEmpty))
            'accountId': resolvedAccountIdForTransaction,
          'clientCreatedAt': item.optimisticEntry.createdAt
              .toUtc()
              .toIso8601String(),
          ...mutationMetadata.toRequestJson(),
          if (isRecurring) 'isRecurring': true,
          if (isRecurring && recurrenceRule != null)
            'recurrence_rule': recurrenceRule,
          if (tx.description?.isNotEmpty == true) 'description': tx.description,
          if (tx.merchant?.isNotEmpty == true) 'merchant': tx.merchant,
          if (tx.merchantId?.isNotEmpty == true) 'merchantId': tx.merchantId,
          if (tx.merchantStructuredName?.isNotEmpty == true)
            'merchantStructuredName': tx.merchantStructuredName,
          if (tx.merchantAutoResolutionBlocked)
            'merchantAutoResolutionBlocked': true,
          if (tx.breakdown?.isNotEmpty == true) 'breakdown': tx.breakdown,
          if (receiptUrl != null && !isIncome) 'receiptImageUrl': receiptUrl,
          if ((item.destination != null ||
                  autoSplitEnabled ||
                  explicitCustomSplits != null) &&
              payerUserId != null)
            'payerUserId': payerUserId,
          if (effectiveCustomSplits != null)
            'customSplits': effectiveCustomSplits,
          // Income ownerType/privacyScope use backend defaults.
        };
        // Explicit Pocket: saved with the expense in one transaction, or not
        // at all. Income and recurring templates are never Pocket members.
        final explicitPocketId = pocketId != null && !isIncome && !isRecurring
            ? pocketId
            : null;

        return _AiPreparedMutation(
          item: item,
          metadata: mutationMetadata,
          functionName: isIncome ? 'save-income' : 'save-expense',
          individualRequestBody: <String, dynamic>{
            'userId': userId,
            ...commonRequestBody,
            if (tx.currencyIsFallback) 'currencyIsFallback': true,
            if (explicitPocketId != null) 'pocketId': explicitPocketId,
            if (householdId != null && householdId.isNotEmpty)
              'householdId': householdId,
            if (householdId != null && householdId.isNotEmpty)
              'isPortfolio': isPortfolio,
            if (actorNotification != null)
              'actorNotification': actorNotification,
          },
          batchRequestBody: <String, dynamic>{
            'type': isIncome ? 'income' : 'expense',
            ...commonRequestBody,
          },
        );
      })
      .toList(growable: false);

  // Without its rows nothing would ever find the copy again to remove it.
  Future<void> discardReceiptCopy() async {
    final path = durableReceiptImagePath;
    if (path == null) return;
    try {
      await File(path).delete();
    } catch (_) {}
  }

  final batchTransactions = preparedMutations
      .map((prepared) => prepared.batchRequestBody)
      .toList(growable: false);

  try {
    final database = await container.read(localDatabaseProvider.future);
    localDatabase = database;
    final localMutations = preparedMutations
        .map((prepared) {
          final entryForLocalQueue =
              shouldDeferForReceiptUpload &&
                  !prepared.item.transaction.isIncome &&
                  durableReceiptImagePath != null
              ? prepared.item.optimisticEntry.copyWith(
                  localReceiptImagePath: durableReceiptImagePath,
                )
              : prepared.item.optimisticEntry;
          if (!identical(entryForLocalQueue, prepared.item.optimisticEntry)) {
            replaceOptimisticTransactionWithContainer(
              container: container,
              optimisticId: prepared.item.optimisticId,
              savedEntry: entryForLocalQueue,
              householdId: householdId,
            );
          }
          return (
            entry: entryForLocalQueue,
            clientMutationId: prepared.metadata.clientMutationId,
            operation: 'create',
            payload: <String, dynamic>{
              if (capturedInput != null) 'aiCaptureId': capturedInput.id,
              ...prepared.metadata.toRequestJson(),
              'transaction': entryForLocalQueue.toJson(),
              'functionName': prepared.functionName,
              'requestBody': prepared.individualRequestBody,
              // The selection behind an explicit Pocket, so a draft held for
              // review reopens in the same context (fixed or chosen).
              if (pocket != null &&
                  prepared.individualRequestBody['pocketId'] != null)
                'pocketSelection': pocket.toJson(),
              if (shouldDeferForReceiptUpload &&
                  !prepared.item.transaction.isIncome)
                'localReceiptImagePath': durableReceiptImagePath,
            },
          );
        })
        .toList(growable: false);
    if (capturedInput != null) {
      await container.read(aiInputCancellationProvider).reconcile();
      if (isCaptureActive?.call() != true) {
        throw StateError('AI capture owner is no longer active');
      }
      final wrote = await database.materializeAiInputDestination(
        clientMutationId: capturedInput.mutation.clientMutationId,
        userId: userId,
        expectedReadyResponseJson: jsonEncode(capturedInput.readyResponse),
        destinationKey: captureDestinationKey!,
        mutations: localMutations,
      );
      logAiCaptureStage(
        'transaction_handoff',
        captureId: capturedInput.id,
        accepted: wrote,
        itemCount: localMutations.length,
      );
      if (!wrote) await discardReceiptCopy();
    } else {
      await database.writeOptimisticTransactionBatch(localMutations);
    }
    queuedLocally = true;

    announceUnsentEntries(container.read);
  } catch (error, stackTrace) {
    logAiCaptureStage(
      'transaction_handoff_failed',
      captureId: capturedInput?.id,
      error: error,
      stackTrace: stackTrace,
    );
    if (capturedInput != null) {
      if (!queuedLocally) await discardReceiptCopy();
      rethrow;
    }
  }

  if (capturedInput != null) {
    logAiCaptureStage('outbox_drain_requested', captureId: capturedInput.id);
    scheduleMobileOutboxDrain(
      container,
      maxMutations: max(20, preparedMutations.length),
    );
    return;
  }

  if (shouldDeferForReceiptUpload && queuedLocally) {
    scheduleMobileOutboxDrain(
      container,
      maxMutations: max(20, preparedMutations.length),
    );
    return;
  }

  // The batch endpoint has no Pocket inclusion; keyed outbox saves do.
  if (pocketId != null) {
    if (queuedLocally) {
      scheduleMobileOutboxDrain(
        container,
        maxMutations: max(20, preparedMutations.length),
      );
    }
    return;
  }

  // A save naming a wallet created on this device is sent by the outbox,
  // which first resolves the wallet's server ID; sent here it would be
  // refused and the entry lost.
  final queuedDatabase = localDatabase;
  if (queuedLocally && queuedDatabase != null) {
    for (final prepared in preparedMutations) {
      if (await queuedDatabase.mutationWaitsForEarlierWrite(
        prepared.metadata.clientMutationId,
      )) {
        scheduleMobileOutboxDrain(
          container,
          maxMutations: max(20, preparedMutations.length),
        );
        return;
      }
    }
  }

  try {
    final batches = chunkList(batchTransactions, _maxBatchSize);
    var batchOffset = 0;

    var didPersistAny = false;
    final savedEntries = <ExpenseEntry>[];
    final savedExpenseEntriesById = <String, ExpenseEntry>{};

    for (var batchIndex = 0; batchIndex < batches.length; batchIndex++) {
      final batch = batches[batchIndex];

      final response = await supabase.functions
          .invoke(
            'save-transactions-batch',
            body: {
              'userId': userId,
              'debugTraceId': 'mobile-ai-$batchTraceBase-$batchOffset',
              if (householdId != null && householdId.isNotEmpty)
                'householdId': householdId,
              if (householdId != null && householdId.isNotEmpty)
                'isPortfolio': isPortfolio,
              'transactions': batch,
            },
          )
          .timeout(_kAiRequestTimeout);

      if (response.data == null) {
        throw Exception('No response from save-transactions-batch');
      }

      final responseData = _unwrapFunctionData(response.data);
      final results = _asMapList(responseData['results']);

      final backendSucceeded = responseData['success'] == true;
      final hasStructuredResults = results.isNotEmpty;

      if (!backendSucceeded && !hasStructuredResults) {
        final backendError = responseData['error']?.toString();
        throw Exception(backendError ?? 'Batch save failed');
      }

      if (hasStructuredResults) {
        // Map results back to optimistic entries by index
        for (final resultItem in results) {
          final result = resultItem;
          final index = (result['index'] as num?)?.toInt();
          final success = result['success'] == true;
          final data = _asStringDynamicMap(result['data']);

          if (index == null) {
            continue;
          }

          final originalIndex = batchOffset + index;
          if (originalIndex < 0 || originalIndex >= preparedMutations.length) {
            continue;
          }

          final prepared = preparedMutations[originalIndex];
          final originalItem = prepared.item;

          if (success && data != null) {
            final savedEntry = ExpenseEntry.fromJson(data);
            final storedEntry = await upsertSavedEntry(
              prepared: prepared,
              savedEntry: savedEntry,
            );
            queueMerchantReview(prepared, storedEntry);
            didPersistAny = true;
            savedEntries.add(storedEntry);
            if (!originalItem.transaction.isIncome) {
              savedExpenseEntriesById[storedEntry.id] = storedEntry;
            }
          } else {
            if (queuedLocally &&
                shouldKeepQueuedAiBatchFailureForRetry(result)) {
              scheduleMobileOutboxDrain(
                container,
                maxMutations: max(20, preparedMutations.length),
              );
              continue;
            }
            // Remove failed optimistic entry
            removeOptimisticTransactionWithContainer(
              container: container,
              optimisticId: originalItem.optimisticId,
              householdId: householdId,
            );
            await localDatabase?.rollbackOptimisticTransaction(
              optimisticId: originalItem.optimisticId,
              clientMutationId: prepared.metadata.clientMutationId,
              error: result['error'] ?? 'Batch item failed',
            );
            container
                .read(appMutationErrorProvider.notifier)
                .state = AppMutationErrorEvent(
              id: prepared.metadata.clientMutationId,
              feature: 'transaction',
            );
          }
        }
      }

      batchOffset += batch.length;
    }

    final splitAdjustedEntries = await attachOptimisticSplitsForSavedExpenses(
      savedExpenseEntriesById,
    );
    if (splitAdjustedEntries.isNotEmpty) {
      for (var index = 0; index < savedEntries.length; index++) {
        savedEntries[index] =
            splitAdjustedEntries[savedEntries[index].id] ?? savedEntries[index];
      }
      savedExpenseEntriesById.addAll(splitAdjustedEntries);
    }
    await cacheSavedEntriesAndRefresh(savedEntries);
    showNextMerchantReview();

    if (didPersistAny) {
      await container
          .read(expenseSaveNotifierProvider.notifier)
          .invalidateAfterBatch(
            userId: userId,
            householdId: householdId,
            refreshAnalytics: false,
            refreshTransactionFeed: false,
            emitDashboardRefresh: false,
            refreshWallets: false,
            invalidateHouseholdProviders: false,
          );
    }
  } catch (error) {
    final shouldFallback = shouldFallbackForBatchError(error);

    if (shouldFallback) {
      // Save transactions individually using existing endpoints
      var savedCount = 0;
      var keptQueuedForRetry = false;
      final savedEntries = <ExpenseEntry>[];
      final savedExpenseEntriesById = <String, ExpenseEntry>{};

      for (final prepared in preparedMutations) {
        final item = prepared.item;
        try {
          final response = await supabase.functions
              .invoke(
                prepared.functionName,
                body: prepared.individualRequestBody,
              )
              .timeout(_kAiRequestTimeout);

          final savedPayload = _extractSavedEntryPayload(response.data);

          if (savedPayload != null) {
            final savedEntry = ExpenseEntry.fromJson(savedPayload);
            final storedEntry = await upsertSavedEntry(
              prepared: prepared,
              savedEntry: savedEntry,
            );
            queueMerchantReview(prepared, storedEntry);
            savedCount++;
            savedEntries.add(storedEntry);
            if (!item.transaction.isIncome) {
              savedExpenseEntriesById[storedEntry.id] = storedEntry;
            }
          } else {
            throw Exception(
              'No saved transaction data returned from ${prepared.functionName}',
            );
          }
        } catch (itemError) {
          if (queuedLocally &&
              (isSpaceSaveRefusal(itemError, householdId) ||
                  _shouldKeepQueuedLocalMutation(itemError))) {
            keptQueuedForRetry = true;
            continue;
          }
          removeOptimisticTransactionWithContainer(
            container: container,
            optimisticId: item.optimisticId,
            householdId: householdId,
          );
          await localDatabase?.rollbackOptimisticTransaction(
            optimisticId: item.optimisticId,
            clientMutationId: prepared.metadata.clientMutationId,
            error: itemError,
          );
        }
      }

      if (savedExpenseEntriesById.isNotEmpty) {
        final splitAdjustedEntries =
            await attachOptimisticSplitsForSavedExpenses(
              savedExpenseEntriesById,
            );
        if (splitAdjustedEntries.isNotEmpty) {
          for (var index = 0; index < savedEntries.length; index++) {
            savedEntries[index] =
                splitAdjustedEntries[savedEntries[index].id] ??
                savedEntries[index];
          }
          savedExpenseEntriesById.addAll(splitAdjustedEntries);
        }
      }

      await cacheSavedEntriesAndRefresh(savedEntries);
      showNextMerchantReview();

      if (savedCount > 0) {
        await container
            .read(expenseSaveNotifierProvider.notifier)
            .invalidateAfterBatch(
              userId: userId,
              householdId: householdId,
              refreshAnalytics: false,
              refreshTransactionFeed: false,
              emitDashboardRefresh: false,
              refreshWallets: false,
              invalidateHouseholdProviders: false,
            );
      }

      if (keptQueuedForRetry) {
        scheduleMobileOutboxDrain(
          container,
          maxMutations: max(20, preparedMutations.length),
        );
      }

      return; // Exit successfully after fallback
    }

    if (queuedLocally &&
        (isSpaceSaveRefusal(error, householdId) ||
            _shouldKeepQueuedLocalMutation(error))) {
      container.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
      container.read(dashboardRefreshSignalProvider.notifier).state += 1;
      scheduleMobileOutboxDrain(
        container,
        maxMutations: max(20, preparedMutations.length),
      );
      return;
    }

    // For non-recoverable errors, remove all optimistic entries and rethrow
    for (final prepared in preparedMutations) {
      final item = prepared.item;
      removeOptimisticTransactionWithContainer(
        container: container,
        optimisticId: item.optimisticId,
        householdId: householdId,
      );
      await localDatabase?.rollbackOptimisticTransaction(
        optimisticId: item.optimisticId,
        clientMutationId: prepared.metadata.clientMutationId,
        error: error,
      );
    }

    rethrow;
  }
}

bool shouldFallbackForBatchError(Object error) {
  final message = error.toString().toLowerCase();
  if (message.contains('404') || message.contains('not_found')) {
    return true;
  }
  if (message.contains('bad file descriptor')) {
    return true;
  }
  if (message.contains('status: 503') ||
      message.contains('service is temporarily unavailable') ||
      message.contains('supabase_edge_runtime_error')) {
    return true;
  }
  // Backend rejected the batch size — fall back to individual saves.
  if (message.contains('batch size exceeds')) {
    return true;
  }
  return false;
}

bool _shouldKeepQueuedLocalMutation(Object error) {
  return ErrorHandler.isRetryable(error);
}

bool shouldQueueAiInputForRetry(Object error) =>
    _shouldKeepQueuedLocalMutation(error);

bool shouldKeepQueuedAiBatchFailureForRetry(Map<String, dynamic> result) {
  final retryable = result['retryable'];
  if (retryable is bool) return retryable;
  final status = result['status'];
  if (status is int && status >= 400) {
    return status == 401 ||
        status == 408 ||
        status == 425 ||
        status == 429 ||
        status >= 500;
  }
  if (const {
    'VALIDATION_ERROR',
    'INVALID_REQUEST',
    'BAD_REQUEST',
    'FORBIDDEN',
    'SUBSCRIPTION_REQUIRED',
  }.contains(result['code'])) {
    return false;
  }
  // Legacy batch results carry only a message. That cannot establish whether
  // the write committed or whether rejection is terminal. Individual outbox
  // replay uses the same idempotency key and authoritative error classifier.
  return true;
}

Map<String, dynamic> buildQueuedAiInputPayload({
  required String userId,
  required String? householdId,
  required bool isPortfolio,
  required String? accountId,
  String? accountCurrency,
  required Map<String, dynamic> analysisBody,
  String? localImagePath,
  String? imageContentType,
  String? localAudioPath,
  String? audioContentType,
}) {
  final body = Map<String, dynamic>.from(analysisBody)
    ..remove('image')
    ..remove('audio');
  final normalizedHouseholdId = householdId?.trim();
  final normalizedAccountId = accountId?.trim();
  final normalizedAccountCurrency = accountCurrency?.trim().toUpperCase();
  final normalizedImagePath = localImagePath?.trim();
  final normalizedAudioPath = localAudioPath?.trim();

  return <String, dynamic>{
    'userId': userId,
    'body': body,
    if (normalizedHouseholdId != null && normalizedHouseholdId.isNotEmpty)
      'householdId': normalizedHouseholdId,
    if (normalizedHouseholdId != null && normalizedHouseholdId.isNotEmpty)
      'isPortfolio': isPortfolio,
    if (normalizedAccountId != null && normalizedAccountId.isNotEmpty)
      'accountId': normalizedAccountId,
    if (normalizedAccountCurrency != null &&
        normalizedAccountCurrency.isNotEmpty)
      'accountCurrency': normalizedAccountCurrency,
    if (normalizedImagePath != null && normalizedImagePath.isNotEmpty)
      'localImagePath': normalizedImagePath,
    if (normalizedImagePath != null && normalizedImagePath.isNotEmpty)
      'imageContentType': imageContentType ?? 'image/jpeg',
    if (normalizedAudioPath != null && normalizedAudioPath.isNotEmpty)
      'localAudioPath': normalizedAudioPath,
    if (normalizedAudioPath != null && normalizedAudioPath.isNotEmpty)
      'audioContentType': audioContentType ?? 'audio/mpeg',
  };
}

String _fileExtensionFromPath(String path, {String fallback = 'bin'}) {
  final name = path.split('/').last;
  if (!name.contains('.')) return fallback;
  final extension = name.split('.').last.toLowerCase().trim();
  if (!RegExp(r'^[a-z0-9]{1,8}$').hasMatch(extension)) return fallback;
  return extension;
}

String _imageContentTypeForPath(String path) {
  final extension = _fileExtensionFromPath(path, fallback: 'jpg');
  return switch (extension) {
    'png' => 'image/png',
    'heic' => 'image/heic',
    'heif' => 'image/heif',
    'webp' => 'image/webp',
    'jpg' || 'jpeg' => 'image/jpeg',
    _ => 'image/jpeg',
  };
}

bool _isAiImagePath(String path) {
  final extension = _fileExtensionFromPath(path).toLowerCase();
  return extension == 'jpg' ||
      extension == 'jpeg' ||
      extension == 'png' ||
      extension == 'heic' ||
      extension == 'heif' ||
      extension == 'webp';
}

bool _isAiImageInput(AiSharedInputFile file) {
  final mimeType = file.mimeType?.trim().toLowerCase();
  if (mimeType != null && mimeType.startsWith('image/')) return true;
  return _isAiImagePath(file.path);
}

String? _attachmentContentTypeForPath(String path) {
  final extension = _fileExtensionFromPath(path).toLowerCase();
  return switch (extension) {
    'csv' => 'text/csv',
    'pdf' => 'application/pdf',
    'xlsx' =>
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'xls' => 'application/vnd.ms-excel',
    _ => null,
  };
}

String _fileNameFromPath(String path) {
  final name = path.split('/').last.trim();
  return name.isEmpty ? 'shared-file' : name;
}

Future<Directory> _pendingAiInputDirectory() async {
  final documents = await getApplicationDocumentsDirectory();
  final directory = Directory(
    '${documents.path}/$_pendingAiInputDirectoryName',
  );
  if (!await directory.exists()) {
    await directory.create(recursive: true);
  }
  return directory;
}

Future<String> _copyPendingAiInputFile({
  required File source,
  required String prefix,
  String fallbackExtension = 'bin',
}) async {
  if (!await source.exists()) {
    throw FileSystemException(
      'Pending AI input file does not exist',
      source.path,
    );
  }
  final directory = await _pendingAiInputDirectory();
  final extension = _fileExtensionFromPath(
    source.path,
    fallback: fallbackExtension,
  );
  final fileName =
      '${prefix}_${DateTime.now().microsecondsSinceEpoch}_'
      '${Random.secure().nextInt(1 << 32)}.$extension';
  final copy = await source.copy('${directory.path}/$fileName');
  return copy.path;
}

Future<String> _uploadReceiptImageForAiQueue(
  File imageFile,
  String userId,
) async {
  final compressedBytes = await ImageCompressor.compressFile(
    imageFile,
    config: ImageCompressConfig.receipt,
  );
  if (!StorageConfig.isValidFileSize(compressedBytes.length)) {
    throw Exception(
      'Receipt image too large (${StorageConfig.getFileSizeString(compressedBytes.length)}). Max is ${StorageConfig.getFileSizeString(StorageConfig.maxFileSizeBytes)}.',
    );
  }
  final fileName = StorageConfig.newReceiptFileName();
  final path = 'receipts/$userId/$fileName';
  final response = await supabase.storage
      .from('expense-receipts')
      .uploadBinary(
        path,
        compressedBytes,
        fileOptions: const FileOptions(
          contentType: 'image/jpeg',
          cacheControl: '31536000',
        ),
      );
  if (response.isEmpty) throw StateError('Receipt upload failed');
  return supabase.storage.from('expense-receipts').getPublicUrl(path);
}

List<List<T>> chunkList<T>(List<T> items, int maxSize) {
  if (items.isEmpty) return <List<T>>[];
  final chunks = <List<T>>[];
  for (var i = 0; i < items.length; i += maxSize) {
    final end = (i + maxSize) > items.length ? items.length : (i + maxSize);
    chunks.add(items.sublist(i, end));
  }
  return chunks;
}

/// Push confirmation requested for the person saving an AI transaction.
///
/// A receipt with several ordinary items lists every item's save key so the
/// server sends one summary once all of them are stored. Recurring templates
/// never request a push.
Map<String, dynamic>? buildAiActorNotificationRequest({
  required bool isRecurring,
  required String idempotencyKey,
  required List<String> receiptIdempotencyKeys,
}) {
  if (isRecurring) return null;
  return {
    'version': 1,
    if (receiptIdempotencyKeys.length > 1 &&
        receiptIdempotencyKeys.contains(idempotencyKey))
      'groupIdempotencyKeys': List<String>.unmodifiable(receiptIdempotencyKeys),
  };
}

bool resolveAiIsRecurring(Map<String, dynamic> raw) {
  final dynamicValue = raw['is_recurring'] ?? raw['isRecurring'];
  if (dynamicValue is bool) return dynamicValue;
  if (dynamicValue is num) return dynamicValue != 0;
  if (dynamicValue is String) {
    final normalized = dynamicValue.trim().toLowerCase();
    return normalized == 'true' || normalized == '1' || normalized == 'yes';
  }
  return false;
}

DateTime resolveAiTransactionCreatedAt({
  required ParsedExpense transaction,
  required bool isRecurring,
  required String? preferredTimezone,
  DateTime? fallbackNow,
  bool isInteractive = false,
}) {
  final explicitLocalDateTime = transaction.explicitTransactionLocalDateTime;
  if (!isRecurring && explicitLocalDateTime != null) {
    if (isInteractive) {
      return resolveVerifiedAiClock(
        date: formatDateOnlyYmd(transaction.date),
        time: transaction.transactionTime!,
        preferredTimezone: preferredTimezone,
      );
    }
    return utcInstantFromEffectiveLocalDateTime(
      localDateTimeWall: explicitLocalDateTime,
      preferredTimezone: preferredTimezone,
    );
  }
  return fallbackNow ?? DateTime.now();
}

/// Where a user starts an AI entry. Once they agreed to it, the function that
/// reads it wakes up while they still type, speak or pick a photo.
Future<bool> _beginAiEntry(BuildContext context, WidgetRef ref) async {
  if (!await ensureAiProcessingConsent(context, ref) || !context.mounted) {
    return false;
  }
  if (!ref.read(previewModeProvider).isActive) {
    unawaited(ref.read(aiAnalysisWakeProvider).wake());
  }
  return true;
}

Future<void> handleAiCameraCapture(
  BuildContext context,
  WidgetRef ref, {
  AiInputTarget? inputTarget,
  AiInputPocketContext? pocketContext,
  void Function(AiLogSuccess success)? onSuccess,
  bool isOnboarding = false,
}) async {
  if (!await _beginAiEntry(context, ref) || !context.mounted) {
    return;
  }
  final consentOwner = ref.read(aiProcessingConsentProvider.notifier);
  try {
    final cameraRoute = MaterialPageRoute<AiCameraCaptureResult>(
      fullscreenDialog: true,
      builder: (_) => AiCameraCaptureView(
        initialTarget: inputTarget,
        pocketContext: pocketContext,
      ),
    );
    final captured = await Navigator.of(
      context,
      rootNavigator: true,
    ).push(cameraRoute);

    if (captured != null) {
      if (context.mounted && consentOwner.isCurrentActor) {
        await _processExpense(
          context,
          ref,
          imagePath: captured.imagePath,
          inputExit: cameraRoute.completed,
          inputTarget: captured.target,
          onSuccess: onSuccess,
          isOnboarding: isOnboarding,
        );
      }
    }
  } catch (e) {
    if (context.mounted) {
      AppToast.error(
        context,
        ErrorHandler.getUserFriendlyMessage(
          e,
          context: BackendErrorContext.analyzeExpense,
        ),
      );
    }
  }
}

Future<void> handleAiLibraryCapture(
  BuildContext context,
  WidgetRef ref, {
  AiInputTarget? inputTarget,
  AiInputPocketContext? pocketContext,
  void Function(AiLogSuccess success)? onSuccess,
}) async {
  if (!await _beginAiEntry(context, ref) || !context.mounted) {
    return;
  }
  final consentOwner = ref.read(aiProcessingConsentProvider.notifier);
  try {
    final XFile? image = await pickImageWithGuard(
      picker: _imagePicker,
      source: ImageSource.gallery,
      imageQuality: 85,
    );

    if (image == null || !context.mounted || !consentOwner.isCurrentActor) {
      return;
    }

    await _processExpense(
      context,
      ref,
      imagePath: image.path,
      inputTarget:
          inputTarget ??
          resolveDefaultAiInputTarget(ref, pocketContext: pocketContext),
      onSuccess: onSuccess,
    );
  } catch (e) {
    if (context.mounted) {
      AppToast.error(
        context,
        ErrorHandler.getUserFriendlyMessage(
          e,
          context: BackendErrorContext.analyzeExpense,
        ),
      );
    }
  }
}

Future<void> handleAiAudioBytes(
  BuildContext context,
  WidgetRef ref, {
  required Uint8List audioBytes,
  String contentType = 'audio/aac',
  AiInputTarget? inputTarget,
  AiInputPocketContext? pocketContext,
  void Function(AiLogSuccess success)? onSuccess,
}) async {
  if (!context.mounted) return;
  await _processExpense(
    context,
    ref,
    audioBytes: audioBytes,
    audioContentType: contentType,
    inputTarget:
        inputTarget ??
        resolveDefaultAiInputTarget(ref, pocketContext: pocketContext),
    onSuccess: onSuccess,
  );
}

Future<Map<String, dynamic>?> _buildSharedAiAttachment(
  AiSharedInputFile sharedFile,
) async {
  final path = sharedFile.path.trim();
  final file = File(path);
  if (!await file.exists()) return null;

  final contentType =
      _attachmentContentTypeForPath(path) ??
      switch (sharedFile.mimeType?.trim().toLowerCase()) {
        'text/csv' => 'text/csv',
        'application/pdf' => 'application/pdf',
        'application/vnd.ms-excel' => 'application/vnd.ms-excel',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' =>
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        _ => null,
      };
  if (contentType == null) return null;

  final bytes = await file.readAsBytes();
  final base64Data = await foundation.compute<List<int>, String>(
    base64Encode,
    bytes,
  );
  final name = sharedFile.name?.trim();
  return <String, dynamic>{
    'filename': name == null || name.isEmpty ? _fileNameFromPath(path) : name,
    'contentType': contentType,
    'data': base64Data,
  };
}

Future<void> handleSharedAiInputFiles(
  BuildContext context,
  WidgetRef ref, {
  required List<AiSharedInputFile> files,
  void Function(AiLogSuccess success)? onSuccess,
}) async {
  // Files can arrive while something else asks about AI. They wait for that
  // answer instead of being lost.
  final consentOwner = ref.read(aiProcessingConsentProvider.notifier);
  while (consentOwner.disclosureRequest != null) {
    await consentOwner.disclosureRequest;
  }
  if (!context.mounted ||
      !consentOwner.isCurrentActor ||
      !await ensureAiProcessingConsent(context, ref) ||
      !context.mounted) {
    return;
  }
  final inputTarget = resolveDefaultAiInputTarget(ref);

  for (final sharedFile in files) {
    try {
      if (!context.mounted || !consentOwner.isCurrentActor) return;
      final path = sharedFile.path.trim();
      if (path.isEmpty) continue;

      final file = File(path);
      if (!await file.exists()) {
        if (context.mounted) {
          AppToast.error(context, context.l10n.failedToAnalyze);
        }
        continue;
      }

      if (_isAiImageInput(sharedFile)) {
        if (!context.mounted || !consentOwner.isCurrentActor) return;
        await _processExpense(
          context,
          ref,
          imagePath: path,
          inputTarget: inputTarget,
          onSuccess: onSuccess,
        );
        continue;
      }

      final fileSize = await file.length();
      if (fileSize > _maxAiFileUploadBytes) {
        if (context.mounted) {
          AppToast.error(context, context.l10n.aiFileTooLargeToAnalyze);
        }
        continue;
      }

      final attachment = await _buildSharedAiAttachment(sharedFile);
      if (attachment == null) {
        if (context.mounted) {
          AppToast.error(context, context.l10n.unsupportedFileFormat);
        }
        continue;
      }

      if (!context.mounted || !consentOwner.isCurrentActor) return;
      await _processExpense(
        context,
        ref,
        attachments: [attachment],
        inputTarget: inputTarget,
        onSuccess: onSuccess,
      );
    } catch (error) {
      if (context.mounted && consentOwner.isCurrentActor) {
        AppToast.error(
          context,
          ErrorHandler.getUserFriendlyMessage(
            error,
            context: BackendErrorContext.analyzeExpense,
          ),
        );
      }
    }
  }
}

Future<int?> handleAiDocumentInput(
  BuildContext context,
  WidgetRef ref, {
  required Uint8List bytes,
  required String filename,
  AiInputTarget? inputTarget,
}) async {
  if (!await ensureAiProcessingConsent(context, ref) || !context.mounted) {
    return null;
  }
  final contentType = _attachmentContentTypeForPath(filename);
  if (contentType == null || bytes.length > _maxAiFileUploadBytes) {
    AppToast.error(
      context,
      contentType == null
          ? context.l10n.unsupportedFileFormat
          : context.l10n.aiFileTooLargeToAnalyze,
    );
    return null;
  }
  final data = await foundation.compute<List<int>, String>(base64Encode, bytes);
  if (!context.mounted) return null;
  int? count;
  await _processExpense(
    context,
    ref,
    attachments: [
      {'filename': filename, 'contentType': contentType, 'data': data},
    ],
    inputTarget: inputTarget ?? resolveDefaultAiInputTarget(ref),
    isOnboarding: true,
    onPersisted: (success) => count = success.count,
  );
  return count;
}

Future<void> handleAiFreeFormText(
  BuildContext context,
  WidgetRef ref, {
  void Function(AiLogSuccess success)? onSuccess,
  bool isOnboarding = false,
  AiInputPocketContext? pocketContext,
}) async {
  if (!await _beginAiEntry(context, ref) || !context.mounted) {
    return;
  }
  final consentOwner = ref.read(aiProcessingConsentProvider.notifier);
  Future<void>? inputExit;
  await showTextInputDrawer(
    context,
    (text, target) async {
      if (!context.mounted || !consentOwner.isCurrentActor) return;
      await _processExpense(
        context,
        ref,
        text: text,
        inputExit: inputExit,
        inputTarget: target,
        onSuccess: onSuccess,
        isOnboarding: isOnboarding,
      );
    },
    onExitTransition: (transition) => inputExit = transition,
    pocketContext: pocketContext,
    onSubmitAudio: (audioBytes, contentType, target) async {
      if (!context.mounted || !consentOwner.isCurrentActor) return;
      await _processExpense(
        context,
        ref,
        audioBytes: audioBytes,
        inputExit: inputExit,
        audioContentType: contentType,
        inputTarget: target,
        onSuccess: onSuccess,
        isOnboarding: isOnboarding,
      );
    },
  );
}

Future<void> handleAiFileUpload(
  BuildContext context,
  WidgetRef ref, {
  void Function(AiLogSuccess success)? onSuccess,
  AiInputPocketContext? pocketContext,
}) async {
  if (!await _beginAiEntry(context, ref) || !context.mounted) {
    return;
  }
  final consentOwner = ref.read(aiProcessingConsentProvider.notifier);
  try {
    final file = await FilePickerPlatform.instance.pickFile(
      type: FileType.custom,
      allowedExtensions: ['csv', 'pdf', 'xlsx', 'xls'],
    );

    if (file == null || !context.mounted || !consentOwner.isCurrentActor) {
      return;
    }

    final fileSize = await file.length();
    if (!context.mounted || !consentOwner.isCurrentActor) return;
    if (fileSize != null && fileSize > _maxAiFileUploadBytes) {
      if (context.mounted) {
        AppToast.error(context, context.l10n.aiFileTooLargeToAnalyze);
      }
      return;
    }

    final bytes = await file.readAsBytes();
    if (!context.mounted || !consentOwner.isCurrentActor) return;
    if (bytes.length > _maxAiFileUploadBytes) {
      AppToast.error(context, context.l10n.aiFileTooLargeToAnalyze);
      return;
    }
    final extension = file.extension?.toLowerCase();
    // The import wizard keeps the file's own titles, categories and currencies.
    // AI reads what it cannot, and what goes to a Pocket.
    if (pocketContext == null &&
        !ref.read(previewModeProvider).isActive &&
        const ['csv', 'xlsx', 'xls'].contains(extension)) {
      final spreadsheet = ImportSpreadsheet(
        name: file.name,
        extension: extension!,
        bytes: bytes,
      );
      final isReadable = await isReadableImportSpreadsheet(spreadsheet);
      if (!context.mounted || !consentOwner.isCurrentActor) return;
      if (isReadable) {
        await Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute<void>(
            builder: (_) => ImportWizardPage(file: spreadsheet),
          ),
        );
        return;
      }
    }

    final base64Data = await foundation.compute<List<int>, String>(
      base64Encode,
      bytes,
    );
    String contentType = 'application/octet-stream';
    if (extension == 'csv') {
      contentType = 'text/csv';
    } else if (extension == 'pdf') {
      contentType = 'application/pdf';
    } else if (extension == 'xlsx') {
      contentType =
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    } else if (extension == 'xls') {
      contentType = 'application/vnd.ms-excel';
    }

    final attachments = <Map<String, dynamic>>[
      {'filename': file.name, 'contentType': contentType, 'data': base64Data},
    ];

    if (context.mounted && consentOwner.isCurrentActor) {
      await _processExpense(
        context,
        ref,
        attachments: attachments,
        inputTarget: resolveDefaultAiInputTarget(
          ref,
          pocketContext: pocketContext,
        ),
        onSuccess: onSuccess,
      );
    }
  } catch (e) {
    if (context.mounted) {
      AppToast.error(
        context,
        ErrorHandler.getUserFriendlyMessage(
          e,
          context: BackendErrorContext.analyzeExpense,
        ),
      );
    }
  }
}

Future<void> handleAiFileOrGallery(
  BuildContext context,
  WidgetRef ref, {
  void Function(AiLogSuccess success)? onSuccess,
  AiInputPocketContext? pocketContext,
}) async {
  if (!await _beginAiEntry(context, ref) || !context.mounted) {
    return;
  }
  await AdaptiveAlertDialog.show(
    context: context,
    title: context.l10n.appTitle,
    message: context.l10n.chooseSourceForAnalysis,
    actions: [
      AlertAction(
        title: context.l10n.files,
        style: AlertActionStyle.primary,
        onPressed: () async {
          if (!context.mounted) return;
          await handleAiFileUpload(
            context,
            ref,
            onSuccess: onSuccess,
            pocketContext: pocketContext,
          );
        },
      ),
      AlertAction(
        title: context.l10n.gallery,
        style: AlertActionStyle.primary,
        onPressed: () async {
          await handleAiLibraryCapture(
            context,
            ref,
            onSuccess: onSuccess,
            pocketContext: pocketContext,
          );
        },
      ),
      AlertAction(
        title: context.l10n.cancel,
        style: AlertActionStyle.cancel,
        onPressed: () {},
      ),
    ],
  );
}

/// Process analysis request with SSE streaming for real-time progress updates.
Future<Map<String, dynamic>?> _processWithSSE({
  required BuildContext context,
  required Map<String, dynamic> body,
  required BlockingProcessingController dialogController,
  required bool Function() onCancelCheck,
}) async {
  // Get Supabase URL and auth token
  final supabaseUrl = Constants.supabaseUrl;
  final session = supabase.auth.currentSession;
  if (session == null) {
    throw Exception('No auth session');
  }

  // Build SSE URL with stream=true query param
  final sseUrl = Uri.parse(
    '$supabaseUrl/functions/v1/analyze-expense?stream=true',
  );

  Map<String, dynamic>? result;

  await for (final event in SSEService.streamRequest(
    url: sseUrl,
    body: body,
    headers: {'Authorization': 'Bearer ${session.accessToken}'},
    timeout: const Duration(minutes: 3),
  )) {
    // Check for cancellation
    if (onCancelCheck()) {
      throw Exception('Cancelled');
    }

    switch (event.event) {
      case 'progress':
        final progressEvent = AnalysisProgressEvent.fromJson(event.data);
        dialogController.updateSubMessage(
          _friendlyProgressMessage(progressEvent, context),
        );
        break;
      case 'complete':
        result = event.data;
        break;
      case 'error':
        if (event.data is Map<String, dynamic>) {
          throw Map<String, dynamic>.from(event.data as Map<String, dynamic>);
        }
        throw Exception(event.data?.toString() ?? 'Unknown error');
    }
  }

  return result;
}

Future<void> _maybeShowUnsetHoldQuickActionReminder(
  BuildContext context,
  ProviderContainer ref, {
  required int additionalExpenseCount,
}) async {
  if (!context.mounted) return;
  if (additionalExpenseCount <= 0) return;

  final prefs = ref.read(sharedPreferencesProvider);
  final quickAction = readAiHoldQuickActionPreference(prefs);
  if (quickAction != null) return;

  final userId = ref.read(authProvider).uid;
  if (userId.trim().isEmpty) return;
  final userKey = sha256.convert(utf8.encode(userId)).toString();

  final countKey = '${_holdQuickActionReminderExpenseCountKey}_$userKey';
  final shownKey = '${_holdQuickActionReminderShownKey}_$userKey';

  final updatedCount = (prefs.getInt(countKey) ?? 0) + additionalExpenseCount;
  await prefs.setInt(countKey, updatedCount);

  final alreadyShown = prefs.getBool(shownKey) ?? false;
  if (alreadyShown) return;
  if (updatedCount < _holdQuickActionReminderFirstPromptAt) return;
  if (!context.mounted) return;

  await prefs.setBool(shownKey, true);
  if (context.mounted && ref.read(authProvider).uid == userId) {
    AppToast.info(context, context.l10n.fasterLoggingTipDescription);
  }
}

Future<void> resumePendingAiInputs(
  BuildContext context,
  WidgetRef ref, {
  String? captureId,
  bool backgroundOnly = false,
  void Function(AiLogSuccess)? onSuccess,
}) async {
  final userId = ref.read(authProvider).uid;
  if (userId.isEmpty ||
      ref.read(previewModeProvider).isActive ||
      ref.read(aiInputResumeControllerProvider).isActive) {
    return;
  }
  final consentOwner = ref.read(aiProcessingConsentProvider.notifier);
  await consentOwner.refresh();
  if (!context.mounted || !consentOwner.isCurrentActor) return;
  final container = ProviderScope.containerOf(context, listen: false);
  await container.read(aiInputCancellationProvider).reconcile();
  await reconcileAiInputFailures(container);
  final repository = await container.read(
    aiInputCaptureRepositoryProvider.future,
  );
  if (!context.mounted || container.read(authProvider).uid != userId) return;
  final openRequest = container.read(aiInputOpenRequestProvider);
  if (openRequest != null && openRequest.userId != userId) {
    container.read(aiInputOpenRequestProvider.notifier).state = null;
    return;
  }
  final pending = await repository.pending(userId);
  final captures = captureId != null
      ? pending.where((capture) => capture.id == captureId).toList()
      : openRequest == null
      ? pending
      : pending.where(openRequest.matches).toList();
  if (captureId == null && openRequest != null && captures.isEmpty) {
    container.read(aiInputOpenRequestProvider.notifier).state = null;
    return;
  }
  final isOpenedByHand = captureId != null || openRequest != null;
  void endOpenRequest() {
    if (captureId == null &&
        openRequest != null &&
        container.read(aiInputOpenRequestProvider) == openRequest) {
      container.read(aiInputOpenRequestProvider.notifier).state = null;
    }
  }

  bool isInUse() =>
      consentOwner.isCurrentActor &&
      container.read(authProvider).uid == userId &&
      !container.read(appLockControllerProvider).shouldBlockApp &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);

  for (final capture in captures) {
    final interactive =
        !backgroundOnly ||
        isOpenedByHand ||
        capture.payload['isOnboarding'] == true;
    final retriesOnItsOwn = capture.payload['autoRetryAnalysis'] == true;
    if (!interactive &&
        ((!retriesOnItsOwn &&
                (capture.payload['requiresAnalysisRetry'] == true ||
                    capture.payload['analysisError'] != null)) ||
            capture.needsAnswer))
      continue;
    if (!context.mounted || !isInUse()) return;
    // What AI has read already only needs to be saved. The rest needs the
    // consent, and an input opened by hand asks for it.
    if (capture.readyResponse == null &&
        !container.read(aiProcessingConsentProvider).mayProcess) {
      if (!isOpenedByHand) continue;
      // A question that is open already, as at the start of the app, answers
      // this as well.
      final isAllowed =
          await (consentOwner.disclosureRequest ??
              ensureAiProcessingConsent(context, ref));
      if (!isAllowed) {
        endOpenRequest();
        continue;
      }
      if (!context.mounted || !isInUse()) return;
    }
    if (container.read(networkReachabilityProvider).valueOrNull == false &&
        !capture.canResumeOffline) {
      continue;
    }
    final target = capture.payload['target'] is Map
        ? Map<String, dynamic>.from(capture.payload['target'] as Map)
        : capture.payload;
    if (captureId != null) {
      container.read(aiInputResumeControllerProvider).wake();
    } else if (!interactive) {
      // After a restart, keep the delay it was waiting for.
      final retryAt = DateTime.tryParse('${capture.payload['autoRetryAt']}');
      final holds = capture.payload['autoRetryHolds'];
      if (retryAt != null) {
        container
            .read(aiInputResumeControllerProvider)
            .restoreRetry(
              capture.id,
              at: retryAt,
              holds: holds is int ? holds : 1,
            );
      }
    }
    await _processExpense(
      context,
      ref,
      inputTarget: AiInputTarget.fromCaptureJson(target),
      pendingCapture: capture,
      allowAttentionModal: interactive,
      backgroundRetry:
          backgroundOnly && captureId == null && openRequest == null,
      isOnboarding: capture.payload['isOnboarding'] == true,
      onSuccess: onSuccess,
    );
    endOpenRequest();
  }
}

/// The question as shown: destination conflicts use the app's localized copy
/// with the same choices in the same order (wallet names are user data). Other questions are shown as the server phrased them.
@foundation.visibleForTesting
AiAnalysisQuestion localizedAiQuestion(
  BuildContext context,
  AiAnalysisQuestion question,
) {
  final conflict = question.destinationConflict;
  if (conflict == null) return question;
  final l10n = context.l10n;
  final selected = conflict.selectedLabel ?? '';
  final requested = conflict.requestedLabel ?? '';
  final text = switch (conflict.kind) {
    'wallet' => l10n.aiDestinationConflictWallet(selected, requested),
    'currency' => l10n.aiDestinationConflictCurrency(
      selected,
      conflict.currency ?? '',
    ),
    _ => l10n.aiDestinationConflictUnavailable,
  };
  final labels = [
    for (final choice in conflict.choices)
      switch (choice.destination) {
        null => l10n.cancel,
        final destination when destination['walletId'] == null =>
          conflict.kind == 'wallet' ? l10n.noWallet : l10n.aiSaveWithoutWallet,
        _ => choice.label,
      },
  ];
  if (labels.toSet().length != labels.length) return question;
  return AiAnalysisQuestion(
    question: text,
    choices: labels,
    destinationConflict: conflict,
  );
}

Future<void> _processExpense(
  BuildContext initiatingContext,
  WidgetRef initiatingRef, {
  String? text,
  Future<void>? inputExit,
  String? imagePath,
  List<Map<String, dynamic>>? attachments,
  Uint8List? audioBytes,
  String? audioContentType,
  required AiInputTarget inputTarget,
  void Function(AiLogSuccess success)? onSuccess,
  bool isOnboarding = false,
  AiInputCapture? pendingCapture,
  void Function(AiLogSuccess success)? onPersisted,
  bool allowAttentionModal = false,
  // Started by background resume, not by its user (onboarding included).
  bool backgroundRetry = false,
}) async {
  final initiatingUserId = initiatingRef.read(authProvider).uid;
  final context = rootNavigatorKey.currentContext ?? initiatingContext;
  final ref = ProviderScope.containerOf(context, listen: false);
  final user = ref.read(authProvider);
  if (user.uid != initiatingUserId) return;
  final preview = ref.read(previewModeProvider);
  final consentOwner = ref.read(aiProcessingConsentProvider.notifier);
  if (!preview.isActive) {
    // Another device may have turned AI off since the entry point asked. What
    // was just typed or taken is not dropped then: it asks again. What AI has
    // read already is saved in any case.
    final mayProcess = pendingCapture == null && initiatingContext.mounted
        ? await ensureAiProcessingConsent(initiatingContext, initiatingRef)
        : await consentOwner.refresh() || pendingCapture?.readyResponse != null;
    if (!mayProcess || !context.mounted || !consentOwner.isCurrentActor) {
      return;
    }
  }
  final householdId = inputTarget.householdId;
  final isPortfolio = inputTarget.isPortfolio;
  final effectiveUserId = preview.isActive
      ? (PreviewMockData.contact.userId ?? 'preview-user')
      : user.uid;
  final locale = Localizations.localeOf(context);
  final languageTag =
      locale.countryCode != null && locale.countryCode!.isNotEmpty
      ? '${locale.languageCode}-${locale.countryCode!.toUpperCase()}'
      : locale.languageCode;
  final preferredTimezone = pendingCapture == null
      ? ref.read(appPreferredTimezoneProvider)
      : pendingCapture.payload['preferredTimezone'] as String?;
  final capturedAt = pendingCapture?.capturedAt ?? DateTime.now();
  final today = aiAnalysisWallNow(
    preferredTimezone: preferredTimezone,
    at: capturedAt,
  );
  final defaultDateYmd = formatDateOnlyYmd(today);
  final providerContainer = ref;
  final executionOwner = preview.isActive
      ? null
      : ref.read(aiBackgroundExecutionProvider);
  final executionMessages = aiExecutionMessages(context.l10n);
  AiExecutionLease? executionLease;
  var executionOutcome = AiExecutionOutcome.error;

  var capture = pendingCapture;
  var diagnosticStage = 'prepare_capture';
  AiInputCaptureRepository? captureRepository;
  AiInputResumeController? resumeController;
  var claimedCapture = false;
  bool ownsCapture() =>
      (!claimedCapture || resumeController?.isDisposed == false) &&
      (preview.isActive ||
          providerContainer.read(authProvider).uid == user.uid);
  bool canPresent() =>
      context.mounted &&
      !providerContainer.read(appLockControllerProvider).shouldBlockApp &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);
  bool isActive() =>
      context.mounted &&
      ownsCapture() &&
      (preview.isActive ||
          (consentOwner.isCurrentActor &&
              (capture?.readyResponse != null ||
                  providerContainer
                      .read(aiProcessingConsentProvider)
                      .mayProcess))) &&
      executionLease?.isInterrupted != true &&
      (canPresent() || executionLease?.canRunInBackground == true);
  Future<void> pauseForInput([
    AiExecutionOutcome outcome = AiExecutionOutcome.needsInput,
  ]) async {
    executionOutcome = outcome;
    final lease = executionLease;
    if (lease != null) await executionOwner!.finish(lease, executionOutcome);
    executionLease = null;
  }

  Future<void> acquireExecution({bool resumeProcessing = false}) async {
    if (capture == null || executionOwner == null || !ownsCapture()) return;
    executionOutcome = AiExecutionOutcome.error;
    final hasQuestion =
        capture!.payload['question'] != null || capture!.currencyRows != null;
    final hasError =
        capture!.payload['requiresAnalysisRetry'] == true ||
        (capture!.readyResponse == null &&
            capture!.payload['analysisError'] is String);
    executionLease = await executionOwner.start(
      capture!.id,
      userId: user.uid,
      messages: executionMessages,
      initialOutcome: resumeProcessing
          ? null
          : hasQuestion
          ? AiExecutionOutcome.needsInput
          : hasError
          ? AiExecutionOutcome.error
          : null,
      beforeStart: (id) async {
        await providerContainer.read(aiInputCancellationProvider).reconcile();
        capture = await captureRepository!.checkpoint(capture!, {
          'executionId': id,
        });
      },
    );
  }

  final capturedBody = pendingCapture?.body;
  if (pendingCapture != null) {
    text = capturedBody?['text'] as String?;
    imagePath = pendingCapture.payload['localImagePath'] as String?;
  }
  // Determine if this is a potentially slow operation.
  final hasAttachments =
      (attachments?.isNotEmpty ?? false) ||
      (pendingCapture?.payload['localAttachments'] is List &&
          (pendingCapture!.payload['localAttachments'] as List).isNotEmpty) ||
      (capturedBody?['attachments'] is List &&
          (capturedBody!['attachments'] as List).isNotEmpty);
  final hasImageInput = imagePath != null && imagePath.isNotEmpty;
  final hasAudioInput =
      (audioBytes != null && audioBytes.isNotEmpty) ||
      pendingCapture?.payload['localAudioPath'] != null;
  final hasTextInput = text != null && text.trim().isNotEmpty;
  final useInteractiveAnalysis =
      !preview.isActive &&
      (hasTextInput || hasAudioInput || hasImageInput) &&
      !hasAttachments;
  final isPdfUpload =
      attachments?.any(
        (a) =>
            a['contentType']?.toString().contains('pdf') == true ||
            a['filename']?.toString().toLowerCase().endsWith('.pdf') == true,
      ) ??
      false;
  final isLargeFile =
      attachments?.any((a) {
        final data = a['data']?.toString() ?? '';
        // Base64 data > 500KB (roughly 375KB raw)
        return data.length > 500000;
      }) ??
      false;

  Map<String, dynamic>? responseData;
  // Split settings of the selected Space, loaded while the analysis runs so
  // the result is not held back by them afterwards.
  Future<_AutoSplitContext?>? selectedSplitContext;
  var analysisRequestBody = <String, dynamic>{};
  Future<bool> queueCurrentAiInputForRetry() async => capture != null;

  // Whether the USD of an input held by an older build may be a guess.
  AiAssumedCurrency? assumedCurrency(AiInputCapture capture) =>
      olderCaptureGuess(
        capture,
        chosenCurrency:
            providerContainer
                .read(homeFilterProvider.notifier)
                .chosenPersonalCurrency(user.uid) ??
            providerContainer.read(appPreferredCurrencyProvider),
      );

  // A cached final category has no mapping revision. Always analyze against
  // current user preferences rather than replaying a stale final category.
  final shouldShowProcessingDialog =
      hasTextInput || hasImageInput || hasAudioInput || hasAttachments;
  final shouldStream =
      shouldShowProcessingDialog &&
      (hasAttachments || hasImageInput || hasAudioInput || hasTextInput);
  final useEnhancedDialog =
      shouldShowProcessingDialog &&
      (shouldStream || isPdfUpload || isLargeFile);

  // Keep progress visible without preventing people from continuing to browse.
  // The controller and request flow below remain unchanged.
  NonBlockingProcessingOverlay? processingOverlay;
  final anchored =
      !preview.isActive && (isOnboarding ? onSuccess != null : true);
  final presentation = ref.read(
    aiLogMotionProvider((userId: user.uid, onboarding: isOnboarding)).notifier,
  );
  final presentationOwner = Object();
  void setPhase(AiLogPhase phase) {
    if (!presentation.mounted || !ownsCapture()) return;
    if (anchored && isOnboarding) {
      presentation.state = (owner: presentationOwner, phase: phase);
    }
  }

  void clearPhase() {
    if (presentation.mounted &&
        identical(presentation.state?.owner, presentationOwner)) {
      presentation.state = null;
    }
  }

  void showDeferredAnalysisError(Object error, {StackTrace? stackTrace}) {
    if (!canPresent()) return;
    final isOffline =
        ref.read(networkReachabilityProvider).valueOrNull == false;
    final message = isOffline
        ? context.l10n.aiInputSavedForLater
        : ErrorHandler.getUserFriendlyMessage(
            error,
            context: BackendErrorContext.analyzeExpense,
          );
    if (processingOverlay != null) {
      processingOverlay!.complete(
        message: message,
        outcome: isOffline
            ? ProcessingOverlayOutcome.info
            : ProcessingOverlayOutcome.error,
      );
      processingOverlay = null;
    } else if (isOffline && !anchored) {
      AppToast.info(context, message);
    } else if (!isOffline) {
      AppToast.error(
        context,
        message,
        originalError: error,
        originalActorId: user.uid,
        stackTrace: stackTrace,
        diagnostics: {
          'feature': 'ai_capture',
          'operation': diagnosticStage,
          'functionName': 'analyze-expense',
        },
      );
    }
  }

  BlockingProcessingController? dialogController;
  var heldForConnection = false;
  // Whether this run's analysis failure leaves the capture to an automatic
  // retry (a timeout or connection failure on a reachable network, within
  // its attempts). Null when this run recorded no new failure: dismissing a
  // prompt keeps the capture's automatic retry as it was.
  bool? retryAnalysisAutomatically;
  // Automatic attempts that failed on a reachable network, kept with the
  // capture across restarts. Set when this run failed that way.
  int? failedAutomaticAnalyses;
  // A run nobody started by hand: background resume of a waiting capture.
  final automaticAttempt =
      pendingCapture != null && !allowAttentionModal && !isOnboarding;

  // An outage is confirmed while no request has reached the server since
  // the last failure and reachability does not report online.
  bool outageConfirmed() =>
      providerContainer.read(networkRequestEvidenceProvider).latest !=
          NetworkRequestOutcome.reached &&
      providerContainer.read(networkReachabilityProvider).valueOrNull != true;

  Future<void> rememberAnalysisError(Object error) async {
    if (capture == null || !ownsCapture()) return;
    final message = ErrorHandler.getUserFriendlyMessage(
      error,
      context: BackendErrorContext.analyzeExpense,
    );
    final retry =
        retryAnalysisAutomatically ??
        capture!.payload['autoRetryAnalysis'] == true;
    final counted =
        failedAutomaticAnalyses ?? capture!.payload['failedAutomaticAnalyses'];
    final failedCount = counted == 0 ? null : counted;
    if (capture!.payload['analysisError'] == message &&
        (capture!.payload['autoRetryAnalysis'] == true) == retry &&
        capture!.payload['failedAutomaticAnalyses'] == failedCount) {
      return;
    }
    capture = await captureRepository!.checkpoint(capture!, {
      'analysisError': message,
      'requiresAnalysisRetry': true,
      if (hasAttachments &&
          ErrorHandler.backendErrorCode(error) == 'CURRENCY_UNRESOLVED')
        'currencyRefused': true,
      'autoRetryAnalysis': retry ? true : null,
      'failedAutomaticAnalyses': failedCount,
    });
  }

  Future<bool> confirmAnalysisRetry(Object error) async {
    if (capture != null &&
        (error is _AnalysisAwaitingConnection ||
            (isNetworkConnectionFailure(error) && outageConfirmed()))) {
      // The request never reached the server: keep the capture waiting, with
      // no failure mark, so it is analysed automatically once connected.
      heldForConnection = true;
      if (backgroundRetry) {
        processingOverlay?.dismiss();
      } else {
        processingOverlay?.complete(
          message: context.l10n.aiInputSavedForLater,
          outcome: ProcessingOverlayOutcome.info,
        );
      }
      processingOverlay = null;
      // Said whenever its user is waiting for this input; the activity list
      // may still show it as queued while reachability reports online.
      // Background retries stay quiet, onboarding ones too.
      if (!backgroundRetry && canPresent()) {
        AppToast.info(context, context.l10n.aiInputSavedForLater);
      }
      await pauseForInput(AiExecutionOutcome.paused);
      return false;
    }
    setPhase(AiLogPhase.retry);
    await rememberAnalysisError(error);
    processingOverlay?.dismiss();
    processingOverlay = null;
    await pauseForInput(AiExecutionOutcome.error);
    if (!isOnboarding && !allowAttentionModal) return false;
    if (inputExit != null) await inputExit;
    if (!context.mounted || !isActive() || !canPresent()) return false;
    // Refused in its currency, the file would be refused in it again.
    final isCurrencyRefused = capture?.payload['currencyRefused'] == true;
    final result = await MonekoAlertDialog.show(
      context: context,
      title: context.l10n.failedToAnalyze,
      description: isCurrencyRefused
          ? context.l10n.aiFileCurrencyMismatch
          : ErrorHandler.getUserFriendlyMessage(
              error,
              context: BackendErrorContext.analyzeExpense,
            ),
      confirmLabel: isCurrencyRefused
          ? context.l10n.selectCurrency
          : context.l10n.retry,
      cancelLabel: context.l10n.cancel,
    );
    if (!ownsCapture()) return false;
    if (result?.action == MonekoAlertDialogAction.cancel && capture != null) {
      await captureRepository!.cancel(capture!);
      await executionOwner?.revoke();
      return false;
    }
    if (result?.confirmed != true || !isActive()) return false;
    if (isCurrencyRefused) {
      if (!context.mounted || !canPresent()) return false;
      final currency = await showCurrencyPicker(
        context: context,
        currentCurrency: '',
        excluded: analysisRequestBody['currency'] as String?,
      );
      if (currency == null || !ownsCapture() || !isActive()) return false;
      setDocumentCurrency(analysisRequestBody, currency);
      final storedBody = capture!.body;
      setDocumentCurrency(storedBody, currency);
      capture = await captureRepository!.checkpoint(capture!, {
        'body': storedBody,
        'currencyRefused': null,
      });
    }
    if (capture?.readyResponse == null &&
        providerContainer.read(networkReachabilityProvider).valueOrNull ==
            false) {
      return false;
    }
    if (capture != null) {
      capture = await captureRepository!.checkpoint(capture!, {
        'analysisError': null,
        'requiresAnalysisRetry': false,
        'autoRetryAnalysis': null,
        // A manual retry starts the automatic attempts over.
        'failedAutomaticAnalyses': null,
        'autoRetryAt': null,
        'autoRetryHolds': null,
      });
    }
    retryAnalysisAutomatically = null;
    failedAutomaticAnalyses = null;
    await acquireExecution();
    if (isActive()) setPhase(AiLogPhase.working);
    return isActive();
  }

  Future<Map<String, dynamic>> requestAnalysis(
    Future<Map<String, dynamic>?> Function() request,
  ) async {
    diagnosticStage = 'analysis_request';
    logAiCaptureStage(diagnosticStage, captureId: capture?.id);
    try {
      if (providerContainer.read(networkReachabilityProvider).valueOrNull ==
          false) {
        throw const _AnalysisAwaitingConnection();
      }
      final operation = request();
      final response = executionLease == null
          ? await operation
          : await executionLease!.untilInterrupted(operation);
      if (response == null || response['success'] != true) {
        throw response ??
            {
              'error': context.l10n.failedToAnalyzeNoData,
              'code': 'AI_INVALID_RESPONSE',
              'status': 503,
            };
      }
      diagnosticStage = 'validate_analysis_response';
      return response;
    } catch (error) {
      // Persist before the modal, even when the app left the foreground.
      if (error is AiExecutionInterrupted ||
          error is _AnalysisAwaitingConnection) {
        rethrow;
      }
      final connectionFailure = isNetworkConnectionFailure(error);
      if (error is TimeoutException || connectionFailure) {
        if (connectionFailure) {
          // A connection failure is an outage until a request reaches the
          // server after it: reachability confirms an outage only seconds
          // later, so it cannot tell a fresh outage from a working network.
          // It counts as a failed attempt only when something reached the
          // server since this input's previous connection failure.
          final previousFailure = DateTime.tryParse(
            '${capture?.payload['connectionFailedAt']}',
          );
          final reachedSince =
              previousFailure != null &&
              providerContainer
                  .read(networkRequestEvidenceProvider)
                  .reachedSince(previousFailure);
          if (capture != null && ownsCapture()) {
            capture = await captureRepository!.checkpoint(capture!, {
              'connectionFailedAt': DateTime.now().toUtc().toIso8601String(),
            });
          }
          if (!reachedSince) throw const _AnalysisAwaitingConnection();
        } else if (outageConfirmed()) {
          // A timeout during a confirmed outage: the capture waits, without
          // a limit, and is retried once connected.
          throw const _AnalysisAwaitingConnection();
        }
        // The server is reachable, so the analysis is slow or its own
        // connection keeps failing (a gateway resetting a large upload): a
        // retryable error, retried automatically until three automatic
        // attempts have failed this way.
        final previous = capture?.payload['failedAutomaticAnalyses'];
        failedAutomaticAnalyses =
            (previous is int ? previous : 0) + (automaticAttempt ? 1 : 0);
        retryAnalysisAutomatically =
            failedAutomaticAnalyses! < _kMaxFailedAutomaticAnalyses;
      } else {
        retryAnalysisAutomatically = false;
      }
      await rememberAnalysisError(error);
      rethrow;
    }
  }

  if (pendingCapture != null) {
    resumeController = providerContainer.read(aiInputResumeControllerProvider);
    claimedCapture = resumeController!.tryStart(pendingCapture.id);
    if (!claimedCapture) return;
  }
  if (!anchored &&
      shouldShowProcessingDialog &&
      (pendingCapture?.payload['analysisError'] == null ||
          pendingCapture?.readyResponse != null)) {
    processingOverlay = showNonBlockingProcessingOverlay(
      context: context,
      message: useEnhancedDialog
          ? context.l10n.analyzingReceipt
          : imagePath != null
          ? context.l10n.analyzingReceipt
          : context.l10n.analyzingExpense,
      subMessage: isPdfUpload
          ? context.l10n.aiProcessingPdfDocument
          : hasTextInput
          ? context.l10n.aiReadingWhatYouTyped
          : hasImageInput
          ? context.l10n.aiLookingThroughYourImage
          : hasAudioInput
          ? context.l10n.aiListeningToYourRecording
          : hasAttachments
          ? context.l10n.aiProcessingFile
          : context.l10n.aiProcessingLargeFile,
      showElapsedTime: true,
    );
    dialogController = processingOverlay!.controller;
  }

  try {
    if (ref.read(networkReachabilityProvider).valueOrNull != false ||
        pendingCapture?.canResumeOffline == true) {
      setPhase(AiLogPhase.working);
    }
    if (preview.isActive) {
      responseData = {
        'success': true,
        'data': {
          'items': [
            {
              'description': 'Demo coffee at Cafe Bloom',
              'amount': 5.50,
              'currency': 'USD',
              'category': 'Dining',
              'date': defaultDateYmd,
              'is_income': false,
            },
          ],
        },
      };
    }

    if (pendingCapture == null) {
      // The app's fallback is never sent: it would count as its user's pick.
      // Without a currency the server marks an entry it had to guess, and a
      // document's rows that lack one are reviewed.
      final requestCurrency =
          inputTarget.defaultCurrency ??
          ref.read(
            householdId ==
                    ref.read(householdScopeProvider).activeAccountHouseholdId
                ? chosenHomeCurrencyProvider
                : appPreferredCurrencyProvider,
          ) ??
          (inputTarget.isWalletExplicit ? inputTarget.accountCurrency : null);
      analysisRequestBody = <String, dynamic>{
        'userId': effectiveUserId,
        'date': defaultDateYmd,
        'language': languageTag,
        'typeHint': 'mixed',
        'accountId': inputTarget.accountId,
        if (inputTarget.destinationPolicy != null)
          'destinationPolicy': inputTarget.destinationPolicy,
        if (!preview.isActive)
          'captureContext': {
            'version': 1,
            'capturedAt': capturedAt.toUtc().toIso8601String(),
            'date': defaultDateYmd,
            if (requestCurrency != null) 'currency': requestCurrency,
            'preferredTimezone': preferredTimezone,
          },
      };
      final body = analysisRequestBody;

      if (householdId != null && householdId.isNotEmpty) {
        body['householdId'] = householdId;
        body['isPortfolio'] = isPortfolio;
        if (!isPortfolio) {
          final memberContext = _buildHouseholdMemberContext(ref, householdId);
          if (memberContext.isNotEmpty) {
            body['householdMembers'] = memberContext;
          }
        }
      }

      if (requestCurrency != null) {
        body['currency'] = requestCurrency;
      }
      if (hasAttachments) setDocumentCurrency(body, requestCurrency);

      // Preserve the original source and accompanying instructions together.
      if (text != null) {
        body['text'] = text;
      }
      if (imagePath != null) {
        // Large gallery/shared photos are reduced before upload; small camera
        // captures are sent unchanged.
        final prepared = await prepareAiAnalysisImage(
          File(imagePath),
          originalContentType: _imageContentTypeForPath(imagePath),
        );
        final base64Image = await foundation.compute<List<int>, String>(
          base64Encode,
          prepared.bytes,
        );

        body['image'] = {
          'data': base64Image,
          'contentType': prepared.contentType,
        };
      }

      if (attachments != null && attachments.isNotEmpty) {
        body['attachments'] = attachments;
      }

      if (audioBytes != null && audioBytes.isNotEmpty) {
        final base64Audio = await foundation.compute<List<int>, String>(
          base64Encode,
          audioBytes,
        );
        body['audio'] = {
          'data': base64Audio,
          'contentType': audioContentType ?? 'audio/mpeg',
        };
      }
    } else {
      captureRepository = await providerContainer.read(
        aiInputCaptureRepositoryProvider.future,
      );
      analysisRequestBody = pendingCapture.readyResponse == null
          ? await captureRepository!.requestBody(pendingCapture)
          : pendingCapture.body;
      // An unsure USD is still sent: without it the server would read the input
      // in the currency its user saved since. A document's rows are confirmed
      // below.
      if (assumedCurrency(pendingCapture) == AiAssumedCurrency.none) {
        hasAttachments
            ? setDocumentCurrency(analysisRequestBody, null)
            : setRequestCurrency(analysisRequestBody, null);
      }
    }
    if (!preview.isActive) {
      captureRepository ??= await providerContainer.read(
        aiInputCaptureRepositoryProvider.future,
      );
      capture ??= await captureRepository!.capture(
        userId: user.uid,
        body: analysisRequestBody,
        target: inputTarget.toCaptureJson(),
        preferredTimezone: preferredTimezone,
        capturedAt: capturedAt,
        isOnboarding: isOnboarding,
      );
      if (!context.mounted ||
          providerContainer.read(authProvider).uid != user.uid) {
        return;
      }
      if (pendingCapture == null &&
          canPresent() &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(HapticFeedback.lightImpact());
      }
      if (!claimedCapture) {
        resumeController = providerContainer.read(
          aiInputResumeControllerProvider,
        );
        claimedCapture = resumeController!.tryStart(capture!.id);
      }
      if (!claimedCapture) {
        processingOverlay?.complete(
          message: context.l10n.aiInputSavedForLater,
          outcome: ProcessingOverlayOutcome.info,
        );
        return;
      }
      capture = await captureRepository!.hold(capture!);
      await acquireExecution();
      if (!context.mounted || !isActive()) return;
      // Receipts must also use the durable source after the temporary picker closes.
      imagePath = capture!.payload['localImagePath'] as String?;
      if (ref.read(networkReachabilityProvider).valueOrNull == false &&
          !capture!.canResumeOffline) {
        processingOverlay?.complete(
          message: context.l10n.aiInputSavedForLater,
          outcome: ProcessingOverlayOutcome.info,
        );
        if (!anchored)
          AppToast.info(context, context.l10n.aiInputSavedForLater);
        return;
      }
      responseData = capture!.readyResponse;
    }
    final body = analysisRequestBody;
    if (!context.mounted || !isActive()) {
      processingOverlay?.dismiss();
      return;
    }

    // Update dialog for PDFs
    if (dialogController != null && isPdfUpload) {
      dialogController.updateSubMessage(
        context.l10n.aiExtractingTransactionsFromPdf,
      );
    }

    // Check if user cancelled before making request
    if (dialogController?.isCancelled ?? false) {
      processingOverlay?.dismiss();
      return;
    }

    final previousAnalysisError =
        capture?.payload['analysisError'] ??
        (capture?.payload['requiresAnalysisRetry'] == true
            ? context.l10n.aiBackgroundError
            : null);
    if (previousAnalysisError is String &&
        responseData == null &&
        !allowAttentionModal &&
        capture?.payload['autoRetryAnalysis'] == true) {
      // A stalled response retries on its own once its delay has passed.
      capture = await captureRepository!.checkpoint(capture!, {
        'analysisError': null,
        'requiresAnalysisRetry': false,
        'autoRetryAnalysis': null,
      });
    } else if (previousAnalysisError is String &&
        (responseData == null ||
            capture?.payload['requiresAnalysisRetry'] == true)) {
      if (!await confirmAnalysisRetry(previousAnalysisError)) return;
    }

    if (responseData == null &&
        householdId != null &&
        householdId.isNotEmpty &&
        !isPortfolio) {
      selectedSplitContext = _loadAutoSplitContext(
        providerContainer,
        householdId: householdId,
      );
    }
    if (useInteractiveAnalysis && responseData == null) {
      responseData = await runInteractiveAiAnalysis(
        preferredTimezone: preferredTimezone,
        body: body,
        isActive: isActive,
        initialAnswers: (capture?.payload['answers'] as List? ?? [])
            .map((answer) => Map<String, String>.from(answer as Map))
            .toList(),
        initialQuestion: capture?.payload['question'] == null
            ? null
            : AiAnalysisQuestion.fromJson(capture!.payload['question']),
        initialClockIssue: capture?.payload['clockIssue'] is Map
            ? AiClockIssue(
                capture!.payload['clockIssue']['reason'] as String,
                itemIndex: capture!.payload['clockIssue']['itemIndex'] as int,
              )
            : null,
        checkpoint: (answers, question, clockIssue) async {
          diagnosticStage = 'checkpoint_clarification';
          if (!ownsCapture()) throw StateError('AI capture owner changed');
          capture = await captureRepository!.checkpoint(capture!, {
            'answers': answers,
            'question': question?.toJson(),
            'clockIssue': clockIssue?.toJson(),
          });
        },
        invoke: (request) async {
          if (!isActive()) throw StateError('AI capture permission changed');
          setPhase(AiLogPhase.working);
          if (!anchored)
            processingOverlay ??= showNonBlockingProcessingOverlay(
              context: context,
              message: context.l10n.analyzingExpense,
              subMessage: context.l10n.aiProgressReviewingTransactions,
              showElapsedTime: true,
            );
          return requestAnalysis(() async {
            final response = await supabase.functions
                .invoke('analyze-expense', body: request)
                .timeout(aiInteractiveAnalysisTimeout);
            final body = _asStringDynamicMap(response.data);
            logAiCaptureStage(
              'analysis_response',
              captureId: capture?.id,
              status: response.status,
              accepted: body?['success'] == true,
            );
            return body;
          });
        },
        ask: (question) async {
          setPhase(AiLogPhase.review);
          processingOverlay?.dismiss();
          processingOverlay = null;
          await pauseForInput();
          if (!isOnboarding && !allowAttentionModal) return null;
          if (inputExit != null) await inputExit;
          if (!context.mounted || !isActive() || !canPresent()) return null;
          final display = localizedAiQuestion(context, question);
          final result = await showAiCorrectionSheet(context, display);
          if (!ownsCapture()) return null;
          var answer = result?.answer;
          var cancelled = result?.isCancelled == true;
          // A destination conflict choice maps back to the server's choice by
          // position; its "Cancel" cancels the capture like the sheet's own.
          final conflict = question.destinationConflict;
          if (conflict != null && answer != null) {
            final index = display.choices.indexOf(answer.trim());
            if (index >= 0) {
              final choice = conflict.choices[index];
              if (choice.destination == null) {
                cancelled = true;
                answer = null;
              } else {
                answer = choice.label;
              }
            }
          }
          if (cancelled && capture != null) {
            await captureRepository!.cancel(capture!);
            await executionOwner?.revoke();
            executionOutcome = AiExecutionOutcome.cancelled;
          }
          if (answer != null && canPresent()) {
            await acquireExecution(resumeProcessing: true);
          }
          return answer;
        },
        onError: (error, stackTrace) => logAiCaptureStage(
          diagnosticStage,
          captureId: capture?.id,
          error: error,
          stackTrace: stackTrace,
        ),
        retry: confirmAnalysisRetry,
      );
      if (responseData == null) {
        processingOverlay?.dismiss();
        return;
      }
    }

    if (!context.mounted || !isActive()) {
      processingOverlay?.dismiss();
      return;
    }
    final isOffline =
        ref.read(networkReachabilityProvider).valueOrNull == false;
    if (!preview.isActive && responseData == null && isOffline) {
      final queued = await queueCurrentAiInputForRetry();
      if (queued) {
        if (!context.mounted || !isActive()) {
          processingOverlay?.dismiss();
          return;
        }
        processingOverlay?.complete(
          message: context.l10n.aiInputSavedForLater,
          outcome: ProcessingOverlayOutcome.info,
        );
        AppToast.success(context, context.l10n.aiInputSavedForLater);
        return;
      }
    }

    if (!context.mounted || !isActive()) {
      processingOverlay?.dismiss();
      return;
    }

    // A failed stream must not silently resend the input as a regular request.
    while (responseData == null && isActive()) {
      setPhase(AiLogPhase.working);
      if (!anchored)
        processingOverlay ??= showNonBlockingProcessingOverlay(
          context: context,
          message: context.l10n.analyzingExpense,
          subMessage: context.l10n.aiProgressReviewingTransactions,
          showElapsedTime: true,
        );
      dialogController =
          processingOverlay?.controller ??
          BlockingProcessingController(message: context.l10n.analyzingExpense);
      try {
        responseData = await requestAnalysis(() async {
          if (shouldStream) {
            return _processWithSSE(
              context: context,
              body: body,
              dialogController: dialogController!,
              onCancelCheck: () =>
                  !isActive() || (dialogController?.isCancelled ?? false),
            );
          }
          final session = supabase.auth.currentSession;
          final response = await supabase.functions
              .invoke(
                'analyze-expense',
                body: body,
                headers: session != null
                    ? <String, String>{
                        'Authorization': 'Bearer ${session.accessToken}',
                      }
                    : null,
              )
              .timeout(_kAiRequestTimeout);
          return _asStringDynamicMap(response.data);
        });
      } catch (error, stackTrace) {
        if (!isActive()) return;
        logAiCaptureStage(
          diagnosticStage,
          captureId: capture?.id,
          error: error,
          stackTrace: stackTrace,
        );
        if (!await confirmAnalysisRetry(error)) return;
      }
    }

    if (!context.mounted || !isActive()) {
      processingOverlay?.dismiss();
      return;
    }

    if (responseData != null && responseData['success'] == true) {
      diagnosticStage = 'validate_analysis_response';
      final innerData = _asStringDynamicMap(responseData['data']);
      final isInteractiveResult = innerData?['interactiveVersion'] == 1;
      final analysisTimezone =
          isInteractiveResult && innerData?['preferredTimezone'] is String
          ? innerData!['preferredTimezone'] as String
          : preferredTimezone;
      if (innerData?['requireCorrection'] == true) {
        throw const FormatException('Unresolved analysis cannot be saved');
      }

      if (innerData != null && innerData['items'] is List) {
        List items = List.from(innerData['items'] as List);

        if (items.isNotEmpty) {
          logAiCaptureStage(
            'analysis_ready',
            captureId: capture?.id,
            itemCount: items.length,
          );
          final reviewsCurrency =
              hasAttachments && !isInteractiveResult && capture != null;
          var currencyRows = capture?.currencyRows;
          final needsCurrencyCheck =
              reviewsCurrency &&
              currencyRows == null &&
              capture!.payload['currenciesSettled'] != true;
          if (needsCurrencyCheck) {
            final guess = assumedCurrency(capture!);
            final missing = missingCurrencyRows(
              items,
              // A request that named the USD got it back as a fact.
              isUsdAssumed:
                  guess == AiAssumedCurrency.unsure ||
                  (guess == AiAssumedCurrency.none &&
                      capture!.readyResponse != null),
            );
            currencyRows = missing.isEmpty
                ? null
                : [for (final row in missing) row.index];
          }
          final currencyReview = <String, dynamic>{
            if (needsCurrencyCheck) ...{
              'currencyRows': currencyRows,
              'currenciesSettled': currencyRows == null,
            },
          };
          if (capture != null && capture!.readyResponse == null) {
            final destinations = isInteractiveResult
                ? groupInteractiveAiItems(
                    items
                        .map((item) => Map<String, dynamic>.from(item as Map))
                        .toList(),
                    preferredTimezone: analysisTimezone,
                  ).keys.map((destination) => destination.key).toList()
                : <String>['default'];
            diagnosticStage = 'checkpoint_ready_response';
            capture = await captureRepository!.checkpoint(capture!, {
              'readyResponse': responseData,
              'analysisError': null,
              'requiresAnalysisRetry': false,
              'destinationKeys': destinations,
              'completedDestinations': <String>[],
              'question': null,
              'clockIssue': null,
              ...currencyReview,
            });
          } else if (currencyReview.isNotEmpty) {
            capture = await captureRepository!.checkpoint(
              capture!,
              currencyReview,
            );
          }
          if (currencyRows != null) {
            diagnosticStage = 'review_document_currency';
            setPhase(AiLogPhase.review);
            processingOverlay?.dismiss();
            processingOverlay = null;
            await pauseForInput();
            if (!isOnboarding && !allowAttentionModal) return;
            if (inputExit != null) await inputExit;
            if (!context.mounted || !isActive() || !canPresent()) return;
            final answer = await showAiDocumentCurrencySheet(
              context,
              missingCurrencyRows(items, indexes: currencyRows.toSet()),
            );
            if (answer == null || !ownsCapture()) return;
            if (answer.isCancelled) {
              await captureRepository!.cancel(capture!);
              await executionOwner?.revoke();
              executionOutcome = AiExecutionOutcome.cancelled;
              return;
            }
            responseData = responseWithCurrencies(
              capture!.readyResponse!,
              answer.currencies,
            );
            items = List.from((responseData['data'] as Map)['items'] as List);
            capture = await captureRepository!.checkpoint(capture!, {
              'readyResponse': responseData,
              'currencyRows': null,
              'currenciesSettled': true,
            });
            if (!canPresent()) return;
            await acquireExecution(resumeProcessing: true);
            if (!context.mounted || !isActive()) return;
            setPhase(AiLogPhase.working);
          }
          diagnosticStage = 'prepare_transaction';
          final analyticsContactId = ref.read(appUserContactProvider)?.id;
          final rawScopedDefaultAccountId =
              inputTarget.accountId?.trim().isNotEmpty == true
              ? inputTarget.accountId!.trim()
              : null;
          final scopedDefaultAccountId =
              rawScopedDefaultAccountId?.isEmpty == true
              ? null
              : rawScopedDefaultAccountId;
          String? resolveScopedAccountIdForCurrency(String currency) {
            final normalizedCurrency = currency.trim().toUpperCase();
            final targetAccountCurrency = inputTarget.accountCurrency;
            if (scopedDefaultAccountId != null &&
                targetAccountCurrency != null &&
                normalizedCurrency == targetAccountCurrency) {
              return scopedDefaultAccountId;
            }
            return null;
          }

          final defaultAutoSplitContext =
              !isInteractiveResult &&
                  householdId != null &&
                  householdId.isNotEmpty &&
                  !isPortfolio
              ? await (selectedSplitContext ??
                    _loadAutoSplitContext(
                      providerContainer,
                      householdId: householdId,
                    ))
              : null;
          final resolvedSplitContexts = <String, _AutoSplitContext?>{};
          if (isInteractiveResult) {
            final groups = groupInteractiveAiItems(
              items
                  .map((item) => Map<String, dynamic>.from(item as Map))
                  .toList(),
              preferredTimezone: analysisTimezone,
            );
            for (final destination in groups.keys) {
              final id = destination.householdId;
              if (id != null &&
                  !destination.isPortfolio &&
                  !resolvedSplitContexts.containsKey(id)) {
                resolvedSplitContexts[id] =
                    await (id == householdId && selectedSplitContext != null
                        ? selectedSplitContext
                        : _loadAutoSplitContext(
                            providerContainer,
                            householdId: id,
                          ));
              }
            }
          }
          if (!context.mounted ||
              (!preview.isActive && ref.read(authProvider).uid != user.uid)) {
            processingOverlay?.dismiss();
            return;
          }

          // Validate the whole response before changing mounted optimistic state.
          final optimisticUpdates = <void Function()>[];
          // An older build named its guess in the request, so the answer it
          // kept has no mark. A USD the entry stated is marked with it: that
          // only leaves the preferred currency unset.
          final isOlderGuess =
              !hasAttachments &&
              pendingCapture?.readyResponse != null &&
              pendingCapture!.body['currency'] != null &&
              assumedCurrency(pendingCapture) == AiAssumedCurrency.none;
          final receiptIdempotencyKeys = <String>[];
          final parsed = items
              .asMap()
              .entries
              .map((indexedItem) {
                final rawItem = indexedItem.value;
                final item = rawItem is Map
                    ? Map<String, dynamic>.from(rawItem)
                    : <String, dynamic>{};
                final accountingDate = parseAiItemDate(item['date']);
                if (accountingDate == null) {
                  return null;
                }
                final isIncome =
                    (item['type']?.toString().toLowerCase() == 'income');
                final amount = _parseAmountValue(item['amount']);
                final currency = item['currency']?.toString().trim();
                if (amount == null || currency == null || currency.isEmpty) {
                  return null;
                }
                final resolvedCategory = resolveAiParsedCategory(
                  rawCategory: item['category'],
                  rawDescription: item['description'],
                  isIncome: isIncome,
                  isInteractive: isInteractiveResult,
                );
                final transaction = ParsedExpense(
                  isIncome: isIncome,
                  amount: amount,
                  // Normalize income categories to at least 'income' umbrella if model returns a granular one
                  category: resolvedCategory,
                  currency: currency,
                  currencySymbol:
                      item['currencySymbol'] as String? ??
                      resolveCurrencySymbol(currency),
                  currencyIsFallback:
                      item['currencyIsFallback'] == true ||
                      (isOlderGuess && currency.toUpperCase() == 'USD'),
                  date: accountingDate,
                  transactionTime: item['transactionTime'],
                  description: item['description'] is String
                      ? sanitizeUtf16(item['description'] as String)
                      : null,
                  merchant: item['merchant'] is String
                      ? sanitizeUtf16(item['merchant'] as String)
                      : null,
                  merchantId: item['merchant_id']?.toString(),
                  merchantDomain: item['merchant_domain']?.toString(),
                  merchantStructuredName: item['merchant_structured_name']
                      ?.toString(),
                  merchantAutoResolutionBlocked:
                      item['merchant_auto_resolution_blocked'] == true,
                  merchantCandidates:
                      (item['merchant_candidates'] as List? ?? const [])
                          .whereType<Map>()
                          .map(
                            (candidate) => ParsedMerchantCandidate.fromJson(
                              Map<String, dynamic>.from(candidate),
                            ),
                          )
                          .where(
                            (candidate) =>
                                candidate.name.isNotEmpty &&
                                candidate.domain.isNotEmpty,
                          )
                          .toList(growable: false),
                  breakdown: item['breakdown'] is List
                      ? (item['breakdown'] as List)
                            .map((e) => sanitizeUtf16(e.toString()))
                            .toList()
                      : null,
                  localImagePath: imagePath,
                  payerUserId: (item['payerUserId'] is String)
                      ? (item['payerUserId'] as String)
                      : null,
                  payerHint: (item['payerHint'] is String)
                      ? (item['payerHint'] as String)
                      : (item['payerName'] is String)
                      ? (item['payerName'] as String)
                      : (item['paidBy'] is String)
                      ? (item['paidBy'] as String)
                      : (item['payerEmail'] is String)
                      ? (item['payerEmail'] as String)
                      : null,
                );

                final destination = isInteractiveResult
                    ? AiAnalysisDestination.fromJson(
                        item['destination'],
                        transaction.currency,
                      )
                    : null;
                // Destinations handed off before a restart still belong to this
                // receipt's single confirmation, so their keys are kept too.
                if (capture != null && !resolveAiIsRecurring(item)) {
                  receiptIdempotencyKeys.add(
                    buildTransactionMutationMetadata(
                      capture!.transactionId(indexedItem.key),
                    ).idempotencyKey,
                  );
                }
                if (capture?.completedDestinations.contains(
                      destination?.key ?? 'default',
                    ) ==
                    true) {
                  return null;
                }
                final householdId = destination == null
                    ? inputTarget.householdId
                    : destination.householdId;
                final isPortfolio =
                    destination?.isPortfolio ?? inputTarget.isPortfolio;
                final optimisticAutoSplitContext = destination == null
                    ? defaultAutoSplitContext
                    : resolvedSplitContexts[householdId];
                final optimisticId = capture == null
                    ? makeOptimisticTransactionId()
                    : capture!.transactionId(indexedItem.key);
                final isRecurring = resolveAiIsRecurring(item);
                final createdAt = resolveAiTransactionCreatedAt(
                  transaction: transaction,
                  isRecurring: isRecurring,
                  preferredTimezone: analysisTimezone,
                  isInteractive: isInteractiveResult,
                  fallbackNow: capturedAt,
                );
                final optimisticSplitGroup =
                    householdId != null &&
                        householdId.isNotEmpty &&
                        !isPortfolio &&
                        !isIncome
                    ? buildOptimisticHouseholdSplitGroup(
                        householdId: householdId,
                        expenseId: optimisticId,
                        payerUserId:
                            transaction.payerUserId?.trim().isNotEmpty == true
                            ? transaction.payerUserId!.trim()
                            : user.uid,
                        totalAmount: transaction.amount,
                        currency: transaction.currency,
                        members:
                            optimisticAutoSplitContext?.members ??
                            const <HouseholdMember>[],
                        autoSplitEnabled:
                            optimisticAutoSplitContext
                                ?.household
                                .autoSplitEnabled ??
                            false,
                        autoSplitConfig: optimisticAutoSplitContext
                            ?.household
                            .autoSplitConfig,
                        // As sent: an equal split the user asked for is kept.
                        rawCustomSplits: normalizeExplicitCustomSplitsPayload(
                          item['customSplits'],
                        ),
                        keepSemanticallyEqualCustomSplits: true,
                        description: transaction.description,
                      )
                    : null;
                final entry = buildOptimisticEntry(
                  transaction: transaction,
                  optimisticId: optimisticId,
                  userId: user.uid,
                  contactId: analyticsContactId,
                  householdId: householdId,
                  localReceiptImagePath: !isIncome ? imagePath : null,
                  accountId: destination == null
                      ? resolveScopedAccountIdForCurrency(transaction.currency)
                      : destination.accountId,
                  type: isIncome ? 'income' : 'expense',
                  splitGroupId: optimisticSplitGroup?.id,
                  createdAt: createdAt,
                );
                optimisticUpdates.add(() {
                  addOptimisticTransactionWithContainer(
                    container: ref,
                    entry: entry,
                    householdId: householdId,
                  );

                  if (optimisticSplitGroup != null) {
                    ref
                        .read(householdOptimisticSplitsProvider.notifier)
                        .addSplitGroup(
                          optimisticSplitGroup.householdId,
                          optimisticSplitGroup,
                        );
                  }
                });

                return _AiParsedItem(
                  transaction: transaction,
                  optimisticId: optimisticId,
                  optimisticEntry: entry,
                  raw: item,
                  destination: destination,
                );
              })
              .whereType<_AiParsedItem>()
              .toList();

          if (parsed.isEmpty) {
            if (!context.mounted || !isActive()) {
              processingOverlay?.dismiss();
              return;
            }
            processingOverlay?.complete(
              message: context.l10n.noExpenseInformationExtracted,
              outcome: ProcessingOverlayOutcome.info,
            );
            AppToast.info(context, context.l10n.noExpenseInformationExtracted);
            return;
          }

          if (!context.mounted || !isActive()) return;
          for (final update in optimisticUpdates) {
            update();
          }
          final optimisticTargetLabel = isInteractiveResult
              ? parsed
                    .map((item) => item.destination!.spaceLabel)
                    .toSet()
                    .join(', ')
              : _resolveLogTargetLabelFromInputTarget(
                  context,
                  ref,
                  inputTarget: inputTarget,
                );

          if (!preview.isActive) {
            diagnosticStage = 'queue_transaction';
            final lease = executionLease;
            if (lease != null) await executionOwner!.update(lease, 'saving');
            final groups = <AiAnalysisDestination?, List<_AiParsedItem>>{};
            for (final item in parsed) {
              groups.putIfAbsent(item.destination, () => []).add(item);
            }
            final handedOff = <String>{};
            for (final group in groups.entries) {
              final destination = group.key;
              final persistence = _persistAiTransactions(
                providerContainer,
                userId: user.uid,
                householdId: destination == null
                    ? householdId
                    : destination.householdId,
                isPortfolio: destination?.isPortfolio ?? isPortfolio,
                transactions: group.value,
                accountId: destination == null
                    ? scopedDefaultAccountId
                    : destination.accountId,
                receiptIdempotencyKeys: receiptIdempotencyKeys,
                accountCurrency: destination == null
                    ? inputTarget.accountCurrency
                    : destination.accountCurrency,
                // A selected Pocket fixes the Space, so every destination of
                // this capture is the Pocket's Space.
                pocket:
                    (destination?.householdId ?? householdId) ==
                        inputTarget.householdId
                    ? inputTarget.pocket
                    : null,
                autoSplitContext: destination == null
                    ? defaultAutoSplitContext
                    : resolvedSplitContexts[destination.householdId],
                localImagePath: imagePath,
                candidateReviewContext: canPresent() ? context : null,
                capturedInput: capture,
                captureDestinationKey: destination?.key ?? 'default',
                isCaptureActive: isActive,
              );
              if (capture == null) {
                unawaited(persistence);
              } else {
                try {
                  await persistence;
                  handedOff.add(destination?.key ?? 'default');
                } catch (_) {
                  for (final item in parsed.where(
                    (item) =>
                        !handedOff.contains(item.destination?.key ?? 'default'),
                  )) {
                    removeOptimisticTransactionWithContainer(
                      container: providerContainer,
                      optimisticId: item.optimisticId,
                      householdId: item.optimisticEntry.householdId,
                    );
                  }
                  rethrow;
                }
              }
            }
          }
          if (capture != null) {
            logAiCaptureStage(
              'transaction_queued',
              captureId: capture!.id,
              itemCount: parsed.length,
            );
            diagnosticStage = 'cleanup_capture_media';
            await captureRepository!.removeMaterializedMedia(capture!);
          }
          diagnosticStage = 'present_result';
          executionOutcome = AiExecutionOutcome.queued;
          final logged = AiLogSuccess(
            count: parsed.length,
            targetLabel: optimisticTargetLabel,
            items: parsed
                .map((entry) => entry.transaction)
                .toList(growable: false),
            localIds: [for (final entry in parsed) entry.optimisticId],
          );
          if (ownsCapture()) onPersisted?.call(logged);
          // A fast local result should not appear over the outgoing drawer.
          // Analysis, persistence, and outbox scheduling have already run.
          if (inputExit != null) await inputExit;
          if (!context.mounted || !isActive()) return;
          if (allowAttentionModal &&
              capture != null &&
              !isOnboarding &&
              parsed.every((item) => !resolveAiIsRecurring(item.raw))) {
            executionOwner!.presentWhenAllowed(() {
              if (!canPresent() || !ownsCapture()) return;
              final selectedPocket = inputTarget.pocket;
              showAiTransactionReceipt(
                context,
                actorId: user.uid,
                anchor: null,
                pocket: selectedPocket == null
                    ? null
                    : (id: selectedPocket.id, name: selectedPocket.name),
                items: [
                  for (final item in parsed)
                    (
                      entry: item.optimisticEntry,
                      space:
                          item.destination?.spaceLabel ?? optimisticTargetLabel,
                    ),
                ],
              );
            });
          } else if (canPresent()) {
            processingOverlay?.complete(
              message: _formatAiLoggedToastMessage(
                context,
                items: parsed,
                targetLabel: optimisticTargetLabel,
              ),
              outcome: ProcessingOverlayOutcome.success,
            );
          }

          if (onSuccess != null) {
            void presentSuccess() {
              if (!initiatingContext.mounted ||
                  !ownsCapture() ||
                  !canPresent()) {
                return;
              }
              onSuccess(logged);
            }

            if (executionOwner != null) {
              executionOwner.presentWhenAllowed(presentSuccess);
            } else {
              presentSuccess();
            }
          }

          final expenseCount = parsed
              .where((entry) => !entry.transaction.isIncome)
              .length;
          if (!isOnboarding && canPresent() && expenseCount > 0) {
            unawaited(
              _maybeShowUnsetHoldQuickActionReminder(
                context,
                ref,
                additionalExpenseCount: expenseCount,
              ),
            );
          }
        } else {
          processingOverlay?.complete(
            message: context.l10n.noExpenseInformationExtracted,
            outcome: ProcessingOverlayOutcome.info,
          );
          if (context.mounted) {
            AppToast.info(context, context.l10n.noExpenseInformationExtracted);
          }
        }
      } else {
        processingOverlay?.complete(
          message: context.l10n.failedToAnalyzeNoData,
          outcome: ProcessingOverlayOutcome.info,
        );
        if (context.mounted) {
          AppToast.info(context, context.l10n.failedToAnalyzeNoData);
        }
      }
    } else {
      final errorPayload = <String, dynamic>{
        'error': responseData?['error'],
        'message': responseData?['message'],
        'code': responseData?['code'],
        'status': responseData?['status'],
      };
      if (!preview.isActive && shouldQueueAiInputForRetry(errorPayload)) {
        try {
          final queued = await queueCurrentAiInputForRetry();
          if (queued) {
            if (!context.mounted || !isActive()) {
              processingOverlay?.dismiss();
              return;
            }
            showDeferredAnalysisError(errorPayload);
            return;
          }
        } catch (queueError) {}
      }
      if (context.mounted) {
        processingOverlay?.complete(
          message: ErrorHandler.getUserFriendlyMessage(
            errorPayload,
            context: BackendErrorContext.analyzeExpense,
          ),
          outcome: ProcessingOverlayOutcome.error,
        );
        AppToast.error(
          context,
          ErrorHandler.getUserFriendlyMessage(
            errorPayload,
            context: BackendErrorContext.analyzeExpense,
          ),
          originalError: errorPayload,
          originalActorId: user.uid,
          diagnostics: const {
            'feature': 'ai_capture',
            'functionName': 'analyze-expense',
          },
        );
      }
    }
  } catch (e, stackTrace) {
    if (executionLease?.isCancelled == true) {
      executionOutcome = AiExecutionOutcome.cancelled;
      await providerContainer.read(aiInputCancellationProvider).reconcile();
      return;
    }
    // Its user removed the input while this run, started from an older
    // list, was working on it: stop quietly. Nothing can be saved for it.
    // A check that cannot run (database closed on sign-out) must not
    // replace this error: it is then handled as usual.
    if (capture != null && captureRepository != null) {
      var discarded = false;
      try {
        discarded = await captureRepository.isCancelled(capture!);
      } catch (_) {}
      if (discarded) {
        executionOutcome = AiExecutionOutcome.cancelled;
        processingOverlay?.dismiss();
        return;
      }
    }
    logAiCaptureStage(
      diagnosticStage,
      captureId: capture?.id,
      error: e,
      stackTrace: stackTrace,
    );
    if (!preview.isActive && shouldQueueAiInputForRetry(e)) {
      try {
        final queued = await queueCurrentAiInputForRetry();
        if (queued) {
          if (!context.mounted || !isActive()) {
            processingOverlay?.dismiss();
            return;
          }
          showDeferredAnalysisError(e, stackTrace: stackTrace);
          return;
        }
      } catch (queueError) {}
    }

    if (context.mounted) {
      processingOverlay?.complete(
        message: ErrorHandler.getUserFriendlyMessage(
          e,
          context: BackendErrorContext.analyzeExpense,
        ),
        outcome: ProcessingOverlayOutcome.error,
      );
      AppToast.error(
        context,
        ErrorHandler.getUserFriendlyMessage(
          e,
          context: BackendErrorContext.analyzeExpense,
        ),
        originalError: e,
        originalActorId: user.uid,
        stackTrace: stackTrace,
        diagnostics: {'feature': 'ai_capture', 'operation': diagnosticStage},
      );
    }
  } finally {
    clearPhase();
    final lease = executionLease;
    if (lease?.isCancelled == true) {
      await providerContainer.read(aiInputCancellationProvider).reconcile();
    }
    if (claimedCapture &&
        capture != null &&
        captureRepository != null &&
        ownsCapture() &&
        lease?.isCancelled != true &&
        executionOutcome == AiExecutionOutcome.error &&
        ref.read(networkReachabilityProvider).valueOrNull != false) {
      final pending = await captureRepository.pending(user.uid);
      for (final current in pending.where((item) => item.id == capture!.id)) {
        if (current.payload['requiresAnalysisRetry'] != true) {
          capture = await captureRepository.checkpoint(current, {
            'requiresAnalysisRetry': true,
          });
        }
      }
    }
    if (lease != null) await executionOwner!.finish(lease, executionOutcome);
    if (claimedCapture) {
      final controller = resumeController!;
      controller.finish(
        capture!.id,
        // Retried after a delay while it waits for its connection or for an
        // automatic retry, including when a prompt for it was dismissed.
        waitingForConnection:
            heldForConnection ||
            (executionOutcome == AiExecutionOutcome.error &&
                capture!.payload['autoRetryAnalysis'] == true),
      );
      final retryAt = controller.retryAt(capture!.id);
      if (retryAt != null && captureRepository != null) {
        // Kept with the capture so a restart waits out the same delay.
        try {
          final waiting = (await captureRepository.pending(
            user.uid,
          )).where((item) => item.id == capture!.id);
          for (final item in waiting) {
            capture = await captureRepository.checkpoint(item, {
              'autoRetryAt': retryAt.toUtc().toIso8601String(),
              'autoRetryHolds': controller.connectionHolds(item.id),
            });
          }
        } catch (error, stackTrace) {
          // Only the delay after a restart is lost; this session still waits.
          logAiCaptureStage(
            'persist_retry_delay',
            captureId: capture?.id,
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
      if (!controller.isDisposed) {
        providerContainer.read(aiInputResumeSignalProvider.notifier).state += 1;
      }
    }
    if (!canPresent() || !isActive()) processingOverlay?.dismiss();
  }
}

/// Determines if the unified transaction FAB should be visible for a given
/// view mode and household loading state.
bool shouldShowHomeFab(
  ViewModeState viewMode,
  AsyncValue<List<Household>> householdsAsync,
) {
  // Always show FAB in personal mode
  if (viewMode.mode == ViewMode.personal) {
    return true;
  }

  // In household mode, hide FAB if households are empty (showing onboarding)
  return householdsAsync.maybeWhen(
    data: (households) => households.isNotEmpty,
    orElse: () => true, // Show FAB during loading or error states
  );
}

class HomeAiExpandableFab extends ConsumerStatefulWidget {
  const HomeAiExpandableFab({super.key, this.pocketContext});

  /// Logging from a Pocket: every entry saves into the Pocket's Space and
  /// adds eligible expenses to the Pocket.
  final AiInputPocketContext? pocketContext;

  @override
  ConsumerState<HomeAiExpandableFab> createState() =>
      _HomeAiExpandableFabState();
}

class _HomeAiExpandableFabState extends ConsumerState<HomeAiExpandableFab> {
  final AudioRecorder _holdRecorder = AudioRecorder();
  final _entryMenuController = HomeAiEntryMenuController();

  bool _isHoldRecording = false;
  bool _isHoldStarting = false;
  int _holdGeneration = 0;
  AiProcessingConsentNotifier? _holdConsentOwner;
  bool _isHoldCancelled = false;
  bool _isHoldCancelFeedbackVisible = false;
  bool _isHoldPressing = false;
  bool _hasHoldCancelDetent = false;
  Timer? _holdCancelFeedbackTimer;
  double _holdDragDeltaX = 0;
  DateTime? _holdRecordingStartedAt;
  double? _holdStartGlobalX;
  Timer? _holdAmplitudeTimer;
  bool _isSamplingHoldAmplitude = false;
  double _holdRecordingPeakDb = _silentRecordingPeakDb;
  final HoldRecordingLevels _holdLevels = HoldRecordingLevels();
  @override
  void dispose() {
    _holdAmplitudeTimer?.cancel();
    _holdCancelFeedbackTimer?.cancel();
    _holdLevels.dispose();
    _holdRecorder.dispose();
    super.dispose();
  }

  /// Ends the current press so a system dialog interaction can never be
  /// mistaken for a continuing hold.
  void _abandonHoldGesture() {
    _holdGeneration += 1;
    _holdStartGlobalX = null;
    _setHoldPressing(false);
  }

  void _setHoldPressing(bool value) {
    if (_isHoldPressing == value || !mounted) return;
    setState(() => _isHoldPressing = value);
  }

  Future<void> _playQuickActionDualNudge() async {
    HapticFeedback.mediumImpact();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    HapticFeedback.lightImpact();
  }

  Future<void> _openManualEntrySheet() async {
    final contact = ref.read(appUserContactProvider);
    final currency = ref.read(newEntryCurrencyProvider);

    await showUnifiedTransactionSheet(
      context,
      contact: contact,
      newExpense: ParsedExpense(
        amount: 0,
        category: 'other',
        currency: currency.code,
        currencySymbol: resolveCurrencySymbol(currency.code),
        currencyIsFallback: currency.isFallback,
        date: effectiveToday(
          preferredTimezone: ref.read(appPreferredTimezoneProvider),
        ),
        description: null,
      ),
      pocketContext: widget.pocketContext,
    );
  }

  Future<void> _handleEntryAction(HomeAiEntryAction action) async {
    switch (action) {
      case HomeAiEntryAction.textAudio:
        await handleAiFreeFormText(
          context,
          ref,
          pocketContext: widget.pocketContext,
        );
      case HomeAiEntryAction.camera:
        await handleAiCameraCapture(
          context,
          ref,
          pocketContext: widget.pocketContext,
        );
      case HomeAiEntryAction.files:
        await handleAiFileOrGallery(
          context,
          ref,
          pocketContext: widget.pocketContext,
        );
      case HomeAiEntryAction.manual:
        await _openManualEntrySheet();
    }
  }

  Future<void> _runHoldAction() async {
    final prefs = ref.read(sharedPreferencesProvider);
    final holdAction = readAiHoldQuickActionPreference(prefs);
    final selectedAction = holdAction ?? AiHoldQuickAction.textInputDrawer;

    switch (selectedAction) {
      case AiHoldQuickAction.camera:
        await _playQuickActionDualNudge();
        if (!mounted) return;
        await handleAiCameraCapture(
          context,
          ref,
          pocketContext: widget.pocketContext,
        );
        return;
      case AiHoldQuickAction.photoLibrary:
        await _playQuickActionDualNudge();
        if (!mounted) return;
        await handleAiLibraryCapture(
          context,
          ref,
          pocketContext: widget.pocketContext,
        );
        return;
      case AiHoldQuickAction.textInputDrawer:
        await _playQuickActionDualNudge();
        if (!mounted) return;
        await handleAiFreeFormText(
          context,
          ref,
          pocketContext: widget.pocketContext,
        );
        return;
      case AiHoldQuickAction.manualEntry:
        await _playQuickActionDualNudge();
        if (!mounted) return;
        await _openManualEntrySheet();
        return;
      case AiHoldQuickAction.recordAudio:
        await _startHoldRecording();
        return;
    }
  }

  Future<void> _startHoldRecording() async {
    if (_isHoldRecording || _isHoldStarting) return;
    final holdGeneration = _holdGeneration;
    _isHoldStarting = true;
    try {
      if (!await _beginAiEntry(context, ref) || !mounted) return;
      final consentOwner = ref.read(aiProcessingConsentProvider.notifier);
      bool isHeld() =>
          mounted &&
          _holdGeneration == holdGeneration &&
          _holdStartGlobalX != null &&
          consentOwner.isCurrentActor &&
          ref.read(aiProcessingConsentProvider).mayProcess;
      if (!isHeld()) return;
      final hasPermission = await _holdRecorder.hasPermission(request: false);
      if (!hasPermission) {
        // The OS prompt takes over the screen, so this press can never become
        // a recording; the user starts a fresh hold once access is granted.
        _abandonHoldGesture();
        final granted = await _holdRecorder.hasPermission();
        if (!mounted) return;
        AppToast.info(
          context,
          granted
              ? context.l10n.microphoneReadyHoldToRecord
              : context.l10n.microphonePermissionRequiredForQuickAudioLogging,
        );
        return;
      }
      if (!isHeld()) return;

      final tempDir = await getTemporaryDirectory();
      if (!isHeld()) return;
      final filePath =
          '${tempDir.path}/moneko_hold_${DateTime.now().millisecondsSinceEpoch}.m4a';

      await _holdRecorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: filePath,
      );
      if (!isHeld()) {
        await _holdRecorder.stop();
        final abandonedFile = File(filePath);
        if (await abandonedFile.exists()) await abandonedFile.delete();
        return;
      }
      HapticFeedback.lightImpact();
      _holdConsentOwner = consentOwner;
      _holdCancelFeedbackTimer?.cancel();
      _holdLevels.clear();
      setState(() {
        _isHoldRecording = true;
        _isHoldCancelled = false;
        _isHoldCancelFeedbackVisible = false;
        _hasHoldCancelDetent = false;
        _holdDragDeltaX = 0;
        _holdRecordingStartedAt = DateTime.now();
      });
      _startHoldAmplitudeProbe();
    } catch (error) {
      _holdAmplitudeTimer?.cancel();
      if (mounted) {
        setState(() {
          _isHoldRecording = false;
          _isHoldCancelled = false;
          _holdDragDeltaX = 0;
        });
        AppToast.error(
          context,
          context.l10n.unableToStartRecording(
            ErrorHandler.getUserFriendlyMessage(
              error,
              context: BackendErrorContext.recording,
            ),
          ),
        );
      }
    } finally {
      _isHoldStarting = false;
    }
  }

  void _startHoldAmplitudeProbe() {
    _holdRecordingPeakDb = _silentRecordingPeakDb;
    _holdAmplitudeTimer?.cancel();
    _holdAmplitudeTimer = Timer.periodic(_holdAmplitudeSampleInterval, (_) {
      unawaited(_captureHoldRecordingAmplitude());
    });
  }

  Future<void> _captureHoldRecordingAmplitude() async {
    if (_isSamplingHoldAmplitude) return;
    _isSamplingHoldAmplitude = true;
    try {
      final amp = await _holdRecorder.getAmplitude();
      final peak = max(amp.current, amp.max);
      if (peak > _holdRecordingPeakDb) {
        _holdRecordingPeakDb = peak;
      }
      if (_isHoldRecording && mounted) _holdLevels.addDecibels(amp.current);
    } catch (_) {
    } finally {
      _isSamplingHoldAmplitude = false;
    }
  }

  void _applyHoldDragDelta(double deltaX) {
    if (!_isHoldRecording || !mounted) return;

    final progress = holdCancelProgress(deltaX, _recordCancelDragThreshold);
    if (progress >= 1) {
      unawaited(_cancelHoldRecording());
      return;
    }

    // A single detent tick at the halfway point tells the user the gesture is
    // registering before it commits; it re-arms once they back off.
    if (!_hasHoldCancelDetent && progress >= 0.5) {
      _hasHoldCancelDetent = true;
      HapticFeedback.selectionClick();
    } else if (_hasHoldCancelDetent && progress < 0.3) {
      _hasHoldCancelDetent = false;
    }

    final visualDeltaX = holdDragVisualOffset(
      deltaX,
      _recordCancelDragThreshold,
    );
    if (visualDeltaX == _holdDragDeltaX) return;
    setState(() => _holdDragDeltaX = visualDeltaX);
  }

  /// Crossing the threshold discards immediately (no release needed), so the
  /// remainder of the press is ignored until the finger lifts.
  Future<void> _cancelHoldRecording() async {
    if (!_isHoldRecording) return;
    _holdConsentOwner = null;
    _holdStartGlobalX = null;
    _holdAmplitudeTimer?.cancel();
    unawaited(_playHoldCancelHaptic());
    _holdCancelFeedbackTimer?.cancel();
    setState(() {
      _isHoldRecording = false;
      _isHoldCancelled = true;
      _isHoldCancelFeedbackVisible = true;
      _holdDragDeltaX = 0;
    });
    _holdCancelFeedbackTimer = Timer(_holdCancelFeedbackDuration, () {
      if (mounted) setState(() => _isHoldCancelFeedbackVisible = false);
    });

    try {
      final path = await _holdRecorder.stop();
      if (path == null) return;
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// "Thud, settle" timed with the mic dropping into the bin.
  Future<void> _playHoldCancelHaptic() async {
    HapticFeedback.heavyImpact();
    await Future<void>.delayed(const Duration(milliseconds: 360));
    HapticFeedback.lightImpact();
  }

  void _onHoldPointerMove(PointerMoveEvent event) {
    final startX = _holdStartGlobalX;
    if (startX == null || !_isHoldRecording) {
      return;
    }
    _applyHoldDragDelta(event.position.dx - startX);
  }

  Future<void> _finishHoldRecording() async {
    if (!_isHoldRecording) return;

    final consentOwner = _holdConsentOwner;
    _holdConsentOwner = null;
    final startedAt = _holdRecordingStartedAt;

    if (mounted) {
      setState(() {
        _isHoldRecording = false;
        _holdDragDeltaX = 0;
        _holdStartGlobalX = null;
      });
    }

    File? audioFile;
    try {
      await _captureHoldRecordingAmplitude();
      _holdAmplitudeTimer?.cancel();
      final path = await _holdRecorder.stop();
      if (path == null) return;
      audioFile = File(path);
      if (!mounted || consentOwner?.isCurrentActor != true) return;

      if (startedAt != null &&
          DateTime.now().difference(startedAt).inMilliseconds <
              _minimumHoldRecordingMs) {
        HapticFeedback.mediumImpact();
        if (mounted) {
          AppToast.error(context, context.l10n.recordingTooShort);
        }
        return;
      }

      final hasVoiceInput = _holdRecordingPeakDb > _minimumVoicePeakDb;
      if (!hasVoiceInput) {
        HapticFeedback.mediumImpact();
        if (mounted) {
          AppToast.error(context, context.l10n.recordingIsEmpty);
        }
        return;
      }

      if (!await audioFile.exists()) {
        if (mounted) {
          AppToast.error(context, context.l10n.recordingFileMissing);
        }
        return;
      }

      final bytes = await audioFile.readAsBytes();
      if (bytes.isEmpty) {
        if (mounted) {
          AppToast.error(context, context.l10n.recordingIsEmpty);
        }
        return;
      }

      if (!mounted || consentOwner?.isCurrentActor != true) return;
      await handleAiAudioBytes(
        context,
        ref,
        audioBytes: bytes,
        contentType: 'audio/aac',
        pocketContext: widget.pocketContext,
      );
    } catch (error) {
      if (mounted) {
        AppToast.error(
          context,
          context.l10n.unableToProcessRecording(
            ErrorHandler.getUserFriendlyMessage(
              error,
              context: BackendErrorContext.recording,
            ),
          ),
        );
      }
    } finally {
      if (audioFile != null) {
        try {
          if (await audioFile.exists()) {
            await audioFile.delete();
          }
        } catch (_) {}
      }
    }
  }

  Widget _buildHoldRecordingIndicator() {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final width = (screenWidth - 16 - 66 - 16).clamp(200.0, 320.0).toDouble();
    return HoldRecordingIndicator(
      isVisible: _isHoldRecording || _isHoldCancelFeedbackVisible,
      isRecording: _isHoldRecording,
      isCancelled: _isHoldCancelled,
      cancelProgress: holdCancelProgress(
        _holdDragDeltaX,
        _recordCancelDragThreshold,
      ),
      levels: _holdLevels,
      startedAt: _holdRecordingStartedAt,
      width: width,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final userId = ref.watch(authProvider.select((user) => user.uid));
    final label = context.l10n.addExpense;
    final fab = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerMove: _onHoldPointerMove,
      onPointerUp: (_) {
        _holdGeneration += 1;
        _holdStartGlobalX = null;
        _setHoldPressing(false);
        if (_isHoldRecording) {
          unawaited(_finishHoldRecording());
        }
      },
      onPointerCancel: (_) {
        _holdGeneration += 1;
        _holdStartGlobalX = null;
        _setHoldPressing(false);
        if (_isHoldRecording) {
          unawaited(_finishHoldRecording());
        }
      },
      child: RawGestureDetector(
        gestures: {
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                  duration: const Duration(milliseconds: 280),
                ),
                (instance) {
                  instance
                    ..onLongPressStart = (details) async {
                      if (_entryMenuController.closeIfOpen()) return;
                      _holdGeneration += 1;
                      _holdStartGlobalX = details.globalPosition.dx;
                      // Instant press acknowledgement while the recorder
                      // spins up, so the hold never feels unresponsive.
                      _setHoldPressing(true);
                      await _runHoldAction();
                    }
                    ..onLongPressEnd = (_) async {
                      await _finishHoldRecording();
                    }
                    ..onLongPressUp = () async {
                      await _finishHoldRecording();
                    };
                },
              ),
        },
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.centerRight,
          children: [
            Positioned(right: 66, child: _buildHoldRecordingIndicator()),
            // The button tracks the finger 1:1 while dragging toward
            // cancel, then springs home on release or cancel.
            TweenAnimationBuilder<double>(
              tween: Tween<double>(end: _holdDragDeltaX),
              duration: _isHoldRecording
                  ? Duration.zero
                  : const Duration(milliseconds: 280),
              curve: Curves.easeOutBack,
              builder: (context, dx, child) =>
                  Transform.translate(offset: Offset(dx, 0), child: child),
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  HoldRecordingVoiceHalo(
                    levels: _holdLevels,
                    isActive: _isHoldRecording,
                    cancelProgress: holdCancelProgress(
                      _holdDragDeltaX,
                      _recordCancelDragThreshold,
                    ),
                  ),
                  AnimatedScale(
                    duration: const Duration(milliseconds: 150),
                    curve: Curves.easeOutBack,
                    scale: _isHoldRecording
                        ? 1.12
                        : _isHoldPressing
                        ? 1.06
                        : 1.0,
                    child: HomeAiEntryMenu(
                      controller: _entryMenuController,
                      onSelected: _handleEntryAction,
                      builder: (toggleMenu) => AdaptiveFloatingActionButton(
                        tooltip: label,
                        onPressed: () {
                          // Read now, so that no AI entry has to wait for it.
                          ref.read(aiProcessingConsentProvider);
                          toggleMenu();
                        },
                        backgroundColor: colors.primary,
                        foregroundColor: colors.primaryForeground,
                        child: const Icon(Icons.add),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      textDirection: TextDirection.ltr,
      children: [
        if (userId.isNotEmpty &&
            !_isHoldRecording &&
            !_isHoldCancelFeedbackVisible)
          ExpenseActivityPill(
            userId: userId,
            onOpen: () => _entryMenuController.closeIfOpen(),
            onAdd: _entryMenuController.open,
            onResolve: (id) =>
                resumePendingAiInputs(context, ref, captureId: id),
          ),
        fab,
      ],
    );
  }
}
