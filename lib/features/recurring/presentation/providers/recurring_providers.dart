import 'dart:async';
import 'dart:convert';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/utils/calendar_days.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';

import 'package:flutter/foundation.dart' show immutable, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/core.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/features/home/presentation/state/ai_quick_log.dart';
import 'package:moneko/features/home/presentation/state/state.dart'
    show widgetSyncVersionProvider;
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/models/transaction_update_projection.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/utils/recurring_occurrence_schedule.dart';
import 'package:moneko/features/recurring/presentation/utils/reopened_recurring_slots.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_sheet.dart'
    show SplitType, MemberSplit;
import 'package:moneko/features/households/domain/entities/expense_split.dart'
    as split_entities;
import 'package:moneko/features/households/presentation/providers/household_optimistic_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/household_scope_provider.dart';
import 'package:moneko/features/households/presentation/utils/optimistic_split_group_builder.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_cache_store.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show FunctionException, FunctionResponse;
import 'package:uuid/uuid.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/core/preview/preview_data.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/app/router.dart';

void _publishRecurringMutation(Ref ref) {
  ref.read(recurringReadRefreshSignalProvider.notifier).state += 1;
  ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
  ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
  ref.read(walletsRecurringMutationSignalProvider.notifier).state += 1;
  ref.read(widgetSyncVersionProvider.notifier).state += 1;
  ref.invalidate(pocketsProvider);
}

String _buildAnchorDateYmd(DateTime startDate) {
  return formatDateOnlyYmd(
    DateTime(startDate.year, startDate.month, startDate.day),
  );
}

/// `anchor_date` for an edit of an existing recurring template. The anchor
/// moves only when the user moves the start date (the row `date` the editor
/// shows); then anchor_date = date = the new start. Any other edit keeps the
/// stored anchor, which may legitimately differ from `date`: the server's
/// series guard treats an anchor change of a series with history as a
/// schedule change and refuses it.
@visibleForTesting
String recurringEditAnchorDateYmd({
  required RecurringTransaction? original,
  required DateTime startDate,
}) {
  final startYmd = _buildAnchorDateYmd(startDate);
  final storedAnchor = original?.recurrenceRule?.anchorDate;
  if (original == null || storedAnchor == null) return startYmd;
  if (formatDateOnlyYmd(original.date) != startYmd) return startYmd;
  return formatDateOnlyYmd(storedAnchor);
}

String _buildClientCreatedAtIso(Ref ref) {
  return DateTime.now().toUtc().toIso8601String();
}

String? _buildEndDateYmd(DateTime? endDate) {
  if (endDate == null) return null;
  return formatDateOnlyYmd(DateTime(endDate.year, endDate.month, endDate.day));
}

String _makeOptimisticRecurringId() {
  return '$localRecurringSeriesIdPrefix'
      '${DateTime.now().microsecondsSinceEpoch}';
}

RecurringTransaction recurringTransactionFromExpenseEntry(ExpenseEntry entry) {
  final description = entry.rawText?.trim();
  return RecurringTransaction(
    id: entry.id,
    userId: entry.userId,
    date: entry.date,
    category: entry.category ?? 'Uncategorized',
    description: description?.isEmpty == true ? null : description,
    merchant: entry.merchant,
    merchantId: entry.merchantId,
    merchantDomain: entry.merchantDomain,
    merchantLogoUrl: entry.merchantLogoUrl,
    merchantStructuredName: entry.merchantStructuredName,
    amount: entry.amount,
    currency: entry.currency ?? 'USD',
    ownerType: 'me',
    privacyScope: 'full',
    householdId: entry.householdId,
    splitGroupId: entry.splitGroupId,
    accountId: entry.walletId,
    providerRecurring: entry.providerRecurring,
    recurrenceRule: _recurrenceRuleFromExpenseEntry(entry),
    type: entry.type ?? 'expense',
    attachments: const [],
    createdAt: entry.createdAt,
    updatedAt: entry.updatedAt,
    analyticsClass: entry.analyticsClass,
    analyticsIsFinal: entry.analyticsIsFinal,
    analyticsSpendingMultiplier: entry.analyticsSpendingMultiplier,
    analyticsCountsTowardIncome: entry.analyticsCountsTowardIncome,
  );
}

RecurrenceRule? _recurrenceRuleFromExpenseEntry(ExpenseEntry entry) {
  final recurrenceRuleJson = entry.recurrenceRuleJson;
  if (recurrenceRuleJson == null) return null;
  try {
    return RecurrenceRule.fromJson(recurrenceRuleJson);
  } catch (_) {
    return null;
  }
}

ExpenseEntry _expenseEntryFromRecurringTransaction(
  RecurringTransaction transaction,
  String fallbackUserId,
) {
  return ExpenseEntry(
    id: transaction.id,
    userId: transaction.userId?.trim().isNotEmpty == true
        ? transaction.userId
        : fallbackUserId,
    householdId: transaction.householdId,
    date: transaction.date,
    amountCents: (transaction.amount * 100).round(),
    currency: transaction.currency,
    category: transaction.category,
    createdAt: transaction.createdAt,
    updatedAt: transaction.updatedAt,
    rawText:
        transaction.description ?? transaction.merchant ?? transaction.source,
    merchant: transaction.merchant,
    merchantId: transaction.merchantId,
    merchantDomain: transaction.merchantDomain,
    merchantLogoUrl: transaction.merchantLogoUrl,
    merchantStructuredName: transaction.merchantStructuredName,
    splitGroupId: transaction.splitGroupId,
    walletId: transaction.accountId,
    type: transaction.type,
    analyticsClass: transaction.analyticsClass,
    analyticsIsFinal: transaction.analyticsIsFinal,
    analyticsSpendingMultiplier: transaction.analyticsSpendingMultiplier,
    analyticsCountsTowardIncome: transaction.analyticsCountsTowardIncome,
    isRecurring: true,
    providerRecurring: transaction.providerRecurring,
    recurrenceRuleJson: transaction.recurrenceRule?.toJson(),
  );
}

RecurringTransaction _buildOptimisticRecurringTransaction({
  required String userId,
  required String type,
  required double amount,
  required String category,
  required String currency,
  required DateTime startDate,
  required String frequency,
  DateTime? endDate,
  String? dueTime,
  int? interval,
  String? description,
  String? merchant,
  String? merchantId,
  String? merchantDomain,
  String? merchantStructuredName,
  String? source,
  bool? hasReminder,
  int? reminderValue,
  String? reminderUnit,
  bool projectionEnabled = true,
  bool isReminder = false,
  RecurrenceRule? effectiveRule,
  String ownerType = 'me',
  String privacyScope = 'full',
  String? householdId,
  String? payerUserId,
  String? accountId,
}) {
  final now = DateTime.now();
  return RecurringTransaction(
    id: _makeOptimisticRecurringId(),
    userId: userId,
    date: DateTime(startDate.year, startDate.month, startDate.day),
    category: category,
    description: description,
    merchant: merchant,
    merchantId: merchantId,
    merchantDomain: merchantDomain,
    merchantStructuredName: merchantStructuredName,
    source: source,
    amount: amount,
    currency: currency,
    ownerType: ownerType,
    privacyScope: privacyScope,
    householdId: householdId,
    payerUserId: payerUserId,
    accountId: accountId,
    recurrenceRule:
        effectiveRule ??
        RecurrenceRule(
          frequency: frequency,
          anchorDate: DateTime(startDate.year, startDate.month, startDate.day),
          endDate: endDate == null
              ? null
              : DateTime(endDate.year, endDate.month, endDate.day),
          dueTime: dueTime,
          interval: interval,
          reminderEnabled: hasReminder,
          reminderValue: hasReminder == true ? reminderValue : null,
          reminderUnit: hasReminder == true ? reminderUnit : null,
          projectionEnabled: projectionEnabled && !isReminder,
          isReminder: isReminder,
        ),
    type: type,
    attachments: const [],
    createdAt: now,
    updatedAt: now,
  );
}

// ============================================================================
// STATE CLASSES WITH CACHING SUPPORT - SINGLE SOURCE OF TRUTH
// ============================================================================

/// Combined state class for ALL recurring transactions (single source of truth)
/// Frontend will filter by type (expense/income) from this unified list
class RecurringTransactionsState {
  final AsyncValue<List<RecurringTransaction>> data;
  final bool hasLoadedOnce;

  RecurringTransactionsState({required this.data, this.hasLoadedOnce = false});

  RecurringTransactionsState copyWith({
    AsyncValue<List<RecurringTransaction>>? data,
    bool? hasLoadedOnce,
  }) {
    return RecurringTransactionsState(
      data: data ?? this.data,
      hasLoadedOnce: hasLoadedOnce ?? this.hasLoadedOnce,
    );
  }
}

@immutable
class DeleteRecurringResult {
  final bool success;
  final String? error;

  /// The server's refusal code, such as [recurringHasHistoryCode].
  final String? code;

  const DeleteRecurringResult._({required this.success, this.error, this.code});

  const DeleteRecurringResult.success() : this._(success: true);

  const DeleteRecurringResult.failure([String? error, String? code])
    : this._(success: false, error: error, code: code);
}

const String recurringOccurrenceConfirmationOperation =
    localRecurringOccurrenceConfirmationMutationOperation;

String recurringOccurrenceIdempotencyKey({
  required String userId,
  required String recurringId,
  required DateTime scheduledOccurrenceDate,
}) {
  return 'recurring-occurrence:v1:${userId.trim()}:${recurringId.trim()}:'
      '${formatDateOnlyYmd(scheduledOccurrenceDate)}';
}

/// `recurring-lifecycle` (and complete_recurring_reminder_v1) reject longer
/// reminder receipt IDs with VALIDATION_ERROR before recording anything.
const recurringReminderRequestIdMaxLength = 128;

/// Receipt ID for a reminder completion. `recurring-lifecycle` stores receipts
/// per series and rejects IDs over [recurringReminderRequestIdMaxLength]
/// characters, so the ID names only the series and the slot, like the edit
/// and undo receipts. [issuedAtMicros] gives a completion after an undo a
/// fresh receipt.
String recurringReminderRequestId({
  required String recurringId,
  required String scheduledDate,
  required int issuedAtMicros,
}) => 'reminder:$recurringId:$scheduledDate:$issuedAtMicros';

@immutable
class RecurringOccurrenceConfirmationCommand {
  const RecurringOccurrenceConfirmationCommand({
    required this.userId,
    required this.recurringTransaction,
    required this.scheduledOccurrenceDate,
    required this.paidDate,
    required this.amountCents,
    required this.accountId,
    this.merchant,
    this.description,
    this.customSplits,
    this.payerUserId,
    this.updateFutureAmount = false,
    this.functionName = 'confirm-recurring-occurrence',
    this.allowUnassignedAccount = false,
    this.allowNextPreconfirmation = false,
    this.category,
    this.currency,
    this.source,
    this.repeat,
  });

  final String userId;
  final RecurringTransaction recurringTransaction;
  final DateTime scheduledOccurrenceDate;
  final DateTime paidDate;
  final int amountCents;
  final String? accountId;
  final String? merchant;
  final String? description;
  final Map<String, dynamic>? customSplits;
  final String? payerUserId;
  final bool updateFutureAmount;
  final String functionName;
  final bool allowUnassignedAccount;
  final bool allowNextPreconfirmation;
  final String? category;
  final String? currency;
  final String? source;

  String get idempotencyKey => recurringOccurrenceIdempotencyKey(
    userId: userId,
    recurringId: recurringTransaction.id,
    scheduledOccurrenceDate: scheduledOccurrenceDate,
  );

  /// Set when this slot was paid from this device before (its payment was
  /// deleted since): the new payment then needs its own row and queue position.
  /// The server's key stays [idempotencyKey], one payment per slot.
  final String? repeat;

  String get mutationId =>
      repeat == null ? idempotencyKey : '$idempotencyKey:$repeat';

  String get optimisticId =>
      'optimistic-recurring-occurrence-${recurringTransaction.id}-'
      '${formatDateOnlyYmd(scheduledOccurrenceDate)}'
      '${repeat == null ? '' : '-$repeat'}';

  RecurringOccurrenceConfirmationCommand repeated(String repeat) =>
      RecurringOccurrenceConfirmationCommand(
        userId: userId,
        recurringTransaction: recurringTransaction,
        scheduledOccurrenceDate: scheduledOccurrenceDate,
        paidDate: paidDate,
        amountCents: amountCents,
        accountId: accountId,
        merchant: merchant,
        description: description,
        customSplits: customSplits,
        payerUserId: payerUserId,
        updateFutureAmount: updateFutureAmount,
        functionName: functionName,
        allowUnassignedAccount: allowUnassignedAccount,
        allowNextPreconfirmation: allowNextPreconfirmation,
        category: category,
        currency: currency,
        source: source,
        repeat: repeat,
      );

  Map<String, dynamic> toRequestBody({
    Map<String, dynamic>? resolvedCustomSplits,
    String? resolvedPayerUserId,
  }) => <String, dynamic>{
    'userId': userId,
    'recurringId': recurringTransaction.id,
    'scheduledOccurrenceDate': formatDateOnlyYmd(scheduledOccurrenceDate),
    'paidDate': formatDateOnlyYmd(paidDate),
    'amount': amountCents / 100,
    if (accountId?.trim().isNotEmpty == true) 'accountId': accountId!.trim(),
    if (merchant?.trim().isNotEmpty == true) 'merchant': merchant!.trim(),
    if (description?.trim().isNotEmpty == true)
      'description': description!.trim(),
    if (resolvedCustomSplits != null || customSplits != null)
      'customSplits': resolvedCustomSplits ?? customSplits,
    if ((resolvedPayerUserId ?? payerUserId)?.trim().isNotEmpty == true)
      'payerUserId': resolvedPayerUserId ?? payerUserId,
    if (category?.trim().isNotEmpty == true) 'category': category!.trim(),
    if (currency?.trim().isNotEmpty == true) 'currency': currency!.trim(),
    if (source?.trim().isNotEmpty == true) 'source': source!.trim(),
    'updateFutureAmount': updateFutureAmount,
    if (recurringTransaction.recurrenceRule?.hasDatedTerms == true &&
        functionName == 'confirm-recurring-occurrence')
      'expectedTerms': {
        'amount_cents': (recurringTransaction.amount * 100).round(),
        'currency': recurringTransaction.currency.toUpperCase(),
        'account_id': recurringTransaction.accountId,
        'category': recurringTransaction.category,
      },
    'clientMutationId': idempotencyKey,
    'idempotencyKey': idempotencyKey,
  };
}

@immutable
class RecurringOccurrenceUpdateCommand {
  const RecurringOccurrenceUpdateCommand({
    required this.userId,
    required this.recurringTransaction,
    required this.occurrence,
    required this.paidDate,
    required this.amountCents,
    required this.accountId,
    this.clearAccount = false,
    this.merchant,
    this.description,
    this.updateFutureAmount = false,
  });

  final String userId;
  final RecurringTransaction recurringTransaction;
  final RecurringOccurrenceTimelineItem occurrence;
  final DateTime paidDate;
  final int? amountCents;
  final String? accountId;

  /// The user chose "No wallet". Without it a null [accountId] keeps the
  /// payment's current wallet.
  final bool clearAccount;
  final String? merchant;
  final String? description;
  final bool updateFutureAmount;

  Map<String, dynamic> toRequestBody() => <String, dynamic>{
    'userId': userId,
    'recurringId': recurringTransaction.id,
    'scheduledOccurrenceDate': formatDateOnlyYmd(
      occurrence.scheduledOccurrenceDate,
    ),
    if (!occurrence.isSettlementLocked) 'merchant': merchant?.trim(),
    if (!occurrence.isSettlementLocked) ...{
      'paidDate': formatDateOnlyYmd(paidDate),
      'amount': amountCents! / 100,
      if (clearAccount)
        'accountId': null
      else if (accountId?.trim().isNotEmpty == true)
        'accountId': accountId!.trim(),
      'updateFutureAmount': updateFutureAmount,
    },
    'description': description?.trim() ?? '',
  };
}

@immutable
class RecurringOccurrenceUnconfirmCommand {
  const RecurringOccurrenceUnconfirmCommand({
    required this.userId,
    required this.recurringTransaction,
    required this.occurrence,
  });

  final String userId;
  final RecurringTransaction recurringTransaction;
  final RecurringOccurrenceTimelineItem occurrence;

  Map<String, dynamic> toRequestBody() => <String, dynamic>{
    'userId': userId,
    'recurringId': recurringTransaction.id,
    'scheduledOccurrenceDate': formatDateOnlyYmd(
      occurrence.scheduledOccurrenceDate,
    ),
  };
}

@immutable
class RecurringOccurrenceConfirmationResult {
  const RecurringOccurrenceConfirmationResult.queued({
    required this.optimisticId,
    required this.idempotencyKey,
    this.wasAlreadyRecorded = false,
  }) : isQueued = true,
       error = null;

  const RecurringOccurrenceConfirmationResult.failure(this.error)
    : optimisticId = null,
      idempotencyKey = null,
      wasAlreadyRecorded = false,
      isQueued = false;

  final String? optimisticId;
  final String? idempotencyKey;
  final bool isQueued;

  /// The occurrence already had its payment; nothing new was saved.
  final bool wasAlreadyRecorded;
  final String? error;
}

@immutable
class RecurringOccurrenceTimelineQuery {
  const RecurringOccurrenceTimelineQuery({
    required this.userId,
    required this.householdId,
    required this.recurringId,
    required this.startDate,
    required this.endDate,
  });

  final String userId;
  final String? householdId;
  final String recurringId;
  final DateTime startDate;
  final DateTime endDate;

  @override
  bool operator ==(Object other) =>
      other is RecurringOccurrenceTimelineQuery &&
      userId == other.userId &&
      householdId == other.householdId &&
      recurringId == other.recurringId &&
      formatDateOnlyYmd(startDate) == formatDateOnlyYmd(other.startDate) &&
      formatDateOnlyYmd(endDate) == formatDateOnlyYmd(other.endDate);

  @override
  int get hashCode => Object.hash(
    userId,
    householdId,
    recurringId,
    formatDateOnlyYmd(startDate),
    formatDateOnlyYmd(endDate),
  );
}

/// One occurrence-ledger view for every projected-recurring consumer in a
/// scope/range. It is deliberately separate from the raw transaction feed:
/// older cached rows can omit recurrence columns even though the server's
/// occurrence ledger still authoritatively identifies the materialized actual.
@immutable
class RecurringOccurrenceProjectionResolutionQuery {
  const RecurringOccurrenceProjectionResolutionQuery({
    required this.userId,
    required this.householdId,
    required this.startDate,
    required this.endDate,
  });

  final String userId;
  final String? householdId;
  final DateTime startDate;
  final DateTime endDate;

  @override
  bool operator ==(Object other) =>
      other is RecurringOccurrenceProjectionResolutionQuery &&
      userId == other.userId &&
      householdId == other.householdId &&
      formatDateOnlyYmd(startDate) == formatDateOnlyYmd(other.startDate) &&
      formatDateOnlyYmd(endDate) == formatDateOnlyYmd(other.endDate);

  @override
  int get hashCode => Object.hash(
    userId,
    householdId,
    formatDateOnlyYmd(startDate),
    formatDateOnlyYmd(endDate),
  );
}

@immutable
class RecurringOccurrenceProjectionResolution {
  const RecurringOccurrenceProjectionResolution({
    this.suppressionEntries = const <ExpenseEntry>[],
    this.occurrencesByActualTransactionId =
        const <String, RecurringOccurrenceTimelineItem>{},
    this.recurringIdsByActualTransactionId = const <String, String>{},
  });

  final List<ExpenseEntry> suppressionEntries;
  final Map<String, RecurringOccurrenceTimelineItem>
  occurrencesByActualTransactionId;
  final Map<String, String> recurringIdsByActualTransactionId;
}

@immutable
class RecurringOccurrenceTimelineItem {
  const RecurringOccurrenceTimelineItem({
    this.occurrenceId,
    this.actualTransactionId,
    required this.scheduledOccurrenceDate,
    required this.status,
    this.actualTransaction,
    this.paidDate,
    this.amountCents,
    this.currency,
    this.confirmedAt,
    this.confirmationSource,
    this.isSettlementLocked = false,
    this.wasSkippedBeforeConfirmation = false,
    this.completionDate,
    this.completionNotes,
    this.updatedAt,
  });

  final String? occurrenceId;
  final String? actualTransactionId;
  final DateTime scheduledOccurrenceDate;
  final String status;
  final ExpenseEntry? actualTransaction;
  final DateTime? paidDate;
  final int? amountCents;
  final String? currency;
  final DateTime? confirmedAt;
  final String? confirmationSource;
  final bool isSettlementLocked;
  final bool wasSkippedBeforeConfirmation;
  final DateTime? completionDate;
  final String? completionNotes;
  final DateTime? updatedAt;
  bool get isReminderCompleted => status == 'completed_no_transaction';

  bool get isConfirmed => status == 'confirmed';
  bool get isSkipped => status == 'skipped';
  bool get isImported => confirmationSource == 'legacy_migration';

  /// See [ExpenseEntry.isLinkedToRecurring].
  bool get isLinked => confirmationSource == 'linked';

  factory RecurringOccurrenceTimelineItem.fromPersistedJson(
    Map<String, dynamic> json,
  ) {
    final occurrence = Map<String, dynamic>.from(json['occurrence'] as Map);
    final transaction = json['transaction'];
    final scheduledDate = DateTime.parse(
      occurrence['scheduled_occurrence_date'] as String,
    );
    final paidDate = occurrence['paid_date'] as String?;
    final confirmedAt = occurrence['confirmed_at'] as String?;
    return RecurringOccurrenceTimelineItem(
      occurrenceId: occurrence['id']?.toString(),
      actualTransactionId: occurrence['actual_transaction_id']?.toString(),
      scheduledOccurrenceDate: scheduledDate,
      status: occurrence['status']?.toString() ?? 'pending',
      actualTransaction: transaction is Map
          ? ExpenseEntry.fromJson(Map<String, dynamic>.from(transaction))
          : null,
      paidDate: paidDate == null ? null : DateTime.tryParse(paidDate),
      amountCents: (occurrence['amount_cents'] as num?)?.round(),
      currency: occurrence['currency']?.toString(),
      confirmedAt: confirmedAt == null ? null : DateTime.tryParse(confirmedAt),
      confirmationSource: occurrence['confirmation_source']?.toString(),
      isSettlementLocked: json['settlement_locked'] == true,
      wasSkippedBeforeConfirmation:
          occurrence['was_skipped_before_confirmation'] == true,
    );
  }

  factory RecurringOccurrenceTimelineItem.fromOccurrenceSummaryJson(
    Map<String, dynamic> summary, {
    ExpenseEntry? actualTransaction,
  }) {
    final scheduledOccurrenceDate = DateTime.parse(
      summary['scheduled_occurrence_date'].toString(),
    );
    final recurringId = summary['recurring_id']?.toString();
    return RecurringOccurrenceTimelineItem(
      occurrenceId: summary['id']?.toString(),
      actualTransactionId: summary['actual_transaction_id']?.toString(),
      scheduledOccurrenceDate: scheduledOccurrenceDate,
      status: summary['status']?.toString() ?? 'pending',
      actualTransaction: actualTransaction?.copyWith(
        parentRecurringId: recurringId,
        scheduledOccurrenceDate: scheduledOccurrenceDate,
        recurringConfirmedAt:
            actualTransaction.recurringConfirmedAt ??
            _nullableOccurrenceDate(summary['confirmed_at']),
        recurringConfirmationSource:
            actualTransaction.recurringConfirmationSource ??
            summary['confirmation_source']?.toString(),
      ),
      paidDate: _nullableOccurrenceDate(summary['paid_date']),
      completionDate: _nullableOccurrenceDate(summary['completion_date']),
      completionNotes: summary['completion_notes'] as String?,
      updatedAt: _nullableOccurrenceDate(summary['updated_at']),
      amountCents: (summary['amount_cents'] as num?)?.round(),
      currency: summary['currency']?.toString(),
      confirmedAt: _nullableOccurrenceDate(summary['confirmed_at']),
      confirmationSource: summary['confirmation_source']?.toString(),
      wasSkippedBeforeConfirmation:
          summary['was_skipped_before_confirmation'] == true,
    );
  }

  factory RecurringOccurrenceTimelineItem.fromLocalEntry(
    ExpenseEntry entry, {
    bool isSettlementLocked = false,
  }) {
    return RecurringOccurrenceTimelineItem(
      actualTransactionId: entry.id,
      scheduledOccurrenceDate: entry.scheduledOccurrenceDate!,
      status: 'confirmed',
      actualTransaction: entry,
      paidDate: entry.date,
      amountCents: entry.amountCents,
      currency: entry.currency,
      confirmedAt: entry.recurringConfirmedAt,
      confirmationSource: entry.recurringConfirmationSource,
      isSettlementLocked: isSettlementLocked,
    );
  }
}

DateTime? _nullableOccurrenceDate(Object? value) {
  final text = value?.toString().trim();
  return text == null || text.isEmpty ? null : DateTime.tryParse(text);
}

/// One series' occurrence ledger as the server returns it.
///
/// The request carries no date range, so every window a surface asks about
/// (a month, a wallet history, a calendar week) is answered by the same
/// reply. Reading it here once per refresh lets those windows share it.
final recurringOccurrenceLedgerPageProvider =
    FutureProvider.family<
      Map<String, dynamic>?,
      ({String userId, String recurringId})
    >((ref, series) async {
      ref.watch(transactionsFeedRefreshSignalProvider);
      return ref
          .watch(recurringOccurrenceLedgerLoaderProvider)
          .load(userId: series.userId, recurringId: series.recurringId);
    });

/// Whether the server locks a payment that was opened without its occurrence
/// record. Settling writes ledger allocations this device does not hold, so
/// only the server knows; an unreachable server leaves this an error.
final recurringPaymentSettlementLockProvider = FutureProvider.autoDispose
    .family<bool, ({String userId, String recurringId, String scheduledDate})>((
      ref,
      payment,
    ) async {
      final page = await ref.watch(
        recurringOccurrenceLedgerPageProvider((
          userId: payment.userId,
          recurringId: payment.recurringId,
        )).future,
      );
      final occurrenceId = (page?['items'] as List? ?? const <dynamic>[])
          .whereType<Map>()
          .where(
            (item) =>
                item['scheduled_occurrence_date'] == payment.scheduledDate,
          )
          .firstOrNull?['id']
          ?.toString();
      if (occurrenceId == null) return false;
      final detail = await ref.watch(
        recurringOccurrenceDetailProvider(
          RecurringOccurrenceDetailQuery(
            userId: payment.userId,
            occurrenceId: occurrenceId,
          ),
        ).future,
      );
      return detail.isSettlementLocked;
    });

final recurringOccurrenceLedgerLoaderProvider =
    Provider<RecurringOccurrenceLedgerLoader>(
      (ref) => RecurringOccurrenceLedgerLoader(
        (body) async => (await supabase.functions.invoke(
          'list-recurring-occurrences',
          body: body,
        )).data,
      ),
    );

/// Reads occurrence ledgers from the server.
///
/// A screen that needs every series of an account asks for them all at the
/// same moment. Series asked for within [window] travel in one request
/// instead of one request each.
class RecurringOccurrenceLedgerLoader {
  RecurringOccurrenceLedgerLoader(
    this._invoke, {
    this.window = const Duration(milliseconds: 10),
  });

  final Future<Object?> Function(Map<String, dynamic> body) _invoke;
  final Duration window;

  /// The server reads at most this many series per request.
  static const int maxSeriesPerRequest = 50;

  final _waiting = <String, Map<String, Completer<Map<String, dynamic>?>>>{};
  Timer? _timer;

  Future<Map<String, dynamic>?> load({
    required String userId,
    required String recurringId,
  }) {
    // A series that has not synced yet has a temporary ID, and the server
    // refuses a whole request when one ID is not a UUID. Such a series has no
    // server ledger yet, so its local rows are all there is.
    if (!Uuid.isValidUUID(fromString: recurringId)) {
      return Future<Map<String, dynamic>?>.value();
    }
    final completer = (_waiting[userId] ??= {}).putIfAbsent(
      recurringId,
      Completer<Map<String, dynamic>?>.new,
    );
    _timer ??= Timer(window, _send);
    return completer.future;
  }

  void _send() {
    _timer = null;
    final waiting = Map.of(_waiting);
    _waiting.clear();
    waiting.forEach((userId, series) {
      final ids = series.keys.toList(growable: false);
      for (
        var start = 0;
        start < ids.length;
        start += maxSeriesPerRequest
      ) {
        final end = start + maxSeriesPerRequest;
        unawaited(
          _request(userId, {
            for (final id in ids.sublist(
              start,
              end > ids.length ? ids.length : end,
            ))
              id: series[id]!,
          }),
        );
      }
    });
  }

  Future<void> _request(
    String userId,
    Map<String, Completer<Map<String, dynamic>?>> series,
  ) async {
    try {
      final ids = series.keys.toList(growable: false);
      final payload = await _invoke({
        'userId': userId,
        if (ids.length == 1) 'recurringId': ids.single else 'recurringIds': ids,
        'reminderHistoryVersion': 1,
        'limit': 100,
      });
      Map<dynamic, dynamic>? replies;
      if (ids.length == 1) {
        replies = {ids.single: payload};
      } else if (payload is Map && payload['success'] == true) {
        final data = payload['data'];
        final series = data is Map ? data['series'] : null;
        if (series is Map) replies = series;
      }
      series.forEach((id, completer) {
        final reply = replies?[id];
        completer.complete(
          reply is Map && reply['success'] == true && reply['data'] is Map
              ? Map<String, dynamic>.from(reply['data'] as Map)
              : null,
        );
      });
    } catch (error, stackTrace) {
      for (final completer in series.values) {
        if (!completer.isCompleted) completer.completeError(error, stackTrace);
      }
    }
  }
}

final recurringOccurrenceTimelineProvider =
    FutureProvider.family<
      List<RecurringOccurrenceTimelineItem>,
      RecurringOccurrenceTimelineQuery
    >((ref, query) async {
      ref.watch(transactionsFeedRefreshSignalProvider);
      final database = await ref.watch(localDatabaseProvider.future);
      final entries = await database.getTransactionsByScheduledOccurrenceRange(
        userId: query.userId,
        householdId: query.householdId,
        parentRecurringId: query.recurringId,
        startDate: query.startDate,
        endDate: query.endDate,
      );
      final localItems = entries
          .where((entry) => entry.scheduledOccurrenceDate != null)
          .map(RecurringOccurrenceTimelineItem.fromLocalEntry)
          .toList(growable: false);

      try {
        final occurrencePage = await ref.watch(
          recurringOccurrenceLedgerPageProvider((
            userId: query.userId,
            recurringId: query.recurringId,
          )).future,
        );
        if (occurrencePage == null) return localItems;
        final persistedItems = <RecurringOccurrenceTimelineItem>[];
        for (final rawItem
            in (occurrencePage['items'] as List? ?? const <dynamic>[])
                .whereType<Map>()) {
          final summary = Map<String, dynamic>.from(rawItem);
          final actualTransactionId = summary['actual_transaction_id']
              ?.toString()
              .trim();
          final actualTransaction =
              actualTransactionId == null || actualTransactionId.isEmpty
              ? null
              : await database.getTransactionByIdOrClientRecordId(
                  actualTransactionId,
                );
          var item = RecurringOccurrenceTimelineItem.fromOccurrenceSummaryJson(
            summary,
            actualTransaction: actualTransaction,
          );
          if (item.isConfirmed &&
              actualTransactionId != null &&
              database.deletedTransactionIds([
                actualTransactionId,
              ]).isNotEmpty) {
            // Its payment was deleted here: unpaid again, or skipped again.
            if (!item.wasSkippedBeforeConfirmation) continue;
            item = RecurringOccurrenceTimelineItem(
              occurrenceId: item.occurrenceId,
              scheduledOccurrenceDate: item.scheduledOccurrenceDate,
              status: 'skipped',
              confirmationSource: 'user',
            );
          }
          if (!item.scheduledOccurrenceDate.isBefore(query.startDate) &&
              !item.scheduledOccurrenceDate.isAfter(query.endDate)) {
            persistedItems.add(item);
          }
        }

        // The occurrence ledger is the authoritative identity source for a
        // materialized occurrence. Hydrate an older cached feed row that missed
        // these columns so every later local-first consumer (not just the
        // current occurrence screen) can dedupe and route it correctly.
        final materializedActuals = persistedItems
            .map((item) => item.actualTransaction)
            .whereType<ExpenseEntry>()
            .toList(growable: false);
        if (materializedActuals.isNotEmpty) {
          await database.upsertTransactions(materializedActuals);
        }
        final itemsByScheduledDate = <String, RecurringOccurrenceTimelineItem>{
          for (final item in persistedItems)
            formatDateOnlyYmd(item.scheduledOccurrenceDate): item,
          // Pending local confirmations must take precedence until reconciliation.
          for (final item in localItems)
            formatDateOnlyYmd(item.scheduledOccurrenceDate): item,
        };
        final merged = itemsByScheduledDate.values.toList(growable: false)
          ..sort(
            (a, b) =>
                b.scheduledOccurrenceDate.compareTo(a.scheduledOccurrenceDate),
          );
        return merged;
      } catch (error) {
        return localItems;
      }
    });

final recurringOccurrenceProjectionResolutionProvider =
    Provider.family<
      RecurringOccurrenceProjectionResolution,
      RecurringOccurrenceProjectionResolutionQuery
    >((ref, query) {
      if (query.userId.isEmpty || query.endDate.isBefore(query.startDate)) {
        return const RecurringOccurrenceProjectionResolution();
      }

      final recurringTransactions =
          ref
              .watch(recurringTransactionsProvider(query.householdId))
              .data
              .valueOrNull ??
          const <RecurringTransaction>[];
      final occurrencesByRecurringId =
          <String, List<RecurringOccurrenceTimelineItem>>{};

      for (final transaction in recurringTransactions) {
        final occurrencesAsync = ref.watch(
          recurringOccurrenceTimelineProvider(
            RecurringOccurrenceTimelineQuery(
              userId: query.userId,
              householdId: transaction.householdId,
              recurringId: transaction.id,
              startDate: query.startDate,
              endDate: query.endDate,
            ),
          ),
        );
        occurrencesByRecurringId[transaction.id] =
            occurrencesAsync.valueOrNull ??
            const <RecurringOccurrenceTimelineItem>[];
      }

      return buildRecurringOccurrenceProjectionResolution(
        recurringTransactions: recurringTransactions,
        occurrencesByRecurringId: occurrencesByRecurringId,
      );
    });

/// Resolves the same occurrence-ledger identity for non-reactive consumers
/// that already have their recurring templates. Keeping this beside the
/// reactive provider prevents wallet snapshots and background aggregates from
/// inventing a second deduplication rule.
Future<RecurringOccurrenceProjectionResolution>
loadRecurringOccurrenceProjectionResolution({
  required RecurringOccurrenceProjectionResolutionQuery query,
  required Iterable<RecurringTransaction> recurringTransactions,
  required Future<List<RecurringOccurrenceTimelineItem>> Function(
    RecurringOccurrenceTimelineQuery query,
  )
  loadOccurrences,
}) async {
  if (query.userId.isEmpty || query.endDate.isBefore(query.startDate)) {
    return const RecurringOccurrenceProjectionResolution();
  }

  // Ask for every series at once: the ledger loader sends them to the server
  // together. The caller's series order is kept in the result.
  final series = recurringTransactions.toList(growable: false);
  final loaded = await Future.wait([
    for (final transaction in series)
      loadOccurrences(
        RecurringOccurrenceTimelineQuery(
          userId: query.userId,
          householdId: transaction.householdId,
          recurringId: transaction.id,
          startDate: query.startDate,
          endDate: query.endDate,
        ),
      ),
  ]);
  final occurrencesByRecurringId =
      <String, List<RecurringOccurrenceTimelineItem>>{
        for (var index = 0; index < series.length; index++)
          series[index].id: loaded[index],
      };

  return buildRecurringOccurrenceProjectionResolution(
    recurringTransactions: recurringTransactions,
    occurrencesByRecurringId: occurrencesByRecurringId,
  );
}

RecurringOccurrenceProjectionResolution
buildRecurringOccurrenceProjectionResolution({
  required Iterable<RecurringTransaction> recurringTransactions,
  required Map<String, List<RecurringOccurrenceTimelineItem>>
  occurrencesByRecurringId,
}) {
  final suppressionEntries = <ExpenseEntry>[];
  final occurrencesByActualTransactionId =
      <String, RecurringOccurrenceTimelineItem>{};
  final recurringIdsByActualTransactionId = <String, String>{};

  for (final transaction in recurringTransactions) {
    final occurrences =
        occurrencesByRecurringId[transaction.id] ??
        const <RecurringOccurrenceTimelineItem>[];
    final confirmed = occurrences.where(
      (item) => item.isConfirmed && item.actualTransaction != null,
    );
    suppressionEntries.addAll(
      buildConfirmedOccurrenceSuppressionEntries(
        recurringId: transaction.id,
        // A ledger confirmation alone cannot replace the scheduled amount:
        // suppress it only once the actual is locally available. Skipped and
        // completed-reminder slots carry no amount to render.
        confirmedScheduledDates: occurrences
            .where(
              (item) =>
                  confirmed.contains(item) ||
                  item.isSkipped ||
                  item.isReminderCompleted,
            )
            .map((item) => item.scheduledOccurrenceDate),
      ),
    );
    for (final occurrence in confirmed) {
      final actualTransactionId =
          occurrence.actualTransaction?.id.trim() ??
          occurrence.actualTransactionId?.trim();
      if (actualTransactionId == null || actualTransactionId.isEmpty) continue;
      occurrencesByActualTransactionId[actualTransactionId] = occurrence;
      recurringIdsByActualTransactionId[actualTransactionId] = transaction.id;
    }
  }

  return RecurringOccurrenceProjectionResolution(
    suppressionEntries: suppressionEntries,
    occurrencesByActualTransactionId: occurrencesByActualTransactionId,
    recurringIdsByActualTransactionId: recurringIdsByActualTransactionId,
  );
}

final recurringOccurrenceConfirmationProvider =
    Provider<RecurringOccurrenceConfirmationController>(
      (ref) => RecurringOccurrenceConfirmationController(ref),
    );

final recurringOccurrenceUpdateProvider =
    Provider<RecurringOccurrenceUpdateController>(
      (ref) => RecurringOccurrenceUpdateController(ref),
    );

final recurringOccurrenceUnconfirmProvider =
    Provider<RecurringOccurrenceUnconfirmController>(
      (ref) => RecurringOccurrenceUnconfirmController(ref),
    );

class RecurringOccurrenceUpdateController {
  const RecurringOccurrenceUpdateController(this._ref);

  final Ref _ref;

  Future<RecurringOccurrenceConfirmationResult> update(
    RecurringOccurrenceUpdateCommand command,
  ) async {
    if (_ref.read(previewModeProvider).isActive) {
      _showPreviewToast();
      return const RecurringOccurrenceConfirmationResult.failure(
        'Preview mode is read-only.',
      );
    }
    if (command.userId.trim().isEmpty ||
        command.recurringTransaction.id.trim().isEmpty ||
        (!_isNotesOnly(command) &&
            (command.amountCents == null ||
                command.amountCents! <= 0 ||
                command.accountId?.trim().isEmpty == true))) {
      return const RecurringOccurrenceConfirmationResult.failure(
        'A user, recurring transaction, and positive amount are required.',
      );
    }

    final mutationId =
        'update-recurring-occurrence:${command.recurringTransaction.id}:'
        '${formatDateOnlyYmd(command.occurrence.scheduledOccurrenceDate)}:'
        '${DateTime.now().microsecondsSinceEpoch}';
    final occurrenceHandle = _ref
        .read(recurringOccurrenceOptimisticProvider.notifier)
        .upsert(
          mutationId: mutationId,
          occurrence: RecurringOccurrenceSummary(
            id: command.occurrence.occurrenceId ?? mutationId,
            recurringId: command.recurringTransaction.id,
            scheduledOccurrenceDate: command.occurrence.scheduledOccurrenceDate,
            status: command.occurrence.status,
            confirmationSource: command.occurrence.confirmationSource,
            actualTransactionId: command.occurrence.actualTransaction?.id,
            paidDate: command.occurrence.isSettlementLocked
                ? command.occurrence.paidDate
                : command.paidDate,
            amountCents: command.occurrence.isSettlementLocked
                ? command.occurrence.amountCents
                : command.amountCents,
            currency:
                command.occurrence.currency ??
                command.recurringTransaction.currency,
            confirmedAt: command.occurrence.confirmedAt,
            confirmedByUserId: command.userId,
            createdAt: command.occurrence.confirmedAt,
            updatedAt: DateTime.now(),
          ),
        );
    RecurringSeriesOptimisticHandle? seriesHandle;

    try {
      final original = command.occurrence.actualTransaction;
      if (original == null) {
        throw StateError('The confirmed transaction is unavailable.');
      }
      final scheduledDate = command.occurrence.scheduledOccurrenceDate;
      final userNow = effectiveNow(
        preferredTimezone: _ref.read(appPreferredTimezoneProvider),
      );
      final isCurrentMonth =
          scheduledDate.year == userNow.year &&
          scheduledDate.month == userNow.month;
      final originalTemplateAmountCents =
          (command.recurringTransaction.amount * 100).round();
      final updatedTemplateAmountCents = command.updateFutureAmount
          ? command.amountCents!
          : originalTemplateAmountCents;
      // The server summary already contains this occurrence's old delta. Add
      // only the replacement delta so the recurring header moves from the old
      // confirmed amount to the edited one without double counting it.
      final currentMonthDeltaAdjustmentCents = isCurrentMonth
          ? (command.amountCents! - updatedTemplateAmountCents) -
                (original.amountCents - originalTemplateAmountCents)
          : null;
      final optimisticSeries = command.recurringTransaction.copyWith(
        amount: updatedTemplateAmountCents / 100,
      );
      if (command.updateFutureAmount ||
          currentMonthDeltaAdjustmentCents != null) {
        seriesHandle = _ref
            .read(recurringSeriesOptimisticProvider.notifier)
            .upsert(
              mutationId: mutationId,
              transaction: optimisticSeries,
              currentMonthConfirmedAmountDeltaCents:
                  currentMonthDeltaAdjustmentCents,
              slotDate: scheduledDate,
            );
      }
      final updated = applyTransactionUpdate(original, {
        if (!command.occurrence.isSettlementLocked)
          if (command.clearAccount)
            'account_id': null
          else if (command.accountId != null)
            'account_id': command.accountId,
      }).copyWith(
        date: command.occurrence.isSettlementLocked
            ? original.date
            : command.paidDate,
        amountCents: command.occurrence.isSettlementLocked
            ? original.amountCents
            : command.amountCents,
        merchant: command.occurrence.isSettlementLocked
            ? original.merchant
            : command.merchant,
        rawText: command.description,
        updatedAt: DateTime.now(),
        clientMutationId: mutationId,
      );
      final database = await _ref.read(localDatabaseProvider.future);
      await database.writeOptimisticTransactionUpdate(
        originalEntry: original,
        updatedEntry: updated,
        clientMutationId: mutationId,
        operation: 'update_recurring_occurrence',
        payload: {
          'functionName': 'update-recurring-occurrence',
          'requestBody': command.toRequestBody(),
        },
        relatedOriginalEntry: command.updateFutureAmount
            ? _expenseEntryFromRecurringTransaction(
                command.recurringTransaction,
                command.userId,
              )
            : null,
        relatedUpdatedEntry:
            command.updateFutureAmount && command.amountCents != null
            ? _expenseEntryFromRecurringTransaction(
                command.recurringTransaction.copyWith(
                  amount: command.amountCents! / 100,
                ),
                command.userId,
              )
            : null,
      );
      // Keep mounted paginated feeds (including Wallet Details' visible tile)
      // in sync with the SQLite write using the ordinary edit path.
      _ref
          .read(transactionsFeedEditedEntryProvider.notifier)
          .state = TransactionsFeedEditedEntry(
        entry: updated,
        replacingIds: {original.id},
      );
      _ref.read(recurringReadRefreshSignalProvider.notifier).state += 1;
      _ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
      _ref.read(walletsRecurringMutationSignalProvider.notifier).state += 1;
      _ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
      _ref.read(widgetSyncVersionProvider.notifier).state += 1;
      _ref.invalidate(
        recurringTransactionsProvider(command.recurringTransaction.householdId),
      );
      _ref.invalidate(pocketsProvider);
      unawaited(drainMobileOutbox(_ref));
      return RecurringOccurrenceConfirmationResult.queued(
        optimisticId: command.recurringTransaction.id,
        idempotencyKey: mutationId,
      );
    } catch (error) {
      _ref
          .read(recurringOccurrenceOptimisticProvider.notifier)
          .rollback(occurrenceHandle);
      if (seriesHandle != null) {
        _ref
            .read(recurringSeriesOptimisticProvider.notifier)
            .rollback(seriesHandle);
      }
      return RecurringOccurrenceConfirmationResult.failure(
        ErrorHandler.getUserFriendlyMessage(error),
      );
    }
  }

  bool _isNotesOnly(RecurringOccurrenceUpdateCommand command) =>
      command.occurrence.isSettlementLocked;
}

class RecurringOccurrenceUnconfirmController {
  const RecurringOccurrenceUnconfirmController(this._ref);

  final Ref _ref;

  Future<RecurringOccurrenceConfirmationResult> unconfirm(
    RecurringOccurrenceUnconfirmCommand command,
  ) async {
    if (_ref.read(previewModeProvider).isActive) {
      _showPreviewToast();
      return const RecurringOccurrenceConfirmationResult.failure(
        'Preview mode is read-only.',
      );
    }
    if (command.userId.trim().isEmpty ||
        command.recurringTransaction.id.trim().isEmpty ||
        !command.occurrence.isConfirmed) {
      return const RecurringOccurrenceConfirmationResult.failure(
        'A confirmed recurring occurrence is required.',
      );
    }

    final mutationId =
        'unconfirm-recurring-occurrence:${command.recurringTransaction.id}:'
        '${formatDateOnlyYmd(command.occurrence.scheduledOccurrenceDate)}:'
        '${DateTime.now().microsecondsSinceEpoch}';
    final occurrenceHandle = _ref
        .read(recurringOccurrenceOptimisticProvider.notifier)
        .remove(
          mutationId: mutationId,
          recurringId: command.recurringTransaction.id,
          scheduledOccurrenceDate: command.occurrence.scheduledOccurrenceDate,
        );
    final existingRule = command.recurringTransaction.recurrenceRule;
    final restoredRule =
        existingRule == null || command.occurrence.wasSkippedBeforeConfirmation
        ? existingRule
        : existingRule.copyWith(
            excludedDates: existingRule.excludedDates
                .where(
                  (date) =>
                      formatDateOnlyYmd(date) !=
                      formatDateOnlyYmd(
                        command.occurrence.scheduledOccurrenceDate,
                      ),
                )
                .toList(growable: false),
          );
    final restoredRecurringTransaction = command.recurringTransaction.copyWith(
      recurrenceRule: restoredRule,
      serverNextOccurrenceDate: command.occurrence.scheduledOccurrenceDate,
      serverLatestActionableOccurrenceDate:
          command.occurrence.scheduledOccurrenceDate,
    );
    final seriesHandle = _ref
        .read(recurringSeriesOptimisticProvider.notifier)
        .upsert(
          mutationId: mutationId,
          transaction: restoredRecurringTransaction,
        );

    try {
      final original = command.occurrence.actualTransaction;
      if (original == null) {
        throw StateError('The confirmed transaction is unavailable.');
      }
      final database = await _ref.read(localDatabaseProvider.future);
      await database.writeOptimisticTransactionDelete(
        entries: [original],
        clientMutationId: mutationId,
        actingUserId: command.userId,
        operation: 'unconfirm_recurring_occurrence',
        payload: {
          'functionName': 'unconfirm-recurring-occurrence',
          'requestBody': command.toRequestBody(),
        },
        relatedOriginalEntry: _expenseEntryFromRecurringTransaction(
          command.recurringTransaction,
          command.userId,
        ),
        relatedUpdatedEntry: _expenseEntryFromRecurringTransaction(
          restoredRecurringTransaction,
          command.userId,
        ),
      );
      _ref.read(recurringReadRefreshSignalProvider.notifier).state += 1;
      _ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
      _ref.read(walletsRecurringMutationSignalProvider.notifier).state += 1;
      _ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
      _ref.read(widgetSyncVersionProvider.notifier).state += 1;
      _ref.invalidate(recurringOccurrenceTimelineProvider);
      _ref.invalidate(
        recurringTransactionsProvider(command.recurringTransaction.householdId),
      );
      _ref.invalidate(pocketsProvider);
      unawaited(drainMobileOutbox(_ref));
      return RecurringOccurrenceConfirmationResult.queued(
        optimisticId: command.recurringTransaction.id,
        idempotencyKey: mutationId,
      );
    } catch (error) {
      _ref
          .read(recurringOccurrenceOptimisticProvider.notifier)
          .rollback(occurrenceHandle);
      _ref
          .read(recurringSeriesOptimisticProvider.notifier)
          .rollback(seriesHandle);
      return RecurringOccurrenceConfirmationResult.failure(
        ErrorHandler.getUserFriendlyMessage(error),
      );
    }
  }
}

class RecurringOccurrenceConfirmationController {
  RecurringOccurrenceConfirmationController(this._ref);

  final Ref _ref;
  final Map<String, Future<RecurringOccurrenceConfirmationResult>>
  _inFlightConfirmations = {};

  Future<RecurringOccurrenceConfirmationResult> confirm(
    RecurringOccurrenceConfirmationCommand command,
  ) {
    final key = command.idempotencyKey;
    final inFlight = _inFlightConfirmations[key];
    if (inFlight != null) return inFlight;

    late final Future<RecurringOccurrenceConfirmationResult> confirmation;
    confirmation = _confirm(command).whenComplete(() {
      if (identical(_inFlightConfirmations[key], confirmation)) {
        _inFlightConfirmations.remove(key);
      }
    });
    _inFlightConfirmations[key] = confirmation;
    return confirmation;
  }

  Future<RecurringOccurrenceConfirmationResult> _confirm(
    RecurringOccurrenceConfirmationCommand command,
  ) async {
    if (command.recurringTransaction.recurrenceRule?.isReminder == true &&
        !_ref.read(previewModeProvider).isActive) {
      try {
        final db = await _ref.read(localDatabaseProvider.future);
        if (command.userId.isEmpty ||
            command.amountCents != 0 ||
            _ref.read(authProvider).uid != command.userId) {
          return const RecurringOccurrenceConfirmationResult.failure(
            'Unable to queue reminder completion.',
          );
        }
        final seriesId = command.recurringTransaction.id;
        final scheduledDate = formatDateOnlyYmd(
          command.scheduledOccurrenceDate,
        );
        final queued = await db.enqueueReminderCompletion(
          actorId: command.userId,
          seriesId: seriesId,
          scheduledDate: scheduledDate,
          completionDate: formatDateOnlyYmd(command.paidDate),
          notes: command.description ?? '',
          requestId: recurringReminderRequestId(
            recurringId: seriesId,
            scheduledDate: scheduledDate,
            issuedAtMicros: DateTime.now().microsecondsSinceEpoch,
          ),
        );
        if (_ref.read(authProvider).uid != command.userId) {
          return const RecurringOccurrenceConfirmationResult.failure(
            'The active account changed.',
          );
        }
        final payload = jsonDecode(queued.payloadJson) as Map<String, dynamic>;
        final body = payload['requestBody'] as Map<String, dynamic>;
        _ref
            .read(recurringOccurrenceOptimisticProvider.notifier)
            .upsert(
              mutationId: queued.clientMutationId,
              occurrence: RecurringOccurrenceSummary(
                id: command.optimisticId,
                recurringId: command.recurringTransaction.id,
                scheduledOccurrenceDate: command.scheduledOccurrenceDate,
                status: 'completed_no_transaction',
                confirmationSource: 'user',
                actualTransactionId: null,
                paidDate: null,
                amountCents: null,
                currency: null,
                confirmedAt: null,
                confirmedByUserId: command.userId,
                createdAt: null,
                updatedAt: null,
                completionDate: DateTime.parse(
                  body['completionDate'] as String,
                ),
                completionNotes: body['notes'] as String,
                effectiveReminder: true,
              ),
            );
        _ref.read(recurringReadRefreshSignalProvider.notifier).state += 1;
        unawaited(drainMobileOutbox(_ref));
        return RecurringOccurrenceConfirmationResult.queued(
          optimisticId: command.optimisticId,
          idempotencyKey: queued.clientMutationId,
        );
      } catch (_) {
        return const RecurringOccurrenceConfirmationResult.failure(
          'Unable to queue reminder completion.',
        );
      }
    }
    if (!command.recurringTransaction.isManuallyConfirmable) {
      return const RecurringOccurrenceConfirmationResult.failure(
        'This occurrence is not available for confirmation yet.',
      );
    }
    if (_ref.read(previewModeProvider).isActive) {
      _showPreviewToast();
      return const RecurringOccurrenceConfirmationResult.failure(
        'Preview mode is read-only.',
      );
    }
    if (command.userId.trim().isEmpty ||
        command.recurringTransaction.id.trim().isEmpty ||
        (command.accountId?.trim().isEmpty == true &&
            !command.allowUnassignedAccount) ||
        command.amountCents <= 0) {
      return const RecurringOccurrenceConfirmationResult.failure(
        'A user, recurring transaction, and positive amount are required.',
      );
    }

    final scheduledDate = DateTime(
      command.scheduledOccurrenceDate.year,
      command.scheduledOccurrenceDate.month,
      command.scheduledOccurrenceDate.day,
    );
    final paidDate = DateTime(
      command.paidDate.year,
      command.paidDate.month,
      command.paidDate.day,
    );
    final now = DateTime.now();
    final userNow = effectiveNow(
      preferredTimezone: _ref.read(appPreferredTimezoneProvider),
    );
    if (!canSubmitRecurringOccurrenceConfirmationAt(
      transaction: command.recurringTransaction,
      scheduledOccurrenceDate: scheduledDate,
      paidDate: paidDate,
      userNow: userNow,
      allowNextPreconfirmation: command.allowNextPreconfirmation,
    )) {
      return const RecurringOccurrenceConfirmationResult.failure(
        'This occurrence is not available for confirmation yet.',
      );
    }

    final database = await _ref.read(localDatabaseProvider.future);
    if (database.isPastRecurringPayment(
      command.idempotencyKey,
      command.recurringTransaction.id,
      scheduledDate,
    )) {
      command = command.repeated('${now.microsecondsSinceEpoch}');
    }
    final materializedOccurrences = await database
        .getTransactionsByScheduledOccurrenceRange(
          userId: command.userId,
          householdId: command.recurringTransaction.householdId,
          parentRecurringId: command.recurringTransaction.id,
          startDate: scheduledDate,
          endDate: scheduledDate,
        );
    if (materializedOccurrences.isNotEmpty) {
      // A stale recurring cache must never turn an already materialized
      // occurrence into a second confirmation mutation.
      unawaited(drainMobileOutbox(_ref));
      return RecurringOccurrenceConfirmationResult.queued(
        optimisticId: materializedOccurrences.first.id,
        idempotencyKey: command.idempotencyKey,
        wasAlreadyRecorded: true,
      );
    }
    // An older slot leaves the latest open one due and the next one as it is.
    final series = command.recurringTransaction;
    final latestOpen = series.serverLatestActionableOccurrenceDate;
    final keepsLatestOpen =
        latestOpen != null &&
        scheduledDate.isBefore(latestOpen) &&
        (await database.getTransactionsByScheduledOccurrenceRange(
          userId: command.userId,
          householdId: series.householdId,
          parentRecurringId: series.id,
          startDate: latestOpen,
          endDate: latestOpen,
        )).isEmpty;
    final upcoming = series.serverNextOccurrenceDate;
    final nextOccurrence =
        upcoming != null && scheduledDate.isBefore(upcoming)
        ? upcoming
        : series.getNextOccurrence(scheduledDate);
    if (command.allowNextPreconfirmation) {
      final otherFutureOccurrences = await database
          .getTransactionsByScheduledOccurrenceRange(
            userId: command.userId,
            householdId: command.recurringTransaction.householdId,
            parentRecurringId: command.recurringTransaction.id,
            startDate: DateTime(
              userNow.year,
              userNow.month,
              userNow.day + 1,
            ),
            endDate: DateTime(9999, 12, 31),
          );
      if (otherFutureOccurrences.isNotEmpty) {
        return const RecurringOccurrenceConfirmationResult.failure(
          'Only one future occurrence can be confirmed at a time.',
        );
      }
    }

    RecurringOccurrenceSplitPlan? splitPlan;
    try {
      splitPlan = command.customSplits == null
          ? await _resolveRecurringOccurrenceSplitPlan(command)
          : _buildCustomRecurringOccurrenceSplitPlan(command);
    } catch (_) {
      return const RecurringOccurrenceConfirmationResult.failure(
        'Unable to load the saved household split for this recurring expense.',
      );
    }
    if (splitPlan == null && _requiresRecurringOccurrenceSplit(command)) {
      return const RecurringOccurrenceConfirmationResult.failure(
        'Unable to load the saved household split for this recurring expense.',
      );
    }

    final optimisticEntry = ExpenseEntry(
      id: command.optimisticId,
      userId: command.userId,
      householdId: command.recurringTransaction.householdId,
      date: paidDate,
      amountCents: command.amountCents,
      currency: command.currency ?? command.recurringTransaction.currency,
      category: command.category ?? command.recurringTransaction.category,
      createdAt: now,
      rawText: command.description ?? command.recurringTransaction.description,
      merchant: command.recurringTransaction.merchant,
      merchantId: command.recurringTransaction.merchantId,
      merchantDomain: command.recurringTransaction.merchantDomain,
      merchantLogoUrl: command.recurringTransaction.merchantLogoUrl,
      merchantStructuredName:
          command.recurringTransaction.merchantStructuredName,
      walletId: command.accountId,
      splitGroupId: splitPlan?.optimisticSplit.id,
      type: command.recurringTransaction.type,
      parentRecurringId: command.recurringTransaction.id,
      scheduledOccurrenceDate: scheduledDate,
      recurringConfirmedAt: now,
      recurringConfirmationSource: 'user',
      clientRecordId: command.optimisticId,
      clientMutationId: command.mutationId,
      idempotencyKey: command.idempotencyKey,
    );

    try {
      final optimisticSeries = command.recurringTransaction.copyWith(
        amount: command.updateFutureAmount
            ? command.amountCents / 100
            : command.recurringTransaction.amount,
        serverNextOccurrenceDate: nextOccurrence,
        clearServerLatestActionableOccurrenceDate: !keepsLatestOpen,
      );
      await database.writeOptimisticTransaction(
        entry: optimisticEntry,
        clientMutationId: command.mutationId,
        operation: recurringOccurrenceConfirmationOperation,
        payload: {
          'idempotencyKey': command.idempotencyKey,
          'clientMutationId': command.mutationId,
          if (command.functionName != 'confirm-recurring-occurrence')
            'functionName': command.functionName,
          'requestBody': command.toRequestBody(
            resolvedCustomSplits: splitPlan?.requestPayload,
            resolvedPayerUserId: splitPlan?.payerUserId,
          ),
        },
        relatedOriginalEntry: command.updateFutureAmount
            ? _expenseEntryFromRecurringTransaction(
                command.recurringTransaction,
                command.userId,
              )
            : null,
        relatedUpdatedEntry: command.updateFutureAmount
            ? _expenseEntryFromRecurringTransaction(
                optimisticSeries,
                command.userId,
              )
            : null,
      );
      _ref
          .read(recurringSeriesOptimisticProvider.notifier)
          .upsert(
            mutationId: command.mutationId,
            transaction: optimisticSeries,
            currentMonthConfirmedAmountDeltaCents:
                scheduledDate.year == userNow.year &&
                    scheduledDate.month == userNow.month
                ? command.amountCents -
                      (command.recurringTransaction.amount * 100).round()
                : null,
            slotDate: scheduledDate,
          );
      _ref
          .read(recurringOccurrenceOptimisticProvider.notifier)
          .upsert(
            mutationId: command.mutationId,
            occurrence: RecurringOccurrenceSummary(
              id: command.optimisticId,
              recurringId: command.recurringTransaction.id,
              scheduledOccurrenceDate: scheduledDate,
              status: 'confirmed',
              confirmationSource: 'user',
              actualTransactionId: command.optimisticId,
              paidDate: paidDate,
              amountCents: command.amountCents,
              currency:
                  command.currency ?? command.recurringTransaction.currency,
              confirmedAt: now,
              confirmedByUserId: command.userId,
              createdAt: now,
              updatedAt: now,
            ),
          );
      final optimisticSplit = splitPlan?.optimisticSplit;
      final householdId = command.recurringTransaction.householdId;
      if (optimisticSplit != null && householdId != null) {
        _ref
            .read(householdOptimisticSplitsProvider.notifier)
            .addSplitGroup(householdId, optimisticSplit);
      }
      _ref.read(recurringReadRefreshSignalProvider.notifier).state += 1;
      _ref.read(transactionsFeedRefreshSignalProvider.notifier).state += 1;
      _ref.read(walletsRecurringMutationSignalProvider.notifier).state += 1;
      _ref.read(dashboardRefreshSignalProvider.notifier).state += 1;
      _ref.read(widgetSyncVersionProvider.notifier).state += 1;
      _ref.invalidate(
        recurringTransactionsProvider(command.recurringTransaction.householdId),
      );
      _ref.invalidate(pocketsProvider);
      unawaited(drainMobileOutbox(_ref));
      return RecurringOccurrenceConfirmationResult.queued(
        optimisticId: command.optimisticId,
        idempotencyKey: command.idempotencyKey,
      );
    } catch (error) {
      return RecurringOccurrenceConfirmationResult.failure(
        ErrorHandler.getUserFriendlyMessage(error),
      );
    }
  }

  bool _requiresRecurringOccurrenceSplit(
    RecurringOccurrenceConfirmationCommand command,
  ) {
    final householdId = command.recurringTransaction.householdId?.trim();
    return command.recurringTransaction.type == 'expense' &&
        householdId != null &&
        householdId.isNotEmpty &&
        !(_ref.read(householdScopeProvider).isPortfolioId(householdId)) &&
        command.recurringTransaction.splitGroupId?.trim().isNotEmpty == true &&
        command.customSplits == null;
  }

  RecurringOccurrenceSplitPlan? _buildCustomRecurringOccurrenceSplitPlan(
    RecurringOccurrenceConfirmationCommand command,
  ) {
    final householdId = command.recurringTransaction.householdId?.trim();
    final payerUserId = command.payerUserId?.trim();
    final customSplits = command.customSplits;
    if (command.recurringTransaction.type != 'expense' ||
        householdId == null ||
        householdId.isEmpty ||
        payerUserId == null ||
        payerUserId.isEmpty ||
        customSplits == null ||
        _ref.read(householdScopeProvider).isPortfolioId(householdId)) {
      return null;
    }

    final optimisticSplit = buildOptimisticHouseholdSplitGroup(
      householdId: householdId,
      expenseId: command.optimisticId,
      payerUserId: payerUserId,
      totalAmount: command.amountCents / 100,
      currency: command.currency ?? command.recurringTransaction.currency,
      members: const [],
      autoSplitEnabled: false,
      autoSplitConfig: null,
      rawCustomSplits: customSplits,
      keepSemanticallyEqualCustomSplits: true,
      description:
          command.description ?? command.recurringTransaction.description,
    );
    if (optimisticSplit == null) return null;
    return RecurringOccurrenceSplitPlan(
      requestPayload: Map<String, dynamic>.from(customSplits),
      payerUserId: payerUserId,
      optimisticSplit: optimisticSplit,
    );
  }

  Future<RecurringOccurrenceSplitPlan?> _resolveRecurringOccurrenceSplitPlan(
    RecurringOccurrenceConfirmationCommand command,
  ) async {
    if (command.customSplits != null ||
        command.recurringTransaction.type != 'expense') {
      return null;
    }
    final householdId = command.recurringTransaction.householdId?.trim();
    final templateSplitGroupId = command.recurringTransaction.splitGroupId
        ?.trim();
    if (householdId == null ||
        householdId.isEmpty ||
        _ref.read(householdScopeProvider).isPortfolioId(householdId)) {
      return null;
    }

    // Changes of the series that still wait are sent before its payment: what
    // they leave of the split counts, not what is stored.
    final waiting = await _readWaitingSplit(
      householdId,
      command.recurringTransaction.id,
    );
    if (waiting != null) {
      final split = waiting.split;
      return split == null ? null : _planPaymentSplit(command, split);
    }
    if (templateSplitGroupId == null || templateSplitGroupId.isEmpty) {
      return null;
    }

    split_entities.ExpenseSplitGroup? templateGroup;
    try {
      final groups = await _ref.read(
        householdHomeSplitGroupsProvider(
          HouseholdHomeSplitGroupsParams(
            userId: command.userId,
            householdId: householdId,
            splitGroupIds: {templateSplitGroupId},
          ),
        ).future,
      );
      templateGroup = _findSplitGroupById(groups, templateSplitGroupId);
    } catch (_) {
      // The targeted Home split cache/RPC is an optimization. A failure there
      // must not turn a still-readable saved template split into a defaulted
      // or unconfirmable occurrence.
    }

    if (templateGroup == null) {
      final groups = await _ref
          .read(householdRepositoryProvider)
          .getHouseholdSplits(householdId: householdId);
      templateGroup = _findSplitGroupById(groups, templateSplitGroupId);
    }
    if (templateGroup == null) return null;
    return _planPaymentSplit(command, templateGroup);
  }

  RecurringOccurrenceSplitPlan? _planPaymentSplit(
    RecurringOccurrenceConfirmationCommand command,
    split_entities.ExpenseSplitGroup seriesSplit,
  ) => buildRecurringOccurrenceSplitPlan(
    templateGroup: seriesSplit,
    optimisticExpenseId: command.optimisticId,
    occurrenceAmountCents: command.amountCents,
    confirmingUserId: command.userId,
    description:
        command.description ?? command.recurringTransaction.description,
  );

  Future<({split_entities.ExpenseSplitGroup? split})?> _readWaitingSplit(
    String householdId,
    String seriesId,
  ) async {
    // Without a listener a refresh meanwhile leaves the read unanswered.
    final subscription = _ref.listen(
      waitingExpenseSplitProvider((
        householdId: householdId,
        expenseId: seriesId,
      )).future,
      (_, _) {},
    );
    try {
      return await subscription.read();
    } finally {
      subscription.close();
    }
  }
}

split_entities.ExpenseSplitGroup? _findSplitGroupById(
  Iterable<split_entities.ExpenseSplitGroup> groups,
  String splitGroupId,
) {
  for (final group in groups) {
    if (group.id == splitGroupId) return group;
  }
  return null;
}

class RecurringOccurrenceSplitPlan {
  const RecurringOccurrenceSplitPlan({
    required this.requestPayload,
    required this.payerUserId,
    required this.optimisticSplit,
  });

  final Map<String, dynamic> requestPayload;
  final String payerUserId;
  final split_entities.ExpenseSplitGroup optimisticSplit;
}

RecurringOccurrenceSplitPlan? buildRecurringOccurrenceSplitPlan({
  required split_entities.ExpenseSplitGroup templateGroup,
  required String optimisticExpenseId,
  required int occurrenceAmountCents,
  required String confirmingUserId,
  String? description,
}) {
  final templatePayerUserId = templateGroup.payerUserId.trim();
  // The payer left the Space: whoever confirms the payment paid it.
  final payerUserId = templatePayerUserId.isEmpty
      ? confirmingUserId
      : templatePayerUserId;
  final sourceLines =
      templateGroup.splitLines
          ?.where((line) => line.userId.trim().isNotEmpty)
          .toList(growable: false) ??
      const <split_entities.ExpenseSplitLine>[];
  if (optimisticExpenseId.isEmpty ||
      occurrenceAmountCents <= 0 ||
      payerUserId.isEmpty ||
      sourceLines.isEmpty) {
    return null;
  }

  final splitType = templateGroup.splitType == split_entities.SplitType.equal
      ? split_entities.SplitType.equal
      : split_entities.SplitType.amount;
  final allocatedCents = _allocateRecurringOccurrenceSplitCents(
    sourceLines: sourceLines,
    targetAmountCents: occurrenceAmountCents,
  );
  if (allocatedCents == null) return null;

  final optimisticGroupId = 'optimistic_split_$optimisticExpenseId';
  final now = DateTime.now();
  final lines = <split_entities.ExpenseSplitLine>[];
  final members = <Map<String, dynamic>>[];
  for (var index = 0; index < sourceLines.length; index++) {
    final source = sourceLines[index];
    final amountCents = allocatedCents[index];
    if (amountCents <= 0) continue;
    lines.add(
      split_entities.ExpenseSplitLine(
        id: '${optimisticGroupId}_$index',
        splitGroupId: optimisticGroupId,
        userId: source.userId,
        amountCents: amountCents,
        isSettled: false,
        createdAt: now,
        updatedAt: now,
      ),
    );
    members.add(<String, dynamic>{
      'userId': source.userId,
      if (splitType == split_entities.SplitType.amount)
        'amount': amountCents / 100,
    });
  }
  if (lines.isEmpty) return null;

  return RecurringOccurrenceSplitPlan(
    requestPayload: <String, dynamic>{
      'splitType': splitType.name,
      'memberSplits': members,
    },
    payerUserId: payerUserId,
    optimisticSplit: split_entities.ExpenseSplitGroup(
      id: optimisticGroupId,
      householdId: templateGroup.householdId,
      expenseId: optimisticExpenseId,
      payerUserId: payerUserId,
      splitType: splitType,
      currency: templateGroup.currency,
      totalAmountCents: occurrenceAmountCents,
      description: description ?? templateGroup.description,
      createdAt: now,
      updatedAt: now,
      splitLines: lines,
    ),
  );
}

List<int>? _allocateRecurringOccurrenceSplitCents({
  required List<split_entities.ExpenseSplitLine> sourceLines,
  required int targetAmountCents,
}) {
  final weights = sourceLines
      .map((line) => (line.amountCents ?? 0).abs())
      .toList(growable: false);
  final totalWeight = weights.fold<int>(0, (sum, weight) => sum + weight);
  if (totalWeight <= 0) return null;
  final allocated = weights
      .map((weight) => weight * targetAmountCents ~/ totalWeight)
      .toList(growable: false);
  var remainder =
      targetAmountCents - allocated.fold<int>(0, (sum, value) => sum + value);
  for (var index = 0; remainder > 0; index = (index + 1) % allocated.length) {
    if (weights[index] <= 0) continue;
    allocated[index] += 1;
    remainder -= 1;
  }
  return allocated;
}

// ============================================================================
// UNIFIED RECURRING TRANSACTIONS PROVIDER (SINGLE SOURCE OF TRUTH)
// ============================================================================

/// Unified recurring transactions provider - fetches recurring transactions for a specific scope (Personal or Household)
/// householdId: null for Personal, non-null for Household
final recurringTransactionsProvider =
    StateNotifierProvider.family<
      RecurringTransactionsNotifier,
      RecurringTransactionsState,
      String?
    >((ref, householdId) {
      final notifier = RecurringTransactionsNotifier(ref, householdId);
      ref.listen(
        recurringReopenedSlotsSignalProvider,
        (_, _) => unawaited(notifier.reloadExcludedDates()),
      );
      return notifier;
    });

class RecurringTransactionsNotifier
    extends StateNotifier<RecurringTransactionsState> {
  final Ref ref;
  final String? householdId; // Scope: null = Personal, non-null = Household
  bool _loadInProgress = false;

  RecurringTransactionsNotifier(this.ref, this.householdId)
    : super(
        RecurringTransactionsState(
          // Loading means "unknown", not "there are zero recurring rows".
          // Rendering empty data before local hydration causes dashboard totals
          // to flash actual-only amounts before recurring projections arrive.
          data: const AsyncValue<List<RecurringTransaction>>.loading(),
          hasLoadedOnce: false,
        ),
      );

  bool get _isPreview => ref.read(previewModeProvider).isActive;

  bool _guardPreviewWrites() {
    if (_isPreview) {
      _showPreviewToast();
      return true;
    }
    return false;
  }

  /// Takes the excluded dates of the loaded series from SQLite, where queued
  /// deletes of their payments are applied and refused ones are undone.
  Future<void> reloadExcludedDates() async {
    final userId = ref.read(authProvider).uid;
    if (userId.isEmpty || !state.data.hasValue) return;
    final database = await ref.read(localDatabaseProvider.future);
    final rows = await database.getRecurringTransactions(
      userId: userId,
      householdId: householdId,
      limit: 1000,
    );
    if (!mounted) return;
    final stored = {
      for (final row in rows) row.id: _recurrenceRuleFromExpenseEntry(row),
    };
    state.data.whenData((transactions) {
      state = state.copyWith(
        data: AsyncValue.data([
          for (final transaction in transactions)
            if (stored[transaction.id] case final rule?
                when transaction.recurrenceRule != null)
              transaction.copyWith(
                recurrenceRule: transaction.recurrenceRule!.copyWith(
                  excludedDates: rule.excludedDates,
                ),
              )
            else
              transaction,
        ]),
      );
    });
  }

  /// Load recurring transactions for the current scope (Personal or Household)
  Future<void> loadRecurringTransactions(
    String userId, {
    int limit = 250,
    bool forceRefresh = false,
  }) async {
    if (_loadInProgress && !forceRefresh) {
      return;
    }
    _loadInProgress = true;

    try {
      if (_isPreview) {
        final mockData = PreviewMockData.recurringTransactions;
        state = state.copyWith(
          data: AsyncValue.data(mockData),
          hasLoadedOnce: true,
        );

        return;
      }

      if (!mounted) return;

      final isOffline =
          ref.read(networkReachabilityProvider).valueOrNull == false;
      if (!forceRefresh) {
        final hydrated = await _hydrateFromLocalCache(
          userId,
          limit: limit,
          allowIncompleteRecurrenceRules: isOffline,
        );
        if (hydrated) {
          if (!isOffline) {
            unawaited(
              _refreshRecurringTransactionsFromNetwork(
                userId,
                limit,
                preserveCachedDataOnError: true,
              ),
            );
          }
          return;
        }
      }

      if (isOffline) {
        state = state.copyWith(
          data: state.data.hasValue
              ? state.data
              : const AsyncValue.data(<RecurringTransaction>[]),
          hasLoadedOnce: true,
        );

        return;
      }

      // Skip loading if already loaded successfully (unless forced refresh)
      final currentHasIncompleteRules =
          state.data.valueOrNull?.any(
            (transaction) => transaction.recurrenceRule == null,
          ) ??
          false;
      if (state.hasLoadedOnce && !forceRefresh && !currentHasIncompleteRules) {
        return;
      }
      if (!state.hasLoadedOnce || forceRefresh) {
        state = state.copyWith(
          data: const AsyncValue<List<RecurringTransaction>>.loading()
              .copyWithPrevious(state.data),
        );
      }

      await _refreshRecurringTransactionsFromNetwork(userId, limit);
    } finally {
      _loadInProgress = false;
    }
  }

  Future<void> _refreshRecurringTransactionsFromNetwork(
    String userId,
    int limit, {
    bool preserveCachedDataOnError = false,
  }) async {
    if (!mounted) return;

    final requestedAt = DateTime.now().toUtc();
    try {
      // For recurring transactions we only need rows from the `expenses`
      // table where is_recurring=true. This avoids the heavier
      // list-expenses/list-income Edge Functions and keeps the data
      // flow simple and predictable.
      const timeout = Duration(seconds: 10);

      // CRITICAL: keep account_id in this recurring base query.
      // STRICT REQUIREMENT: wallet pages need account_id to attach projected
      // recurring occurrences to the correct wallet. Removing it makes wallet
      // recurring transactions silently disappear again.
      final allTransactions = <RecurringTransaction>[];
      final pageSize = limit.clamp(1, 1000);
      var offset = 0;
      while (true) {
        final baseQuery = supabase
            .from('expenses')
            .select(
              'id, date, category, raw_text, merchant, merchant_id, merchant_structured_name, merchants(domain, logo_identifier), breakdown, source, amount_cents, '
              'currency, owner_type, privacy_scope, household_id, is_recurring, '
              'user_id, split_group_id, account_id, bank_account_id, provider, '
              'provider_fields, recurrence_rule, type, attachments, created_at, updated_at, '
              'analytics_class, analytics_is_final, analytics_spending_multiplier, '
              'analytics_counts_toward_income',
            )
            .eq('is_recurring', true)
            .isFilter('deleted_at', null)
            .isFilter('provider', null)
            .isFilter('bank_account_id', null);

        dynamic scopedQuery;
        if (householdId != null && householdId!.trim().isNotEmpty) {
          final householdScope = ref.read(householdScopeProvider);
          scopedQuery = householdScope.isPortfolioId(householdId)
              ? baseQuery.eq('user_id', userId).eq('household_id', householdId!)
              : baseQuery.eq('household_id', householdId!);
        } else {
          scopedQuery = baseQuery
              .eq('user_id', userId)
              .isFilter('household_id', null);
        }

        final rows = await scopedQuery
            .order('date', ascending: false)
            .order('id', ascending: false)
            .range(offset, offset + pageSize - 1)
            .timeout(timeout);
        final typedRows = (rows as List).cast<Map<String, dynamic>>();
        // Deletion eligibility, limit progress and historical terms.
        final seriesIds = typedRows
            .map((row) => row['id'])
            .whereType<String>()
            .toList(growable: false);
        final lifecycleContext = <String, dynamic>{};
        for (var start = 0; start < seriesIds.length; start += 100) {
          final data = await supabase
              .rpc(
                'list_recurring_series_lifecycle_context_v1',
                params: {
                  'p_actor_user_id': userId,
                  'p_series_ids': seriesIds
                      .skip(start)
                      .take(100)
                      .toList(growable: false),
                },
              )
              .timeout(timeout);
          if (data is Map<String, dynamic>) lifecycleContext.addAll(data);
        }
        for (final item in typedRows) {
          try {
            final extra = lifecycleContext[item['id']];
            final terms = extra is Map ? extra['effective_terms'] : null;
            final rule = item['recurrence_rule'];
            allTransactions.add(
              RecurringTransaction.fromJson({
                ...item,
                if (extra is Map) ...{
                  'has_history': extra['has_history'],
                  'can_delete': extra['can_delete'],
                  'scheduled_elapsed': extra['scheduled_elapsed'],
                },
                if (terms is List && rule is Map<String, dynamic>)
                  'recurrence_rule': {...rule, 'effective_terms': terms},
              }),
            );
          } catch (parseError) {}
        }
        if (typedRows.length < pageSize) break;
        offset += pageSize;
      }

      // This answer can predate the delete of a payment and exclude its slot.
      final reopenedSlots = (await ref.read(
        localDatabaseProvider.future,
      )).reopenedRecurringSlots(asOf: requestedAt);
      if (!mounted) return;

      final currentTransactions =
          state.data.valueOrNull ?? const <RecurringTransaction>[];
      final pendingOptimistic = currentTransactions
          .where(
            (transaction) => transaction.id.startsWith('optimistic-recurring-'),
          )
          .toList(growable: false);
      final serverIds = allTransactions
          .map((transaction) => transaction.id)
          .toSet();
      final mergedTransactions = <RecurringTransaction>[
        ...pendingOptimistic.where(
          (transaction) => !serverIds.contains(transaction.id),
        ),
        for (final transaction in allTransactions)
          withReopenedSlots(transaction, reopenedSlots),
      ];

      state = state.copyWith(
        data: AsyncValue.data(mergedTransactions),
        hasLoadedOnce: true,
      );

      // A delete still queued can be refused: its slot stays excluded there.
      final confirmedSlots = reopenedSlots.where((slot) => slot.isConfirmed);
      unawaited(
        _cacheRecurringTransactions([
          for (final transaction in allTransactions)
            withReopenedSlots(transaction, confirmedSlots),
        ], userId),
      );
    } catch (e, st) {
      if (!mounted) return;
      if (preserveCachedDataOnError && state.data.hasValue) {
        return;
      }
      // Mark hasLoadedOnce=true even on error so the RecurringPage does
      // not keep auto-retrying in a loop. The error state will be
      // rendered and the user can manually pull-to-refresh.
      state = state.copyWith(
        data: AsyncValue.error(e, st),
        hasLoadedOnce: true,
      );
    }
  }

  Future<bool> _hydrateFromLocalCache(
    String userId, {
    required int limit,
    required bool allowIncompleteRecurrenceRules,
  }) async {
    try {
      final database = await ref.read(localDatabaseProvider.future);
      final rows = await database.getRecurringTransactions(
        userId: userId,
        householdId: householdId,
        limit: limit,
      );

      if (rows.isEmpty || !mounted) return false;

      final cachedTransactions = rows
          .map(recurringTransactionFromExpenseEntry)
          .toList(growable: false);
      final hasMissingRecurrenceRules = cachedTransactions.any(
        (transaction) => transaction.recurrenceRule == null,
      );
      if (hasMissingRecurrenceRules && !allowIncompleteRecurrenceRules) {
        return false;
      }

      state = state.copyWith(
        data: AsyncValue.data(cachedTransactions),
        hasLoadedOnce: true,
      );
      return true;
    } catch (error) {
      return false;
    }
  }

  Future<void> _cacheRecurringTransactions(
    List<RecurringTransaction> transactions,
    String fallbackUserId,
  ) async {
    try {
      final database = await ref.read(localDatabaseProvider.future);
      await database.replaceRecurringTransactionsForScope(
        userId: fallbackUserId,
        householdId: householdId,
        entries: transactions
            .map(
              (transaction) => _expenseEntryFromRecurringTransaction(
                transaction,
                fallbackUserId,
              ),
            )
            .where((entry) => entry.userId?.trim().isNotEmpty == true)
            .toList(growable: false),
      );
    } catch (error) {}
  }

  /// Refresh recurring transactions list
  Future<void> refresh(String userId) async {
    if (!mounted) return;

    await loadRecurringTransactions(userId, forceRefresh: true);
  }

  /// Add transaction (optimistic update)
  void addRecurring(RecurringTransaction transaction) {
    if (!mounted) return;
    final transactions =
        state.data.valueOrNull ?? const <RecurringTransaction>[];
    final withoutDuplicate = transactions
        .where((existing) => existing.id != transaction.id)
        .toList(growable: false);
    final updated = [transaction, ...withoutDuplicate];
    state = state.copyWith(data: AsyncValue.data(updated));
  }

  /// Update transaction
  void updateRecurring(RecurringTransaction transaction) {
    if (!mounted) return;
    state.data.whenData((transactions) {
      final updated = transactions.map((t) {
        return t.id == transaction.id ? transaction : t;
      }).toList();
      state = state.copyWith(data: AsyncValue.data(updated));
    });
  }

  /// Replace an optimistic row with the saved server row.
  void replaceRecurring(
    String optimisticId,
    RecurringTransaction savedTransaction,
  ) {
    if (!mounted) return;
    final transactions =
        state.data.valueOrNull ?? const <RecurringTransaction>[];
    final updated = <RecurringTransaction>[];
    var inserted = false;

    for (final transaction in transactions) {
      if (transaction.id == optimisticId) {
        if (!inserted) {
          updated.add(savedTransaction);
          inserted = true;
        }
        continue;
      }
      if (transaction.id == savedTransaction.id) {
        if (!inserted) {
          updated.add(savedTransaction);
          inserted = true;
        }
        continue;
      }
      updated.add(transaction);
    }

    if (!inserted) {
      updated.insert(0, savedTransaction);
    }

    state = state.copyWith(data: AsyncValue.data(updated));
  }

  /// Remove a pending or deleted recurring transaction from local state.
  void removeRecurring(String transactionId) {
    if (!mounted) return;
    final transactions =
        state.data.valueOrNull ?? const <RecurringTransaction>[];
    state = state.copyWith(
      data: AsyncValue.data(
        transactions
            .where((transaction) => transaction.id != transactionId)
            .toList(growable: false),
      ),
    );
  }

  /// Delete transaction
  Future<DeleteRecurringResult> deleteRecurring(
    String userId,
    String transactionId, {
    RecurringTransaction? transaction,
  }) async {
    if (_guardPreviewWrites()) {
      return const DeleteRecurringResult.failure('preview_mode_blocked');
    }
    // A screen opened before the series was stored still names it by its
    // local ID: the stored series is the one to delete.
    if (transactionId.startsWith(localRecurringSeriesIdPrefix)) {
      final database = await ref.read(localDatabaseProvider.future);
      final stored = await database.getTransactionByIdOrClientRecordId(
        transactionId,
      );
      if (stored != null && stored.id != transactionId) {
        return deleteRecurring(
          userId,
          stored.id,
          transaction: transaction?.copyWith(id: stored.id),
        );
      }
    }
    MonekoDatabase? localDatabase;
    List<ExpenseEntry> deletedEntries = const <ExpenseEntry>[];
    var keepsPayments = false;
    final mutationMetadata = buildTransactionMutationMetadataForRecord(
      clientRecordId: transactionId,
      operation: 'delete_recurring_transaction',
    );
    RecurringSeriesOptimisticHandle? lazyOptimisticHandle;

    try {
      // Optimistic update
      if (!mounted) {
        return const DeleteRecurringResult.failure('Provider unmounted');
      }
      final currentTransactions = state.data.valueOrNull ?? const [];
      final target =
          transaction ??
          currentTransactions
              .where((entry) => entry.id == transactionId)
              .firstOrNull;
      if (target != null) {
        final database = await ref.read(localDatabaseProvider.future);
        localDatabase = database;
        final materializedOccurrences = await database
            .getTransactionsByParentRecurringId(
              userId: userId,
              householdId: target.householdId,
              parentRecurringId: transactionId,
            );
        keepsPayments = materializedOccurrences.any(
          (payment) => payment.isLinkedToRecurring,
        );
        deletedEntries = [
          _expenseEntryFromRecurringTransaction(target, userId),
          ...materializedOccurrences.where(
            (payment) => !payment.isLinkedToRecurring,
          ),
        ];
        lazyOptimisticHandle = ref
            .read(recurringSeriesOptimisticProvider.notifier)
            .remove(
              mutationId: mutationMetadata.clientMutationId,
              recurringId: transactionId,
              householdId: target.householdId,
            );
      }
      state.data.whenData((transactions) {
        state = state.copyWith(
          data: AsyncValue.data(
            transactions.where((t) => t.id != transactionId).toList(),
          ),
        );
      });

      if (deletedEntries.isNotEmpty) {
        final MonekoDatabase database =
            localDatabase ?? (await ref.read(localDatabaseProvider.future))!;
        localDatabase = database;
        await database.writeOptimisticTransactionDelete(
          entries: deletedEntries,
          clientMutationId: mutationMetadata.clientMutationId,
          actingUserId: userId,
          payload: {
            ...mutationMetadata.toRequestJson(),
            'userId': userId,
            'recurringId': transactionId,
          },
          operation: 'delete_recurring_template',
        );
        _publishRecurringMutation(ref);
      }

      // An earlier edit of the series, or its create, is still in the outbox,
      // which sends this delete after it.
      if (await localDatabase?.mutationWaitsForEarlierWrite(
            mutationMetadata.clientMutationId,
          ) ==
          true) {
        unawaited(drainMobileOutbox(ref).catchError((Object _) => 0));
        ref.invalidate(pocketsProvider);
        return const DeleteRecurringResult.success();
      }

      // Backend call
      FunctionResponse response;
      try {
        response = await supabase.functions.invoke(
          'delete-recurring-template',
          body: {
            ...mutationMetadata.toRequestJson(),
            'userId': userId,
            'recurringId': transactionId,
          },
        );
      } on FunctionException catch (error) {
        if (!isRecurringSeriesAlreadyDeleted(error)) rethrow;
        response = FunctionResponse(data: {'success': true}, status: 200);
      }

      if (response.data is Map<String, dynamic> &&
          (response.data as Map<String, dynamic>)['success'] == true) {
        final lazyHandle = lazyOptimisticHandle;
        if (lazyHandle != null) {
          ref
              .read(recurringSeriesOptimisticProvider.notifier)
              .commit(lazyHandle);
        }
        ref.read(recurringReadRefreshSignalProvider.notifier).state += 1;
        await localDatabase?.markOptimisticTransactionDeleteSynced(
          clientMutationId: mutationMetadata.clientMutationId,
        );
        // Keep other tabs (pockets) in sync with the
        // underlying `expenses` table mutation.
        ref.invalidate(pocketsProvider);
        // Their link to the series is gone too.
        if (keepsPayments) unawaited(ref.read(serverSavedRowsPullProvider)());

        return const DeleteRecurringResult.success();
      }

      final payload = response.data;
      final errorMessage =
          _extractFunctionError(payload) ??
          (response.status >= 400
              ? 'Request failed (${response.status})'
              : null);
      final errorCode = ErrorHandler.backendErrorCode(payload);
      if (errorCode == recurringHasHistoryCode) {
        await rememberRecurringSeriesHistory(
          ref,
          userId: userId,
          recurringIds: {transactionId},
        );
      }

      if (deletedEntries.isNotEmpty) {
        await localDatabase?.rollbackOptimisticTransactionDelete(
          entries: deletedEntries,
          clientMutationId: mutationMetadata.clientMutationId,
          error: errorMessage ?? 'Delete failed',
        );
      }
      final lazyHandle = lazyOptimisticHandle;
      if (lazyHandle != null) {
        ref
            .read(recurringSeriesOptimisticProvider.notifier)
            .rollback(lazyHandle);
      }
      _publishRecurringMutation(ref);
      await refresh(userId);
      return DeleteRecurringResult.failure(errorMessage, errorCode);
    } catch (e) {
      if (localDatabase != null && _shouldKeepQueuedLocalMutation(e)) {
        ref.invalidate(pocketsProvider);
        return const DeleteRecurringResult.success();
      }
      final errorCode = ErrorHandler.backendErrorCode(e);
      // The series is established: the list and sheet offer Stop from now on.
      if (errorCode == recurringHasHistoryCode) {
        await rememberRecurringSeriesHistory(
          ref,
          userId: userId,
          recurringIds: {transactionId},
        );
      }
      if (deletedEntries.isNotEmpty) {
        await localDatabase?.rollbackOptimisticTransactionDelete(
          entries: deletedEntries,
          clientMutationId: mutationMetadata.clientMutationId,
          error: e,
        );
      }
      final lazyHandle = lazyOptimisticHandle;
      if (lazyHandle != null) {
        ref
            .read(recurringSeriesOptimisticProvider.notifier)
            .rollback(lazyHandle);
      }
      _publishRecurringMutation(ref);
      await refresh(userId);
      return DeleteRecurringResult.failure(
        ErrorHandler.getUserFriendlyMessage(e),
        errorCode,
      );
    }
  }

  /// Skip a single occurrence by adding its date to excluded_dates
  Future<DeleteRecurringResult> skipOccurrence(
    String userId,
    String transactionId,
    DateTime dateToSkip, {
    RecurringTransaction? transaction,
  }) async {
    if (_guardPreviewWrites()) {
      return const DeleteRecurringResult.failure('preview_mode_blocked');
    }
    MonekoDatabase? localDatabase;
    ExpenseEntry? originalEntry;
    ExpenseEntry? updatedEntry;
    RecurringTransaction? target = transaction;
    final mutationMetadata = buildTransactionMutationMetadataForRecord(
      clientRecordId: transactionId,
      operation: 'skip_recurring_occurrence',
    );
    RecurringSeriesOptimisticHandle? lazyOptimisticHandle;
    RecurringOccurrenceOptimisticHandle? occurrenceOptimisticHandle;
    try {
      if (!mounted) {
        return const DeleteRecurringResult.failure('Provider unmounted');
      }

      // Prefer the provider's current state so consecutive skips retain every
      // local exclusion; the route's transaction is only a fallback.
      state.data.whenData((transactions) {
        target =
            transactions.where((t) => t.id == transactionId).firstOrNull ??
            target;
      });

      if (target == null) {
        return const DeleteRecurringResult.failure('Transaction not found');
      }

      final rule = target!.recurrenceRule;
      if (rule == null) {
        return const DeleteRecurringResult.failure('No recurrence rule');
      }

      // Build updated rule with the new excluded date
      final updatedExcluded = {
        ...rule.excludedDates.map(formatDateOnlyYmd),
        formatDateOnlyYmd(dateToSkip),
      }.map(DateTime.parse).toList(growable: false);
      final updatedRule = rule.copyWith(excludedDates: updatedExcluded);

      // Optimistic update
      final updatedTransaction = target!.copyWith(
        recurrenceRule: updatedRule,
        serverNextOccurrenceDate: target!.getNextOccurrence(dateToSkip),
        clearServerLatestActionableOccurrenceDate: true,
      );
      updateRecurring(updatedTransaction);
      lazyOptimisticHandle = ref
          .read(recurringSeriesOptimisticProvider.notifier)
          .upsert(
            mutationId: mutationMetadata.clientMutationId,
            transaction: updatedTransaction,
            slotDate: dateToSkip,
          );
      occurrenceOptimisticHandle = ref
          .read(recurringOccurrenceOptimisticProvider.notifier)
          .upsert(
            mutationId: mutationMetadata.clientMutationId,
            occurrence: RecurringOccurrenceSummary(
              id: 'optimistic-skip-${mutationMetadata.clientMutationId}',
              recurringId: transactionId,
              scheduledOccurrenceDate: dateToSkip,
              status: 'skipped',
              confirmationSource: 'user',
              actualTransactionId: null,
              paidDate: null,
              amountCents: null,
              currency: target!.currency,
              confirmedAt: null,
              confirmedByUserId: userId,
              createdAt: DateTime.now(),
              updatedAt: DateTime.now(),
            ),
          );
      originalEntry = _expenseEntryFromRecurringTransaction(target!, userId);
      updatedEntry = _expenseEntryFromRecurringTransaction(
        updatedTransaction,
        userId,
      );
      final updates = {'recurrence_rule': updatedRule.toJson()};
      final database = await ref.read(localDatabaseProvider.future);
      localDatabase = database;
      await database.writeOptimisticTransactionUpdate(
        originalEntry: originalEntry,
        updatedEntry: updatedEntry,
        clientMutationId: mutationMetadata.clientMutationId,
        payload: {
          ...mutationMetadata.toRequestJson(),
          'functionName': 'skip-recurring-occurrence',
          'requestBody': {
            'userId': userId,
            'recurringId': transactionId,
            'scheduledOccurrenceDate': formatDateOnlyYmd(dateToSkip),
          },
          'userId': userId,
          'expenseId': transactionId,
          'updates': updates,
        },
        operation: 'skip_recurring_occurrence',
      );
      _publishRecurringMutation(ref);
      unawaited(drainMobileOutbox(ref));
      return const DeleteRecurringResult.success();
    } catch (e) {
      if (originalEntry != null && updatedEntry != null) {
        await localDatabase?.rollbackOptimisticTransactionUpdate(
          originalEntry: originalEntry,
          clientMutationId: mutationMetadata.clientMutationId,
          error: e,
        );
      }
      if (target != null) {
        updateRecurring(target!);
      }
      final lazyHandle = lazyOptimisticHandle;
      if (lazyHandle != null) {
        ref
            .read(recurringSeriesOptimisticProvider.notifier)
            .rollback(lazyHandle);
      }
      final occurrenceHandle = occurrenceOptimisticHandle;
      if (occurrenceHandle != null) {
        ref
            .read(recurringOccurrenceOptimisticProvider.notifier)
            .rollback(occurrenceHandle);
      }
      _publishRecurringMutation(ref);
      await refresh(userId);
      return DeleteRecurringResult.failure(
        ErrorHandler.getUserFriendlyMessage(e),
      );
    }
  }

  String? _extractFunctionError(dynamic payload) {
    if (payload is Map<String, dynamic>) {
      final error = payload['error'];
      if (error is String && error.trim().isNotEmpty) return error.trim();
      final message = payload['message'];
      if (message is String && message.trim().isNotEmpty) return message.trim();
    }
    return null;
  }
}

// ============================================================================
// FILTERED PROVIDERS - Filter from single source of truth
// ============================================================================

/// Recurring expenses (filtered from unified provider by scope)
final recurringExpensesProvider =
    Provider.family<AsyncValue<List<RecurringTransaction>>, String?>((
      ref,
      householdId,
    ) {
      final allTransactions = ref.watch(
        recurringTransactionsProvider(householdId),
      );

      return allTransactions.data.when(
        data: (transactions) {
          final expenses = transactions
              .where((t) => t.type == 'expense')
              .toList();
          return AsyncValue.data(expenses);
        },
        loading: () => const AsyncValue.loading(),
        error: (error, stack) => AsyncValue.error(error, stack),
      );
    });

/// Recurring incomes (filtered from unified provider by scope)
final recurringIncomesProvider =
    Provider.family<AsyncValue<List<RecurringTransaction>>, String?>((
      ref,
      householdId,
    ) {
      final allTransactions = ref.watch(
        recurringTransactionsProvider(householdId),
      );

      return allTransactions.data.when(
        data: (transactions) {
          final incomes = transactions
              .where((t) => t.type == 'income')
              .toList();
          return AsyncValue.data(incomes);
        },
        loading: () => const AsyncValue.loading(),
        error: (error, stack) => AsyncValue.error(error, stack),
      );
    });

class UpcomingRecurringScope {
  final String? householdId;
  final String? currency;
  final List<String>? selectedCurrencies;

  const UpcomingRecurringScope({
    this.householdId,
    this.currency,
    this.selectedCurrencies,
  });

  List<String>? get normalizedSelectedCurrencies {
    final normalized = selectedCurrencies
        ?.map((currency) => currency.trim().toUpperCase())
        .where((currency) => currency.isNotEmpty)
        .toSet()
        .toList();
    if (normalized == null || normalized.isEmpty) return null;
    normalized.sort();
    return normalized;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UpcomingRecurringScope &&
          runtimeType == other.runtimeType &&
          householdId == other.householdId &&
          currency == other.currency &&
          _sameStringList(
            normalizedSelectedCurrencies,
            other.normalizedSelectedCurrencies,
          );

  @override
  int get hashCode => Object.hash(
    householdId,
    currency,
    Object.hashAll(normalizedSelectedCurrencies ?? const <String>[]),
  );
}

bool _sameStringList(List<String>? left, List<String>? right) {
  if (identical(left, right)) return true;
  if (left == null || right == null || left.length != right.length) {
    return false;
  }
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

/// Whether the current scope contains an occurrence that can be confirmed.
///
/// This mirrors the eligibility and confirmation checks used by
/// [RecurringTransactionCard] so navigation badges match the visible CTA.
final hasUnconfirmedRecurringOccurrencesProvider =
    Provider.family<bool, UpcomingRecurringScope>((ref, scope) {
      String? userId;
      try {
        userId = supabase.auth.currentUser?.id;
      } catch (_) {
        return false;
      }
      if (userId == null || userId.isEmpty) return false;
      final selectedCurrencies = scope.normalizedSelectedCurrencies;
      final currencies = selectedCurrencies?.isNotEmpty == true
          ? selectedCurrencies!
          : <String>[scope.currency?.trim().toUpperCase() ?? 'USD'];
      final summaries = ref
          .watch(
            recurringSeriesPageProvider(
              RecurringSeriesPageQuery(
                scope: RecurringReadScope(
                  userId: userId,
                  householdId: scope.householdId,
                  currencies: currencies,
                ),
              ),
            ),
          )
          .valueOrNull
          ?.items;
      return summaries?.any((item) => item.hasActionableOccurrence) == true;
    });

class UpcomingRecurringTransaction {
  final RecurringTransaction transaction;
  final DateTime nextOccurrence;
  final int daysUntil;

  const UpcomingRecurringTransaction({
    required this.transaction,
    required this.nextOccurrence,
    required this.daysUntil,
  });
}

/// Next recurring transaction due within 3 days for the current scope.
final upcomingRecurringTransactionsProvider =
    Provider.family<List<UpcomingRecurringTransaction>, UpcomingRecurringScope>(
      (ref, scope) {
        final currency = scope.currency?.trim().toUpperCase();
        final currencies = scope.normalizedSelectedCurrencies;
        final preferredTimezone = ref.watch(appPreferredTimezoneProvider);
        final userNow = effectiveNow(preferredTimezone: preferredTimezone);
        final today = DateTime(userNow.year, userNow.month, userNow.day);
        String? userId;
        try {
          userId = supabase.auth.currentUser?.id;
        } catch (_) {}
        final List<RecurringSeriesSummary> summaries;
        if (userId == null || userId.isEmpty) {
          final transactions = ref
              .watch(recurringTransactionsProvider(scope.householdId))
              .data
              .valueOrNull;
          if (transactions == null) return const [];
          summaries = transactions
              .map(
                (transaction) => RecurringSeriesSummary(
                  transaction: transaction,
                  nextOccurrenceDate: null,
                  latestActionableOccurrenceDate: null,
                ),
              )
              .toList(growable: false);
        } else {
          final selected = currencies?.isNotEmpty == true
              ? currencies!
              : <String>[currency ?? 'USD'];
          summaries =
              ref
                  .watch(
                    recurringSeriesPageProvider(
                      RecurringSeriesPageQuery(
                        scope: RecurringReadScope(
                          userId: userId,
                          householdId: scope.householdId,
                          currencies: selected,
                        ),
                      ),
                    ),
                  )
                  .valueOrNull
                  ?.items ??
              const [];
        }

        final upcoming = <UpcomingRecurringTransaction>[];
        for (final summary in summaries) {
          final transaction = summary.transaction;
          if (!transaction.isActiveOn(today)) continue;
          final transactionCurrency = transaction.currency.toUpperCase();
          if (currencies != null && !currencies.contains(transactionCurrency)) {
            continue;
          }
          if (currencies == null &&
              currency != null &&
              currency.isNotEmpty &&
              transactionCurrency != currency) {
            continue;
          }
          final nextDate =
              summary.nextOccurrenceDate ??
              transaction.getNextSkippableOccurrence(
                DateTime(
                  today.year,
                  today.month,
                  today.day - 1,
                  23,
                  59,
                  59,
                  999,
                  999,
                ),
              );
          if (nextDate == null || !transaction.isActiveOn(nextDate)) continue;
          final daysUntil = calendarDaysBetween(today, nextDate);
          if (daysUntil < 0 || daysUntil > 3) continue;
          upcoming.add(
            UpcomingRecurringTransaction(
              transaction: transaction,
              nextOccurrence: nextDate,
              daysUntil: daysUntil,
            ),
          );
        }
        upcoming.sort((left, right) {
          final byDate = left.nextOccurrence.compareTo(right.nextOccurrence);
          return byDate != 0
              ? byDate
              : left.transaction.id.compareTo(right.transaction.id);
        });
        return upcoming.take(5).toList(growable: false);
      },
    );

final upcomingRecurringTransactionProvider =
    Provider.family<UpcomingRecurringTransaction?, UpcomingRecurringScope>((
      ref,
      scope,
    ) {
      final upcoming = ref.watch(upcomingRecurringTransactionsProvider(scope));
      return upcoming.isEmpty ? null : upcoming.first;
    });

// ============================================================================
// SAVE PROVIDER
// ============================================================================

final recurringTransactionSaveProvider =
    StateNotifierProvider<
      RecurringTransactionSaveNotifier,
      AsyncValue<RecurringTransaction?>
    >((ref) {
      return RecurringTransactionSaveNotifier(ref);
    });

class RecurringTransactionSaveNotifier
    extends StateNotifier<AsyncValue<RecurringTransaction?>> {
  final Ref ref;

  RecurringTransactionSaveNotifier(this.ref)
    : super(const AsyncValue.data(null));

  bool get _isPreview => ref.read(previewModeProvider).isActive;

  bool _guardPreviewWrites() {
    if (_isPreview) {
      _showPreviewToast();
      return true;
    }
    return false;
  }

  /// Save recurring expense
  Future<RecurringTransaction?> saveRecurringExpense({
    bool isRecurringReminder = false,
    int? occurrenceCount,
    required String userId,
    required double amount,
    required String category,
    required String currency,
    bool currencyIsFallback = false,
    required DateTime startDate,
    required String frequency,
    DateTime? endDate,
    String? dueTime,
    int? interval,
    String? description,
    String? merchant,
    String? merchantId,
    String? merchantDomain,
    String? merchantStructuredName,
    bool? hasReminder,
    int? reminderValue,
    String? reminderUnit,
    String ownerType = 'me',
    String privacyScope = 'full',
    String? householdId,
    SplitType? customSplitType,
    List<MemberSplit>? customSplits,
    String? payerUserId,
    String? accountId,
    bool isWalletKnown = true,
  }) async {
    if (_guardPreviewWrites()) {
      return null;
    }
    state = const AsyncValue.loading();
    RecurringTransaction? optimisticTransaction;
    TransactionMutationMetadata? mutationMetadata;
    MonekoDatabase? localDatabase;
    RecurringTransaction? committedTransaction;
    RecurringSeriesOptimisticHandle? lazyOptimisticHandle;
    var backendCommitted = false;

    try {
      final formattedAccountingDate = formatDateOnlyYmd(startDate);
      final anchorDateYmd = _buildAnchorDateYmd(startDate);
      final endDateYmd = _buildEndDateYmd(endDate);
      final clientCreatedAtIso = _buildClientCreatedAtIso(ref);

      final recurrenceRule = <String, dynamic>{
        'frequency': frequency,
        'anchor_date': anchorDateYmd,
        if (endDateYmd != null) 'end_date': endDateYmd,
        if (occurrenceCount != null) 'occurrence_count': occurrenceCount,
        if (isRecurringReminder) ...{
          'is_reminder': true,
          'projection_enabled': false,
        },
        if (dueTime != null) 'due_time': dueTime,
        if (interval != null) 'interval': interval,
        if (hasReminder == true &&
            reminderValue != null &&
            reminderUnit != null)
          'reminder': {
            'enabled': true,
            'value': reminderValue,
            'unit': reminderUnit,
          },
      };

      final Map<String, dynamic> requestBody = {
        'userId': userId,
        'amount': amount,
        'category': category,
        'currency': currency,
        if (currencyIsFallback) 'currencyIsFallback': true,
        'date': formattedAccountingDate,
        'clientCreatedAt': clientCreatedAtIso,
        if (description != null && description.isNotEmpty)
          'description': description,
        if (merchant != null && merchant.isNotEmpty) 'merchant': merchant,
        if (merchantId != null && merchantId.isNotEmpty)
          'merchantId': merchantId,
        if (merchantStructuredName != null && merchantStructuredName.isNotEmpty)
          'merchantStructuredName': merchantStructuredName,
        'ownerType': ownerType,
        'privacyScope': privacyScope,
        'isRecurring': true,
        'recurrence_rule': recurrenceRule,
        if (isWalletKnown) 'accountId': accountId,
      };

      if (householdId != null) {
        final isPortfolio = ref
            .read(householdScopeProvider)
            .isPortfolioId(householdId);
        requestBody['householdId'] = householdId;
        requestBody['isPortfolio'] = isPortfolio;

        if (!isPortfolio &&
            customSplitType != null &&
            customSplits != null &&
            customSplits.isNotEmpty) {
          final splitTypeStr = customSplitType.toString().split('.').last;

          requestBody['customSplits'] = {
            'splitType': splitTypeStr,
            'memberSplits': customSplits.map((split) {
              final memberData = <String, dynamic>{
                'userId': split.member.userId,
              };

              switch (customSplitType) {
                case SplitType.amount:
                  memberData['amount'] = split.amount;
                  break;
                case SplitType.percentage:
                  memberData['percentage'] = split.percentage;
                  break;
                case SplitType.shares:
                  memberData['shares'] = split.shares;
                  break;
                case SplitType.equal:
                  break;
              }
              return memberData;
            }).toList(),
          };
        }

        if (!isPortfolio && payerUserId != null && payerUserId.isNotEmpty) {
          requestBody['payerUserId'] = payerUserId;
        }
      }

      optimisticTransaction = _buildOptimisticRecurringTransaction(
        isReminder: isRecurringReminder,
        effectiveRule: RecurrenceRule.fromJson(recurrenceRule),
        userId: userId,
        type: 'expense',
        amount: amount,
        category: category,
        currency: currency,
        startDate: startDate,
        frequency: frequency,
        endDate: endDate,
        dueTime: dueTime,
        interval: interval,
        description: description,
        merchant: merchant,
        merchantId: merchantId,
        merchantDomain: merchantDomain,
        merchantStructuredName: merchantStructuredName,
        hasReminder: hasReminder,
        reminderValue: reminderValue,
        reminderUnit: reminderUnit,
        ownerType: ownerType,
        privacyScope: privacyScope,
        householdId: householdId,
        payerUserId: payerUserId,
        accountId: accountId,
      );
      mutationMetadata = buildTransactionMutationMetadata(
        optimisticTransaction.id,
      );
      requestBody.addAll(mutationMetadata.toRequestJson());
      ref
          .read(recurringTransactionsProvider(householdId).notifier)
          .addRecurring(optimisticTransaction);
      lazyOptimisticHandle = ref
          .read(recurringSeriesOptimisticProvider.notifier)
          .upsert(
            mutationId: mutationMetadata.clientMutationId,
            transaction: optimisticTransaction,
          );
      localDatabase = await _queueRecurringCreate(
        optimisticTransaction: optimisticTransaction,
        mutationMetadata: mutationMetadata,
        functionName: 'save-expense',
        requestBody: requestBody,
        fallbackUserId: userId,
      );
      _publishRecurringMutation(ref);

      final response = await supabase.functions.invoke(
        'save-expense',
        body: requestBody,
      );

      if (response.data['success'] == true) {
        final expense = RecurringTransaction.fromJson(
          response.data['data'] as Map<String, dynamic>,
        );
        committedTransaction = expense;
        backendCommitted = true;
        ref
            .read(recurringTransactionsProvider(householdId).notifier)
            .replaceRecurring(optimisticTransaction.id, expense);
        final lazyHandle = lazyOptimisticHandle;
        ref
            .read(recurringSeriesOptimisticProvider.notifier)
            .commit(lazyHandle, canonicalTransaction: expense);
        ref.read(recurringReadRefreshSignalProvider.notifier).state += 1;
        final kept = await localDatabase?.replaceOptimisticTransaction(
          optimisticId: optimisticTransaction.id,
          savedEntry: _expenseEntryFromRecurringTransaction(expense, userId),
          clientMutationId: mutationMetadata.clientMutationId,
        );
        if (localDatabase != null && kept == null) {
          // Deleted while it was being saved; its delete is still queued.
          ref
              .read(recurringTransactionsProvider(householdId).notifier)
              .removeRecurring(expense.id);
        }
        state = AsyncValue.data(expense);

        ref.invalidate(pocketsProvider);

        return expense;
      } else {
        final lazyHandle = lazyOptimisticHandle;
        ref
            .read(recurringSeriesOptimisticProvider.notifier)
            .rollback(lazyHandle);
        ref
            .read(recurringTransactionsProvider(householdId).notifier)
            .removeRecurring(optimisticTransaction.id);
        await localDatabase?.rollbackOptimisticTransaction(
          optimisticId: optimisticTransaction.id,
          clientMutationId: mutationMetadata.clientMutationId,
          error: response.data,
        );
        _publishRecurringMutation(ref);
        final errorPayload = _buildFunctionErrorPayload(
          response.data,
          fallback: 'Failed to save recurring expense',
        );
        state = AsyncValue.error(errorPayload, StackTrace.current);
        return null;
      }
    } catch (e, st) {
      if (backendCommitted && committedTransaction != null) {
        try {
          ref
              .read(recurringTransactionsProvider(householdId).notifier)
              .replaceRecurring(
                optimisticTransaction?.id ?? committedTransaction.id,
                committedTransaction,
              );
          ref.invalidate(pocketsProvider);
        } catch (refreshError) {}
        state = AsyncValue.data(committedTransaction);
        return committedTransaction;
      }
      try {
        final optimistic = optimisticTransaction;
        final metadata = mutationMetadata;
        final refusedBySpace = isSpaceSaveRefusal(e, householdId);
        if (optimistic != null &&
            localDatabase != null &&
            (refusedBySpace || _shouldKeepQueuedLocalMutation(e))) {
          if (refusedBySpace) {
            unawaited(drainMobileOutbox(ref).catchError((Object _) => 0));
          }
          state = AsyncValue.data(optimistic);
          ref.invalidate(pocketsProvider);
          return optimistic;
        }
        if (optimistic != null) {
          final lazyHandle = lazyOptimisticHandle;
          if (lazyHandle != null) {
            ref
                .read(recurringSeriesOptimisticProvider.notifier)
                .rollback(lazyHandle);
          }
          ref
              .read(recurringTransactionsProvider(householdId).notifier)
              .removeRecurring(optimistic.id);
          if (localDatabase != null && metadata != null) {
            await localDatabase.rollbackOptimisticTransaction(
              optimisticId: optimistic.id,
              clientMutationId: metadata.clientMutationId,
              error: e,
            );
          }
          _publishRecurringMutation(ref);
        }
      } catch (_) {}
      state = AsyncValue.error(e, st);
      return null;
    }
  }

  /// Save recurring income
  Future<RecurringTransaction?> saveRecurringIncome({
    bool isRecurringReminder = false,
    int? occurrenceCount,
    required String userId,
    required double amount,
    required String category,
    required String currency,
    bool currencyIsFallback = false,
    required DateTime startDate,
    required String frequency,
    DateTime? endDate,
    String? dueTime,
    int? interval,
    String? description,
    String? merchant,
    String? merchantId,
    String? merchantDomain,
    String? merchantStructuredName,
    String? source,
    bool? hasReminder,
    int? reminderValue,
    String? reminderUnit,
    String ownerType = 'me',
    String privacyScope = 'full',
    String? householdId,
    SplitType? customSplitType,
    List<MemberSplit>? customSplits,
    String? payerUserId,
    String? accountId,
    bool isWalletKnown = true,
  }) async {
    if (_guardPreviewWrites()) {
      return null;
    }
    state = const AsyncValue.loading();
    RecurringTransaction? optimisticTransaction;
    TransactionMutationMetadata? mutationMetadata;
    MonekoDatabase? localDatabase;
    RecurringTransaction? committedTransaction;
    var backendCommitted = false;
    RecurringSeriesOptimisticHandle? lazyOptimisticHandle;

    try {
      final formattedAccountingDate = formatDateOnlyYmd(startDate);
      final anchorDateYmd = _buildAnchorDateYmd(startDate);
      final endDateYmd = _buildEndDateYmd(endDate);
      final clientCreatedAtIso = _buildClientCreatedAtIso(ref);

      final recurrenceRule = <String, dynamic>{
        'frequency': frequency,
        'anchor_date': anchorDateYmd,
        if (endDateYmd != null) 'end_date': endDateYmd,
        if (occurrenceCount != null) 'occurrence_count': occurrenceCount,
        if (isRecurringReminder) ...{
          'is_reminder': true,
          'projection_enabled': false,
        },
        if (dueTime != null) 'due_time': dueTime,
        if (interval != null) 'interval': interval,
        if (hasReminder == true &&
            reminderValue != null &&
            reminderUnit != null)
          'reminder': {
            'enabled': true,
            'value': reminderValue,
            'unit': reminderUnit,
          },
      };

      optimisticTransaction = _buildOptimisticRecurringTransaction(
        isReminder: isRecurringReminder,
        effectiveRule: RecurrenceRule.fromJson(recurrenceRule),
        userId: userId,
        type: 'income',
        amount: amount,
        category: category,
        currency: currency,
        startDate: startDate,
        frequency: frequency,
        endDate: endDate,
        dueTime: dueTime,
        interval: interval,
        description: description,
        merchant: merchant,
        merchantId: merchantId,
        merchantDomain: merchantDomain,
        merchantStructuredName: merchantStructuredName,
        source: source,
        hasReminder: hasReminder,
        reminderValue: reminderValue,
        reminderUnit: reminderUnit,
        ownerType: ownerType,
        privacyScope: privacyScope,
        householdId: householdId,
        payerUserId: payerUserId,
        accountId: accountId,
      );
      mutationMetadata = buildTransactionMutationMetadata(
        optimisticTransaction.id,
      );
      ref
          .read(recurringTransactionsProvider(householdId).notifier)
          .addRecurring(optimisticTransaction);
      lazyOptimisticHandle = ref
          .read(recurringSeriesOptimisticProvider.notifier)
          .upsert(
            mutationId: mutationMetadata.clientMutationId,
            transaction: optimisticTransaction,
          );

      final requestBody = <String, dynamic>{
        ...mutationMetadata.toRequestJson(),
        'userId': userId,
        'amount': amount,
        'category': category,
        'currency': currency,
        if (currencyIsFallback) 'currencyIsFallback': true,
        'date': formattedAccountingDate,
        'clientCreatedAt': clientCreatedAtIso,
        if (description != null && description.isNotEmpty)
          'description': description,
        if (merchant != null && merchant.isNotEmpty) 'merchant': merchant,
        if (merchantId != null && merchantId.isNotEmpty)
          'merchantId': merchantId,
        if (merchantStructuredName != null && merchantStructuredName.isNotEmpty)
          'merchantStructuredName': merchantStructuredName,
        if (source != null && source.isNotEmpty) 'source': source,
        'ownerType': ownerType,
        'privacyScope': privacyScope,
        if (householdId != null) 'householdId': householdId,
        if (householdId != null)
          'isPortfolio': ref
              .read(householdScopeProvider)
              .isPortfolioId(householdId),
        'isRecurring': true,
        'recurrence_rule': recurrenceRule,
        if (isWalletKnown) 'accountId': accountId,
      };
      if (householdId != null) {
        final isPortfolio = ref
            .read(householdScopeProvider)
            .isPortfolioId(householdId);
        if (!isPortfolio &&
            customSplitType != null &&
            customSplits != null &&
            customSplits.isNotEmpty) {
          requestBody['customSplits'] = {
            'splitType': customSplitType.name,
            'memberSplits': customSplits.map((split) {
              final memberData = <String, dynamic>{
                'userId': split.member.userId,
              };
              switch (customSplitType) {
                case SplitType.amount:
                  memberData['amount'] = split.amount;
                  break;
                case SplitType.percentage:
                  memberData['percentage'] = split.percentage;
                  break;
                case SplitType.shares:
                  memberData['shares'] = split.shares;
                  break;
                case SplitType.equal:
                  break;
              }
              return memberData;
            }).toList(),
          };
        }
        if (!isPortfolio && payerUserId?.isNotEmpty == true) {
          requestBody['payerUserId'] = payerUserId;
        }
      }
      localDatabase = await _queueRecurringCreate(
        optimisticTransaction: optimisticTransaction,
        mutationMetadata: mutationMetadata,
        functionName: 'save-income',
        requestBody: requestBody,
        fallbackUserId: userId,
      );
      _publishRecurringMutation(ref);

      final response = await supabase.functions.invoke(
        'save-income',
        body: requestBody,
      );

      if (response.data['success'] == true) {
        final income = RecurringTransaction.fromJson(
          response.data['data'] as Map<String, dynamic>,
        );
        committedTransaction = income;
        backendCommitted = true;
        ref
            .read(recurringTransactionsProvider(householdId).notifier)
            .replaceRecurring(optimisticTransaction.id, income);
        final lazyHandle = lazyOptimisticHandle;
        ref
            .read(recurringSeriesOptimisticProvider.notifier)
            .commit(lazyHandle, canonicalTransaction: income);
        ref.read(recurringReadRefreshSignalProvider.notifier).state += 1;
        final kept = await localDatabase?.replaceOptimisticTransaction(
          optimisticId: optimisticTransaction.id,
          savedEntry: _expenseEntryFromRecurringTransaction(income, userId),
          clientMutationId: mutationMetadata.clientMutationId,
        );
        if (localDatabase != null && kept == null) {
          // Deleted while it was being saved; its delete is still queued.
          ref
              .read(recurringTransactionsProvider(householdId).notifier)
              .removeRecurring(income.id);
        }
        state = AsyncValue.data(income);

        ref.invalidate(pocketsProvider);

        return income;
      } else {
        final lazyHandle = lazyOptimisticHandle;
        ref
            .read(recurringSeriesOptimisticProvider.notifier)
            .rollback(lazyHandle);
        ref
            .read(recurringTransactionsProvider(householdId).notifier)
            .removeRecurring(optimisticTransaction.id);
        await localDatabase?.rollbackOptimisticTransaction(
          optimisticId: optimisticTransaction.id,
          clientMutationId: mutationMetadata.clientMutationId,
          error: response.data,
        );
        final errorPayload = _buildFunctionErrorPayload(
          response.data,
          fallback: 'Failed to save recurring income',
        );
        state = AsyncValue.error(errorPayload, StackTrace.current);
        return null;
      }
    } catch (e, st) {
      if (backendCommitted && committedTransaction != null) {
        try {
          ref
              .read(recurringTransactionsProvider(householdId).notifier)
              .replaceRecurring(
                optimisticTransaction?.id ?? committedTransaction.id,
                committedTransaction,
              );
          ref.invalidate(pocketsProvider);
        } catch (refreshError) {}
        state = AsyncValue.data(committedTransaction);
        return committedTransaction;
      }
      try {
        final optimistic = optimisticTransaction;
        final metadata = mutationMetadata;
        final refusedBySpace = isSpaceSaveRefusal(e, householdId);
        if (optimistic != null &&
            localDatabase != null &&
            (refusedBySpace || _shouldKeepQueuedLocalMutation(e))) {
          if (refusedBySpace) {
            unawaited(drainMobileOutbox(ref).catchError((Object _) => 0));
          }
          state = AsyncValue.data(optimistic);
          ref.invalidate(pocketsProvider);
          return optimistic;
        }
        if (optimistic != null) {
          final lazyHandle = lazyOptimisticHandle;
          if (lazyHandle != null) {
            ref
                .read(recurringSeriesOptimisticProvider.notifier)
                .rollback(lazyHandle);
          }
          ref
              .read(recurringTransactionsProvider(householdId).notifier)
              .removeRecurring(optimistic.id);
          if (localDatabase != null && metadata != null) {
            await localDatabase.rollbackOptimisticTransaction(
              optimisticId: optimistic.id,
              clientMutationId: metadata.clientMutationId,
              error: e,
            );
          }
        }
      } catch (_) {}
      state = AsyncValue.error(e, st);
      return null;
    }
  }

  Future<RecurringTransaction?> updateSingleExpenseOccurrence({
    required String userId,
    required RecurringTransaction recurringSeries,
    required DateTime occurrenceDateToSkip,
    required double amount,
    required String category,
    required String currency,
    required DateTime date,
    String? description,
    String? merchant,
    String? householdId,
    SplitType? customSplitType,
    List<MemberSplit>? customSplits,
    String? payerUserId,
    String? accountId,
  }) async {
    return _queueSingleOccurrenceOverride(
      userId: userId,
      recurringSeries: recurringSeries,
      occurrenceDate: occurrenceDateToSkip,
      amount: amount,
      category: category,
      currency: currency,
      date: date,
      description: description,
      merchant: merchant,
      householdId: householdId,
      customSplits: _customSplitsPayload(
        householdId: householdId,
        splitType: customSplitType,
        splits: customSplits,
      ),
      payerUserId: payerUserId,
      accountId: accountId,
    );
  }

  Future<RecurringTransaction?> updateSingleIncomeOccurrence({
    required String userId,
    required RecurringTransaction recurringSeries,
    required DateTime occurrenceDateToSkip,
    required double amount,
    required String category,
    required String currency,
    required DateTime date,
    String? description,
    String? merchant,
    String? source,
    String? householdId,
    String? accountId,
  }) async {
    return _queueSingleOccurrenceOverride(
      userId: userId,
      recurringSeries: recurringSeries,
      occurrenceDate: occurrenceDateToSkip,
      amount: amount,
      category: category,
      currency: currency,
      date: date,
      description: description,
      merchant: merchant,
      householdId: householdId,
      customSplits: null,
      payerUserId: null,
      accountId: accountId,
      source: source,
    );
  }

  Future<RecurringTransaction?> _queueSingleOccurrenceOverride({
    required String userId,
    required RecurringTransaction recurringSeries,
    required DateTime occurrenceDate,
    required double amount,
    required String category,
    required String currency,
    required DateTime date,
    required String? description,
    required String? merchant,
    required String? householdId,
    required Map<String, dynamic>? customSplits,
    required String? payerUserId,
    required String? accountId,
    String? source,
  }) async {
    if (_guardPreviewWrites()) return null;

    final result = await ref
        .read(recurringOccurrenceConfirmationProvider)
        .confirm(
          RecurringOccurrenceConfirmationCommand(
            userId: userId,
            recurringTransaction: recurringSeries,
            scheduledOccurrenceDate: occurrenceDate,
            paidDate: date,
            amountCents: (amount * 100).round(),
            accountId: accountId,
            merchant: merchant,
            description: description,
            customSplits: customSplits,
            payerUserId: payerUserId,
            functionName: 'save-recurring-occurrence-override',
            allowUnassignedAccount: true,
            category: category,
            currency: currency,
            source: source,
          ),
        );
    if (!result.isQueued) return null;

    return recurringSeries.copyWith(
      date: date,
      amount: amount,
      category: category,
      currency: currency,
      description: description,
      merchant: merchant,
      source: source,
      householdId: householdId,
      accountId: accountId,
    );
  }

  Map<String, dynamic>? _customSplitsPayload({
    required String? householdId,
    required SplitType? splitType,
    required List<MemberSplit>? splits,
  }) {
    if (householdId == null ||
        ref.read(householdScopeProvider).isPortfolioId(householdId) ||
        splitType == null ||
        splits == null ||
        splits.isEmpty) {
      return null;
    }

    return {
      'splitType': splitType.toString().split('.').last,
      'memberSplits': splits.map((split) {
        final member = <String, dynamic>{'userId': split.member.userId};
        switch (splitType) {
          case SplitType.amount:
            member['amount'] = split.amount;
            break;
          case SplitType.percentage:
            member['percentage'] = split.percentage;
            break;
          case SplitType.shares:
            member['shares'] = split.shares;
            break;
          case SplitType.equal:
            break;
        }
        return member;
      }).toList(),
    };
  }

  /// Update recurring expense
  Future<RecurringTransaction?> updateRecurringExpense({
    int? occurrenceCount,
    // Null keeps the series type; a value different from it converts.
    bool? isRecurringReminder,
    RecurringTransaction? originalTransaction,
    required String userId,
    required String expenseId,
    required double amount,
    required String category,
    required String currency,
    required DateTime startDate,
    required String frequency,
    DateTime? endDate,
    String? dueTime,
    int? interval,
    String? description,
    String? merchant,
    String? merchantId,
    String? merchantDomain,
    String? merchantStructuredName,
    bool? hasReminder,
    int? reminderValue,
    String? reminderUnit,
    String ownerType = 'me',
    String privacyScope = 'full',
    String? householdId,
    String? previousHouseholdId,
    SplitType? customSplitType,
    List<MemberSplit>? customSplits,
    String? payerUserId,
    bool createSplitGroup = false,
    bool reSplitRequested = false,
    String? accountId,
  }) async {
    if (_guardPreviewWrites()) {
      return null;
    }
    state = const AsyncValue.loading();

    final originalScopeKey = previousHouseholdId;
    final originalExpense =
        ref
            .read(recurringTransactionsProvider(originalScopeKey))
            .data
            .valueOrNull
            ?.where((transaction) => transaction.id == expenseId)
            .firstOrNull ??
        originalTransaction;
    MonekoDatabase? localDatabase;
    TransactionMutationMetadata? mutationMetadata;
    RecurringTransaction? committedTransaction;
    var backendCommitted = false;
    RecurringSeriesOptimisticHandle? lazyOptimisticHandle;

    void rollbackOptimisticExpense() {
      try {
        final lazyHandle = lazyOptimisticHandle;
        var ownsCurrentRevision = true;
        if (lazyHandle != null) {
          ownsCurrentRevision = ref
              .read(recurringSeriesOptimisticProvider.notifier)
              .rollback(lazyHandle);
        }
        if (!ownsCurrentRevision) return;
        if (householdId != originalScopeKey) {
          ref
              .read(recurringTransactionsProvider(householdId).notifier)
              .removeRecurring(expenseId);
        }
        if (originalExpense != null) {
          ref
              .read(recurringTransactionsProvider(originalScopeKey).notifier)
              .replaceRecurring(expenseId, originalExpense);
        }
        _publishRecurringMutation(ref);
      } catch (_) {}
    }

    try {
      // Keep the row's `date` aligned with the user-selected schedule day.
      // This value is date-only and is used across the UI for calendar semantics.
      final formattedAccountingDate = formatDateOnlyYmd(startDate);
      final anchorDateYmd = recurringEditAnchorDateYmd(
        original: originalExpense,
        startDate: startDate,
      );
      final endDateYmd = _buildEndDateYmd(endDate);

      // Server-owned keys (stopped_at, has_dated_terms, replaces_series_id)
      // are preserved by the server when omitted. is_reminder is sent only
      // when the user changed the type: an explicit value converts the series
      // from the server's due cutoff onward, and an omitted one keeps the
      // server's current type, so a stale editor cannot undo a conversion
      // made elsewhere.
      final isReminder =
          isRecurringReminder ??
          originalExpense?.recurrenceRule?.isReminder == true;
      final recurrenceRule = <String, dynamic>{
        'frequency': frequency,
        'anchor_date': anchorDateYmd,
        'projection_enabled': isReminder
            ? false
            : originalExpense?.recurrenceRule?.isReminder == true ||
                  (originalExpense?.recurrenceRule?.projectionEnabled ?? true),
        if (isRecurringReminder != null) 'is_reminder': isRecurringReminder,
        if (originalExpense?.recurrenceRule?.excludedDates case final dates?)
          if (dates.isNotEmpty)
            'excluded_dates': dates.map(formatDateOnlyYmd).toList(),
        if (endDateYmd != null) 'end_date': endDateYmd,
        // An explicit null removes a stored occurrence limit.
        if (occurrenceCount != null ||
            originalExpense?.recurrenceRule?.occurrenceCount != null)
          'occurrence_count': occurrenceCount,
        if (dueTime ?? originalExpense?.recurrenceRule?.dueTime
            case final value?)
          'due_time': value,
        if (interval != null) 'interval': interval,
        if (hasReminder == true &&
            reminderValue != null &&
            reminderUnit != null)
          'reminder': {
            'enabled': true,
            'value': reminderValue,
            'unit': reminderUnit,
          },
      };

      final updates = <String, dynamic>{
        'amount_cents': (amount * 100).round(),
        'category': category,
        'currency': currency,
        'date': formattedAccountingDate,
        'is_recurring': true,
        'recurrence_rule': recurrenceRule,
        'household_id': householdId,
        'account_id': accountId,
      };
      updates['raw_text'] = description != null && description.trim().isNotEmpty
          ? description.trim()
          : null;
      updates['merchant'] = merchant != null && merchant.trim().isNotEmpty
          ? merchant.trim()
          : null;
      updates['merchant_id'] = merchantId;
      updates['merchant_structured_name'] = merchantStructuredName;

      // Build base request body
      mutationMetadata = buildTransactionMutationMetadataForRecord(
        clientRecordId: expenseId,
        operation: 'update_recurring_expense',
      );
      final requestBody = <String, dynamic>{
        ...mutationMetadata.toRequestJson(),
        'userId': userId,
        'expenseId': expenseId,
        'updates': updates,
        // Keep update-expense date validation aligned with the caller's local
        // calendar day (same behavior as non-recurring transaction edits).
        'clientTimezoneOffsetMinutes': DateTime.now().timeZoneOffset.inMinutes,
      };

      // Attach household sharing + splits only for group expenses
      if (householdId != null) {
        requestBody['householdId'] = householdId;

        if (customSplitType != null &&
            customSplits != null &&
            customSplits.isNotEmpty) {
          final splitTypeStr = customSplitType.toString().split('.').last;
          final splitsPayload = {
            'splitType': splitTypeStr,
            'memberSplits': customSplits.map((split) {
              final memberData = <String, dynamic>{
                'userId': split.member.userId,
              };
              switch (customSplitType) {
                case SplitType.amount:
                  memberData['amount'] = split.amount;
                  break;
                case SplitType.percentage:
                  memberData['percentage'] = split.percentage;
                  break;
                case SplitType.shares:
                  memberData['shares'] = split.shares;
                  break;
                case SplitType.equal:
                  break;
              }
              return memberData;
            }).toList(),
          };

          // If the previous recurring expense was personal (no household),
          // we are converting personal -> group: mirror unified_transaction_sheet
          // by creating the initial split group via customSplits.
          if (createSplitGroup ||
              previousHouseholdId == null ||
              previousHouseholdId != householdId) {
            requestBody['customSplits'] = splitsPayload;
          } else {
            // Existing group recurring expense: mirror unified_transaction_sheet
            // by sending splitUpdate to recompute the split lines.
            requestBody['splitUpdate'] = splitsPayload;
            requestBody['reSplitRequested'] = reSplitRequested;
          }
        }

        // Always propagate payer updates for group expenses when provided
        if (payerUserId != null && payerUserId.isNotEmpty) {
          requestBody['payerUserId'] = payerUserId;
          updates['payer_user_id'] = payerUserId;
        }
      }

      // DEBUG: log outgoing update payload for recurring expense, including
      // splitUpdate/customSplits and payerUserId so we can confirm that
      // split edits are actually being sent to the backend.

      if (requestBody.containsKey('customSplits')) {}
      if (requestBody.containsKey('splitUpdate')) {}

      final optimisticExpense =
          _buildOptimisticRecurringTransaction(
            effectiveRule: optimisticRecurringSeriesRule(
              original: originalExpense,
              rule: recurrenceRule,
              now: DateTime.now(),
              amount: amount,
              currency: currency,
              category: category,
              type: 'expense',
              accountId: accountId,
            ),
            userId: userId,
            type: 'expense',
            amount: amount,
            category: category,
            currency: currency,
            startDate: startDate,
            frequency: frequency,
            endDate: endDate,
            dueTime: dueTime ?? originalExpense?.recurrenceRule?.dueTime,
            interval: interval,
            description: description,
            merchant: merchant,
            merchantId: merchantId,
            merchantDomain: merchantDomain,
            merchantStructuredName: merchantStructuredName,
            hasReminder: hasReminder,
            reminderValue: reminderValue,
            reminderUnit: reminderUnit,
            projectionEnabled:
                originalExpense?.recurrenceRule?.projectionEnabled ?? true,
            ownerType: ownerType,
            privacyScope: privacyScope,
            householdId: householdId,
            payerUserId: payerUserId,
            accountId: accountId,
          ).copyWith(
            id: expenseId,
            providerRecurring: originalExpense?.providerRecurring ?? false,
            // Still split, unless it leaves the Space.
            splitGroupId: originalExpense?.householdId == householdId
                ? originalExpense?.splitGroupId
                : null,
          );
      lazyOptimisticHandle = ref
          .read(recurringSeriesOptimisticProvider.notifier)
          .upsert(
            mutationId: mutationMetadata.clientMutationId,
            transaction: optimisticExpense,
            sourceHouseholdId: originalScopeKey,
          );
      try {
        if (originalScopeKey != householdId) {
          ref
              .read(recurringTransactionsProvider(originalScopeKey).notifier)
              .removeRecurring(expenseId);
        }
        ref
            .read(recurringTransactionsProvider(householdId).notifier)
            .replaceRecurring(expenseId, optimisticExpense);
        if (originalExpense != null) {
          final database = await ref.read(localDatabaseProvider.future);
          localDatabase = database;
          await database.writeOptimisticTransactionUpdate(
            originalEntry: _expenseEntryFromRecurringTransaction(
              originalExpense,
              userId,
            ),
            updatedEntry: _expenseEntryFromRecurringTransaction(
              optimisticExpense,
              userId,
            ),
            clientMutationId: mutationMetadata.clientMutationId,
            payload: {
              ...mutationMetadata.toRequestJson(),
              'userId': userId,
              'expenseId': expenseId,
              'updates': updates,
              'extraBody': {
                if (householdId != null) 'householdId': householdId,
                if (requestBody.containsKey('customSplits'))
                  'customSplits': requestBody['customSplits'],
                if (requestBody.containsKey('splitUpdate'))
                  'splitUpdate': requestBody['splitUpdate'],
                if (requestBody.containsKey('reSplitRequested'))
                  'reSplitRequested': requestBody['reSplitRequested'],
                if (requestBody.containsKey('payerUserId'))
                  'payerUserId': requestBody['payerUserId'],
              },
            },
          );
          _publishRecurringMutation(ref);
        }
      } catch (_) {}

      // Sent now, this edit would be overwritten by an earlier one still in
      // the outbox, which sends both in order.
      if (await localDatabase?.mutationWaitsForEarlierWrite(
            mutationMetadata.clientMutationId,
          ) ==
          true) {
        unawaited(drainMobileOutbox(ref).catchError((Object _) => 0));
        state = AsyncValue.data(optimisticExpense);
        ref.invalidate(pocketsProvider);
        return optimisticExpense;
      }

      final response = await supabase.functions.invoke(
        'update-expense',
        body: requestBody,
      );

      if (response.data['success'] == true) {
        final updatedExpense = RecurringTransaction.fromJson(
          response.data['data'] as Map<String, dynamic>,
        );
        committedTransaction = updatedExpense;
        backendCommitted = true;
        final lazyHandle = lazyOptimisticHandle;
        ref
            .read(recurringSeriesOptimisticProvider.notifier)
            .commit(lazyHandle, canonicalTransaction: updatedExpense);
        ref.read(recurringReadRefreshSignalProvider.notifier).state += 1;
        await localDatabase?.markOptimisticTransactionUpdateSynced(
          entry: _expenseEntryFromRecurringTransaction(updatedExpense, userId),
          clientMutationId: mutationMetadata.clientMutationId,
        );
        state = AsyncValue.data(updatedExpense);

        // Optimistically update the unified recurring transactions list so
        // the Recurring page reflects the edited values immediately without
        // requiring a full app restart. The sheet will still trigger a
        // formal refresh after save to keep all scopes consistent.
        try {
          final scopeKey = updatedExpense.householdId;
          ref
              .read(recurringTransactionsProvider(scopeKey).notifier)
              .updateRecurring(updatedExpense);
        } catch (e) {}

        // Force refresh the list provider to show the updated transaction
        // Don't use optimistic update as we'll invalidate in the sheet

        return updatedExpense;
      } else {
        if (localDatabase != null && originalExpense != null) {
          await localDatabase.rollbackOptimisticTransactionUpdate(
            originalEntry: _expenseEntryFromRecurringTransaction(
              originalExpense,
              userId,
            ),
            clientMutationId: mutationMetadata.clientMutationId,
            error: response.data,
          );
          await reconcileRefusedTransactionEdits(
            ref,
            localDatabase,
            ownerId: userId,
            ids: [expenseId],
          );
        }
        rollbackOptimisticExpense();
        final errorPayload = _buildFunctionErrorPayload(
          response.data,
          fallback: 'Failed to update recurring expense',
        );
        state = AsyncValue.error(errorPayload, StackTrace.current);
        return null;
      }
    } catch (e, st) {
      if (backendCommitted && committedTransaction != null) {
        try {
          ref
              .read(
                recurringTransactionsProvider(
                  committedTransaction.householdId,
                ).notifier,
              )
              .updateRecurring(committedTransaction);
          ref.invalidate(pocketsProvider);
        } catch (refreshError) {}
        state = AsyncValue.data(committedTransaction);
        return committedTransaction;
      }
      if (localDatabase != null && _shouldKeepQueuedLocalMutation(e)) {
        final queued = ref
            .read(recurringTransactionsProvider(householdId))
            .data
            .valueOrNull
            ?.where((transaction) => transaction.id == expenseId)
            .firstOrNull;
        if (queued != null) {
          state = AsyncValue.data(queued);
          ref.invalidate(pocketsProvider);
          return queued;
        }
      }
      if (localDatabase != null &&
          originalExpense != null &&
          mutationMetadata != null) {
        await localDatabase.rollbackOptimisticTransactionUpdate(
          originalEntry: _expenseEntryFromRecurringTransaction(
            originalExpense,
            userId,
          ),
          clientMutationId: mutationMetadata.clientMutationId,
          error: e,
        );
        await reconcileRefusedTransactionEdits(
          ref,
          localDatabase,
          ownerId: userId,
          ids: [expenseId],
        );
      }
      rollbackOptimisticExpense();
      state = AsyncValue.error(e, st);
      return null;
    }
  }

  /// Update recurring income
  Future<RecurringTransaction?> updateRecurringIncome({
    int? occurrenceCount,
    // Null keeps the series type; a value different from it converts.
    bool? isRecurringReminder,
    RecurringTransaction? originalTransaction,
    required String userId,
    required String expenseId,
    required double amount,
    required String category,
    required String currency,
    required DateTime startDate,
    required String frequency,
    DateTime? endDate,
    String? dueTime,
    int? interval,
    String? description,
    String? merchant,
    String? merchantId,
    String? merchantDomain,
    String? merchantStructuredName,
    String? source,
    bool? hasReminder,
    int? reminderValue,
    String? reminderUnit,
    String ownerType = 'me',
    String privacyScope = 'full',
    String? householdId,
    String? previousHouseholdId,
    SplitType? customSplitType,
    List<MemberSplit>? customSplits,
    String? payerUserId,
    bool createSplitGroup = false,
    bool reSplitRequested = false,
    String? accountId,
  }) async {
    if (_guardPreviewWrites()) {
      return null;
    }
    state = const AsyncValue.loading();

    final originalScopeKey = previousHouseholdId;
    final originalIncome =
        ref
            .read(recurringTransactionsProvider(originalScopeKey))
            .data
            .valueOrNull
            ?.where((transaction) => transaction.id == expenseId)
            .firstOrNull ??
        originalTransaction;
    MonekoDatabase? localDatabase;
    TransactionMutationMetadata? mutationMetadata;
    RecurringTransaction? committedTransaction;
    var backendCommitted = false;
    RecurringSeriesOptimisticHandle? lazyOptimisticHandle;

    void rollbackOptimisticIncome() {
      try {
        final lazyHandle = lazyOptimisticHandle;
        var ownsCurrentRevision = true;
        if (lazyHandle != null) {
          ownsCurrentRevision = ref
              .read(recurringSeriesOptimisticProvider.notifier)
              .rollback(lazyHandle);
        }
        if (!ownsCurrentRevision) return;
        if (householdId != originalScopeKey) {
          ref
              .read(recurringTransactionsProvider(householdId).notifier)
              .removeRecurring(expenseId);
        }
        if (originalIncome != null) {
          ref
              .read(recurringTransactionsProvider(originalScopeKey).notifier)
              .replaceRecurring(expenseId, originalIncome);
        }
        _publishRecurringMutation(ref);
      } catch (_) {}
    }

    try {
      // Keep the row's `date` aligned with the user-selected schedule day.
      final formattedAccountingDate = formatDateOnlyYmd(startDate);
      final anchorDateYmd = recurringEditAnchorDateYmd(
        original: originalIncome,
        startDate: startDate,
      );
      final endDateYmd = _buildEndDateYmd(endDate);

      // Server-owned keys (stopped_at, has_dated_terms, replaces_series_id)
      // are preserved by the server when omitted. is_reminder is sent only
      // when the user changed the type: an explicit value converts the series
      // from the server's due cutoff onward, and an omitted one keeps the
      // server's current type, so a stale editor cannot undo a conversion
      // made elsewhere.
      final isReminder =
          isRecurringReminder ??
          originalIncome?.recurrenceRule?.isReminder == true;
      final recurrenceRule = <String, dynamic>{
        'frequency': frequency,
        'anchor_date': anchorDateYmd,
        'projection_enabled': isReminder
            ? false
            : originalIncome?.recurrenceRule?.isReminder == true ||
                  (originalIncome?.recurrenceRule?.projectionEnabled ?? true),
        if (isRecurringReminder != null) 'is_reminder': isRecurringReminder,
        if (originalIncome?.recurrenceRule?.excludedDates case final dates?)
          if (dates.isNotEmpty)
            'excluded_dates': dates.map(formatDateOnlyYmd).toList(),
        if (endDateYmd != null) 'end_date': endDateYmd,
        // An explicit null removes a stored occurrence limit.
        if (occurrenceCount != null ||
            originalIncome?.recurrenceRule?.occurrenceCount != null)
          'occurrence_count': occurrenceCount,
        if (dueTime ?? originalIncome?.recurrenceRule?.dueTime
            case final value?)
          'due_time': value,
        if (interval != null) 'interval': interval,
        if (hasReminder == true &&
            reminderValue != null &&
            reminderUnit != null)
          'reminder': {
            'enabled': true,
            'value': reminderValue,
            'unit': reminderUnit,
          },
      };

      final updatesIncome = <String, dynamic>{
        'amount_cents': (amount * 100).round(),
        'category': category,
        'currency': currency,
        'date': formattedAccountingDate,
        'is_recurring': true,
        'recurrence_rule': recurrenceRule,
        'household_id': householdId,
        'account_id': accountId,
      };
      updatesIncome['raw_text'] =
          description != null && description.trim().isNotEmpty
          ? description.trim()
          : null;
      updatesIncome['merchant'] = merchant != null && merchant.trim().isNotEmpty
          ? merchant.trim()
          : null;
      updatesIncome['merchant_id'] = merchantId;
      updatesIncome['merchant_structured_name'] = merchantStructuredName;
      updatesIncome['source'] = source != null && source.trim().isNotEmpty
          ? source.trim()
          : null;
      if (householdId != null && payerUserId?.isNotEmpty == true) {
        updatesIncome['payer_user_id'] = payerUserId;
      }

      final optimisticIncome =
          _buildOptimisticRecurringTransaction(
            effectiveRule: optimisticRecurringSeriesRule(
              original: originalIncome,
              rule: recurrenceRule,
              now: DateTime.now(),
              amount: amount,
              currency: currency,
              category: category,
              type: 'income',
              accountId: accountId,
            ),
            userId: userId,
            type: 'income',
            amount: amount,
            category: category,
            currency: currency,
            startDate: startDate,
            frequency: frequency,
            endDate: endDate,
            dueTime: dueTime ?? originalIncome?.recurrenceRule?.dueTime,
            interval: interval,
            description: description,
            merchant: merchant,
            merchantId: merchantId,
            merchantDomain: merchantDomain,
            merchantStructuredName: merchantStructuredName,
            source: source,
            hasReminder: hasReminder,
            reminderValue: reminderValue,
            reminderUnit: reminderUnit,
            projectionEnabled:
                originalIncome?.recurrenceRule?.projectionEnabled ?? true,
            ownerType: ownerType,
            privacyScope: privacyScope,
            householdId: householdId,
            payerUserId: payerUserId,
            accountId: accountId,
          ).copyWith(
            id: expenseId,
            providerRecurring: originalIncome?.providerRecurring ?? false,
            // Still split, unless it leaves the Space.
            splitGroupId: originalIncome?.householdId == householdId
                ? originalIncome?.splitGroupId
                : null,
          );
      mutationMetadata = buildTransactionMutationMetadataForRecord(
        clientRecordId: expenseId,
        operation: 'update_recurring_income',
      );
      lazyOptimisticHandle = ref
          .read(recurringSeriesOptimisticProvider.notifier)
          .upsert(
            mutationId: mutationMetadata.clientMutationId,
            transaction: optimisticIncome,
            sourceHouseholdId: originalScopeKey,
          );
      final requestBody = <String, dynamic>{
        ...mutationMetadata.toRequestJson(),
        'userId': userId,
        'expenseId': expenseId,
        'updates': updatesIncome,
        if (householdId != null) 'householdId': householdId,
        'clientTimezoneOffsetMinutes': DateTime.now().timeZoneOffset.inMinutes,
      };
      if (householdId != null &&
          customSplitType != null &&
          customSplits != null &&
          customSplits.isNotEmpty) {
        final splitsPayload = {
          'splitType': customSplitType.name,
          'memberSplits': customSplits.map((split) {
            final memberData = <String, dynamic>{'userId': split.member.userId};
            switch (customSplitType) {
              case SplitType.amount:
                memberData['amount'] = split.amount;
                break;
              case SplitType.percentage:
                memberData['percentage'] = split.percentage;
                break;
              case SplitType.shares:
                memberData['shares'] = split.shares;
                break;
              case SplitType.equal:
                break;
            }
            return memberData;
          }).toList(),
        };
        if (createSplitGroup ||
            previousHouseholdId == null ||
            previousHouseholdId != householdId) {
          requestBody['customSplits'] = splitsPayload;
        } else {
          requestBody['splitUpdate'] = splitsPayload;
          requestBody['reSplitRequested'] = reSplitRequested;
        }
      }
      if (householdId != null && payerUserId?.isNotEmpty == true) {
        requestBody['payerUserId'] = payerUserId;
      }
      try {
        if (originalScopeKey != householdId) {
          ref
              .read(recurringTransactionsProvider(originalScopeKey).notifier)
              .removeRecurring(expenseId);
        }
        ref
            .read(recurringTransactionsProvider(householdId).notifier)
            .replaceRecurring(expenseId, optimisticIncome);
        if (originalIncome != null) {
          final database = await ref.read(localDatabaseProvider.future);
          localDatabase = database;
          await database.writeOptimisticTransactionUpdate(
            originalEntry: _expenseEntryFromRecurringTransaction(
              originalIncome,
              userId,
            ),
            updatedEntry: _expenseEntryFromRecurringTransaction(
              optimisticIncome,
              userId,
            ),
            clientMutationId: mutationMetadata.clientMutationId,
            payload: {
              ...mutationMetadata.toRequestJson(),
              'userId': userId,
              'expenseId': expenseId,
              'updates': updatesIncome,
              'extraBody': {
                if (householdId != null) 'householdId': householdId,
                if (requestBody.containsKey('customSplits'))
                  'customSplits': requestBody['customSplits'],
                if (requestBody.containsKey('splitUpdate'))
                  'splitUpdate': requestBody['splitUpdate'],
                if (requestBody.containsKey('reSplitRequested'))
                  'reSplitRequested': requestBody['reSplitRequested'],
                if (requestBody.containsKey('payerUserId'))
                  'payerUserId': requestBody['payerUserId'],
              },
            },
          );
          _publishRecurringMutation(ref);
        }
      } catch (_) {}

      // Sent now, this edit would be overwritten by an earlier one still in
      // the outbox, which sends both in order.
      if (await localDatabase?.mutationWaitsForEarlierWrite(
            mutationMetadata.clientMutationId,
          ) ==
          true) {
        unawaited(drainMobileOutbox(ref).catchError((Object _) => 0));
        state = AsyncValue.data(optimisticIncome);
        ref.invalidate(pocketsProvider);
        return optimisticIncome;
      }

      final response = await supabase.functions.invoke(
        'update-expense',
        body: requestBody,
      );

      if (response.data['success'] == true) {
        final updatedIncome = RecurringTransaction.fromJson(
          response.data['data'] as Map<String, dynamic>,
        );
        committedTransaction = updatedIncome;
        backendCommitted = true;
        final lazyHandle = lazyOptimisticHandle;
        ref
            .read(recurringSeriesOptimisticProvider.notifier)
            .commit(lazyHandle, canonicalTransaction: updatedIncome);
        ref.read(recurringReadRefreshSignalProvider.notifier).state += 1;
        await localDatabase?.markOptimisticTransactionUpdateSynced(
          entry: _expenseEntryFromRecurringTransaction(updatedIncome, userId),
          clientMutationId: mutationMetadata.clientMutationId,
        );
        state = AsyncValue.data(updatedIncome);
        ref
            .read(
              recurringTransactionsProvider(updatedIncome.householdId).notifier,
            )
            .updateRecurring(updatedIncome);

        // Force refresh the list provider to show the updated transaction
        // Don't use optimistic update as we'll invalidate in the sheet

        return updatedIncome;
      } else {
        if (localDatabase != null && originalIncome != null) {
          await localDatabase.rollbackOptimisticTransactionUpdate(
            originalEntry: _expenseEntryFromRecurringTransaction(
              originalIncome,
              userId,
            ),
            clientMutationId: mutationMetadata.clientMutationId,
            error: response.data,
          );
          await reconcileRefusedTransactionEdits(
            ref,
            localDatabase,
            ownerId: userId,
            ids: [expenseId],
          );
        }
        rollbackOptimisticIncome();
        final errorPayload = _buildFunctionErrorPayload(
          response.data,
          fallback: 'Failed to update recurring income',
        );
        state = AsyncValue.error(errorPayload, StackTrace.current);
        return null;
      }
    } catch (e, st) {
      if (backendCommitted && committedTransaction != null) {
        try {
          ref
              .read(recurringTransactionsProvider(householdId).notifier)
              .updateRecurring(committedTransaction);
          ref.invalidate(pocketsProvider);
        } catch (refreshError) {}
        state = AsyncValue.data(committedTransaction);
        return committedTransaction;
      }
      if (localDatabase != null && _shouldKeepQueuedLocalMutation(e)) {
        final queued = ref
            .read(recurringTransactionsProvider(householdId))
            .data
            .valueOrNull
            ?.where((transaction) => transaction.id == expenseId)
            .firstOrNull;
        if (queued != null) {
          state = AsyncValue.data(queued);
          ref.invalidate(pocketsProvider);
          return queued;
        }
      }
      if (localDatabase != null &&
          originalIncome != null &&
          mutationMetadata != null) {
        await localDatabase.rollbackOptimisticTransactionUpdate(
          originalEntry: _expenseEntryFromRecurringTransaction(
            originalIncome,
            userId,
          ),
          clientMutationId: mutationMetadata.clientMutationId,
          error: e,
        );
        await reconcileRefusedTransactionEdits(
          ref,
          localDatabase,
          ownerId: userId,
          ids: [expenseId],
        );
      }
      rollbackOptimisticIncome();
      state = AsyncValue.error(e, st);
      return null;
    }
  }

  void reset() {
    state = const AsyncValue.data(null);
  }

  Map<String, dynamic> _buildFunctionErrorPayload(
    dynamic responseData, {
    required String fallback,
  }) {
    if (responseData is Map<String, dynamic>) {
      final rawError = responseData['error'] ?? responseData['message'];
      final errorText = rawError is String && rawError.trim().isNotEmpty
          ? rawError.trim()
          : fallback;
      return {
        'error': errorText,
        'code': responseData['code']?.toString(),
        'status': responseData['status'],
      };
    }

    return {'error': fallback, 'code': 'SERVER_ERROR'};
  }

  Future<MonekoDatabase?> _queueRecurringCreate({
    required RecurringTransaction optimisticTransaction,
    required TransactionMutationMetadata mutationMetadata,
    required String functionName,
    required Map<String, dynamic> requestBody,
    required String fallbackUserId,
  }) async {
    try {
      final database = await ref.read(localDatabaseProvider.future);
      await database.writeOptimisticTransaction(
        entry: _expenseEntryFromRecurringTransaction(
          optimisticTransaction,
          fallbackUserId,
        ),
        clientMutationId: mutationMetadata.clientMutationId,
        operation: 'create',
        payload: {
          ...mutationMetadata.toRequestJson(),
          'transaction': _expenseEntryFromRecurringTransaction(
            optimisticTransaction,
            fallbackUserId,
          ).toJson(),
          'functionName': functionName,
          'requestBody': requestBody,
        },
      );
      return database;
    } catch (error) {
      return null;
    }
  }
}

bool _shouldKeepQueuedLocalMutation(Object error) {
  return ErrorHandler.isRetryable(error);
}

// ============================================================================
// UI STATE PROVIDERS
// ============================================================================

/// Index into `RecurringClassification.values`; the page opens on All (0).
final selectedRecurringTabProvider = StateProvider<int>((ref) => 0);

void _showPreviewToast() {
  final ctx = rootNavigatorKey.currentContext;
  if (ctx == null || !ctx.mounted) return;
  AppToast.info(
    ctx,
    'Preview mode is read-only. Create an account to save recurring changes.',
  );
}

const Object _unchangedRecurringAccount = Object();

/// Local projection of an edited series until the server reconciles it. A
/// conversion, or a change of amount, currency, category (the Pocket of a
/// projected slot), wallet or type, keeps the slots already due on the
/// previous terms, mirroring the boundary the server records at the owner's
/// due cutoff. Omitted values are unchanged.
@visibleForTesting
RecurrenceRule optimisticRecurringSeriesRule({
  required RecurringTransaction? original,
  required Map<String, dynamic> rule,
  required DateTime now,
  double? amount,
  String? currency,
  String? category,
  String? type,
  Object? accountId = _unchangedRecurringAccount,
}) {
  final previous = original?.recurrenceRule;
  final terms = [...?previous?.effectiveTerms];
  // An omitted is_reminder keeps the current type.
  final isConversion =
      previous != null &&
      rule.containsKey('is_reminder') &&
      previous.isReminder != (rule['is_reminder'] == true);
  final changesTerms =
      original != null &&
      !original.providerRecurring &&
      ((amount != null &&
              (amount * 100).round() != (original.amount * 100).round()) ||
          (currency != null &&
              currency.toUpperCase() != original.currency.toUpperCase()) ||
          (category != null && category != original.category) ||
          (type != null && type != original.type) ||
          (!identical(accountId, _unchangedRecurringAccount) &&
              accountId != original.accountId));
  if (original != null && previous != null && (isConversion || changesTerms)) {
    final dueTime = previous.dueTime?.split(':');
    final dueMinutes = dueTime == null || dueTime.length < 2
        ? 0
        : (int.tryParse(dueTime[0]) ?? 0) * 60 +
              (int.tryParse(dueTime[1]) ?? 0);
    final cutoff = DateTime(
      now.year,
      now.month,
      now.day - (now.hour * 60 + now.minute < dueMinutes ? 1 : 0),
    );
    final through = previous.latestSlotOnOrBefore(cutoff);
    final lastBoundary = terms.isEmpty ? null : terms.last.throughDate;
    if (through != null &&
        (lastBoundary == null || through.isAfter(lastBoundary))) {
      terms.add(
        RecurringEffectiveTerms(
          throughDate: through,
          amountCents: (original.amount * 100).round(),
          currency: original.currency,
          category: original.category,
          accountId: original.accountId,
          description: original.description,
          analyticsClass: original.analyticsClass,
          analyticsIsFinal: original.analyticsIsFinal,
          analyticsSpendingMultiplier: original.analyticsSpendingMultiplier,
          analyticsCountsTowardIncome: original.analyticsCountsTowardIncome,
          rule: RecurrenceRule.fromJson(
            previous.toJson()
              ..remove('effective_terms')
              ..remove('has_dated_terms'),
          ),
        ),
      );
    }
  }
  return RecurrenceRule.fromJson({
    ...rule,
    if (previous?.isReminder == true && !rule.containsKey('is_reminder'))
      'is_reminder': true,
    if (previous?.stoppedAt case final stopped?)
      'stopped_at': stopped.toUtc().toIso8601String(),
    if (previous?.occurrenceCount != null &&
        !rule.containsKey('occurrence_count'))
      'occurrence_count': previous!.occurrenceCount,
    if (terms.isNotEmpty) 'has_dated_terms': true,
    if (terms.isNotEmpty)
      'effective_terms': terms.map((term) => term.toJson()).toList(),
  });
}
