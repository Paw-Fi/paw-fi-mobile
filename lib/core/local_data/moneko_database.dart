import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:moneko/core/monitoring/performance_trace.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/models/transaction_update_projection.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

part 'moneko_database_category_learning.dart';
part 'moneko_database_import_lookup.dart';
part 'moneko_database_sync_scopes.dart';
part 'moneko_database_waiting_files.dart';

const String localSyncStatusSynced = 'synced';
const String localSyncStatusLocal = 'local';
const String localSyncStatusFailed = 'failed';
const String localMutationStatusQueued = 'queued';
const String localMutationStatusSyncing = 'syncing';
const String localMutationStatusFailed = 'failed';
const String localMutationStatusSynced = 'synced';
const String localMutationStatusCancelled = 'cancelled';
const String localMutationStatusNeedsReview = 'needs_review';

/// Rows of one file import batch, held for review and then sent together.
const String importBatchEntityType = 'import_batch';

const String localHouseholdSettlementMutationEntityType =
    'household_settlement';
const String localHouseholdSettlementMutationOperation =
    'settle_household_balance_v2';
const String localRecurringOccurrenceConfirmationMutationOperation =
    'confirm_recurring_occurrence';

/// The ID a wallet created on this device carries until `save-wallet` stores
/// it. The server refuses it, so no queued write may send it.
const String localWalletIdPrefix = 'optimistic-wallet-';

/// The ID a recurring series created on this device carries until its save is
/// stored.
const String localRecurringSeriesIdPrefix = 'optimistic-recurring-';

/// The ID a transfer created on this device carries until
/// `create-wallet-transfer` stores it. The server refuses it.
const String localWalletTransferIdPrefix = 'optimistic-transfer-';

/// Code of a queued transfer change refused on this device because it names
/// a transfer created here whose stored ID cannot be found.
const String localWalletTransferNotStoredCode = 'LOCAL_TRANSFER_NOT_STORED';

/// Code of a queued write refused on this device because it names a wallet
/// created here whose create the server refused.
const String localWalletNotCreatedCode = 'LOCAL_WALLET_NOT_CREATED';

/// Whether a queued write naming wallets created on this device can be sent:
/// [ready] with their stored IDs, [pending] while a create is still queued,
/// [refused] when a create was refused and the write can never be stored.
enum LocalWalletReferenceStatus { ready, pending, refused }

bool _isTransactionUpdateOperation(String operation) =>
    operation == 'update_transaction' ||
    operation == 'batch_update_transaction' ||
    operation == 'update_recurring_occurrence' ||
    operation == 'skip_recurring_occurrence';

/// Operations whose cancellation restores the rows they hid. A refused delete
/// left its rows on the server; the restored copies are then checked against
/// it like a refused edit (`reconcileRefusedTransactionEdits`).
bool _isTransactionDeleteOperation(String operation) =>
    operation == 'unconfirm_recurring_occurrence' ||
    operation == 'delete_recurring_template' ||
    operation == 'delete_transaction';

// 16: transactions sync by server revision. The upgrade drops every copy held
// on behalf of other people, so nothing a member restricted stays on a device.
// 18: who decided what a bank payment is, whether it is pending, and whether
// the user had recorded it as well.
const int _localDatabaseSchemaVersion = 18;
const Duration localMutationSyncLease = Duration(minutes: 10);

/// In an AI input's payload: the destinations a financial reset marked as
/// completed without anything having been written for them.
const aiInputClearedDestinationsKey = 'clearedDestinations';

/// Deletes what the server stored for a save that was cancelled on this
/// device before any reply confirmed it (see
/// [MonekoDatabase.cancelQueuedOptimisticTransactions]).
const localUnconfirmedSaveDeleteOperation = 'delete_unconfirmed_transaction';

String localScopeKey({required String userId, required String? householdId}) {
  final trimmedHouseholdId = householdId?.trim();
  if (trimmedHouseholdId != null && trimmedHouseholdId.isNotEmpty) {
    return 'household:$trimmedHouseholdId';
  }
  return '$userId:personal';
}

DateTime localMonthBucket(DateTime value) => DateTime(value.year, value.month);

class MonthlySummary {
  const MonthlySummary({
    required this.scopeKey,
    required this.month,
    required this.currency,
    required this.incomeCents,
    required this.expenseCents,
    required this.transactionCount,
    required this.updatedAt,
  });

  final String scopeKey;
  final DateTime month;
  final String currency;
  final int incomeCents;
  final int expenseCents;
  final int transactionCount;
  final DateTime updatedAt;
}

class LocalTransactionFeedCursor {
  const LocalTransactionFeedCursor({
    required this.date,
    required this.createdAt,
    required this.id,
  });

  final DateTime date;
  final DateTime createdAt;
  final String id;
}

class LocalTransactionsFeedQuery {
  const LocalTransactionsFeedQuery({
    required this.userId,
    required this.householdId,
    this.currency,
    this.currencies,
    this.category,
    this.categories,
    this.accountId,
    this.includeUnassignedAccount = false,
    this.type = 'all',
    this.searchQuery,
    this.startDate,
    this.endDate,
    this.pageSize = 60,
    this.cursor,
    this.intervalGranularity = 'yearly',
  });

  final String userId;
  final String? householdId;
  final String? currency;
  final List<String>? currencies;
  final String? category;
  final List<String>? categories;
  final String? accountId;
  final bool includeUnassignedAccount;
  final String type;
  final String? searchQuery;
  final DateTime? startDate;
  final DateTime? endDate;
  final int pageSize;
  final LocalTransactionFeedCursor? cursor;
  final String intervalGranularity;

  LocalTransactionsFeedQuery copyWith({
    LocalTransactionFeedCursor? cursor,
    int? pageSize,
  }) {
    return LocalTransactionsFeedQuery(
      userId: userId,
      householdId: householdId,
      currency: currency,
      currencies: currencies,
      category: category,
      categories: categories,
      accountId: accountId,
      includeUnassignedAccount: includeUnassignedAccount,
      type: type,
      searchQuery: searchQuery,
      startDate: startDate,
      endDate: endDate,
      pageSize: pageSize ?? this.pageSize,
      cursor: cursor ?? this.cursor,
      intervalGranularity: intervalGranularity,
    );
  }
}

class LocalTransactionsFeedPage {
  const LocalTransactionsFeedPage({
    required this.items,
    required this.hasMore,
    required this.nextCursor,
  });

  final List<ExpenseEntry> items;
  final bool hasMore;
  final LocalTransactionFeedCursor? nextCursor;
}

class LocalTransactionCategorySummary {
  const LocalTransactionCategorySummary({
    required this.category,
    required this.amountCents,
    required this.transactionCount,
  });

  final String category;
  final int amountCents;
  final int transactionCount;
}

class LocalTransactionCurrencyCategorySummary {
  const LocalTransactionCurrencyCategorySummary({
    required this.category,
    required this.currency,
    required this.amountCents,
    required this.transactionCount,
  });

  final String category;
  final String currency;
  final int amountCents;
  final int transactionCount;
}

class LocalTransactionCurrencyPeriodTotal {
  const LocalTransactionCurrencyPeriodTotal({
    required this.bucketStart,
    required this.currency,
    required this.amountCents,
  });

  final DateTime bucketStart;
  final String currency;
  final int amountCents;
}

class LocalTransactionCurrencyTypeTotal {
  const LocalTransactionCurrencyTypeTotal({
    required this.currency,
    required this.expenseTotalCents,
    required this.incomeTotalCents,
    required this.transactionCount,
  });

  final String currency;
  final int expenseTotalCents;
  final int incomeTotalCents;
  final int transactionCount;
}

class LocalTransactionsFeedSummary {
  const LocalTransactionsFeedSummary({
    required this.transactionCount,
    required this.expenseTotalCents,
    required this.incomeTotalCents,
    required this.hasMultipleCurrencies,
    required this.categorySummaries,
    required this.yearlyPeriodTotalsCents,
    required this.periodTotalsCents,
    this.currencyCategorySummaries =
        const <LocalTransactionCurrencyCategorySummary>[],
    this.currencyYearlyPeriodTotals =
        const <LocalTransactionCurrencyPeriodTotal>[],
    this.currencyPeriodTotals = const <LocalTransactionCurrencyPeriodTotal>[],
    this.currencyTypeTotals = const <LocalTransactionCurrencyTypeTotal>[],
  });

  final int transactionCount;
  final int expenseTotalCents;
  final int incomeTotalCents;
  final bool hasMultipleCurrencies;
  final List<LocalTransactionCategorySummary> categorySummaries;
  final Map<DateTime, int> yearlyPeriodTotalsCents;
  final Map<DateTime, int> periodTotalsCents;
  final List<LocalTransactionCurrencyCategorySummary> currencyCategorySummaries;
  final List<LocalTransactionCurrencyPeriodTotal> currencyYearlyPeriodTotals;
  final List<LocalTransactionCurrencyPeriodTotal> currencyPeriodTotals;
  final List<LocalTransactionCurrencyTypeTotal> currencyTypeTotals;
}

class LocalMutationOutboxData {
  const LocalMutationOutboxData({
    required this.id,
    required this.clientMutationId,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.payloadJson,
    required this.createdAt,
    required this.updatedAt,
    required this.attemptCount,
    required this.status,
    required this.lastError,
    required this.retryAfter,
  });

  final int id;
  final String clientMutationId;
  final String entityType;
  final String entityId;
  final String operation;
  final String payloadJson;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int attemptCount;
  final String status;
  final String? lastError;
  final DateTime? retryAfter;
}

/// A durable local transaction mutation that prevents household settlement
/// until the server can authoritatively calculate the post-mutation balance.
class LocalHouseholdTransactionMutationBlocker {
  const LocalHouseholdTransactionMutationBlocker({
    required this.source,
    required this.entityId,
    required this.clientMutationId,
    required this.operation,
    required this.status,
    this.attemptCount,
    this.lastError,
    this.retryAfter,
  });

  final String source;
  final String entityId;
  final String clientMutationId;
  final String operation;
  final String status;
  final int? attemptCount;
  final String? lastError;
  final DateTime? retryAfter;
}

/// A Space queues one settlement at a time: each one changes the balances the
/// next one is checked against.
class SettlementWaitsForPaymentError extends StateError {
  SettlementWaitsForPaymentError()
    : super(
        'Another settlement attempt is still unresolved for this household',
      );
}

/// See [MonekoDatabase.getSettlementsWithoutOwner].
typedef SettlementWithoutOwner = ({
  String clientMutationId,
  DateTime recordedAt,
});

class LocalHouseholdSettlementMutationPayload {
  const LocalHouseholdSettlementMutationPayload._({
    required this.householdId,
    required this.memberUserId,
    required this.mode,
    required this.amountCents,
    required this.currency,
    required this.note,
    required this.expectedSnapshotToken,
    required this.clientMutationId,
    required this.userId,
  });

  /// [userId]: who recorded the payment. Null only in a record stored before
  /// settlements named their owner.
  factory LocalHouseholdSettlementMutationPayload({
    String? userId,
    required String householdId,
    required String memberUserId,
    required String mode,
    required int amountCents,
    required String currency,
    required String? note,
    required String expectedSnapshotToken,
    required String clientMutationId,
  }) {
    final normalizedHouseholdId = householdId.trim();
    final normalizedMemberUserId = memberUserId.trim();
    final normalizedMode = mode.trim().toLowerCase();
    final normalizedCurrency = currency.trim().toUpperCase();
    final normalizedNote = note?.trim();
    final normalizedSnapshotToken = expectedSnapshotToken.trim();
    final normalizedClientMutationId = clientMutationId.trim();

    if (normalizedHouseholdId.isEmpty) {
      throw ArgumentError.value(householdId, 'householdId', 'is required');
    }
    if (normalizedMemberUserId.isEmpty) {
      throw ArgumentError.value(memberUserId, 'memberUserId', 'is required');
    }
    if (!const {'to_member', 'from_member', 'both'}.contains(normalizedMode)) {
      throw ArgumentError.value(mode, 'mode', 'is invalid');
    }
    if (amountCents <= 0) {
      throw ArgumentError.value(amountCents, 'amountCents', 'must be > 0');
    }
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(normalizedCurrency)) {
      throw ArgumentError.value(
        currency,
        'currency',
        'must be a three-letter currency code',
      );
    }
    if (!RegExp(r'^v1:[0-9a-f]{64}$').hasMatch(normalizedSnapshotToken)) {
      throw ArgumentError.value(
        expectedSnapshotToken,
        'expectedSnapshotToken',
        'must be a V1 SHA-256 settlement snapshot token',
      );
    }
    if (normalizedClientMutationId.isEmpty ||
        normalizedClientMutationId.length > 200) {
      throw ArgumentError.value(
        clientMutationId,
        'clientMutationId',
        'must contain between 1 and 200 characters',
      );
    }

    return LocalHouseholdSettlementMutationPayload._(
      householdId: normalizedHouseholdId,
      memberUserId: normalizedMemberUserId,
      mode: normalizedMode,
      amountCents: amountCents,
      currency: normalizedCurrency,
      note: normalizedNote == null || normalizedNote.isEmpty
          ? null
          : normalizedNote,
      expectedSnapshotToken: normalizedSnapshotToken,
      clientMutationId: normalizedClientMutationId,
      userId: userId == null || userId.trim().isEmpty ? null : userId.trim(),
    );
  }

  factory LocalHouseholdSettlementMutationPayload.fromJson(
    Map<String, dynamic> json,
  ) {
    final amountCents = json['amountCents'];
    if (amountCents is! int) {
      throw const FormatException('Settlement amountCents must be an integer');
    }
    if (!json.containsKey('note')) {
      throw const FormatException('Settlement note field is required');
    }
    return LocalHouseholdSettlementMutationPayload(
      householdId: json['householdId']?.toString() ?? '',
      memberUserId: json['memberUserId']?.toString() ?? '',
      mode: json['mode']?.toString() ?? '',
      amountCents: amountCents,
      currency: json['currency']?.toString() ?? '',
      note: json['note']?.toString(),
      expectedSnapshotToken: json['expectedSnapshotToken']?.toString() ?? '',
      clientMutationId: json['clientMutationId']?.toString() ?? '',
      userId: json['userId']?.toString(),
    );
  }

  final String? userId;
  final String householdId;
  final String memberUserId;
  final String mode;
  final int amountCents;
  final String currency;
  final String? note;
  final String expectedSnapshotToken;
  final String clientMutationId;

  Map<String, dynamic> toJson() => <String, dynamic>{
    if (userId != null) 'userId': userId,
    'householdId': householdId,
    'memberUserId': memberUserId,
    'mode': mode,
    'amountCents': amountCents,
    'currency': currency,
    'note': note,
    'expectedSnapshotToken': expectedSnapshotToken,
    'clientMutationId': clientMutationId,
  };
}

bool isDurableHouseholdSettlementMutation(LocalMutationOutboxData mutation) =>
    mutation.entityType == localHouseholdSettlementMutationEntityType &&
    mutation.operation == localHouseholdSettlementMutationOperation;

class LocalCategoryRemapPreference {
  const LocalCategoryRemapPreference({
    required this.userId,
    required this.transactionType,
    required this.fromCategory,
    required this.toCategory,
    required this.useCount,
    required this.lastUsedAt,
    this.held = false,
  });

  final String userId;
  final String transactionType;
  final String fromCategory;
  final String toCategory;
  final int useCount;
  final DateTime lastUsedAt;

  /// A held rule is stored but never applied until the user activates it.
  final bool held;
}

class LocalJsonCacheEntry {
  const LocalJsonCacheEntry({required this.payload, required this.cachedAt});

  final Map<String, dynamic> payload;
  final DateTime cachedAt;
}

const localHouseholdSettlementAcknowledgementNamespace =
    'household_settlement_acknowledgements';

class LocalRecurringMutationOverlay {
  const LocalRecurringMutationOverlay({
    required this.upserts,
    required this.deletedIds,
  });

  final List<ExpenseEntry> upserts;
  final Set<String> deletedIds;
}

/// Payload field of a transaction delete: the scheduled slots of confirmed
/// recurring payments among the deleted rows, unpaid again from then on.
const String localReopenedRecurringSlotsField = 'reopenedRecurringSlots';

/// A slot made unpaid by deleting its payment (see
/// [MonekoDatabase.reopenedRecurringSlots]).
class LocalReopenedRecurringSlot {
  const LocalReopenedRecurringSlot({
    required this.recurringId,
    required this.date,
    required this.amountCents,
    this.isConfirmed = false,
    this.isPaidAgain = false,
  });

  final String recurringId;
  final DateTime date;

  /// What the deleted payment had recorded.
  final int amountCents;

  /// The server has the delete; only older answers still show the payment.
  final bool isConfirmed;

  /// A later payment or skip of the slot is queued or sent: it is not open,
  /// but answers from before the delete still count the deleted payment.
  final bool isPaidAgain;

  Map<String, dynamic> toJson() => {
    'recurringId': recurringId,
    'date': _dateOnly(date),
    'amountCents': amountCents,
  };

  static LocalReopenedRecurringSlot? tryParse(Object? json) {
    if (json is! Map) return null;
    final date = DateTime.tryParse(json['date']?.toString() ?? '');
    final recurringId = json['recurringId'];
    final amountCents = json['amountCents'];
    if (date == null || recurringId is! String || amountCents is! int) {
      return null;
    }
    return LocalReopenedRecurringSlot(
      recurringId: recurringId,
      date: date,
      amountCents: amountCents,
    );
  }
}

/// Columns written by a transaction upsert, in bind order.
const List<String> _transactionUpsertColumns = <String>[
  'id',
  'user_id',
  'contact_id',
  'household_id',
  'scope_key',
  'date',
  'amount_cents',
  'currency',
  'category',
  'created_at',
  'updated_at',
  'local_updated_at',
  'raw_text',
  'merchant',
  'breakdown_json',
  'receipt_image_url',
  'local_receipt_image_path',
  'shared_member_ids_json',
  'split_group_id',
  'parent_recurring_id',
  'scheduled_occurrence_date',
  'recurring_confirmed_at',
  'recurring_confirmation_source',
  'bank_account_id',
  'wallet_id',
  'account_name',
  'account_icon',
  'account_color',
  'type',
  'analytics_class',
  'analytics_is_final',
  'analytics_spending_multiplier',
  'analytics_counts_toward_income',
  'is_recurring',
  'provider_recurring',
  'recurrence_rule_json',
  'client_record_id',
  'client_mutation_id',
  'idempotency_key',
  'sync_status',
  'merchant_id',
  'merchant_domain',
  'merchant_logo_url',
  'merchant_structured_name',
  'transfer_time',
  'category_icon_key',
  'transfer_fee_transfer_id',
  'provider_pending',
  'classification_source',
  'has_bank_match',
];

/// Columns whose stored value is not simply the incoming one.
const Map<String, String> _transactionUpsertExpressions = <String, String>{
  'merchant_domain':
      'CASE WHEN excluded.merchant_id IS NOT NULL AND excluded.merchant_id = local_transactions.merchant_id AND excluded.merchant_domain IS NULL THEN local_transactions.merchant_domain ELSE excluded.merchant_domain END',
  'merchant_logo_url':
      'CASE WHEN excluded.merchant_id IS NOT NULL AND excluded.merchant_id = local_transactions.merchant_id AND excluded.merchant_logo_url IS NULL THEN local_transactions.merchant_logo_url ELSE excluded.merchant_logo_url END',
  'merchant_structured_name':
      'CASE WHEN excluded.merchant_id IS NOT NULL AND excluded.merchant_id = local_transactions.merchant_id AND excluded.merchant_structured_name IS NULL THEN local_transactions.merchant_structured_name ELSE excluded.merchant_structured_name END',
  // Only the sync always carries the link, so only the sync can remove it.
  'parent_recurring_id':
      'CASE WHEN excluded.server_revision IS NOT NULL THEN excluded.parent_recurring_id ELSE COALESCE( excluded.parent_recurring_id, local_transactions.parent_recurring_id ) END',
  'scheduled_occurrence_date':
      'CASE WHEN excluded.server_revision IS NOT NULL THEN excluded.scheduled_occurrence_date ELSE COALESCE( excluded.scheduled_occurrence_date, local_transactions.scheduled_occurrence_date ) END',
  'recurring_confirmed_at':
      'CASE WHEN excluded.server_revision IS NOT NULL THEN excluded.recurring_confirmed_at ELSE COALESCE( excluded.recurring_confirmed_at, local_transactions.recurring_confirmed_at ) END',
  'recurring_confirmation_source':
      'CASE WHEN excluded.server_revision IS NOT NULL THEN excluded.recurring_confirmation_source ELSE COALESCE( excluded.recurring_confirmation_source, local_transactions.recurring_confirmation_source ) END',
  'recurrence_rule_json':
      'CASE WHEN excluded.recurrence_rule_json IS NOT NULL THEN excluded.recurrence_rule_json WHEN excluded.is_recurring = 1 THEN local_transactions.recurrence_rule_json ELSE NULL END',
  'client_record_id':
      'COALESCE( excluded.client_record_id, local_transactions.client_record_id )',
  'client_mutation_id':
      'COALESCE( excluded.client_mutation_id, local_transactions.client_mutation_id )',
  'idempotency_key':
      'COALESCE( excluded.idempotency_key, local_transactions.idempotency_key )',
  // Only the sync always says these; a save reply can leave them out.
  'provider_pending':
      'COALESCE( excluded.provider_pending, local_transactions.provider_pending )',
  'classification_source':
      'COALESCE( excluded.classification_source, local_transactions.classification_source )',
  'has_bank_match':
      'COALESCE( excluded.has_bank_match, local_transactions.has_bank_match )',
};

String _transactionUpsertExpression(String column) =>
    _transactionUpsertExpressions[column] ?? 'excluded.$column';

final String _transactionUpsertAssignments = _transactionUpsertColumns
    .where((column) => column != 'id')
    .map((column) => '$column = ${_transactionUpsertExpression(column)}')
    .join(',\n        ');

/// True when the incoming row would change a stored value. `local_updated_at`
/// records the write itself and is not part of the comparison.
final String _transactionUpsertChangesRow = _transactionUpsertColumns
    .where((column) => column != 'id' && column != 'local_updated_at')
    .map(
      (column) =>
          'local_transactions.$column IS NOT '
          '(${_transactionUpsertExpression(column)})',
    )
    .join('\n          OR ');

/// A local write, applied unconditionally.
final String _localTransactionUpsertSql =
    '''
      INSERT INTO local_transactions (
        ${_transactionUpsertColumns.join(', ')}
      ) VALUES (${List.filled(_transactionUpsertColumns.length, '?').join(', ')})
      ON CONFLICT(id) DO UPDATE SET
        $_transactionUpsertAssignments
      ''';

/// Whether a server row may replace the stored one.
///
/// A row the sync delivered carries a server revision, and only a copy with
/// an equal or higher revision replaces it. A copy without one comes from a
/// read that is not the sync (a recurring list, a lookup by id, a wallet
/// refresh): it may be filtered, shaped differently or older, and the sync
/// brings any newer version anyway. Save replies use the local write path and
/// record the revision they carry. Between two rows without revisions the last-modified
/// times decide.
String _remoteRowIsNotOlder({
  required String revision,
  required String updatedAt,
}) =>
    '''CASE
          WHEN local_transactions.server_revision IS NOT NULL
            THEN $revision IS NOT NULL
              AND $revision >= local_transactions.server_revision
          ELSE $updatedAt IS NULL OR local_transactions.updated_at IS NULL
            OR rtrim($updatedAt, 'Z') >= rtrim(local_transactions.updated_at, 'Z')
        END''';

/// A confirmed server row. It never replaces a row with a pending local change
/// or a pending local delete, never moves a row back to an older server
/// version, and leaves an identical row untouched. The last parameter is the
/// row's server revision; see [_remoteRowIsNotOlder].
final String _remoteTransactionUpsertSql =
    '''
      INSERT INTO local_transactions (
        ${_transactionUpsertColumns.join(', ')}, server_revision
      )
      SELECT ${List.generate(_transactionUpsertColumns.length + 1, (index) => '?${index + 1}').join(', ')}
      WHERE NOT EXISTS (
        SELECT 1
        FROM local_transaction_tombstones
        WHERE transaction_id = ?1
          AND status IN (
            '$localMutationStatusQueued', '$localMutationStatusFailed',
            '$localMutationStatusSyncing', '$localMutationStatusSynced'
          )
          OR transaction_id = ?1
          AND status LIKE '$_droppedTombstonePrefix%'
          AND COALESCE(?${_transactionUpsertColumns.length + 1}, 0)
            <= CAST(substr(status, ${_droppedTombstonePrefix.length + 1}) AS INTEGER)
      )
      ON CONFLICT(id) DO UPDATE SET
        $_transactionUpsertAssignments,
        server_revision = excluded.server_revision
      WHERE local_transactions.sync_status != '$localSyncStatusLocal'
        AND ${_remoteRowIsNotOlder(revision: 'excluded.server_revision', updatedAt: 'excluded.updated_at')}
        AND (
          $_transactionUpsertChangesRow
        )
      ''';

/// Records the server revision of a row whose content already matches. It
/// runs only after [_remoteTransactionUpsertSql] wrote nothing, with the same
/// conditions, so it can only reach a row that is identical to the server's.
final String _remoteTransactionRevisionSql =
    '''
      UPDATE local_transactions
      SET server_revision = ?2
      WHERE id = ?1
        AND sync_status != '$localSyncStatusLocal'
        AND server_revision IS NOT ?2
        AND ${_remoteRowIsNotOlder(revision: '?2', updatedAt: '?3')}
      ''';

/// Records the revision a confirmed save reply carries, written through the
/// local path; see [_remoteRowIsNotOlder].
const String _confirmedTransactionRevisionSql = '''
      UPDATE local_transactions
      SET server_revision = ?2
      WHERE id = ?1
        AND (server_revision IS NULL OR server_revision < ?2)
      ''';

/// A queued create whose server reply has not been reconciled yet.
class _PendingCreateReceipt {
  const _PendingCreateReceipt({
    required this.entityId,
    required this.clientMutationId,
    required this.userId,
    required this.idempotencyKey,
  });

  final String entityId;
  final String clientMutationId;
  final String? userId;
  final String? idempotencyKey;
}

Map<String, dynamic>? _tryDecodeJsonObject(String value) {
  try {
    final decoded = jsonDecode(value);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  } catch (_) {
    return null;
  }
}

/// Status of a tombstone for a payment the server said it no longer has, with
/// the revision of the dropped copy. A newer server copy (a payment that came
/// back, such as one of a re-enabled bank account) replaces it; one from a
/// read without a revision may be older and does not.
const String _droppedTombstonePrefix = 'dropped:';

class MonekoDatabase {
  MonekoDatabase._(this._db) {
    // SQLite folds case for ASCII only. Category and search matching use this
    // instead, so text in any script compares the way the server compares it.
    _db.createFunction(
      functionName: 'moneko_fold',
      argumentCount: const AllowedArgumentCount(1),
      deterministic: true,
      function: (arguments) => (arguments[0] as String?)?.toLowerCase(),
    );
    _createSchema();
    _ensureLogoutJournal();
    // Deliberately outside clearAllLocalData: the fence must outlive purge.
    _db.execute('''CREATE TABLE IF NOT EXISTS financial_reset_jobs (
      owner TEXT PRIMARY KEY, job TEXT NOT NULL)''');
    _db.execute('''CREATE TRIGGER IF NOT EXISTS fence_reset_outbox
      BEFORE INSERT ON local_mutation_outbox WHEN EXISTS (
        SELECT 1 FROM financial_reset_jobs WHERE json_extract(job, '\$.status') IS NOT 'failed')
      BEGIN SELECT RAISE(ABORT, 'Financial reset in progress'); END''');
  }

  String? get activeResetOwner =>
      _db.select(
            '''SELECT owner FROM financial_reset_jobs
      WHERE json_extract(job, '\$.status') IS NOT 'failed' LIMIT 1''',
          ).firstOrNull?['owner']
          as String?;

  Map<String, dynamic>? resetJob(String owner) {
    final raw = _db.select(
      'SELECT job FROM financial_reset_jobs WHERE owner = ?',
      [owner],
    ).firstOrNull?['job'];
    return raw == null
        ? null
        : jsonDecode(raw as String) as Map<String, dynamic>;
  }

  void saveResetJob(String owner, Map<String, dynamic> job) {
    _db.execute(
      'INSERT OR REPLACE INTO financial_reset_jobs (owner, job) VALUES (?, ?)',
      [owner, jsonEncode(job)],
    );
  }

  void removeResetJob(String owner) {
    _db.execute('DELETE FROM financial_reset_jobs WHERE owner = ?', [owner]);
    final active = activeTransactionOwner;
    if (active != null && active.isNotEmpty) {
      restorePendingTransactionsAfterLogin(active);
    }
  }

  // Admission and registration are synchronous with journal writes. A reset
  // waits for the whole admitted drain, including local reconciliation.
  final _drains = <Future<int>>{};
  Future<int> runOutboxDrain(Future<int> Function() drain) async {
    if (activeResetOwner != null) return 0;
    final future = drain();
    _drains.add(future);
    try {
      return await future;
    } finally {
      _drains.remove(future);
    }
  }

  Future<void> waitForOutboxIdle() async {
    await Future.wait(_drains.toList());
  }

  factory MonekoDatabase.inMemory() => MonekoDatabase._(sqlite3.openInMemory());

  /// Opens a pre-existing SQLite database for migration coverage in tests.
  factory MonekoDatabase.fromExistingDatabaseForTesting(Database database) =>
      MonekoDatabase._(database);

  static Future<MonekoDatabase> openDefault() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    final dbPath = p.join(directory.path, 'moneko_local.sqlite');
    final database = MonekoDatabase._(sqlite3.open(dbPath));
    try {
      final documents = await getApplicationDocumentsDirectory();
      database._repointWaitingFiles([directory.path, documents.path]);
    } catch (error, stack) {
      // The waiting work itself is intact, and the next start tries again.
      developer.log(
        'Paths of waiting files were not checked',
        name: 'MonekoDatabase',
        error: error,
        stackTrace: stack,
      );
    }
    return database;
  }

  final Database _db;
  final Map<String, PreparedStatement> _statements = {};

  /// Hot statements are compiled once and reused for the life of the database.
  PreparedStatement _statement(String sql) =>
      _statements[sql] ??= _db.prepare(sql, persistent: true);

  int _transactionRevision = 0;

  /// Synchronous revision of committed writes, including canonical hydration.
  /// It is diagnostic/read-coordination metadata, never persisted authority.
  int get transactionRevision => _transactionRevision;
  final StreamController<void> _changes = StreamController<void>.broadcast();
  final StreamController<void> _transactionChanges =
      StreamController<void>.broadcast();
  final StreamController<void> _aiInputChanges =
      StreamController<void>.broadcast();
  final StreamController<void> _outboxAttemptChanges =
      StreamController<void>.broadcast();

  Stream<void> get aiInputChanges => _aiInputChanges.stream;

  /// Emits for failed attempts and AI child acknowledgements that change sync
  /// indicators without changing transaction data.
  Stream<void> get outboxAttemptChanges => _outboxAttemptChanges.stream;

  /// Emits after a committed local transaction change. Consumers use this to
  /// reconcile persisted transaction-derived snapshots without forcing a
  /// remote reload.
  Stream<void> get transactionChanges => _transactionChanges.stream;

  Future<void> close() async {
    await _changes.close();
    await _transactionChanges.close();
    await _aiInputChanges.close();
    await _outboxAttemptChanges.close();
    for (final statement in _statements.values) {
      statement.dispose();
    }
    _statements.clear();
    _db.dispose();
  }

  Future<LocalMutationOutboxData> enqueueAiInput({
    required String clientMutationId,
    required String entityId,
    required Map<String, dynamic> payload,
  }) async {
    _runInTransaction(() {
      _enqueueMutationRow(
        clientMutationId: clientMutationId,
        entityType: 'ai_input',
        entityId: entityId,
        operation: 'analyze_ai_input',
        payload: payload,
      );
      _db.execute(
        'UPDATE local_mutation_outbox SET status = ? WHERE client_mutation_id = ?',
        ['awaiting_ai', clientMutationId],
      );
    });
    final mutation = _mutationFromRow(
      _db.select(
        'SELECT * FROM local_mutation_outbox WHERE client_mutation_id = ?',
        [clientMutationId],
      ).single,
    );
    _aiInputChanges.add(null);
    return mutation;
  }

  Future<List<LocalMutationOutboxData>> getPendingAiInputs(
    String userId,
  ) async {
    final rows = _db.select(
      '''
      SELECT * FROM local_mutation_outbox
      WHERE entity_type = 'ai_input' AND operation = 'analyze_ai_input'
        AND status NOT IN (?, ?)
        AND json_valid(payload_json)
        AND json_extract(payload_json, '\$.userId') = ?
      ORDER BY julianday(created_at) ASC, id ASC
    ''',
      [localMutationStatusSynced, localMutationStatusCancelled, userId],
    );
    return rows.map(_mutationFromRow).toList(growable: false);
  }

  /// Read capture and child receipts in one SQLite snapshot. A synced capture
  /// means it was handed off locally, not that any transaction was saved.
  /// The transaction is a saved child's when there is one, otherwise one still
  /// being synced, so a handed-off entry can be described before it syncs.
  ///
  /// A settled capture is recent while it was added at or after
  /// [recentSince]: the later of when its transactions were handed off (the
  /// children's `created_at`) and when the server first confirmed them
  /// (`\$.syncedAt`, stamped once by [_markMutationStatus]). Neither moves
  /// afterwards: status, retry and id bookkeeping on the outbox rows moves
  /// `updated_at` and must not bring an old capture back. Rows written before
  /// the stamp existed are timed from hand-off alone.
  List<
    ({
      LocalMutationOutboxData capture,
      int pending,
      int held,
      int saved,
      int failed,
      DateTime? addedAt,
      String? transactionJson,
      String? localReceiptImagePath,
      String? receiptImageUrl,
    })
  >
  readAiExpenseActivity(String userId, DateTime recentSince) {
    final rows = _db.select(
      '''
      WITH children AS (
        SELECT json_extract(payload_json, '\$.aiCaptureId') AS capture_id,
          SUM(status NOT IN ('synced', 'cancelled', 'needs_review')) AS pending,
          SUM(status = 'needs_review') AS held,
          SUM(status = 'synced') AS saved,
          SUM(status = 'cancelled'
            AND COALESCE(last_error, '') != '$savedNotAccessibleCode')
            AS failed,
          MAX(created_at) AS handed_off_at,
          MAX(json_extract(payload_json, '\$.syncedAt')) AS confirmed_at,
          COALESCE(
            MAX(CASE WHEN status = 'synced'
              THEN json_extract(payload_json, '\$.transaction') END),
            MAX(CASE WHEN status != 'cancelled'
              THEN json_extract(payload_json, '\$.transaction') END)
          ) AS transaction_json,
          MAX(CASE WHEN status NOT IN ('synced', 'cancelled')
            THEN json_extract(payload_json, '\$.localReceiptImagePath') END)
            AS local_receipt_image_path,
          MAX(CASE WHEN status = 'synced'
              AND json_extract(payload_json, '\$.localReceiptImagePath') IS NOT NULL
              AND COALESCE(json_extract(payload_json, '\$.requestBody.isRecurring'), 0) = 0
            THEN entity_id END) AS receipt_record_id
        FROM local_mutation_outbox
        WHERE entity_type = 'transaction' AND operation = 'create'
          AND json_valid(payload_json)
          AND json_extract(payload_json, '\$.aiCaptureId') IS NOT NULL
          AND json_extract(payload_json, '\$.requestBody.userId') = ?
        GROUP BY capture_id
      )
      SELECT source.*, child.pending, child.held, child.saved, child.failed,
        MAX(child.handed_off_at, COALESCE(child.confirmed_at, child.handed_off_at))
          AS added_at,
        child.transaction_json, child.local_receipt_image_path,
        CASE WHEN child.receipt_record_id IS NOT NULL THEN (
          SELECT tx.receipt_image_url FROM local_transactions tx
          WHERE tx.client_record_id = child.receipt_record_id
            AND tx.user_id = ? AND tx.deleted_at IS NULL
            AND tx.receipt_image_url IS NOT NULL
          LIMIT 1
        ) END AS receipt_image_url
      FROM local_mutation_outbox source
      LEFT JOIN children child ON child.capture_id = source.entity_id
      WHERE source.entity_type = 'ai_input' AND source.operation = 'analyze_ai_input'
        AND source.status != 'cancelled' AND json_valid(source.payload_json)
        AND json_extract(source.payload_json, '\$.userId') = ?
        AND COALESCE(json_extract(source.payload_json, '\$.isOnboarding'), 0) = 0
        AND COALESCE(json_extract(source.payload_json, '\$.activityDismissed'), 0) = 0
        AND (source.status != 'synced' OR child.pending > 0 OR child.held > 0
          OR child.failed > 0
          OR MAX(child.handed_off_at,
            COALESCE(child.confirmed_at, child.handed_off_at)) >= ?)
      ORDER BY source.created_at DESC
      ''',
      [userId, userId, userId, _instant(recentSince)],
    );
    return [
      for (final row in rows)
        (
          capture: _mutationFromRow(row),
          pending: (row['pending'] as int?) ?? 0,
          held: (row['held'] as int?) ?? 0,
          saved: (row['saved'] as int?) ?? 0,
          failed: (row['failed'] as int?) ?? 0,
          addedAt: DateTime.tryParse(row['added_at'] as String? ?? ''),
          transactionJson: row['transaction_json'] as String?,
          localReceiptImagePath: row['local_receipt_image_path'] as String?,
          receiptImageUrl: row['receipt_image_url'] as String?,
        ),
    ];
  }

  void dismissSettledAiExpenseActivity(String userId, String captureId) {
    _db.execute(
      '''
      UPDATE local_mutation_outbox
      SET payload_json = json_set(payload_json, '\$.activityDismissed', 1)
      WHERE entity_type = 'ai_input' AND operation = 'analyze_ai_input'
        AND status = 'synced' AND entity_id = ? AND json_valid(payload_json)
        AND json_extract(payload_json, '\$.userId') = ?
      ''',
      [captureId, userId],
    );
    if (_lastStatementChangedRow()) _aiInputChanges.add(null);
  }

  /// Where the transaction an AI capture produced stands on this device.
  ///
  /// The row is matched by every id the capture's rows carry: the optimistic
  /// id, the server id it was reconciled to (kept in `client_record_id`) and
  /// the save key (`idempotency_key`). [visible] is the owner's current,
  /// non-recurring row. [removed]: a matching row was deleted, turned
  /// recurring or is someone else's, or a deletion of it is recorded.
  /// [pending]: the capture is not handed off yet or one of its saves is
  /// still unconfirmed. [ids] are every id known for the transaction and
  /// [saveKeys] the save keys its creates were sent with.
  ({
    ExpenseEntry? visible,
    bool removed,
    bool pending,
    Set<String> ids,
    Set<String> saveKeys,
  })
  readAiCaptureTransaction({
    required String userId,
    required String captureId,
    String? transactionId,
  }) {
    String? text(Object? value) =>
        value is String && value.trim().isNotEmpty ? value.trim() : null;
    final capture = _db.select(
      '''
      SELECT status FROM local_mutation_outbox
      WHERE entity_type = 'ai_input' AND operation = 'analyze_ai_input'
        AND entity_id = ? AND json_valid(payload_json)
        AND json_extract(payload_json, '\$.userId') = ?
      LIMIT 1
      ''',
      [captureId, userId],
    );
    final children = _db.select(
      '''
      SELECT client_mutation_id, entity_id, status,
        json_extract(payload_json, '\$.transaction.id') AS transaction_id,
        json_extract(payload_json, '\$.transaction.client_record_id')
          AS client_record_id,
        json_extract(payload_json, '\$.requestBody.idempotencyKey')
          AS request_key,
        json_extract(payload_json, '\$.idempotencyKey') AS payload_key
      FROM local_mutation_outbox
      WHERE entity_type = 'transaction' AND operation = 'create'
        AND status != ? AND json_valid(payload_json)
        AND json_extract(payload_json, '\$.aiCaptureId') = ?
        AND json_extract(payload_json, '\$.requestBody.userId') = ?
      ''',
      [localMutationStatusCancelled, captureId, userId],
    );
    final ids = <String>{
      ?text(transactionId),
      for (final child in children) ...[
        ?text(child['entity_id']),
        ?text(child['transaction_id']),
        ?text(child['client_record_id']),
      ],
    };
    final keys = <String>{
      for (final child in children) ...[
        ?text(child['client_mutation_id']),
        ?text(child['request_key']),
        ?text(child['payload_key']),
      ],
    };
    String marks(int count) => List.filled(count, '?').join(', ');
    final rows = <Row>[];
    if (ids.isNotEmpty || keys.isNotEmpty) {
      rows.addAll(
        _db.select(
          '''
          SELECT * FROM local_transactions
          WHERE id IN (${marks(ids.length)})
            OR client_record_id IN (${marks(ids.length)})
            OR idempotency_key IN (${marks(keys.length)})
          ''',
          [...ids, ...ids, ...keys],
        ),
      );
    }
    for (final row in rows) {
      ids.addAll([?text(row['id']), ?text(row['client_record_id'])]);
    }
    ExpenseEntry? visible;
    for (final row in rows) {
      if (row['deleted_at'] == null &&
          row['sync_status'] != localSyncStatusFailed &&
          row['user_id'] == userId &&
          row['is_recurring'] != 1) {
        visible = _entryFromTransactionRow(row);
        break;
      }
    }
    final removed =
        visible == null &&
        (rows.any(
              (row) =>
                  row['deleted_at'] != null ||
                  row['user_id'] != userId ||
                  row['is_recurring'] == 1,
            ) ||
            (ids.isNotEmpty &&
                _db.select(
                  'SELECT 1 FROM local_transaction_tombstones '
                  'WHERE transaction_id IN (${marks(ids.length)}) LIMIT 1',
                  [...ids],
                ).isNotEmpty) ||
            // A queued or confirmed delete names the row as it was, with
            // its optimistic id and save key, after the row itself is gone.
            _db
                .select(
                  '''
              SELECT 1
              FROM (
                SELECT payload_json FROM local_mutation_outbox
                WHERE entity_type = 'transaction'
                  AND operation = 'delete_transaction'
                  AND status != ? AND json_valid(payload_json)
              ) deletion, json_each(deletion.payload_json, '\$.originalEntries') original
              WHERE json_extract(original.value, '\$.id') IN (${marks(ids.length)})
                OR json_extract(original.value, '\$.client_record_id')
                  IN (${marks(ids.length)})
                OR json_extract(original.value, '\$.idempotency_key')
                  IN (${marks(keys.length)})
              LIMIT 1
              ''',
                  [localMutationStatusCancelled, ...ids, ...ids, ...keys],
                )
                .isNotEmpty);
    final pending =
        capture.isNotEmpty &&
        (capture.single['status'] != localMutationStatusSynced ||
            children.any(
              (child) => child['status'] != localMutationStatusSynced,
            ) ||
            rows.any((row) => row['sync_status'] == localSyncStatusLocal));
    return (
      visible: visible,
      removed: removed,
      pending: pending,
      ids: ids,
      saveKeys: keys,
    );
  }

  Future<bool> holdAiInputForForeground(
    LocalMutationOutboxData mutation,
  ) async {
    _db.execute(
      '''
      UPDATE local_mutation_outbox SET status = 'awaiting_ai', retry_after = NULL
      WHERE client_mutation_id = ? AND payload_json = ?
        AND entity_type = 'ai_input' AND operation = 'analyze_ai_input'
        AND status NOT IN (?, ?)
    ''',
      [
        mutation.clientMutationId,
        mutation.payloadJson,
        localMutationStatusSynced,
        localMutationStatusCancelled,
      ],
    );
    final changed = _lastStatementChangedRow();
    if (changed) _aiInputChanges.add(null);
    return changed;
  }

  Future<bool> checkpointAiInput({
    required String clientMutationId,
    required String expectedPayloadJson,
    required Map<String, dynamic> payload,
  }) async {
    _db.execute(
      '''
      UPDATE local_mutation_outbox SET payload_json = ?, updated_at = ?
      WHERE client_mutation_id = ? AND payload_json = ?
        AND entity_type = 'ai_input' AND status = 'awaiting_ai'
    ''',
      [
        jsonEncode(payload),
        _instant(DateTime.now().toUtc()),
        clientMutationId,
        expectedPayloadJson,
      ],
    );
    final changed = _lastStatementChangedRow();
    if (changed) _aiInputChanges.add(null);
    return changed;
  }

  Future<bool> cancelAiInput(LocalMutationOutboxData mutation) async {
    _db.execute(
      '''
      UPDATE local_mutation_outbox
      SET status = ?, last_error = NULL, retry_after = NULL, updated_at = ?
      WHERE client_mutation_id = ? AND payload_json = ?
        AND entity_type = 'ai_input' AND operation = 'analyze_ai_input'
        AND status = 'awaiting_ai'
    ''',
      [
        localMutationStatusCancelled,
        _instant(DateTime.now().toUtc()),
        mutation.clientMutationId,
        mutation.payloadJson,
      ],
    );
    final changed = _lastStatementChangedRow();
    if (changed) _aiInputChanges.add(null);
    return changed;
  }

  /// Whether this AI input's source row was cancelled (its user discarded it).
  Future<bool> isAiInputCancelled(String clientMutationId) async => _db
      .select(
        '''
      SELECT 1 FROM local_mutation_outbox
      WHERE client_mutation_id = ?
        AND entity_type = 'ai_input' AND operation = 'analyze_ai_input'
        AND status = ?
      LIMIT 1
    ''',
        [clientMutationId, localMutationStatusCancelled],
      )
      .isNotEmpty;

  /// Native Stop names an attempt, not a payload revision: checkpoints made
  /// during that attempt must not defeat cancellation. Stale attempts cannot
  /// stop a newer run. The source tombstone and child rollback commit together.
  Future<List<LocalMutationOutboxData>> stopAiInput({
    required String userId,
    required String captureId,
    required String executionId,
  }) async {
    final removed = <LocalMutationOutboxData>[];
    var changed = false;
    _runInTransaction(() {
      final sources = _db.select(
        '''
        SELECT * FROM local_mutation_outbox
        WHERE entity_type = 'ai_input' AND entity_id = ?
          AND json_extract(payload_json, '\$.userId') = ?
          AND json_extract(payload_json, '\$.executionId') = ?
      ''',
        [captureId, userId, executionId],
      );
      if (sources.isEmpty) return;
      _db.execute(
        '''
        UPDATE local_mutation_outbox SET status = ?, retry_after = NULL,
          last_error = NULL, updated_at = ? WHERE id = ?
      ''',
        [
          localMutationStatusCancelled,
          _instant(DateTime.now()),
          sources.single['id'],
        ],
      );
      final children = _db.select(
        '''
        SELECT * FROM local_mutation_outbox
        WHERE entity_type = 'transaction' AND operation = 'create'
          AND status != ? AND json_valid(payload_json)
          AND json_extract(payload_json, '\$.aiCaptureId') = ?
      ''',
        [localMutationStatusSynced, captureId],
      );
      final touched = <_SummaryKey>{};
      for (final row in children) {
        final child = _mutationFromRow(row);
        // A sent request can still confirm, but a failed/unknown request is
        // never automatically retried after Stop, including after restart.
        _markMutationCancelledRow(
          clientMutationId: child.clientMutationId,
          error: 'AI input stopped',
        );
        _db.execute(
          '''
          UPDATE local_mutation_outbox SET status = ?, retry_after = NULL
          WHERE entity_type = 'transaction' AND entity_id = ? AND status != ?
        ''',
          [
            localMutationStatusCancelled,
            child.entityId,
            localMutationStatusSynced,
          ],
        );
        if (row['ai_dispatch_started'] == 1) continue;
        final key = _summaryKeyForTransactionId(child.entityId);
        if (key != null) touched.add(key);
        _db.execute(
          'DELETE FROM local_transactions WHERE id = ? AND sync_status = ?',
          [child.entityId, localSyncStatusLocal],
        );
        _deleteTransactionTombstone(child.entityId);
        removed.add(child);
      }
      for (final key in touched) {
        _rebuildSummary(key);
      }
      changed = true;
    });
    if (changed) {
      _notifyChanged();
      _aiInputChanges.add(null);
    }
    return removed;
  }

  /// Last synchronous admission boundary after receipt preparation, immediately
  /// before HTTP dispatch. Stop can retire a selected/syncing but unsent row.
  Future<bool> beginAiTransactionDispatch(
    LocalMutationOutboxData mutation,
  ) async {
    _db.execute(
      '''
      UPDATE local_mutation_outbox SET ai_dispatch_started = 1
      WHERE client_mutation_id = ? AND payload_json = ? AND status = ?
        AND NOT EXISTS (
          SELECT 1 FROM local_mutation_outbox source
          WHERE source.entity_type = 'ai_input' AND source.status = ?
            AND source.entity_id = json_extract(local_mutation_outbox.payload_json, '\$.aiCaptureId')
        )
    ''',
      [
        mutation.clientMutationId,
        mutation.payloadJson,
        localMutationStatusSyncing,
        localMutationStatusCancelled,
      ],
    );
    return _lastStatementChangedRow();
  }

  Future<bool> hasOtherPendingReceiptReference({
    required String path,
    required String clientMutationId,
    required String expectedPayloadJson,
  }) async => _db
      .select(
        '''
    SELECT 1 FROM local_mutation_outbox
    WHERE (status NOT IN (?, ?) OR (status = 'cancelled' AND ai_dispatch_started = 1)) AND json_valid(payload_json)
      AND json_extract(payload_json, '\$.localReceiptImagePath') = ?
      AND (client_mutation_id != ? OR payload_json != ?)
    LIMIT 1
  ''',
        [
          localMutationStatusSynced,
          localMutationStatusCancelled,
          path,
          clientMutationId,
          expectedPayloadJson,
        ],
      )
      .isNotEmpty;

  Future<bool> materializeAiInputDestination({
    required String clientMutationId,
    required String userId,
    required String expectedReadyResponseJson,
    required String destinationKey,
    required List<
      ({
        ExpenseEntry entry,
        String clientMutationId,
        String operation,
        Map<String, dynamic> payload,
      })
    >
    mutations,
  }) async {
    var wrote = false;
    _runInTransaction(() {
      final rows = _db.select(
        '''
        SELECT * FROM local_mutation_outbox
        WHERE client_mutation_id = ? AND entity_type = 'ai_input'
      ''',
        [clientMutationId],
      );
      if (rows.isEmpty) throw StateError('AI capture no longer exists');
      final payload = Map<String, dynamic>.from(
        jsonDecode(rows.single['payload_json'] as String) as Map,
      );
      if (payload['userId'] != userId ||
          jsonEncode(payload['readyResponse']) != expectedReadyResponseJson) {
        throw StateError('AI capture changed before local save');
      }
      final completed = List<String>.from(
        payload['completedDestinations'] ?? [],
      );
      final destinations = List<String>.from(payload['destinationKeys'] ?? []);
      if (payload['readyResponse'] is! Map ||
          destinations.isEmpty ||
          destinations.toSet().length != destinations.length ||
          completed.toSet().length != completed.length ||
          completed.any((key) => !destinations.contains(key))) {
        throw StateError('Invalid AI capture handoff');
      }
      if (completed.contains(destinationKey)) return;
      if (rows.single['status'] != 'awaiting_ai' ||
          !destinations.contains(destinationKey) ||
          mutations.isEmpty) {
        throw StateError('AI destination is not ready to save');
      }
      for (final mutation in mutations) {
        if (mutation.entry.userId != userId) {
          throw ArgumentError('AI transaction owner mismatch');
        }
        _writeOptimisticTransactionRow(
          entry: mutation.entry,
          clientMutationId: mutation.clientMutationId,
          operation: mutation.operation,
          payload: mutation.payload,
        );
      }
      completed.add(destinationKey);
      payload['completedDestinations'] = completed;
      _db.execute(
        '''
        UPDATE local_mutation_outbox SET payload_json = ?, status = ?, updated_at = ?
        WHERE client_mutation_id = ?
      ''',
        [
          jsonEncode(payload),
          completed.length == destinations.length
              ? localMutationStatusSynced
              : 'awaiting_ai',
          _instant(DateTime.now().toUtc()),
          clientMutationId,
        ],
      );
      wrote = true;
    });
    if (wrote) {
      _notifyChanged();
      _aiInputChanges.add(null);
    }
    return wrote;
  }

  Future<void> upsertTransactions(
    List<ExpenseEntry> entries, {
    String syncStatus = localSyncStatusSynced,
    bool preserveLocalPending = true,
  }) async {
    if (entries.isEmpty) return;

    final touched = <_SummaryKey>{};
    _runInTransaction(() {
      final pendingCreates =
          preserveLocalPending && syncStatus == localSyncStatusSynced
          ? _pendingCreateReceipts()
          : null;
      for (final entry in entries) {
        final didUpsert = _upsertTransaction(
          entry,
          syncStatus: syncStatus,
          preserveLocalPending: preserveLocalPending,
          pendingCreates: pendingCreates,
        );
        if (didUpsert) {
          touched.add(_SummaryKey.fromEntry(entry));
        }
      }

      for (final key in touched) {
        _rebuildSummary(key);
      }
    });

    // Server rows identical to the stored ones change nothing a reader can see.
    if (touched.isNotEmpty) _notifyChanged();
  }

  Future<ExpenseEntry?> getTransactionByIdOrClientRecordId(
    String id, {
    String? syncStatus,
    bool visibleOnly = false,
  }) async {
    final normalizedId = id.trim();
    if (normalizedId.isEmpty) return null;
    final rows = _db.select(
      '''
      SELECT *
      FROM local_transactions
      WHERE (id = ? OR client_record_id = ?)
      ${syncStatus == null ? '' : 'AND sync_status = ?'}
      ${visibleOnly ? 'AND deleted_at IS NULL AND sync_status != ?' : ''}
      ORDER BY CASE WHEN id = ? THEN 0 ELSE 1 END
      LIMIT 1
      ''',
      [
        normalizedId,
        normalizedId,
        if (syncStatus != null) syncStatus,
        if (visibleOnly) localSyncStatusFailed,
        normalizedId,
      ],
    );
    return rows.isEmpty ? null : _entryFromTransactionRow(rows.first);
  }

  Future<void> writeOptimisticTransaction({
    required ExpenseEntry entry,
    required String clientMutationId,
    required String operation,
    required Map<String, dynamic> payload,
    ExpenseEntry? relatedOriginalEntry,
    ExpenseEntry? relatedUpdatedEntry,
  }) async {
    _runInTransaction(() {
      _writeOptimisticTransactionRow(
        entry: entry,
        clientMutationId: clientMutationId,
        operation: operation,
        payload: payload,
        relatedOriginalEntry: relatedOriginalEntry,
        relatedUpdatedEntry: relatedUpdatedEntry,
      );
    });
    _notifyChanged();
  }

  Future<void> writeOptimisticTransactionBatch(
    List<
      ({
        ExpenseEntry entry,
        String clientMutationId,
        String operation,
        Map<String, dynamic> payload,
      })
    >
    mutations,
  ) async {
    if (mutations.isEmpty) return;
    _runInTransaction(() {
      for (final mutation in mutations) {
        _writeOptimisticTransactionRow(
          entry: mutation.entry,
          clientMutationId: mutation.clientMutationId,
          operation: mutation.operation,
          payload: mutation.payload,
        );
      }
    });
    _notifyChanged();
  }

  void _writeOptimisticTransactionRow({
    required ExpenseEntry entry,
    required String clientMutationId,
    required String operation,
    required Map<String, dynamic> payload,
    ExpenseEntry? relatedOriginalEntry,
    ExpenseEntry? relatedUpdatedEntry,
  }) {
    final entryWithMutationMetadata = entry.copyWith(
      clientRecordId: entry.clientRecordId ?? entry.id,
      clientMutationId: entry.clientMutationId ?? clientMutationId,
      idempotencyKey:
          entry.idempotencyKey ??
          payload['idempotencyKey']?.toString() ??
          clientMutationId,
    );
    final outboxPayload = <String, dynamic>{
      ...payload,
      if (relatedOriginalEntry != null)
        'relatedOriginalEntry': relatedOriginalEntry.toJson(),
    };
    _upsertTransaction(
      entryWithMutationMetadata,
      syncStatus: localSyncStatusLocal,
    );
    if (relatedUpdatedEntry != null) {
      _upsertTransaction(
        relatedUpdatedEntry.copyWith(clientMutationId: clientMutationId),
        syncStatus: localSyncStatusLocal,
      );
    }
    _enqueueMutationRow(
      clientMutationId: clientMutationId,
      entityType: 'transaction',
      entityId: entryWithMutationMetadata.id,
      operation: operation,
      payload: outboxPayload,
    );
    _rebuildSummary(_SummaryKey.fromEntry(entryWithMutationMetadata));
    if (relatedUpdatedEntry != null) {
      _rebuildSummary(_SummaryKey.fromEntry(relatedUpdatedEntry));
    }
  }

  /// The rows of [transferId] on this device: its outgoing and incoming
  /// legs and, when it has one, its fee expense.
  Future<List<ExpenseEntry>> getWalletTransferEntries(String transferId) async {
    final outgoing = 'transfer:$transferId:out';
    final incoming = 'transfer:$transferId:in';
    final rows = _db.select(
      '''
      SELECT * FROM local_transactions
      WHERE (id IN (?, ?) OR transfer_fee_transfer_id = ?)
        AND deleted_at IS NULL
      ORDER BY CASE id WHEN ? THEN 0 WHEN ? THEN 1 ELSE 2 END
      ''',
      [outgoing, incoming, transferId, outgoing, incoming],
    );
    return rows.map(_entryFromTransactionRow).toList(growable: false);
  }

  Future<void> writeOptimisticWalletTransfer({
    required List<ExpenseEntry> entries,
    required String clientMutationId,
    required String entityId,
    required Map<String, dynamic> payload,
  }) async {
    if (entries.isEmpty) return;
    final touched = entries.map(_SummaryKey.fromEntry).toSet();

    _runInTransaction(() {
      for (final entry in entries) {
        _upsertTransaction(
          entry.copyWith(
            clientRecordId: entry.id,
            clientMutationId: clientMutationId,
          ),
          syncStatus: localSyncStatusLocal,
        );
      }
      _enqueueMutationRow(
        clientMutationId: clientMutationId,
        entityType: 'wallet',
        entityId: entityId,
        operation: 'invoke_function',
        payload: payload,
      );
      for (final key in touched) {
        _rebuildSummary(key);
      }
    });

    _notifyChanged();
  }

  Future<void> replaceOptimisticWalletTransfer({
    required Iterable<String> optimisticIds,
    required List<ExpenseEntry> savedEntries,
    required String clientMutationId,
  }) async {
    final ids = optimisticIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    final touched = <_SummaryKey>{};

    _runInTransaction(() {
      final canonicalTransferId = _transferIdFromFeedEntryId(
        savedEntries.isEmpty ? null : savedEntries.first.id,
      );
      final optimisticTransferId = _transferIdFromFeedEntryId(
        ids.isEmpty ? null : ids.first,
      );
      final savedFee = savedEntries
          .where((entry) => entry.transferFeeTransferId != null)
          .firstOrNull;
      if (optimisticTransferId != null) {
        // Fee rows belong to the optimistic transfer by link, including one a
        // queued edit added.
        for (final row in _db.select(
          'SELECT id FROM local_transactions WHERE transfer_fee_transfer_id = ?',
          [optimisticTransferId],
        )) {
          ids.add(row['id'] as String);
        }
      }
      if (canonicalTransferId != null && optimisticTransferId != null) {
        _rememberStoredWalletTransfer(
          optimisticTransferId,
          canonicalTransferId,
        );
        _retargetPendingWalletTransferDependencies(
          optimisticTransferId: optimisticTransferId,
          canonicalTransferId: canonicalTransferId,
          canonicalFeeId: savedFee?.id,
        );
      }
      final newerEntriesByDirection = <String, ExpenseEntry>{};
      for (final id in ids) {
        final key = _summaryKeyForTransactionId(id);
        if (key != null) touched.add(key);
        final rows = _db.select(
          'SELECT * FROM local_transactions WHERE id = ? LIMIT 1',
          [id],
        );
        if (rows.isNotEmpty) {
          final entry = _entryFromTransactionRow(rows.first);
          if (entry.clientMutationId != null &&
              entry.clientMutationId != clientMutationId) {
            final direction = _walletTransferRowRole(entry);
            if (direction != null) newerEntriesByDirection[direction] = entry;
          }
        }
        _db.execute('DELETE FROM local_transactions WHERE id = ?', [id]);
      }
      final canonicalEntries = [...savedEntries];
      final newerFee = newerEntriesByDirection['fee'];
      if (savedFee == null && newerFee != null && canonicalTransferId != null) {
        // A queued edit added a fee the create did not have; that edit's
        // reply names its stored id.
        canonicalEntries.add(
          newerFee.copyWith(
            id: _walletTransferFeeRowId(canonicalTransferId),
            transferFeeTransferId: canonicalTransferId,
          ),
        );
      }
      for (final entry in canonicalEntries) {
        if (_hasActiveTransactionTombstone(entry.id)) {
          // A dependent delete owns this canonical row after retargeting.
          continue;
        }
        final direction = _walletTransferRowRole(entry);
        final newerEntry = direction == null
            ? null
            : newerEntriesByDirection[direction];
        _upsertTransaction(
          newerEntry?.copyWith(
                id: entry.id,
                transferFeeTransferId: entry.transferFeeTransferId,
              ) ??
              entry,
          syncStatus: newerEntry == null
              ? localSyncStatusSynced
              : localSyncStatusLocal,
          preserveLocalPending: false,
        );
        touched.add(_SummaryKey.fromEntry(newerEntry ?? entry));
      }
      _markMutationStatus(
        clientMutationId: clientMutationId,
        status: localMutationStatusSynced,
      );
      for (final key in touched) {
        _rebuildSummary(key);
      }
    });

    _notifyChanged();
  }

  void _retargetPendingWalletTransferDependencies({
    required String optimisticTransferId,
    required String canonicalTransferId,
    String? canonicalFeeId,
  }) {
    final mutations = _db.select(
      '''
      SELECT client_mutation_id, entity_id, payload_json
      FROM local_mutation_outbox
      WHERE entity_type = ? AND status IN (?, ?, ?)
      ''',
      [
        'wallet',
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusSyncing,
      ],
    );
    for (final mutation in mutations) {
      final payload = _tryDecodeJsonObject(
        mutation['payload_json']?.toString() ?? '',
      );
      final requestBodyValue = payload?['requestBody'];
      final requestBody = requestBodyValue is Map
          ? Map<String, dynamic>.from(requestBodyValue)
          : null;
      if (requestBody?['transferId']?.toString() != optimisticTransferId) {
        continue;
      }
      requestBody!['transferId'] = canonicalTransferId;
      final rewrittenPayload = payload!;
      rewrittenPayload['requestBody'] = requestBody;
      _retargetWalletTransferOriginalEntries(
        rewrittenPayload,
        optimisticTransferId: optimisticTransferId,
        canonicalTransferId: canonicalTransferId,
        canonicalFeeId: canonicalFeeId,
      );
      // A delete, or an edit that removed the fee, owns tombstones.
      _retargetWalletTransferTombstones(
        clientMutationId: mutation['client_mutation_id']?.toString() ?? '',
        optimisticTransferId: optimisticTransferId,
        canonicalTransferId: canonicalTransferId,
        canonicalFeeId: canonicalFeeId,
      );
      _db.execute(
        '''
        UPDATE local_mutation_outbox
        SET entity_id = ?, payload_json = ?, updated_at = ?
        WHERE client_mutation_id = ?
        ''',
        [
          canonicalTransferId,
          jsonEncode(rewrittenPayload),
          _instant(DateTime.now().toUtc()),
          mutation['client_mutation_id'],
        ],
      );
    }
  }

  /// The transfer created on this device as [localTransferId] is stored as
  /// [storedTransferId]. A screen opened before that still names the local
  /// ID when it saves a change.
  void _rememberStoredWalletTransfer(
    String localTransferId,
    String storedTransferId,
  ) {
    if (!localTransferId.startsWith(localWalletTransferIdPrefix) ||
        storedTransferId.startsWith(localWalletTransferIdPrefix)) {
      return;
    }
    _db.execute(
      'INSERT OR REPLACE INTO local_wallet_id_aliases VALUES (?, ?, ?)',
      [localTransferId, storedTransferId, _instant(DateTime.now().toUtc())],
    );
  }

  /// The stored ID of the transfer created on this device as
  /// [localTransferId], once its create was stored here.
  Future<String?> storedWalletTransferId(String localTransferId) async {
    if (!localTransferId.startsWith(localWalletTransferIdPrefix)) return null;
    final rows = _db.select(
      'SELECT server_id FROM local_wallet_id_aliases WHERE local_id = ?',
      [localTransferId],
    );
    return rows.isEmpty ? null : rows.first['server_id'] as String;
  }

  /// The client record ID the server stored with the transfer created on
  /// this device as [localTransferId]: the one in its queued create or, for a
  /// create queued before creates carried one, the local ID it was sent
  /// under. `isPending` while that create is still to be sent, `userId` whose
  /// transfer it is. Null when this device holds no create of the transfer.
  Future<({String clientRecordId, bool isPending, String? userId})?>
  walletTransferCreateKey(String localTransferId) async =>
      _walletTransferCreateKey(localTransferId);

  ({String clientRecordId, bool isPending, String? userId})?
  _walletTransferCreateKey(String localTransferId) {
    final rows = _db.select(
      '''
      SELECT status, payload_json FROM local_mutation_outbox
      WHERE entity_type = 'wallet' AND entity_id = ?
        AND json_valid(payload_json)
        AND json_extract(payload_json, '\$.functionName')
          = 'create-wallet-transfer'
      ORDER BY id DESC
      LIMIT 1
      ''',
      [localTransferId],
    );
    if (rows.isEmpty) return null;
    final payload = _tryDecodeJsonObject(rows.first['payload_json'] as String);
    final body = payload?['requestBody'];
    final key = body is Map ? body['clientRecordId'] : null;
    final userId = payload?['userId'];
    return (
      clientRecordId: key is String && key.trim().isNotEmpty
          ? key.trim()
          : localTransferId,
      isPending: const {
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusSyncing,
      }.contains(rows.first['status']),
      userId: userId is String && userId.isNotEmpty ? userId : null,
    );
  }

  /// A change of the transfer created on this device as [localTransferId] was
  /// queued under that ID after the transfer had been stored as
  /// [storedTransferId] (see [_rememberStoredWalletTransfer]; older versions
  /// then kept it waiting for good). In one transaction: remembers the stored
  /// ID and moves every waiting change of the transfer, the rows it shows and
  /// the rows it hides to it. [sending], the change being sent, is put back
  /// in line to be sent under the stored ID. False when it still names the
  /// local ID: it must then not be put back again and again.
  Future<bool> retargetStoredWalletTransfer({
    required String localTransferId,
    required String storedTransferId,
    required String sending,
    String? storedFeeId,
  }) async {
    var moved = false;
    final touched = <_SummaryKey>{};
    _runInTransaction(() {
      _rememberStoredWalletTransfer(localTransferId, storedTransferId);
      final feeId =
          storedFeeId ??
          _db.select(
                'SELECT id FROM local_transactions '
                'WHERE transfer_fee_transfer_id = ? LIMIT 1',
                [storedTransferId],
              ).firstOrNull?['id']
              as String?;
      _retargetPendingWalletTransferDependencies(
        optimisticTransferId: localTransferId,
        canonicalTransferId: storedTransferId,
        canonicalFeeId: feeId,
      );
      // What a queued edit shows under the local ID is the stored transfer
      // as it will be: it takes the place of the stored rows.
      final shown = _db.select(
        'SELECT * FROM local_transactions '
        'WHERE id IN (?, ?) OR transfer_fee_transfer_id = ?',
        [
          'transfer:$localTransferId:out',
          'transfer:$localTransferId:in',
          localTransferId,
        ],
      );
      for (final row in shown) {
        final entry = _entryFromTransactionRow(row);
        final isFee = entry.transferFeeTransferId != null;
        final storedRowId = isFee
            ? feeId ?? _walletTransferFeeRowId(storedTransferId)
            : _retargetWalletTransferFeedEntryId(
                entry.id,
                optimisticTransferId: localTransferId,
                canonicalTransferId: storedTransferId,
              )!;
        touched.add(_SummaryKey.fromEntry(entry));
        _db.execute('DELETE FROM local_transactions WHERE id = ?', [entry.id]);
        // A queued delete, or an edit that removed the fee, hides this row.
        if (_hasActiveTransactionTombstone(storedRowId)) continue;
        final replaced = _summaryKeyForTransactionId(storedRowId);
        if (replaced != null) touched.add(replaced);
        _upsertTransaction(
          entry.copyWith(
            id: storedRowId,
            transferFeeTransferId: isFee ? storedTransferId : null,
          ),
          syncStatus: row['sync_status'] as String,
          preserveLocalPending: false,
        );
      }
      // The stored rows such a change hides were still shown.
      for (final id in [
        'transfer:$storedTransferId:out',
        'transfer:$storedTransferId:in',
        feeId ?? _walletTransferFeeRowId(storedTransferId),
      ]) {
        if (!_hasActiveTransactionTombstone(id)) continue;
        final hidden = _summaryKeyForTransactionId(id);
        if (hidden == null) continue;
        touched.add(hidden);
        _db.execute('DELETE FROM local_transactions WHERE id = ?', [id]);
      }
      _db.execute(
        '''
        UPDATE local_mutation_outbox
        SET status = ?, retry_after = NULL
        WHERE client_mutation_id = ? AND entity_id = ? AND status IN (?, ?, ?)
        ''',
        [
          localMutationStatusQueued,
          sending,
          storedTransferId,
          localMutationStatusQueued,
          localMutationStatusFailed,
          localMutationStatusSyncing,
        ],
      );
      moved = _lastStatementChangedRow();
      for (final key in touched) {
        _rebuildSummary(key);
      }
    });
    _notifyChanged();
    return moved;
  }

  /// A leg or the fee of a transfer under the ID this device gave it, once
  /// its create is no longer waiting: the server holds no transfer under
  /// that ID, so nothing is shown under it.
  bool _isSettledLocalWalletTransferRow(ExpenseEntry entry) {
    final transferId =
        entry.transferFeeTransferId ?? _transferIdFromFeedEntryId(entry.id);
    return transferId != null &&
        transferId.startsWith(localWalletTransferIdPrefix) &&
        _walletTransferCreateKey(transferId)?.isPending != true;
  }

  void _retargetWalletTransferOriginalEntries(
    Map<String, dynamic> payload, {
    required String optimisticTransferId,
    required String canonicalTransferId,
    String? canonicalFeeId,
  }) {
    final originalEntries = payload['originalEntries'];
    if (originalEntries is! List) return;
    payload['originalEntries'] = originalEntries
        .map((value) {
          if (value is! Map) return value;
          final entry = Map<String, dynamic>.from(value);
          if (entry['transfer_fee_transfer_id'] == optimisticTransferId) {
            entry['transfer_fee_transfer_id'] = canonicalTransferId;
            entry['id'] =
                canonicalFeeId ?? _walletTransferFeeRowId(canonicalTransferId);
            return entry;
          }
          entry['id'] = _retargetWalletTransferFeedEntryId(
            entry['id']?.toString(),
            optimisticTransferId: optimisticTransferId,
            canonicalTransferId: canonicalTransferId,
          );
          return entry;
        })
        .toList(growable: false);
  }

  void _retargetWalletTransferTombstones({
    required String clientMutationId,
    required String optimisticTransferId,
    required String canonicalTransferId,
    String? canonicalFeeId,
  }) {
    final mappings = <String, String>{
      for (final direction in const ['out', 'in'])
        'transfer:$optimisticTransferId:$direction':
            'transfer:$canonicalTransferId:$direction',
      _walletTransferFeeRowId(optimisticTransferId):
          canonicalFeeId ?? _walletTransferFeeRowId(canonicalTransferId),
    };
    for (final mapping in mappings.entries) {
      final optimisticId = mapping.key;
      final canonicalId = mapping.value;
      if (optimisticId == canonicalId) continue;
      _db.execute(
        '''
        UPDATE local_transaction_tombstones
        SET transaction_id = ?, updated_at = ?
        WHERE transaction_id = ? AND client_mutation_id = ?
        ''',
        [
          canonicalId,
          _instant(DateTime.now().toUtc()),
          optimisticId,
          clientMutationId,
        ],
      );
    }
  }

  String? _retargetWalletTransferFeedEntryId(
    String? entryId, {
    required String optimisticTransferId,
    required String canonicalTransferId,
  }) {
    final direction = entryId == null
        ? null
        : _transferDirectionFromFeedEntryId(entryId);
    if (_transferIdFromFeedEntryId(entryId) != optimisticTransferId ||
        direction == null) {
      return entryId;
    }
    return 'transfer:$canonicalTransferId:$direction';
  }

  String? _transferIdFromFeedEntryId(String? entryId) {
    final parts = entryId?.split(':');
    if (parts == null || parts.length != 3 || parts.first != 'transfer') {
      return null;
    }
    return parts[1].trim().isEmpty ? null : parts[1];
  }

  /// The id of a transfer's fee row before the server named its expense.
  String _walletTransferFeeRowId(String transferId) =>
      'transfer-fee:$transferId';

  /// 'out' or 'in' for a transfer leg, 'fee' for its fee expense.
  String? _walletTransferRowRole(ExpenseEntry entry) =>
      entry.transferFeeTransferId != null
      ? 'fee'
      : _transferDirectionFromFeedEntryId(entry.id);

  /// Moves a fee row kept under another id (an optimistic fee) to the id the
  /// server stored, with the queued writes that name it.
  void _reconcileWalletTransferFeeIdentity(ExpenseEntry savedFee) {
    final transferId = savedFee.transferFeeTransferId!;
    _retargetPendingWalletTransferDependencies(
      optimisticTransferId: transferId,
      canonicalTransferId: transferId,
      canonicalFeeId: savedFee.id,
    );
    final rows = _db.select(
      'SELECT * FROM local_transactions '
      'WHERE transfer_fee_transfer_id = ? AND id != ?',
      [transferId, savedFee.id],
    );
    for (final row in rows) {
      final current = _entryFromTransactionRow(row);
      _db.execute('DELETE FROM local_transactions WHERE id = ?', [current.id]);
      if (_hasActiveTransactionTombstone(savedFee.id)) continue;
      _upsertTransaction(
        current.copyWith(id: savedFee.id),
        syncStatus: row['sync_status'] as String,
        preserveLocalPending: false,
      );
    }
  }

  String? _transferDirectionFromFeedEntryId(String entryId) {
    final parts = entryId.split(':');
    if (parts.length != 3 || parts.first != 'transfer') return null;
    return parts.last == 'in' || parts.last == 'out' ? parts.last : null;
  }

  Future<void> rollbackOptimisticWalletTransfer({
    required Iterable<String> optimisticIds,
    required String clientMutationId,
    required Object error,
  }) async {
    final ids = optimisticIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    final touched = <_SummaryKey>{};

    _runInTransaction(() {
      final optimisticTransferId = _transferIdFromFeedEntryId(
        ids.isEmpty ? null : ids.first,
      );
      if (optimisticTransferId != null) {
        for (final row in _db.select(
          'SELECT id FROM local_transactions WHERE transfer_fee_transfer_id = ?',
          [optimisticTransferId],
        )) {
          ids.add(row['id'] as String);
        }
      }
      for (final id in ids) {
        final key = _summaryKeyForTransactionId(id);
        if (key != null) touched.add(key);
        _db.execute('DELETE FROM local_transactions WHERE id = ?', [id]);
      }
      _markMutationCancelledRow(
        clientMutationId: clientMutationId,
        error: error,
      );
      for (final key in touched) {
        _rebuildSummary(key);
      }
    });

    _notifyChanged();
  }

  Future<void> writeOptimisticWalletTransferUpdate({
    required List<ExpenseEntry> originalEntries,
    required List<ExpenseEntry> updatedEntries,
    required String clientMutationId,
    required String transferId,
    required Map<String, dynamic> payload,
  }) async {
    final touched = <_SummaryKey>{
      ...originalEntries.map(_SummaryKey.fromEntry),
      ...updatedEntries.map(_SummaryKey.fromEntry),
    };
    _runInTransaction(() {
      final updatedIds = updatedEntries.map((entry) => entry.id).toSet();
      for (final entry in originalEntries) {
        if (updatedIds.contains(entry.id)) continue;
        _upsertTransactionTombstone(
          entry: entry,
          clientMutationId: clientMutationId,
          status: localMutationStatusQueued,
        );
        _db.execute('DELETE FROM local_transactions WHERE id = ?', [entry.id]);
      }
      for (final entry in updatedEntries) {
        _deleteTransactionTombstone(entry.id);
        _upsertTransaction(
          entry.copyWith(clientMutationId: clientMutationId),
          syncStatus: localSyncStatusLocal,
        );
      }
      _enqueueMutationRow(
        clientMutationId: clientMutationId,
        entityType: 'wallet',
        entityId: transferId,
        operation: 'invoke_function',
        payload: _chainedWalletTransferEdit(transferId, {
          ...payload,
          'originalEntries': originalEntries
              .map((entry) => entry.toJson())
              .toList(),
        }),
      );
      for (final key in touched) {
        _rebuildSummary(key);
      }
    });
    _notifyChanged();
  }

  Future<void> writeOptimisticWalletTransferDelete({
    required List<ExpenseEntry> entries,
    required String clientMutationId,
    required String transferId,
    required Map<String, dynamic> payload,
  }) async {
    final touched = entries.map(_SummaryKey.fromEntry).toSet();
    _runInTransaction(() {
      for (final entry in entries) {
        _upsertTransactionTombstone(
          entry: entry,
          clientMutationId: clientMutationId,
          status: localMutationStatusQueued,
        );
        _db.execute('DELETE FROM local_transactions WHERE id = ?', [entry.id]);
      }
      _enqueueMutationRow(
        clientMutationId: clientMutationId,
        entityType: 'wallet',
        entityId: transferId,
        operation: 'invoke_function',
        payload: {
          ...payload,
          'originalEntries': entries.map((entry) => entry.toJson()).toList(),
        },
      );
      for (final key in touched) {
        _rebuildSummary(key);
      }
    });
    _notifyChanged();
  }

  /// [confirmedTransfer]: the transfer as the server stored it; [applied] is
  /// false when the server kept it because it had changed elsewhere.
  Future<void> markOptimisticWalletTransferMutationSynced({
    required String clientMutationId,
    required bool isDelete,
    List<ExpenseEntry> savedEntries = const [],
    Map<String, dynamic>? confirmedTransfer,
    bool applied = true,
  }) async {
    _runInTransaction(() {
      final savedFee = savedEntries
          .where((entry) => entry.transferFeeTransferId != null)
          .firstOrNull;
      if (savedFee != null) _reconcileWalletTransferFeeIdentity(savedFee);
      if (!isDelete) {
        _rebaseNextWalletTransferWrite(
          clientMutationId,
          confirmedEntries: savedEntries,
          confirmedBaseline: applied && confirmedTransfer != null
              ? walletTransferBaseline(confirmedTransfer)
              : null,
        );
      }
      for (final entry in savedEntries) {
        if (_transactionMutationStillOwnsEntry(entry.id, clientMutationId) &&
            _isLocalPendingTransaction(entry.id)) {
          final current = _entryFromTransactionRow(
            _db.select('SELECT * FROM local_transactions WHERE id = ?', [
              entry.id,
            ]).first,
          );
          final saved = entry.walletId == current.walletId
              ? entry.copyWith(
                  accountName: entry.accountName ?? current.accountName,
                  accountIcon: entry.accountIcon ?? current.accountIcon,
                  accountColor: entry.accountColor ?? current.accountColor,
                )
              : entry;
          _upsertTransaction(
            saved,
            syncStatus: localSyncStatusSynced,
            preserveLocalPending: false,
          );
        }
      }
      _markMutationStatus(
        clientMutationId: clientMutationId,
        status: localMutationStatusSynced,
      );
      // A delete's rows, and a fee an edit removed.
      _markTransactionTombstonesSynced(clientMutationId);
      if (!isDelete) {
        _db.execute(
          'UPDATE local_transactions SET sync_status = ? WHERE client_mutation_id = ?',
          [localSyncStatusSynced, clientMutationId],
        );
      }
    });
    _notifyChanged();
  }

  Future<void> rollbackOptimisticWalletTransferMutation({
    required List<ExpenseEntry> originalEntries,
    required String clientMutationId,
    required bool isDelete,
    required Object error,
  }) async {
    _runInTransaction(() {
      final mutation = _db.select(
        'SELECT status FROM local_mutation_outbox WHERE client_mutation_id = ?',
        [clientMutationId],
      );
      if (mutation.isNotEmpty &&
          mutation.first['status'] == localMutationStatusSynced) {
        return;
      }
      if (!isDelete) _rebaseNextWalletTransferWrite(clientMutationId);
      final touched = <_SummaryKey>{};
      if (!isDelete) {
        final originalIds = originalEntries.map((entry) => entry.id).toSet();
        for (final row in _db.select(
          'SELECT * FROM local_transactions '
          'WHERE client_mutation_id = ? AND sync_status = ? '
          'AND transfer_fee_transfer_id IS NOT NULL',
          [clientMutationId, localSyncStatusLocal],
        )) {
          final added = _entryFromTransactionRow(row);
          if (originalIds.contains(added.id)) continue;
          touched.add(_SummaryKey.fromEntry(added));
          _db.execute('DELETE FROM local_transactions WHERE id = ?', [
            added.id,
          ]);
        }
      }
      for (final entry in originalEntries) {
        final ownsTombstone = _transactionTombstoneOwnedBy(
          entry.id,
          clientMutationId,
        );
        final ownsEntry =
            ownsTombstone ||
            (!isDelete &&
                _transactionMutationStillOwnsEntry(entry.id, clientMutationId));
        if (!ownsEntry) continue;
        final currentKey = _summaryKeyForTransactionId(entry.id);
        if (currentKey != null) touched.add(currentKey);
        if (ownsTombstone) _deleteTransactionTombstone(entry.id);
        if (_isSettledLocalWalletTransferRow(entry)) {
          // There is no stored copy to put back under this ID: what the
          // change showed leaves.
          _db.execute('DELETE FROM local_transactions WHERE id = ?', [
            entry.id,
          ]);
          continue;
        }
        _upsertTransaction(
          entry,
          syncStatus: localSyncStatusSynced,
          preserveLocalPending: false,
        );
        touched.add(_SummaryKey.fromEntry(entry));
      }
      for (final key in touched) {
        _rebuildSummary(key);
      }
      _markMutationCancelledRow(
        clientMutationId: clientMutationId,
        error: error,
      );
    });
    _notifyChanged();
  }

  /// What a transfer edit is compared with on the server (its `baseline`),
  /// from a transfer row.
  static Map<String, dynamic> walletTransferBaseline(
    Map<String, dynamic> transfer,
  ) => {
    for (final field in const [
      'from_account_id',
      'to_account_id',
      'amount_cents',
      'currency',
      'to_amount_cents',
      'to_currency',
      'exchange_rate',
      'fee_amount_cents',
      'date',
      'time',
      'note',
    ])
      if (transfer.containsKey(field)) field: transfer[field],
  };

  /// An edit made while an earlier edit of the same transfer is still queued
  /// shows that edit's preview, which the server has not confirmed. Like the
  /// earlier edit, it is compared with the last confirmed transfer (that
  /// edit's baseline, none if it had none) and puts that transfer back if it
  /// is rejected. [_rebaseNextWalletTransferWrite] moves both on when the
  /// earlier edit settles.
  Map<String, dynamic> _chainedWalletTransferEdit(
    String transferId,
    Map<String, dynamic> payload,
  ) {
    final earlier = _db.select(
      '''
      SELECT payload_json FROM local_mutation_outbox
      WHERE entity_type = 'wallet' AND entity_id = ?
        AND json_valid(payload_json)
        AND json_extract(payload_json, '\$.functionName') = 'update-wallet-transfer'
        AND status IN (?, ?, ?)
      ORDER BY id DESC
      LIMIT 1
      ''',
      [
        transferId,
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusSyncing,
      ],
    );
    if (earlier.isEmpty) return payload;
    final previous =
        _tryDecodeJsonObject(earlier.first['payload_json'] as String) ??
        const <String, dynamic>{};
    return _withWalletTransferBaseline(
      payload,
      baseline: _walletTransferEditBaseline(previous),
      originalEntries: previous['originalEntries'],
    );
  }

  /// When a queued edit of a transfer settles or is rejected, the next edit
  /// or delete of that transfer was made from its preview. While that one is
  /// still waiting, its rollback rows become the transfer as now stored
  /// ([confirmedEntries]), or the settled edit's own rollback rows when it was
  /// rejected. An edit's baseline becomes the stored transfer when the
  /// settled edit was applied ([confirmedBaseline]); otherwise it stays what
  /// the settled edit was made from, so a change made elsewhere meanwhile
  /// stays protected. Once the next one has been sent, a repeated settlement
  /// of the earlier edit changes nothing.
  void _rebaseNextWalletTransferWrite(
    String settledMutationId, {
    List<ExpenseEntry> confirmedEntries = const [],
    Map<String, dynamic>? confirmedBaseline,
  }) {
    final rows = _db.select(
      '''
      SELECT next.id, next.status, next.payload_json,
        settled.payload_json AS settled_payload
      FROM local_mutation_outbox AS settled
      JOIN local_mutation_outbox AS next
        ON next.entity_type = 'wallet'
        AND next.entity_id = settled.entity_id
        AND next.id > settled.id
        AND json_valid(next.payload_json)
        AND json_extract(next.payload_json, '\$.functionName')
          IN ('update-wallet-transfer', 'delete-wallet-transfer')
      WHERE settled.client_mutation_id = ?
        AND settled.entity_type = 'wallet'
        AND json_valid(settled.payload_json)
        AND json_extract(settled.payload_json, '\$.functionName')
          = 'update-wallet-transfer'
      ORDER BY next.id
      LIMIT 1
      ''',
      [settledMutationId],
    );
    if (rows.isEmpty ||
        !const {
          localMutationStatusQueued,
          localMutationStatusFailed,
        }.contains(rows.first['status'])) {
      return;
    }
    final next = _tryDecodeJsonObject(rows.first['payload_json'] as String);
    if (next == null) return;
    final settled =
        _tryDecodeJsonObject(rows.first['settled_payload'] as String) ??
        const <String, dynamic>{};
    final originalEntries = confirmedEntries.isEmpty
        ? settled['originalEntries']
        : confirmedEntries.map((entry) => entry.toJson()).toList();
    final rebased = next['functionName'] == 'update-wallet-transfer'
        ? _withWalletTransferBaseline(
            next,
            baseline:
                confirmedBaseline ?? _walletTransferEditBaseline(settled),
            originalEntries: originalEntries,
          )
        : {
            ...next,
            if (originalEntries is List) 'originalEntries': originalEntries,
          };
    _db.execute('UPDATE local_mutation_outbox SET payload_json = ? WHERE id = ?', [
      jsonEncode(rebased),
      rows.first['id'],
    ]);
  }

  static Map<String, dynamic>? _walletTransferEditBaseline(
    Map<String, dynamic> payload,
  ) {
    final body = payload['requestBody'];
    final baseline = body is Map ? body['baseline'] : null;
    return baseline is Map ? Map<String, dynamic>.from(baseline) : null;
  }

  /// [payload] sending [baseline] (none when null) and, when given, putting
  /// back [originalEntries] if it is rejected.
  static Map<String, dynamic> _withWalletTransferBaseline(
    Map<String, dynamic> payload, {
    required Map<String, dynamic>? baseline,
    Object? originalEntries,
  }) {
    final body = payload['requestBody'];
    return {
      ...payload,
      if (body is Map)
        'requestBody': {
          ...Map<String, dynamic>.from(body)..remove('baseline'),
          if (baseline != null) 'baseline': baseline,
        },
      if (originalEntries is List) 'originalEntries': originalEntries,
    };
  }

  Future<void> cancelPendingWalletTransferDependencies({
    required String transferId,
    required Object error,
  }) async {
    _runInTransaction(() {
      final mutations = _db.select(
        '''
        SELECT client_mutation_id, payload_json
        FROM local_mutation_outbox
        WHERE entity_type = ? AND status IN (?, ?, ?)
        ''',
        [
          'wallet',
          localMutationStatusQueued,
          localMutationStatusFailed,
          localMutationStatusSyncing,
        ],
      );
      for (final mutation in mutations) {
        final payload = _tryDecodeJsonObject(
          mutation['payload_json']?.toString() ?? '',
        );
        final request = payload?['requestBody'];
        if (request is! Map ||
            request['transferId']?.toString() != transferId) {
          continue;
        }
        final mutationId = mutation['client_mutation_id']?.toString() ?? '';
        _db.execute(
          'DELETE FROM local_transaction_tombstones WHERE client_mutation_id = ?',
          [mutationId],
        );
        _markMutationCancelledRow(clientMutationId: mutationId, error: error);
      }
    });
    _notifyChanged();
  }

  /// [displayedEntry]: the row as the edit screen showed it, when that may
  /// differ from the stored [originalEntry] (a sync, or this device's previous
  /// edit settling, while the screen was open). The edit's baseline is what
  /// the user saw.
  Future<void> writeOptimisticTransactionUpdate({
    required ExpenseEntry originalEntry,
    required ExpenseEntry updatedEntry,
    required String clientMutationId,
    required Map<String, dynamic> payload,
    String operation = 'update_transaction',
    ExpenseEntry? relatedOriginalEntry,
    ExpenseEntry? relatedUpdatedEntry,
    ExpenseEntry? displayedEntry,
  }) async {
    final outboxPayload = <String, dynamic>{
      ...payload,
      'originalEntry': originalEntry.toJson(),
      if (relatedOriginalEntry != null)
        'relatedOriginalEntry': relatedOriginalEntry.toJson(),
    };
    final touched = <_SummaryKey>{
      _SummaryKey.fromEntry(originalEntry),
      _SummaryKey.fromEntry(updatedEntry),
      if (relatedOriginalEntry != null)
        _SummaryKey.fromEntry(relatedOriginalEntry),
      if (relatedUpdatedEntry != null)
        _SummaryKey.fromEntry(relatedUpdatedEntry),
    };

    _runInTransaction(() {
      // Made from a synced row, the edit's baseline is a confirmed server
      // state: the server can then keep a field someone changed since (see
      // transactionEditBaseline).
      // A recurring series' local copy is rebuilt from the recurring model,
      // not stored as the server row, so it cannot serve as a baseline.
      final displayed =
          displayedEntry != null && displayedEntry.id == originalEntry.id
          ? displayedEntry
          : originalEntry;
      final baselineConfirmed =
          !originalEntry.isRecurring &&
          !displayed.isRecurring &&
          _transactionIsConfirmed(originalEntry.id);
      final baselineEntry = _editBaselineFor(displayed);
      _upsertTransaction(
        updatedEntry.copyWith(clientMutationId: clientMutationId),
        syncStatus: localSyncStatusLocal,
      );
      if (relatedUpdatedEntry != null) {
        _upsertTransaction(
          relatedUpdatedEntry.copyWith(clientMutationId: clientMutationId),
          syncStatus: localSyncStatusLocal,
        );
      }
      _enqueueMutationRow(
        clientMutationId: clientMutationId,
        entityType: 'transaction',
        entityId: updatedEntry.id,
        operation: operation,
        payload: {
          ...outboxPayload,
          'baselineConfirmed': baselineConfirmed,
          // What the user saw. Unlike originalEntry (the rollback row, which
          // follows the confirmed row), it only moves forward for the fields
          // an earlier queued edit actually applied (see
          // _rebaseNextTransactionUpdate).
          'baselineEntry': baselineEntry,
        },
      );

      for (final key in touched) {
        _rebuildSummary(key);
      }
    });

    _notifyChanged();
  }

  Future<void> writeOptimisticTransactionBatchUpdate({
    required List<ExpenseEntry> originalEntries,
    required List<ExpenseEntry> updatedEntries,
    required String clientMutationId,
    required Map<String, dynamic> payload,
  }) async {
    if (originalEntries.length != updatedEntries.length ||
        originalEntries.isEmpty) {
      throw ArgumentError('Batch transaction update entries must align');
    }
    final touched = <_SummaryKey>{
      for (final entry in originalEntries) _SummaryKey.fromEntry(entry),
      for (final entry in updatedEntries) _SummaryKey.fromEntry(entry),
    };
    _runInTransaction(() {
      final baselineConfirmed = originalEntries.every(
        (entry) => !entry.isRecurring && _transactionIsConfirmed(entry.id),
      );
      for (final entry in updatedEntries) {
        _upsertTransaction(
          entry.copyWith(clientMutationId: clientMutationId),
          syncStatus: localSyncStatusLocal,
        );
      }
      _enqueueMutationRow(
        clientMutationId: clientMutationId,
        entityType: 'transaction',
        entityId: 'batch:$clientMutationId',
        operation: 'batch_update_transaction',
        payload: {
          ...payload,
          'originalEntries': originalEntries
              .map((entry) => entry.toJson())
              .toList(),
          'baselineConfirmed': baselineConfirmed,
        },
      );
      for (final key in touched) {
        _rebuildSummary(key);
      }
    });
    _notifyChanged();
  }

  /// Queues what the user answered to the question [questionKey] about payments
  /// of a bank, and shows it right away on [expenseIds], the payments it is
  /// about. [shownOn] gives one of them as it counts with the answer, null
  /// where only the server knows.
  ///
  /// What an earlier answer changed starts again from what it was before, and
  /// an earlier one to the same question is replaced unless it is being sent. A
  /// payment with another change of its own waiting keeps showing that. Returns
  /// the payments that changed here.
  Future<List<ExpenseEntry>> writeBankPaymentAnswer({
    required String clientMutationId,
    required String userId,
    required String questionKey,
    required String? value,
    required Iterable<String> expenseIds,
    required ExpenseEntry? Function(ExpenseEntry payment) shownOn,
  }) async {
    final originals = <ExpenseEntry>[];
    final changed = <ExpenseEntry>[];
    _runInTransaction(() {
      final ids = {...expenseIds};
      final replaced = <String>[];
      // What each earlier answer found, by the ID of its change.
      final before = <String, Map<String, ExpenseEntry>>{};
      for (final row in _db.select(
        '''
        SELECT * FROM local_mutation_outbox
        WHERE operation = 'batch_update_transaction' AND status IN (?, ?, ?)
        ORDER BY id
        ''',
        [
          localMutationStatusQueued,
          localMutationStatusFailed,
          localMutationStatusSyncing,
        ],
      )) {
        final mutation = _mutationFromRow(row);
        final answer = _tryDecodeJsonObject(
          mutation.payloadJson,
        )?['bankPaymentAnswer'];
        if (answer is! Map) continue;
        final entries = {
          for (final entry in _originalEntriesFromMutationPayload(mutation))
            entry.id: entry,
        };
        before[mutation.clientMutationId] = entries;
        if (answer['key'] == questionKey &&
            mutation.status != localMutationStatusSyncing) {
          replaced.add(mutation.clientMutationId);
          ids.addAll(entries.keys);
        }
      }

      final stored = [
        for (final id in ids)
          ..._db.select(
            'SELECT * FROM local_transactions '
            'WHERE id = ? AND deleted_at IS NULL',
            [id],
          ),
      ];
      for (final row in stored) {
        final isWaiting = row['sync_status'] == localSyncStatusLocal;
        final original = switch (row['sync_status']) {
          localSyncStatusSynced => _entryFromTransactionRow(row),
          localSyncStatusLocal => before[row['client_mutation_id']]?[row['id']],
          _ => null,
        };
        if (original == null) continue;
        final shown = shownOn(original) ?? (isWaiting ? original : null);
        if (shown == null) continue;
        originals.add(original);
        changed.add(shown.copyWith(clientMutationId: clientMutationId));
      }
      for (final entry in changed) {
        _upsertTransaction(entry, syncStatus: localSyncStatusLocal);
      }
      for (final mutationId in replaced) {
        _db.execute(
          'DELETE FROM local_mutation_outbox WHERE client_mutation_id = ?',
          [mutationId],
        );
      }
      _enqueueMutationRow(
        clientMutationId: clientMutationId,
        entityType: 'transaction',
        entityId: 'batch:$clientMutationId',
        operation: 'batch_update_transaction',
        payload: {
          'userId': userId,
          'transactionIds': ids.toList(),
          if (stored.isNotEmpty)
            'householdId': stored.first['household_id'],
          'bankPaymentAnswer': {'key': questionKey, 'value': value},
          'originalEntries': [for (final entry in originals) entry.toJson()],
        },
      );
      for (final key in changed.map(_SummaryKey.fromEntry).toSet()) {
        _rebuildSummary(key);
      }
    });
    _notifyChanged();
    return changed;
  }

  Future<void> markOptimisticTransactionBatchUpdateSynced({
    required List<ExpenseEntry> entries,
    required String clientMutationId,
  }) async {
    _runInTransaction(() {
      for (final entry in entries) {
        if (_transactionMutationStillOwnsEntry(entry.id, clientMutationId)) {
          _upsertTransaction(
            entry,
            syncStatus: localSyncStatusSynced,
            preserveLocalPending: false,
          );
          _rebuildSummary(_SummaryKey.fromEntry(entry));
        }
      }
      _markMutationStatus(
        clientMutationId: clientMutationId,
        status: localMutationStatusSynced,
      );
    });
    _notifyChanged();
  }

  Future<void> markOptimisticTransactionMetadataSynced({
    required String clientMutationId,
  }) async {
    _runInTransaction(() {
      _markMutationStatus(
        clientMutationId: clientMutationId,
        status: localMutationStatusSynced,
      );
      _db.execute(
        '''
        UPDATE local_transactions
        SET sync_status = ?
        WHERE client_mutation_id = ?
        ''',
        [localSyncStatusSynced, clientMutationId],
      );
    });
    _notifyChanged();
  }

  /// [keptColumns]: the columns the server kept as stored because they had
  /// changed since this edit was made (its `conflicts`); [applied] is false
  /// when the server wrote nothing.
  Future<void> markOptimisticTransactionUpdateSynced({
    required ExpenseEntry entry,
    required String clientMutationId,
    Iterable<String> keptColumns = const <String>[],
    bool applied = true,
  }) async {
    _runInTransaction(() {
      final appliedColumns = applied
          ? _appliedEditColumns(clientMutationId, keptColumns)
          : const <String>{};
      _settledTransactionEdits[entry.id] = (
        columns: appliedColumns,
        confirmed: entry.toJson(),
      );
      if (_transactionMutationStillOwnsEntry(entry.id, clientMutationId)) {
        _upsertTransaction(
          entry,
          syncStatus: localSyncStatusSynced,
          preserveLocalPending: false,
        );
        _rebuildSummary(_SummaryKey.fromEntry(entry));
      } else {
        _rebaseNextTransactionUpdate(
          clientMutationId,
          entry,
          appliedColumns: appliedColumns,
        );
      }
      // The series of an edit that also changed future amounts: the server's
      // copies may replace it again.
      _db.execute(
        'UPDATE local_transactions SET sync_status = ? '
        'WHERE client_mutation_id = ? AND is_recurring = 1',
        [localSyncStatusSynced, clientMutationId],
      );
      _markMutationStatus(
        clientMutationId: clientMutationId,
        status: localMutationStatusSynced,
      );
    });

    _notifyChanged();
  }

  Future<void> rollbackOptimisticTransactionUpdate({
    required ExpenseEntry originalEntry,
    required String clientMutationId,
    required Object error,
  }) async {
    final touched = <_SummaryKey>{_SummaryKey.fromEntry(originalEntry)};
    final updatedKey = _summaryKeyForTransactionId(originalEntry.id);
    if (updatedKey != null) touched.add(updatedKey);

    _runInTransaction(() {
      if (_transactionMutationStillOwnsEntry(
        originalEntry.id,
        clientMutationId,
      )) {
        _upsertTransaction(
          originalEntry,
          syncStatus: localSyncStatusSynced,
          preserveLocalPending: false,
        );
        for (final key in touched) {
          _rebuildSummary(key);
        }
      }
      _markMutationCancelledRow(
        clientMutationId: clientMutationId,
        error: error,
      );
    });

    _notifyChanged();
  }

  Future<void> writeOptimisticTransactionDelete({
    required List<ExpenseEntry> entries,
    required String clientMutationId,
    required Map<String, dynamic> payload,
    String? actingUserId,
    String operation = 'delete_transaction',
    ExpenseEntry? relatedOriginalEntry,
    ExpenseEntry? relatedUpdatedEntry,
  }) async {
    if (entries.isEmpty) return;
    entries = entries.map(withStoredRecurringLink).toList(growable: false);

    final outboxPayload = <String, dynamic>{
      ...payload,
      'originalEntries': entries.map((entry) => entry.toJson()).toList(),
      if (relatedOriginalEntry != null)
        'relatedOriginalEntry': relatedOriginalEntry.toJson(),
    };
    final touched = <_SummaryKey>{
      ...entries.map(_SummaryKey.fromEntry),
      if (relatedOriginalEntry != null)
        _SummaryKey.fromEntry(relatedOriginalEntry),
      if (relatedUpdatedEntry != null)
        _SummaryKey.fromEntry(relatedUpdatedEntry),
    };
    _runInTransaction(() {
      for (final entry in entries) {
        _upsertTransactionTombstone(
          entry: entry,
          clientMutationId: clientMutationId,
          status: localMutationStatusQueued,
          fallbackUserId: actingUserId,
        );
        _db.execute('DELETE FROM local_transactions WHERE id = ?', [entry.id]);
      }
      if (relatedUpdatedEntry != null) {
        _upsertTransaction(
          relatedUpdatedEntry.copyWith(clientMutationId: clientMutationId),
          syncStatus: localSyncStatusLocal,
        );
      }
      _enqueueMutationRow(
        clientMutationId: clientMutationId,
        entityType: 'transaction',
        entityId: entries.map((entry) => entry.id).join(','),
        operation: operation,
        payload: outboxPayload,
      );

      for (final key in touched) {
        _rebuildSummary(key);
      }
    });

    _notifyChanged();
  }

  /// [entry] with the series link of its stored row. Some lists (Home's recent
  /// transactions) show a payment without the link or without its slot date.
  /// A payment with an unsent edit is the stored row itself: the list may
  /// still show it as it was before (its old wallet after "No wallet").
  ExpenseEntry withStoredRecurringLink(ExpenseEntry entry) {
    if (entry.isRecurring) return entry;
    final row = _db.select('SELECT * FROM local_transactions WHERE id = ?', [
      entry.id,
    ]).firstOrNull;
    if (row == null) return entry;
    final stored = _entryFromTransactionRow(row);
    if (stored.parentRecurringId?.trim().isNotEmpty == true &&
        row['sync_status'] == localSyncStatusLocal) {
      return stored;
    }
    final confirmationSource =
        entry.recurringConfirmationSource ?? stored.recurringConfirmationSource;
    if (entry.parentRecurringId?.trim().isNotEmpty == true &&
        entry.scheduledOccurrenceDate != null) {
      return entry.copyWith(recurringConfirmationSource: confirmationSource);
    }
    return entry.copyWith(
      parentRecurringId: stored.parentRecurringId,
      scheduledOccurrenceDate: stored.scheduledOccurrenceDate,
      recurringConfirmationSource: confirmationSource,
    );
  }

  /// Slots of recurring payments this device deleted and the server has not
  /// confirmed yet: unpaid again. The server resets them with the delete, so
  /// they are derived from the queued deletes and nothing is stored for them:
  /// a refused delete puts the series back exactly as it was. A slot paid or
  /// skipped again since is not listed.
  ///
  /// [asOf] is when a server answer was requested. It also lists the deletes
  /// confirmed since, whose slots that answer can still show as paid.
  List<LocalReopenedRecurringSlot> reopenedRecurringSlots({
    DateTime? asOf,
    bool includePaidAgain = false,
  }) {
    final rows = _db.select(
      '''
      SELECT * FROM local_mutation_outbox
      WHERE entity_type = 'transaction'
        AND (status IN (?, ?, ?) OR (status = ? AND ? IS NOT NULL
          AND julianday(updated_at) > julianday(?)))
        AND operation IN ('delete_transaction', ?, 'skip_recurring_occurrence')
      ORDER BY id
      ''',
      [
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
        localMutationStatusSynced,
        asOf == null ? null : _instant(asOf),
        asOf == null ? null : _instant(asOf),
        localRecurringOccurrenceConfirmationMutationOperation,
      ],
    );
    final slots = <String, LocalReopenedRecurringSlot>{};
    for (final mutation in rows.map(_mutationFromRow)) {
      final payload = _tryDecodeJsonObject(mutation.payloadJson) ?? const {};
      if (mutation.operation != 'delete_transaction') {
        for (final key in _recurringSlotKeys(mutation.operation, payload)) {
          final slot = slots[key];
          if (slot == null) continue;
          slots[key] = LocalReopenedRecurringSlot(
            recurringId: slot.recurringId,
            date: slot.date,
            amountCents: slot.amountCents,
            isConfirmed: slot.isConfirmed,
            isPaidAgain: true,
          );
        }
        continue;
      }
      for (final slot in _reopenedSlotsOf(payload)) {
        slots[_recurringSlotKey(
          slot.recurringId,
          _dateOnly(slot.date),
        )] = LocalReopenedRecurringSlot(
          recurringId: slot.recurringId,
          date: slot.date,
          amountCents: slot.amountCents,
          isConfirmed: mutation.status == localMutationStatusSynced,
        );
      }
    }
    return [
      for (final slot in slots.values)
        if (includePaidAgain || !slot.isPaidAgain) slot,
    ];
  }

  /// The slots a queued delete reopens. A delete queued by an app version
  /// that did not record them lists the deleted payments themselves.
  static List<LocalReopenedRecurringSlot> _reopenedSlotsOf(
    Map<String, dynamic> deletePayload,
  ) {
    final recorded = deletePayload[localReopenedRecurringSlotsField];
    final originals = deletePayload['originalEntries'];
    final slots = recorded is List
        ? recorded
        : [
            if (originals is List)
              for (final row in originals.whereType<Map>())
                if (row['is_recurring'] != true)
                  {
                    'recurringId': row['parent_recurring_id'],
                    'date': row['scheduled_occurrence_date'],
                    'amountCents': row['amount_cents'],
                  },
          ];
    return slots
        .map(LocalReopenedRecurringSlot.tryParse)
        .whereType<LocalReopenedRecurringSlot>()
        .toList(growable: false);
  }

  /// Whether [mutation] deletes the payment of a recurring slot.
  bool deletesRecurringPayment(LocalMutationOutboxData mutation) =>
      mutation.operation == 'delete_transaction' &&
      _recurringSlotKeys(
        mutation.operation,
        _tryDecodeJsonObject(mutation.payloadJson) ?? const {},
      ).isNotEmpty;

  /// Which of [transactionIds] this device deleted.
  Set<String> deletedTransactionIds(Iterable<String> transactionIds) {
    final ids = transactionIds.toSet();
    if (ids.isEmpty) return const {};
    return {
      for (final row in _db.select(
        'SELECT transaction_id FROM local_transaction_tombstones '
        'WHERE transaction_id IN (${List.filled(ids.length, '?').join(',')})',
        [...ids],
      ))
        row['transaction_id'] as String,
    };
  }

  /// Whether the outbox row [clientMutationId] of an earlier payment of this
  /// slot is history: it was settled, or a later change of the slot (the
  /// deletion of that payment) waits behind it. Reusing the row would send the
  /// new payment from the old position, ahead of that change.
  bool isPastRecurringPayment(
    String clientMutationId,
    String recurringId,
    DateTime date,
  ) {
    final row = _db.select(
      'SELECT id, status FROM local_mutation_outbox WHERE client_mutation_id = ?',
      [clientMutationId],
    ).firstOrNull;
    if (row == null) return false;
    if (!const {
      localMutationStatusQueued,
      localMutationStatusFailed,
      localMutationStatusSyncing,
    }.contains(row['status'])) {
      return true;
    }
    final key = _recurringSlotKey(recurringId, _dateOnly(date));
    return _activeMutationsInServerOrder().any(
      (item) =>
          item.$1.id > _rowInt(row['id']) &&
          _serverOrderKeys(item.$1).contains(key),
    );
  }

  /// Edits of a recurring payment that a later delete of that payment in
  /// [deletes] makes pointless, by outbox id. Such an edit names only the
  /// series and the date: sent after the slot was paid again, it would change
  /// the new payment. One already being sent keeps its place in the queue.
  /// So does an edit that also changes the series' future amounts, with the
  /// edits before it: that change outlives the payment, so the delete waits.
  Set<int> _editsOfDeletedPayments(
    Iterable<LocalMutationOutboxData> edits,
    Iterable<LocalMutationOutboxData> deletes, {
    bool includeSending = false,
  }) {
    final slotEdits = edits
        .where((edit) => edit.operation == 'update_recurring_occurrence')
        .toList(growable: false);
    final candidates = slotEdits
        .where(
          (edit) =>
              !changesFutureRecurringAmounts(edit) &&
              (includeSending || edit.status != localMutationStatusSyncing),
        )
        .toList(growable: false);
    if (candidates.isEmpty) return const {};
    final kept = [
      for (final edit in slotEdits)
        if (changesFutureRecurringAmounts(edit))
          (id: edit.id, keys: _serverOrderKeys(edit)),
    ];
    final deleted = [
      for (final delete in deletes)
        if (delete.operation == 'delete_transaction')
          (id: delete.id, keys: _serverOrderKeys(delete)),
    ];
    return {
      for (final edit in candidates)
        if (deleted.any(
          (delete) =>
              delete.id > edit.id &&
              _serverOrderKeys(edit).any(delete.keys.contains) &&
              !kept.any(
                (later) =>
                    later.id > edit.id &&
                    later.id < delete.id &&
                    _serverOrderKeys(edit).any(later.keys.contains),
              ),
        ))
          edit.id,
    };
  }

  /// Whether [mutation] edits a recurring payment and, with it, the amount of
  /// the series' future payments.
  static bool changesFutureRecurringAmounts(LocalMutationOutboxData mutation) {
    if (mutation.operation != 'update_recurring_occurrence') return false;
    final request = _tryDecodeJsonObject(mutation.payloadJson)?['requestBody'];
    return request is Map && request['updateFutureAmount'] == true;
  }

  /// The series a queued recurring payment change names.
  static Set<String> recurringSeriesIdsOf(LocalMutationOutboxData mutation) {
    final request = _tryDecodeJsonObject(mutation.payloadJson)?['requestBody'];
    final id = request is Map ? request['recurringId'] : null;
    return {if (id is String && id.isNotEmpty) id};
  }

  /// Unconfirmed edits of [userId] that also change future amounts.
  Future<List<LocalMutationOutboxData>> getActiveFutureAmountEdits(
    String userId,
  ) async => [
    for (final (mutation, _) in _activeMutationsInServerOrder())
      if (changesFutureRecurringAmounts(mutation) &&
          transactionMutationOwner(
                _tryDecodeJsonObject(mutation.payloadJson) ?? const {},
              ) ==
              userId)
        mutation,
  ];

  /// Whether the queued delete [clientMutationId] comes after an edit of the
  /// same payment that also changes future amounts: only the outbox may send
  /// it then, behind that edit.
  Future<bool> deleteWaitsForFutureAmountEdit(String clientMutationId) async {
    final active = [
      for (final (mutation, _) in _activeMutationsInServerOrder()) mutation,
    ];
    final delete = active
        .where((item) => item.clientMutationId == clientMutationId)
        .firstOrNull;
    if (delete == null) return false;
    final keys = _serverOrderKeys(delete);
    return active.any(
      (item) =>
          item.id < delete.id &&
          changesFutureRecurringAmounts(item) &&
          _serverOrderKeys(item).any(keys.contains),
    );
  }

  /// A later change queued on top of the refused [edit] keeps, as its own
  /// "before", values the server never had. It gets the ones from before
  /// [edit]: its own refusal must not bring the refused values back.
  void _passBeforeCopiesOn(LocalMutationOutboxData edit) {
    final payment = _originalEntryFromMutationPayload(edit);
    final series = _relatedOriginalEntryFromMutationPayload(edit);
    final refused = _tryDecodeJsonObject(edit.payloadJson)?['requestBody'];
    final refusedAmount = refused is Map && refused['amount'] is num
        ? ((refused['amount'] as num) * 100).round()
        : null;
    final later = [
      for (final (mutation, _) in _activeMutationsInServerOrder())
        if (mutation.id > edit.id) mutation,
    ]..sort((a, b) => a.id - b.id);
    void rewrite(
      LocalMutationOutboxData mutation,
      Map<String, dynamic> payload,
    ) => _db.execute(
      'UPDATE local_mutation_outbox SET payload_json = ? WHERE id = ?',
      [jsonEncode(payload), mutation.id],
    );
    if (payment != null) {
      for (final next in later) {
        final payload = _tryDecodeJsonObject(next.payloadJson);
        if (next.operation != 'update_recurring_occurrence' ||
            payload == null ||
            !_payloadEntryReferencesId(payload['originalEntry'], payment.id)) {
          continue;
        }
        rewrite(next, {...payload, 'originalEntry': payment.toJson()});
        break;
      }
    }
    if (series == null || refusedAmount == null) return;
    // Any later change of the series: another payment's edit, a payment with
    // a new future amount, an undo. Only the amount came from [edit].
    for (final next in later) {
      final row = _db.select(
        'SELECT payload_json FROM local_mutation_outbox WHERE id = ?',
        [next.id],
      ).first;
      final payload = _tryDecodeJsonObject(row['payload_json'] as String);
      final before = payload?['relatedOriginalEntry'];
      if (payload == null || !_payloadEntryReferencesId(before, series.id)) {
        continue;
      }
      if ((before as Map)['amount_cents'] == refusedAmount) {
        rewrite(next, {
          ...payload,
          'relatedOriginalEntry': {
            ...before,
            'amount_cents': series.amountCents,
          },
        });
      }
      break;
    }
  }

  /// Puts back the series a refused edit of a deleted payment had changed for
  /// future payments. The slots excluded by now stay as they are: the delete
  /// may have reopened the edited one since the copy was taken.
  void _undoFutureAmount(LocalMutationOutboxData edit) {
    final series = _relatedOriginalEntryFromMutationPayload(edit);
    if (series == null ||
        !_transactionMutationStillOwnsEntry(series.id, edit.clientMutationId)) {
      return;
    }
    final current = _decodeJsonMap(
      _db.select(
            'SELECT recurrence_rule_json FROM local_transactions WHERE id = ?',
            [series.id],
          ).first['recurrence_rule_json']
          as String?,
    );
    final rule = series.recurrenceRuleJson;
    _upsertTransaction(
      rule == null || current == null
          ? series
          : series.copyWith(
              recurrenceRuleJson: {
                ...rule,
                'excluded_dates': current['excluded_dates'],
              },
            ),
      syncStatus: localSyncStatusSynced,
      preserveLocalPending: false,
    );
    _rebuildSummary(_SummaryKey.fromEntry(series));
  }

  /// A queued delete of the payment keeps the copy it would restore. When an
  /// edit made before it is refused, that copy is the one before the edit.
  void _undoEditInQueuedDelete(
    LocalMutationOutboxData edit,
    ExpenseEntry original,
  ) {
    // A later edit still queued decides what the delete would restore.
    if (_activeMutationsInServerOrder().any(
      (item) =>
          item.$1.id > edit.id &&
          item.$1.operation == 'update_recurring_occurrence' &&
          item.$1.entityId == edit.entityId,
    )) {
      return;
    }
    final deletes = _db.select(
      "SELECT * FROM local_mutation_outbox WHERE id > ? "
      "AND operation = 'delete_transaction' AND status IN (?, ?, ?)",
      [
        edit.id,
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusSyncing,
      ],
    ).map(_mutationFromRow).toList(growable: false);
    for (final delete in deletes) {
      final payload = _tryDecodeJsonObject(delete.payloadJson);
      final rows = payload?['originalEntries'];
      if (payload == null ||
          rows is! List ||
          !rows.any((row) => _payloadEntryReferencesId(row, original.id))) {
        continue;
      }
      final slots = payload[localReopenedRecurringSlotsField];
      final slot = original.scheduledOccurrenceDate == null
          ? null
          : _dateOnly(original.scheduledOccurrenceDate!);
      _db.execute(
        'UPDATE local_mutation_outbox SET payload_json = ? WHERE id = ?',
        [
          jsonEncode({
            ...payload,
            'originalEntries': [
              for (final row in rows)
                _payloadEntryReferencesId(row, original.id)
                    ? original.toJson()
                    : row,
            ],
            if (slots is List)
              localReopenedRecurringSlotsField: [
                for (final item in slots)
                  item is Map &&
                          item['recurringId'] == original.parentRecurringId &&
                          item['date'] == slot
                      ? {...item, 'amountCents': original.amountCents}
                      : item,
              ],
          }),
          delete.id,
        ],
      );
    }
  }

  /// Whether the payment a queued edit changes was deleted here since, and
  /// the server has that delete: the edit must not be sent any more.
  bool isEditOfDeletedPayment(LocalMutationOutboxData edit) {
    if (edit.operation != 'update_recurring_occurrence') return false;
    final deletes = _db.select(
      "SELECT * FROM local_mutation_outbox WHERE id > ? AND status = ? "
      "AND operation = 'delete_transaction'",
      [edit.id, localMutationStatusSynced],
    ).map(_mutationFromRow);
    return _editsOfDeletedPayments(
      [edit],
      deletes,
      includeSending: true,
    ).isNotEmpty;
  }

  /// The server has no payment for the slot [mutation] edits or undoes: the
  /// local copy goes too, instead of the restore of other refusals. An edit's
  /// new future amount was refused with it. Returns false when this device
  /// itself deleted the payment.
  Future<bool> dropMissingRecurringPayment(
    LocalMutationOutboxData mutation, {
    bool restoreSeries = true,
  }) async {
    final isEdit = mutation.operation == 'update_recurring_occurrence';
    final originals = isEdit
        ? [?_originalEntryFromMutationPayload(mutation)]
        : _originalEntriesFromMutationPayload(mutation);
    final touched = <_SummaryKey>{};
    var deletedElsewhere = true;
    _runInTransaction(() {
      for (final original in originals) {
        final key = _summaryKeyForTransactionId(original.id);
        if (key != null) touched.add(key);
        touched.add(_SummaryKey.fromEntry(original));
        final tombstone = _db.select(
          'SELECT client_mutation_id FROM local_transaction_tombstones '
          'WHERE transaction_id = ?',
          [original.id],
        ).firstOrNull;
        if (tombstone != null &&
            tombstone['client_mutation_id'] != mutation.clientMutationId) {
          deletedElsewhere = false;
          _undoEditInQueuedDelete(mutation, original);
          continue;
        }
        final revision = _db.select(
          'SELECT server_revision FROM local_transactions WHERE id = ?',
          [original.id],
        ).firstOrNull?['server_revision'];
        // Keeps older cached answers from showing the payment again.
        _upsertTransactionTombstone(
          entry: original,
          clientMutationId: mutation.clientMutationId,
          status: '$_droppedTombstonePrefix${revision ?? 0}',
          fallbackUserId: transactionMutationOwner(
            _tryDecodeJsonObject(mutation.payloadJson) ?? const {},
          ),
        );
        _db.execute('DELETE FROM local_transactions WHERE id = ?', [
          original.id,
        ]);
      }
      if (restoreSeries && isEdit) {
        _passBeforeCopiesOn(mutation);
        _undoFutureAmount(mutation);
      } else {
        // The next server copy of the series may replace this one.
        _db.execute(
          'UPDATE local_transactions SET sync_status = ? '
          'WHERE client_mutation_id = ?',
          [localSyncStatusSynced, mutation.clientMutationId],
        );
      }
      for (final key in touched) {
        _rebuildSummary(key);
      }
    });
    _notifyChanged();
    return deletedElsewhere;
  }

  /// The server still lists these rows, so [clientMutationId] did not remove
  /// them after all (see [dropMissingRecurringPayment]).
  void forgetDroppedTransactions(
    String clientMutationId,
    Iterable<String> listedIds,
  ) {
    for (final id in listedIds) {
      if (_transactionTombstoneOwnedBy(id, clientMutationId)) {
        _deleteTransactionTombstone(id);
      }
    }
  }

  /// Puts back a row whose delete was refused. An edit the delete had
  /// superseded is pending again and owns the row.
  void _restoreDeletedTransaction(ExpenseEntry entry, String deleteMutationId) {
    _deleteTransactionTombstone(entry.id);
    final rows = _db.select(
      'SELECT * FROM local_mutation_outbox WHERE client_mutation_id = ? '
      "OR (operation = 'update_recurring_occurrence' AND status IN (?, ?, ?)) "
      'ORDER BY id',
      [
        deleteMutationId,
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusSyncing,
      ],
    ).map(_mutationFromRow).toList(growable: false);
    final delete = rows
        .where((row) => row.clientMutationId == deleteMutationId)
        .firstOrNull;
    final slot = entry.scheduledOccurrenceDate == null
        ? null
        : _recurringSlotKey(
            entry.parentRecurringId ?? '',
            _dateOnly(entry.scheduledOccurrenceDate!),
          );
    final edit = delete == null
        ? null
        : rows
              .where(
                (row) =>
                    row.operation == 'update_recurring_occurrence' &&
                    row.id < delete.id &&
                    (row.entityId == entry.id ||
                        _serverOrderKeys(row).contains(slot)),
              )
              .lastOrNull;
    _upsertTransaction(
      edit == null
          ? entry
          : entry.copyWith(clientMutationId: edit.clientMutationId),
      syncStatus: edit == null ? localSyncStatusSynced : localSyncStatusLocal,
      preserveLocalPending: false,
    );
  }

  static String _recurringSlotKey(String recurringId, String date) =>
      'recurring_slot:$recurringId|$date';

  /// The scheduled slots a queued transaction mutation changes.
  Set<String> _recurringSlotKeys(
    String operation,
    Map<String, dynamic> payload,
  ) {
    if (operation == 'delete_transaction') {
      final originals = payload['originalEntries'];
      return {
        if (originals is List)
          for (final row in originals.whereType<Map>())
            if (row['is_recurring'] != true &&
                row['parent_recurring_id'] is String &&
                row['scheduled_occurrence_date'] is String)
              _recurringSlotKey(
                row['parent_recurring_id'] as String,
                (row['scheduled_occurrence_date'] as String).split('T').first,
              ),
      };
    }
    final request = payload['requestBody'];
    return {
      if (operation.contains('recurring_occurrence') &&
          request is Map &&
          request['recurringId'] is String &&
          request['scheduledOccurrenceDate'] is String)
        _recurringSlotKey(
          request['recurringId'] as String,
          request['scheduledOccurrenceDate'] as String,
        ),
    };
  }

  /// [rule] without the dates of [slots] that belong to [recurringId].
  static Map<String, dynamic>? _ruleWithReopenedSlots(
    Map<String, dynamic>? rule,
    String recurringId,
    Iterable<LocalReopenedRecurringSlot> slots,
  ) {
    final excluded = rule?['excluded_dates'];
    if (rule == null || excluded is! List) return rule;
    final dates = {
      for (final slot in slots)
        if (slot.recurringId == recurringId) _dateOnly(slot.date),
    };
    if (!excluded.any(dates.contains)) return rule;
    return {
      ...rule,
      'excluded_dates': [
        for (final date in excluded)
          if (!dates.contains(date)) date,
      ],
    };
  }

  /// The server removed the deleted payments' slots from their series with
  /// the delete; the stored series follows without waiting for the next sync.
  void _storeReopenedSlots(String clientMutationId) {
    final row = _db.select(
      'SELECT payload_json FROM local_mutation_outbox '
      "WHERE client_mutation_id = ? AND operation = 'delete_transaction'",
      [clientMutationId],
    ).firstOrNull;
    final keys = {
      for (final slot in _reopenedSlotsOf(
        _tryDecodeJsonObject(row?['payload_json'] as String? ?? '') ??
            const {},
      ))
        _recurringSlotKey(slot.recurringId, _dateOnly(slot.date)),
    };
    final slots = reopenedRecurringSlots().where(
      (slot) => keys.contains(
        _recurringSlotKey(slot.recurringId, _dateOnly(slot.date)),
      ),
    );
    for (final recurringId in {for (final slot in slots) slot.recurringId}) {
      final series = _db.select(
        'SELECT recurrence_rule_json FROM local_transactions WHERE id = ?',
        [recurringId],
      ).firstOrNull;
      final rule = _decodeJsonMap(series?['recurrence_rule_json'] as String?);
      final next = _ruleWithReopenedSlots(rule, recurringId, slots);
      if (identical(next, rule)) continue;
      _db.execute(
        'UPDATE local_transactions SET recurrence_rule_json = ? WHERE id = ?',
        [_encodeJsonMap(next), recurringId],
      );
    }
  }

  /// Returns the queued edits of the deleted payments, dropped with them.
  Future<List<String>> markOptimisticTransactionDeleteSynced({
    required String clientMutationId,
  }) async {
    final droppedEdits = <String>[];
    _runInTransaction(() {
      final active = [
        for (final (mutation, _) in _activeMutationsInServerOrder()) mutation,
      ];
      final dropped = _editsOfDeletedPayments(
        active,
        active.where((item) => item.clientMutationId == clientMutationId),
      );
      for (final edit in active.where((item) => dropped.contains(item.id))) {
        droppedEdits.add(edit.clientMutationId);
        _markMutationCancelledRow(
          clientMutationId: edit.clientMutationId,
          error: 'The payment was deleted',
        );
      }
      _storeReopenedSlots(clientMutationId);
      _markMutationStatus(
        clientMutationId: clientMutationId,
        status: localMutationStatusSynced,
      );
      _markTransactionTombstonesSynced(clientMutationId);
      _db.execute(
        '''
        UPDATE local_transactions
        SET sync_status = ?
        WHERE client_mutation_id = ?
        ''',
        [localSyncStatusSynced, clientMutationId],
      );
    });
    return droppedEdits;
  }

  Future<void> markTransactionMutationExhausted({
    required LocalMutationOutboxData mutation,
  }) async {
    if (mutation.entityType != 'transaction') return;

    final ids = mutation.entityId
        .split(',')
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList(growable: false);
    if (ids.isEmpty) return;

    final touched = <_SummaryKey>{};
    _runInTransaction(() {
      if (_isTransactionDeleteOperation(mutation.operation)) {
        final originals = _originalEntriesFromMutationPayload(mutation);
        final relatedOriginal = _relatedOriginalEntryFromMutationPayload(
          mutation,
        );
        for (final original in originals) {
          // Only a server row can be restored as the server's copy; a local
          // id was never stored there.
          if (mutation.operation != 'unconfirm_recurring_occurrence' &&
              syncRecordIdChecksum(original.id) == null) {
            continue;
          }
          touched.add(_SummaryKey.fromEntry(original));
          _restoreDeletedTransaction(original, mutation.clientMutationId);
        }
        if (relatedOriginal != null &&
            _transactionMutationStillOwnsEntry(
              relatedOriginal.id,
              mutation.clientMutationId,
            )) {
          touched.add(_SummaryKey.fromEntry(relatedOriginal));
          _upsertTransaction(
            relatedOriginal,
            syncStatus: localSyncStatusSynced,
            preserveLocalPending: false,
          );
        }
        for (final key in touched) {
          _rebuildSummary(key);
        }
        return;
      }

      if (_isTransactionUpdateOperation(mutation.operation)) {
        if (mutation.operation == 'update_recurring_occurrence') {
          _passBeforeCopiesOn(mutation);
        }
        if (mutation.operation == 'batch_update_transaction') {
          final originals = _originalEntriesFromMutationPayload(mutation);
          for (final original in originals) {
            if (!_transactionMutationStillOwnsEntry(
              original.id,
              mutation.clientMutationId,
            )) {
              continue;
            }
            final currentKey = _summaryKeyForTransactionId(original.id);
            if (currentKey != null) touched.add(currentKey);
            touched.add(_SummaryKey.fromEntry(original));
            _upsertTransaction(
              original,
              syncStatus: localSyncStatusSynced,
              preserveLocalPending: false,
            );
          }
          for (final key in touched) {
            _rebuildSummary(key);
          }
          return;
        }
        final originalEntry = _originalEntryFromMutationPayload(mutation);
        if (originalEntry != null) {
          if (_transactionMutationStillOwnsEntry(
            originalEntry.id,
            mutation.clientMutationId,
          )) {
            final currentKey = _summaryKeyForTransactionId(originalEntry.id);
            if (currentKey != null) touched.add(currentKey);
            touched.add(_SummaryKey.fromEntry(originalEntry));
            _upsertTransaction(
              originalEntry,
              syncStatus: localSyncStatusSynced,
              preserveLocalPending: false,
            );
            final relatedOriginal = _relatedOriginalEntryFromMutationPayload(
              mutation,
            );
            if (relatedOriginal != null &&
                _transactionMutationStillOwnsEntry(
                  relatedOriginal.id,
                  mutation.clientMutationId,
                )) {
              touched.add(_SummaryKey.fromEntry(relatedOriginal));
              _upsertTransaction(
                relatedOriginal,
                syncStatus: localSyncStatusSynced,
                preserveLocalPending: false,
              );
            }
            for (final key in touched) {
              _rebuildSummary(key);
            }
          } else if (mutation.operation == 'update_transaction') {
            _rebaseNextTransactionUpdate(
              mutation.clientMutationId,
              originalEntry,
            );
          } else if (mutation.operation == 'update_recurring_occurrence') {
            // The payment was deleted since. The amount for future payments
            // was refused as well, and the delete may not bring it back.
            _undoEditInQueuedDelete(mutation, originalEntry);
            _undoFutureAmount(mutation);
          }
          // A newer mutation owns the row; never mark or overwrite it.
          return;
        }
      }

      if (mutation.operation ==
          localRecurringOccurrenceConfirmationMutationOperation) {
        final placeholders = List.filled(ids.length, '?').join(',');
        for (final id in ids) {
          final key = _summaryKeyForTransactionId(id);
          if (key != null) touched.add(key);
        }
        _db.execute(
          'DELETE FROM local_transactions WHERE id IN ($placeholders)',
          ids,
        );
        final relatedOriginal = _relatedOriginalEntryFromMutationPayload(
          mutation,
        );
        if (relatedOriginal != null &&
            _transactionMutationStillOwnsEntry(
              relatedOriginal.id,
              mutation.clientMutationId,
            )) {
          touched.add(_SummaryKey.fromEntry(relatedOriginal));
          _upsertTransaction(
            relatedOriginal,
            syncStatus: localSyncStatusSynced,
            preserveLocalPending: false,
          );
        }
        for (final key in touched) {
          _rebuildSummary(key);
        }
        return;
      }

      final placeholders = List.filled(ids.length, '?').join(',');
      for (final id in ids) {
        final key = _summaryKeyForTransactionId(id);
        if (key != null) touched.add(key);
      }
      _db.execute(
        '''
        UPDATE local_transactions
        SET sync_status = ?
        WHERE id IN ($placeholders)
        ''',
        [localSyncStatusFailed, ...ids],
      );
      for (final key in touched) {
        _rebuildSummary(key);
      }
    });

    _notifyChanged();
  }

  /// True when the stored row of [entryId] is the server's confirmed copy
  /// (synced, with no local change waiting).
  bool _transactionIsConfirmed(String entryId) {
    final rows = _db.select(
      'SELECT sync_status FROM local_transactions WHERE id = ? LIMIT 1',
      [entryId],
    );
    return rows.isNotEmpty &&
        rows.first['sync_status']?.toString() == localSyncStatusSynced;
  }

  bool _transactionMutationStillOwnsEntry(
    String entryId,
    String clientMutationId,
  ) {
    final rows = _db.select(
      'SELECT client_mutation_id FROM local_transactions WHERE id = ? LIMIT 1',
      [entryId],
    );
    return rows.isNotEmpty &&
        rows.first['client_mutation_id']?.toString() == clientMutationId;
  }

  bool _transactionTombstoneOwnedBy(String entryId, String clientMutationId) {
    final rows = _db.select(
      'SELECT client_mutation_id FROM local_transaction_tombstones WHERE transaction_id = ? LIMIT 1',
      [entryId],
    );
    return rows.isNotEmpty &&
        rows.first['client_mutation_id']?.toString() == clientMutationId;
  }

  /// Server field groups (kept or dropped together), as in
  /// shared/transaction-edit-baseline.ts.
  static const List<List<String>> _editColumnGroups = [
    ['amount_cents', 'currency'],
    ['date', 'created_at'],
    ['merchant', 'merchant_id', 'merchant_structured_name'],
    ['category', 'category_icon_key'],
    ['raw_text'],
    ['account_id'],
    ['household_id'],
    ['receipt_image_url'],
    ['is_recurring', 'recurrence_rule'],
    ['source'],
  ];

  /// Columns the server may change when it applies a column: the rest of its
  /// group, and what it derives from it (the merchant-identity trigger clears
  /// merchant_id when the merchant text or note changes; update-expense fills
  /// merchant_structured_name from merchant and re-resolves account_id after
  /// a Space or currency change).
  static const Map<String, List<String>> _editColumnEffects = {
    'raw_text': ['merchant_id', 'merchant_structured_name'],
    'merchant': ['merchant_id', 'merchant_structured_name'],
    'merchant_structured_name': ['merchant_id'],
    'household_id': ['account_id'],
    'currency': ['account_id'],
  };

  /// The last edit of each transaction confirmed in this session: the
  /// columns its application could have changed, and the row as stored.
  /// [_editBaselineFor] uses it while an edit screen opened before that
  /// confirmation is still showing the edit's preview.
  final Map<String, ({Set<String> columns, Map<String, dynamic> confirmed})>
  _settledTransactionEdits = {};

  /// The baseline of an edit made on [displayed]: the values the user saw.
  /// Where the screen still shows a preview of this device's previous edit,
  /// which has since been confirmed, the confirmed values replace the preview
  /// for the columns that edit applied (the server may have normalized them
  /// or changed them as a side effect). Every other difference from the
  /// stored row (another device's change that arrived while the screen was
  /// open) stays as shown, so that change is protected.
  Map<String, dynamic> _editBaselineFor(ExpenseEntry displayed) {
    final baseline = displayed.toJson();
    final settled = _settledTransactionEdits[displayed.id];
    if (settled == null || settled.columns.isEmpty) return baseline;
    final rows = _db.select(
      'SELECT * FROM local_transactions WHERE id = ? LIMIT 1',
      [displayed.id],
    );
    if (rows.isEmpty) return baseline;
    final stored = _entryFromTransactionRow(rows.first).toJson();
    for (final column in settled.columns) {
      if (!settled.confirmed.containsKey(column)) continue;
      if (jsonEncode(baseline[column]) == jsonEncode(stored[column])) continue;
      baseline[column] = settled.confirmed[column];
    }
    return baseline;
  }

  /// The columns an edit's application could have changed, in server form:
  /// the columns it wrote and their effects, minus every group in which the
  /// server kept a column ([keptColumns], the reply's conflicts).
  Set<String> _appliedEditColumns(
    String clientMutationId,
    Iterable<String> keptColumns,
  ) {
    final rows = _db.select(
      'SELECT payload_json FROM local_mutation_outbox WHERE client_mutation_id = ? LIMIT 1',
      [clientMutationId],
    );
    if (rows.isEmpty) return const <String>{};
    Map<String, dynamic>? payload;
    try {
      final decoded = jsonDecode(rows.first['payload_json'] as String);
      if (decoded is Map<String, dynamic>) payload = decoded;
    } catch (_) {
      return const <String>{};
    }
    final updates = payload?['updates'];
    if (updates is! Map) return const <String>{};
    String column(Object? key) => switch (key) {
      'householdId' => 'household_id',
      'accountId' => 'account_id',
      _ => '$key',
    };
    final kept = {for (final key in keptColumns) column(key)};
    final keptGroups = {
      for (final group in _editColumnGroups)
        if (group.any(kept.contains)) ...group,
      ...kept,
    };
    final written = {
      for (final key in updates.keys)
        if (!kept.contains(column(key))) column(key),
    };
    return {
      for (final written in written) ...{
        written,
        for (final group in _editColumnGroups)
          if (group.contains(written)) ...group,
        ...?_editColumnEffects[written],
      },
    }.difference(keptGroups);
  }

  /// The next queued edit of the same transaction after [settledMutationId]
  /// settled: its rollback row becomes [confirmedEntry], and its baseline
  /// becomes the settled edit's baseline with the server's values for
  /// [appliedColumns] (none when the settled edit was rejected or kept every
  /// field). It was made from the settled edit's local preview, so for the
  /// fields the server applied the confirmed values are what it saw; for the
  /// others the settled edit's baseline is, and a field another device
  /// changed since stays protected. The baseline counts as confirmed only if
  /// the settled edit's did.
  void _rebaseNextTransactionUpdate(
    String settledMutationId,
    ExpenseEntry confirmedEntry, {
    Set<String> appliedColumns = const <String>{},
  }) {
    final pendingEdits = _db.select(
      '''
        SELECT next.id, next.client_mutation_id, next.payload_json,
          settled.payload_json AS settled_payload, settled.id AS settled_id
        FROM local_mutation_outbox AS settled
        JOIN local_mutation_outbox AS next
          ON next.entity_type = settled.entity_type
          AND next.entity_id = settled.entity_id
          AND next.operation = settled.operation
          AND next.id > settled.id
          AND json_extract(next.payload_json, '\$.userId')
            IS json_extract(settled.payload_json, '\$.userId')
        WHERE settled.client_mutation_id = ?
          AND settled.entity_type = 'transaction'
          AND settled.operation = 'update_transaction'
          AND settled.entity_id = ?
          AND next.status IN (?, ?)
        ORDER BY next.id
    ''',
      [
        settledMutationId,
        confirmedEntry.id,
        localMutationStatusQueued,
        localMutationStatusFailed,
      ],
    );
    if (pendingEdits.isEmpty) return;

    Map<String, dynamic> settled = const <String, dynamic>{};
    try {
      final decoded = jsonDecode(
        pendingEdits.first['settled_payload'] as String,
      );
      if (decoded is Map<String, dynamic>) settled = decoded;
    } catch (_) {}
    final settledBaseline = settled['baselineEntry'] is Map
        ? settled['baselineEntry'] as Map
        : settled['originalEntry'] is Map
        ? settled['originalEntry'] as Map
        : null;
    final confirmedJson = confirmedEntry.toJson();
    final nextBaseline = <String, dynamic>{
      ...?settledBaseline?.cast<String, dynamic>(),
      for (final column in appliedColumns)
        if (confirmedJson.containsKey(column)) column: confirmedJson[column],
    };
    // Another queued write of the same transaction between the two (a batch
    // edit, an occurrence change) may have changed what the next edit saw.
    final interveningWrite = _db.select(
      '''
      SELECT 1 FROM local_mutation_outbox AS other
      WHERE other.id > ? AND other.id < ?
        AND other.entity_type = 'transaction'
        AND other.operation != 'update_transaction'
        AND (other.entity_id = ?
          OR (other.operation = 'batch_update_transaction'
            AND json_valid(other.payload_json)
            AND EXISTS (
              SELECT 1 FROM json_each(other.payload_json, '\$.transactionIds')
              WHERE json_each.value = ?
            )))
      LIMIT 1
      ''',
      [
        pendingEdits.first['settled_id'],
        pendingEdits.first['id'],
        confirmedEntry.id,
        confirmedEntry.id,
      ],
    ).isNotEmpty;
    final nextConfirmed =
        settled['baselineConfirmed'] == true &&
        settledBaseline != null &&
        !interveningWrite;

    // The next edit may have captured the previous edit's unconfirmed row.
    // Its rollback row is now the last confirmed row.
    _db.execute(
      '''
      UPDATE local_mutation_outbox
      SET payload_json = json_set(
        payload_json,
        '\$.originalEntry', json(?),
        '\$.baselineEntry', json(?),
        '\$.baselineConfirmed', json(?)
      )
      WHERE id = ?
      ''',
      [
        jsonEncode(confirmedJson),
        jsonEncode(nextBaseline),
        nextConfirmed ? 'true' : 'false',
        pendingEdits.first['id'],
      ],
    );

    final latestMutationId = pendingEdits.last['client_mutation_id'] as String;
    if (!_transactionMutationStillOwnsEntry(
          confirmedEntry.id,
          latestMutationId,
        ) ||
        _hasActiveTransactionTombstone(confirmedEntry.id)) {
      return;
    }

    // Keep every later edit visible without inheriting the settled edit's
    // unconfirmed fields. Legacy payloads without a patch can still dispatch.
    var projected = confirmedEntry;
    for (final row in pendingEdits) {
      final payload = jsonDecode(row['payload_json'] as String) as Map;
      final updates = payload['updates'];
      if (updates is! Map<String, dynamic>) return;
      projected = applyTransactionUpdate(
        projected,
        updates,
        optimisticMerchantDomain:
            payload['optimisticMerchantDomain'] as String?,
      );
    }
    final previousSummary = _summaryKeyForTransactionId(confirmedEntry.id);
    _upsertTransaction(
      projected.copyWith(clientMutationId: latestMutationId),
      syncStatus: localSyncStatusLocal,
    );
    for (final key in {
      if (previousSummary != null) previousSummary,
      _SummaryKey.fromEntry(projected),
    }) {
      _rebuildSummary(key);
    }
  }

  Future<bool> transactionMutationStillOwnsEntry({
    required String entryId,
    required String clientMutationId,
  }) async => _transactionMutationStillOwnsEntry(entryId, clientMutationId);

  ExpenseEntry? _originalEntryFromMutationPayload(
    LocalMutationOutboxData mutation,
  ) {
    try {
      final decoded = jsonDecode(mutation.payloadJson);
      if (decoded is! Map<String, dynamic>) return null;
      final original = decoded['originalEntry'];
      if (original is! Map<String, dynamic>) return null;
      return ExpenseEntry.fromJson(original);
    } catch (_) {
      return null;
    }
  }

  List<ExpenseEntry> _originalEntriesFromMutationPayload(
    LocalMutationOutboxData mutation,
  ) {
    try {
      final decoded = jsonDecode(mutation.payloadJson);
      if (decoded is! Map<String, dynamic>) return const [];
      final originals = decoded['originalEntries'];
      if (originals is! List) return const [];
      return originals
          .whereType<Map>()
          .map(
            (entry) => ExpenseEntry.fromJson(Map<String, dynamic>.from(entry)),
          )
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  ExpenseEntry? _relatedOriginalEntryFromMutationPayload(
    LocalMutationOutboxData mutation,
  ) {
    try {
      final decoded = jsonDecode(mutation.payloadJson);
      if (decoded is! Map<String, dynamic>) return null;
      final original = decoded['relatedOriginalEntry'];
      if (original is! Map) return null;
      return ExpenseEntry.fromJson(Map<String, dynamic>.from(original));
    } catch (_) {
      return null;
    }
  }

  Future<void> rollbackOptimisticTransactionDelete({
    required List<ExpenseEntry> entries,
    required String clientMutationId,
    required Object error,
  }) async {
    if (entries.isEmpty) return;

    // As queued: a shown row can lack the series link its stored row had.
    final queued = _db.select(
      'SELECT * FROM local_mutation_outbox WHERE client_mutation_id = ?',
      [clientMutationId],
    ).firstOrNull;
    if (queued != null) {
      final originals = _originalEntriesFromMutationPayload(
        _mutationFromRow(queued),
      );
      if (originals.isNotEmpty) entries = originals;
    }
    final touched = entries.map(_SummaryKey.fromEntry).toSet();
    _runInTransaction(() {
      for (final entry in entries) {
        _restoreDeletedTransaction(entry, clientMutationId);
      }
      _markMutationCancelledRow(
        clientMutationId: clientMutationId,
        error: error,
      );

      for (final key in touched) {
        _rebuildSummary(key);
      }
    });

    _notifyChanged();
  }

  Future<ExpenseEntry?> replaceOptimisticTransaction({
    required String optimisticId,
    required ExpenseEntry savedEntry,
    required String clientMutationId,
    bool receiptNeedsReplacement = false,
  }) async {
    if (receiptNeedsReplacement) _ensureLogoutJournal();
    final savedEntryWithMutationMetadata = savedEntry.copyWith(
      clientRecordId: savedEntry.clientRecordId ?? optimisticId,
      clientMutationId: savedEntry.clientMutationId ?? clientMutationId,
      idempotencyKey: savedEntry.idempotencyKey ?? clientMutationId,
    );
    final touched = <_SummaryKey>{};
    ExpenseEntry? reconciledEntry;
    _runInTransaction(() {
      final optimisticKey = _summaryKeyForTransactionId(optimisticId);
      if (optimisticKey != null) touched.add(optimisticKey);

      final localRows = _db.select(
        'SELECT * FROM local_transactions WHERE id = ? LIMIT 1',
        [optimisticId],
      );
      final localEntry = localRows.isEmpty
          ? null
          : _entryFromTransactionRow(localRows.first);
      final savedOccurrenceEntry = localEntry == null
          ? savedEntryWithMutationMetadata
          : savedEntryWithMutationMetadata.copyWith(
              parentRecurringId:
                  savedEntryWithMutationMetadata.parentRecurringId ??
                  localEntry.parentRecurringId,
              scheduledOccurrenceDate:
                  savedEntryWithMutationMetadata.scheduledOccurrenceDate ??
                  localEntry.scheduledOccurrenceDate,
              recurringConfirmedAt:
                  savedEntryWithMutationMetadata.recurringConfirmedAt ??
                  localEntry.recurringConfirmedAt,
              recurringConfirmationSource:
                  savedEntryWithMutationMetadata.recurringConfirmationSource ??
                  localEntry.recurringConfirmationSource,
            );
      final tombstoneRows = _db.select(
        '''
        SELECT client_mutation_id, status
        FROM local_transaction_tombstones
        WHERE transaction_id IN (?, ?)
        ORDER BY transaction_id = ? DESC
        LIMIT 1
        ''',
        // A second answer to the same save finds the delete under the stored ID.
        [optimisticId, savedEntryWithMutationMetadata.id, optimisticId],
      );

      _retargetPendingTransactionDependencies(
        optimisticId: optimisticId,
        canonicalId: savedEntryWithMutationMetadata.id,
      );

      _db.execute('DELETE FROM local_transactions WHERE id = ?', [
        optimisticId,
      ]);
      // Payments of a series created here stay in their slots.
      _db.execute(
        'UPDATE local_transactions SET parent_recurring_id = ? '
        'WHERE parent_recurring_id = ?',
        [savedEntryWithMutationMetadata.id, optimisticId],
      );
      if (tombstoneRows.isNotEmpty) {
        final tombstone = tombstoneRows.first;
        _deleteTransactionTombstone(optimisticId);
        _upsertTransactionTombstone(
          entry: savedEntryWithMutationMetadata,
          clientMutationId: tombstone['client_mutation_id'] as String,
          status: tombstone['status'] as String,
        );
      } else {
        final hasNewerLocalUpdate =
            localEntry != null &&
            localEntry.clientMutationId != null &&
            localEntry.clientMutationId != clientMutationId;
        reconciledEntry = hasNewerLocalUpdate
            ? localEntry.copyWith(
                id: savedEntryWithMutationMetadata.id,
                clientRecordId: savedEntryWithMutationMetadata.clientRecordId,
                idempotencyKey: savedEntryWithMutationMetadata.idempotencyKey,
                // Stored with it, unless the entry moved since.
                splitGroupId: localEntry.householdId == savedEntry.householdId
                    ? savedEntry.splitGroupId
                    : null,
              )
            : savedOccurrenceEntry;
        _upsertTransaction(
          reconciledEntry!,
          syncStatus: hasNewerLocalUpdate
              ? localSyncStatusLocal
              : localSyncStatusSynced,
          preserveLocalPending: false,
        );
        if (receiptNeedsReplacement &&
            savedEntry.receiptImageUrl?.isNotEmpty != true &&
            reconciledEntry!.receiptImageUrl?.isNotEmpty != true) {
          _db.execute('INSERT OR IGNORE INTO $_receiptNotices VALUES (?, ?)', [
            savedEntry.userId,
            savedEntry.id,
          ]);
        }
        touched.add(_SummaryKey.fromEntry(reconciledEntry!));
      }
      _markMutationStatus(
        clientMutationId: clientMutationId,
        status: localMutationStatusSynced,
      );

      for (final key in touched) {
        _rebuildSummary(key);
      }
    });

    _notifyChanged();
    return reconciledEntry;
  }

  void _retargetPendingTransactionDependencies({
    required String optimisticId,
    required String canonicalId,
  }) {
    final mutations = _db.select(
      '''
      SELECT client_mutation_id, entity_id, operation, payload_json
      FROM local_mutation_outbox
      WHERE entity_type IN (?, ?)
        AND status IN (?, ?, ?)
        AND operation IN (?, ?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        'transaction',
        'recurring_occurrence',
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusSyncing,
        'update_transaction',
        'delete_transaction',
        'update_recurring_occurrence',
        'unconfirm_recurring_occurrence',
        // Changes of a series created on this device.
        'delete_recurring_template',
        'skip_recurring_occurrence',
        localRecurringOccurrenceConfirmationMutationOperation,
        'invoke_function',
      ],
    );
    for (final mutation in mutations) {
      final payload = _tryDecodeJsonObject(
        mutation['payload_json']?.toString() ?? '',
      );
      if (payload == null ||
          !_transactionPayloadReferencesId(payload, optimisticId)) {
        continue;
      }
      final rewrittenPayload = _retargetTransactionPayloadId(
        payload,
        optimisticId: optimisticId,
        canonicalId: canonicalId,
      );
      final entityId = _retargetTransactionIdList(
        mutation['entity_id']?.toString(),
        optimisticId: optimisticId,
        canonicalId: canonicalId,
      );
      _db.execute(
        '''
        UPDATE local_mutation_outbox
        SET entity_id = ?, payload_json = ?, updated_at = ?
        WHERE client_mutation_id = ?
        ''',
        [
          entityId,
          jsonEncode(rewrittenPayload),
          _instant(DateTime.now().toUtc()),
          mutation['client_mutation_id'],
        ],
      );
    }
  }

  /// A delete queued under the ID this device gave an entry or a recurring
  /// series, after it was stored (one queued before that is moved with the
  /// create, see [replaceOptimisticTransaction]). A local ID never deletes
  /// anything on the server: it refuses an entry's, and a series' is taken
  /// as never stored. In one transaction: moves the delete, and every other
  /// waiting change of the entry, to the stored entry, which leaves this
  /// device as the delete intended, and puts [sending] back in line to be
  /// sent under the stored ID. False when it names nothing stored from this
  /// device.
  Future<bool> retargetStoredTransactionDelete(
    LocalMutationOutboxData sending,
  ) async {
    final payload = _tryDecodeJsonObject(sending.payloadJson);
    if (payload == null || sending.entityType != 'transaction') return false;
    // Only IDs the payload itself names: moving them rewrites it, and a
    // rewritten change is sent again instead of being taken as sent.
    final localIds = '${payload['expenseIds'] ?? sending.entityId}'
        .split(',')
        .map((id) => id.trim())
        .where(
          (id) =>
              id.isNotEmpty &&
              syncRecordIdChecksum(id) == null &&
              _transactionPayloadReferencesId(payload, id),
        )
        .toSet();
    if (localIds.isEmpty) return false;
    var moved = false;
    _runInTransaction(() {
      final touched = <_SummaryKey>{};
      for (final localId in localIds) {
        final rows = _db.select(
          'SELECT * FROM local_transactions '
          'WHERE client_record_id = ? AND id != ? LIMIT 2',
          [localId, localId],
        );
        if (rows.length != 1) continue;
        final stored = _entryFromTransactionRow(rows.single);
        if (syncRecordIdChecksum(stored.id) == null) continue;
        final tombstones = _db.select(
          'SELECT client_mutation_id, status FROM local_transaction_tombstones '
          'WHERE transaction_id = ?',
          [localId],
        );
        _retargetPendingTransactionDependencies(
          optimisticId: localId,
          canonicalId: stored.id,
        );
        _deleteTransactionTombstone(localId);
        _upsertTransactionTombstone(
          entry: stored,
          clientMutationId: tombstones.isEmpty
              ? sending.clientMutationId
              : tombstones.first['client_mutation_id'] as String,
          status: tombstones.isEmpty
              ? localMutationStatusQueued
              : tombstones.first['status'] as String,
        );
        touched.add(_SummaryKey.fromEntry(stored));
        _db.execute('DELETE FROM local_transactions WHERE id = ?', [stored.id]);
        moved = true;
      }
      if (!moved) return;
      _db.execute(
        'UPDATE local_mutation_outbox SET status = ?, retry_after = NULL '
        'WHERE client_mutation_id = ? AND status IN (?, ?, ?)',
        [
          localMutationStatusQueued,
          sending.clientMutationId,
          localMutationStatusQueued,
          localMutationStatusFailed,
          localMutationStatusSyncing,
        ],
      );
      for (final key in touched) {
        _rebuildSummary(key);
      }
    });
    if (moved) _notifyChanged();
    return moved;
  }

  bool _transactionPayloadReferencesId(
    Map<String, dynamic> payload,
    String id,
  ) {
    final request = payload['requestBody'];
    return payload['expenseId'] == id ||
        (request is Map && request['recurringId'] == id) ||
        _transactionIdListContains(payload['expenseIds'], id) ||
        _payloadEntryReferencesId(payload['originalEntry'], id) ||
        (payload['originalEntries'] is List &&
            (payload['originalEntries'] as List).any(
              (entry) => _payloadEntryReferencesId(entry, id),
            ));
  }

  bool _payloadEntryReferencesId(Object? value, String id) {
    return value is Map && value['id']?.toString() == id;
  }

  Map<String, dynamic> _retargetTransactionPayloadId(
    Map<String, dynamic> payload, {
    required String optimisticId,
    required String canonicalId,
  }) {
    Object? rewrite(Object? value, {String? key}) {
      if (value is Map) {
        return {
          for (final entry in value.entries)
            entry.key.toString(): rewrite(
              entry.value,
              key: entry.key.toString(),
            ),
        };
      }
      if (value is List) {
        return value.map((entry) => rewrite(entry)).toList(growable: false);
      }
      if (key == 'expenseIds' && value is String) {
        return _retargetTransactionIdList(
          value,
          optimisticId: optimisticId,
          canonicalId: canonicalId,
        );
      }
      if (value == optimisticId && key != 'clientRecordId') {
        return canonicalId;
      }
      return value;
    }

    return Map<String, dynamic>.from(rewrite(payload) as Map);
  }

  bool _transactionIdListContains(Object? value, String id) {
    return value is String &&
        value.split(',').map((value) => value.trim()).contains(id);
  }

  String _retargetTransactionIdList(
    String? value, {
    required String optimisticId,
    required String canonicalId,
  }) {
    if (value == null || value.isEmpty) return canonicalId;
    return value
        .split(',')
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .map((id) => id == optimisticId ? canonicalId : id)
        .join(',');
  }

  Future<void> rollbackOptimisticTransaction({
    required String optimisticId,
    required String clientMutationId,
    required Object error,
  }) async {
    final touched = <_SummaryKey>{};
    _runInTransaction(() {
      final optimisticKey = _summaryKeyForTransactionId(optimisticId);
      if (optimisticKey != null) touched.add(optimisticKey);

      _db.execute('DELETE FROM local_transactions WHERE id = ?', [
        optimisticId,
      ]);
      _markMutationCancelledRow(
        clientMutationId: clientMutationId,
        error: error,
      );
      _cancelMutationsOfExpense(optimisticId, error);

      for (final key in touched) {
        _rebuildSummary(key);
      }
    });

    _notifyChanged();
  }

  /// Edits, Pocket decisions and policy changes queued for an expense that will
  /// never reach the server: they could only wait forever, or be refused.
  void _cancelMutationsOfExpense(String expenseId, Object error) {
    _db.execute(
      '''
      UPDATE local_mutation_outbox
      SET status = ?, last_error = ?, retry_after = NULL, updated_at = ?
      WHERE status IN (?, ?, ?)
        AND json_valid(payload_json)
        AND (entity_type = 'pocket_assignment'
          OR entity_type = 'transaction' AND operation = 'update_transaction')
        AND json_extract(payload_json, '\$.expenseId') = ?
      ''',
      [
        localMutationStatusCancelled,
        error.toString(),
        _instant(DateTime.now()),
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusSyncing,
        expenseId,
      ],
    );
  }

  /// Status of the local create of [transactionId], if one was queued.
  Future<String?> transactionCreateStatus(String transactionId) async {
    final rows = _db.select(
      '''
      SELECT status FROM local_mutation_outbox
      WHERE entity_type = 'transaction' AND operation = 'create'
        AND entity_id = ?
      ORDER BY id DESC
      LIMIT 1
      ''',
      [transactionId],
    );
    return rows.isEmpty ? null : rows.first['status'] as String?;
  }

  Future<bool> cancelQueuedOptimisticTransactions({
    required Iterable<String> transactionIds,
    required Object error,
  }) async {
    final normalized = transactionIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    if (normalized.isEmpty) return false;

    var cancelled = false;
    final touched = <_SummaryKey>{};
    _runInTransaction(() {
      final mutationIdsByTransactionId = <String, String>{};
      final unconfirmedSaves = <String, Map<String, dynamic>>{};
      for (final transactionId in normalized) {
        final transactionRows = _db.select(
          '''
          SELECT sync_status
          FROM local_transactions
          WHERE id = ?
          LIMIT 1
          ''',
          [transactionId],
        );
        if (transactionRows.isEmpty ||
            transactionRows.first['sync_status'] != localSyncStatusLocal) {
          return;
        }

        final mutationRows = _db.select(
          '''
          SELECT client_mutation_id, entity_type, entity_id, operation, status,
                 payload_json
          FROM local_mutation_outbox
          WHERE entity_type = ?
            AND entity_id = ?
            AND operation = ?
          LIMIT 1
          ''',
          ['transaction', transactionId, 'create'],
        );
        if (mutationRows.isEmpty) return;

        final mutation = mutationRows.first;
        final status = mutation['status'] as String?;
        // A create held for review was never stored either.
        final isQueuedOrFailed =
            status == localMutationStatusQueued ||
            status == localMutationStatusFailed ||
            status == localMutationStatusNeedsReview;
        final isMatchingCreate =
            mutation['entity_type'] == 'transaction' &&
            mutation['entity_id'] == transactionId &&
            mutation['operation'] == 'create';

        if (!isQueuedOrFailed || !isMatchingCreate) {
          return;
        }

        final clientMutationId = mutation['client_mutation_id'] as String?;
        if (clientMutationId == null || clientMutationId.isEmpty) return;
        mutationIdsByTransactionId[transactionId] = clientMutationId;
        final unconfirmed = _unconfirmedSaveDelete(mutation);
        if (unconfirmed != null) unconfirmedSaves[transactionId] = unconfirmed;
      }

      for (final entry in mutationIdsByTransactionId.entries) {
        final transactionId = entry.key;
        final clientMutationId = entry.value;
        final key = _summaryKeyForTransactionId(transactionId);
        if (key != null) touched.add(key);

        _db.execute('DELETE FROM local_transactions WHERE id = ?', [
          transactionId,
        ]);
        _markMutationCancelledRow(
          clientMutationId: clientMutationId,
          error: error,
        );
        _cancelMutationsOfExpense(transactionId, error);
        final unconfirmed = unconfirmedSaves[transactionId];
        if (unconfirmed != null) {
          _enqueueMutationRow(
            clientMutationId: '$clientMutationId:unconfirmed',
            entityType: 'transaction',
            entityId: transactionId,
            operation: localUnconfirmedSaveDeleteOperation,
            payload: unconfirmed,
          );
        }
      }

      for (final key in touched) {
        _rebuildSummary(key);
      }
      cancelled = true;
    });

    if (cancelled) _notifyChanged();
    return cancelled;
  }

  /// What deletes the server's copy of the queued save [create], cancelled on
  /// this device. The queue or the screen that made the entry may have sent
  /// it without a reply reaching this device, and the server may have stored
  /// it; cancelling it here alone would leave that copy. The save itself is
  /// never sent again. Null when the server answered that it stored nothing
  /// (held for review), or the save has no key to find its copy by.
  Map<String, dynamic>? _unconfirmedSaveDelete(Map<String, Object?> create) {
    if (create['status'] == localMutationStatusNeedsReview) return null;
    final payload = _tryDecodeJsonObject('${create['payload_json'] ?? ''}');
    final request = payload?['requestBody'];
    if (payload == null ||
        request is! Map ||
        !const {
          'save-expense',
          'save-income',
        }.contains(payload['functionName'])) {
      return null;
    }
    // The key the server stores the entry under (save-expense, save-income).
    String? text(Object? value) =>
        value is String && value.trim().isNotEmpty ? value.trim() : null;
    final key =
        text(request['idempotencyKey']) ?? text(request['clientMutationId']);
    final owner = transactionMutationOwner(payload);
    if (key == null || owner == null) return null;
    return {'userId': owner, 'saveKey': key};
  }

  Future<bool> hasPendingOptimisticTransactionCreate(
    String transactionId,
  ) async {
    final rows = _db.select(
      '''
      SELECT 1
      FROM local_mutation_outbox
      WHERE entity_type = ?
        AND entity_id = ?
        AND operation = ?
        AND status IN (?, ?, ?)
      LIMIT 1
      ''',
      [
        'transaction',
        transactionId,
        'create',
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusSyncing,
      ],
    );
    return rows.isNotEmpty;
  }

  Future<void> deleteTransactionsByIds(List<String> ids) async {
    final normalizedIds = ids
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    if (normalizedIds.isEmpty) return;

    final touched = <_SummaryKey>{};
    var removed = 0;
    _runInTransaction(() {
      for (final id in normalizedIds) {
        final key = _summaryKeyForTransactionId(id);
        if (key == null) continue;
        _db.execute(
          '''
          DELETE FROM local_transactions
          WHERE id = ? AND sync_status != ?
          ''',
          [id, localSyncStatusLocal],
        );
        if (_db.updatedRows == 0) continue;
        removed += 1;
        touched.add(key);
      }

      for (final key in touched) {
        _rebuildSummary(key);
      }
    });

    // Removing ids the device never held changes nothing a reader can see.
    if (removed > 0) _notifyChanged();
  }

  Future<void> deleteTransactionsForWallet({
    required String walletId,
    String? bankAccountId,
  }) async {
    final normalizedWalletId = walletId.trim();
    final normalizedBankAccountId = bankAccountId?.trim();
    if (normalizedWalletId.isEmpty &&
        (normalizedBankAccountId == null || normalizedBankAccountId.isEmpty)) {
      return;
    }

    final touched = <_SummaryKey>{};
    _runInTransaction(() {
      final rows = _db.select(
        '''
        SELECT id
        FROM local_transactions
        WHERE sync_status != ?
          AND (
            wallet_id = ?
            OR bank_account_id = ?
          )
        ''',
        [
          localSyncStatusLocal,
          normalizedWalletId,
          normalizedBankAccountId ?? normalizedWalletId,
        ],
      );

      for (final row in rows) {
        final id = row['id']?.toString();
        if (id == null || id.isEmpty) continue;
        final key = _summaryKeyForTransactionId(id);
        if (key != null) touched.add(key);
      }

      _db.execute(
        '''
        DELETE FROM local_transactions
        WHERE sync_status != ?
          AND (
            wallet_id = ?
            OR bank_account_id = ?
          )
        ''',
        [
          localSyncStatusLocal,
          normalizedWalletId,
          normalizedBankAccountId ?? normalizedWalletId,
        ],
      );

      for (final key in touched) {
        _rebuildSummary(key);
      }
    });

    _notifyChanged();
  }

  Future<bool> hasPendingWalletDeleteBlockers({
    required String walletId,
    String? bankAccountId,
  }) async {
    final normalizedWalletId = walletId.trim();
    final normalizedBankAccountId = bankAccountId?.trim();
    if (normalizedWalletId.isEmpty) return false;

    final pendingWalletMutations = _db.select(
      '''
      SELECT 1
      FROM local_mutation_outbox
      WHERE entity_type = ?
        AND entity_id = ?
        AND status IN (?, ?, ?)
      LIMIT 1
      ''',
      [
        'wallet',
        normalizedWalletId,
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
      ],
    );
    if (pendingWalletMutations.isNotEmpty) return true;

    final pendingTransactions = _db.select(
      '''
      SELECT 1
      FROM local_transactions
      WHERE sync_status = ?
        AND (
          wallet_id = ?
          OR bank_account_id = ?
        )
      LIMIT 1
      ''',
      [
        localSyncStatusLocal,
        normalizedWalletId,
        normalizedBankAccountId != null && normalizedBankAccountId.isNotEmpty
            ? normalizedBankAccountId
            : normalizedWalletId,
      ],
    );

    return pendingTransactions.isNotEmpty;
  }

  Future<void> reconcileTransactionsFeedPage({
    required LocalTransactionsFeedQuery query,
    required List<ExpenseEntry> authoritativeItems,
    required bool remoteHasMore,
    required DateTime requestStartedAt,
  }) async {
    final authoritativeIds = authoritativeItems
        .map((entry) => entry.id.trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    final boundary = authoritativeItems.isEmpty
        ? null
        : authoritativeItems.last;

    if (remoteHasMore && boundary == null) {
      return;
    }

    final filter = _localFeedFilter(query, includeCursor: false);
    final candidateConditions = <String>[
      filter.whereSql,
      'sync_status = ?',
      // A refresh cannot establish the absence of rows written after it began.
      // Strip the UTC suffix so millisecond and microsecond strings sort alike.
      "rtrim(local_updated_at, 'Z') < rtrim(?, 'Z')",
      // Exclude wallet transfer feed entries from reconciliation because:
      // 1. Transfers are stored in a separate `wallet_transfers` table on the server
      // 2. The transactions RPC doesn't return them as part of the authoritative feed
      // 3. Without this exclusion, synced transfer entries would be deleted as "stale"
      //    when the user refreshes the home/overview page
      'id NOT LIKE ?',
    ];
    final candidateArgs = <Object?>[
      ...filter.args,
      localSyncStatusSynced,
      _instant(requestStartedAt),
      'transfer:%',
    ];

    if (remoteHasMore) {
      candidateConditions.add('''
        (
          date > ?
          OR (
            date = ?
            AND (
              created_at > ?
              OR (created_at = ? AND id >= ?)
            )
          )
        )
      ''');
      candidateArgs.addAll([
        _dateOnly(boundary!.date),
        _dateOnly(boundary.date),
        _instant(boundary.createdAt),
        _instant(boundary.createdAt),
        boundary.id,
      ]);
    }

    final whereSql = candidateConditions.join(' AND ');
    final touched = <_SummaryKey>{};

    _runInTransaction(() {
      final candidateRows = _db.select('''
        SELECT id, user_id, household_id, date, currency
        FROM local_transactions
        WHERE $whereSql
        ''', candidateArgs);
      final staleRows = candidateRows
          .where((row) => !authoritativeIds.contains(row['id'] as String))
          .toList(growable: false);
      for (final row in staleRows) {
        touched.add(
          _SummaryKey(
            scopeKey: localScopeKey(
              userId: row['user_id'] as String,
              householdId: row['household_id'] as String?,
            ),
            month: localMonthBucket(DateTime.parse(row['date'] as String)),
            currency: (row['currency'] as String).toUpperCase(),
          ),
        );
      }

      if (staleRows.isEmpty) {
        return;
      }

      const deleteBatchSize = 400;
      for (
        var offset = 0;
        offset < staleRows.length;
        offset += deleteBatchSize
      ) {
        final end = offset + deleteBatchSize < staleRows.length
            ? offset + deleteBatchSize
            : staleRows.length;
        final staleIds = staleRows
            .sublist(offset, end)
            .map((row) => row['id'] as String)
            .toList(growable: false);
        _db.execute(
          '''
          DELETE FROM local_transactions
          WHERE sync_status = ?
            AND id IN (${List.filled(staleIds.length, '?').join(', ')})
          ''',
          [localSyncStatusSynced, ...staleIds],
        );
      }

      for (final key in touched) {
        _rebuildSummary(key);
      }
    });

    if (touched.isNotEmpty) {
      _notifyChanged();
    }
  }

  Future<void> replaceRecurringTransactionsForScope({
    required String userId,
    required String? householdId,
    required List<ExpenseEntry> entries,
  }) async {
    final scope = localScopeKey(userId: userId, householdId: householdId);
    final incomingIds = <String>{for (final entry in entries) entry.id};
    final touched = <_SummaryKey>{};

    _runInTransaction(() {
      final existingRows = _db.select(
        '''
        SELECT id, date, currency
        FROM local_transactions
        WHERE scope_key = ?
          AND is_recurring = 1
          AND sync_status = ?
        ''',
        [scope, localSyncStatusSynced],
      );
      final existingKeys = <String, _SummaryKey>{
        for (final row in existingRows)
          row['id'] as String: _SummaryKey(
            scopeKey: scope,
            month: localMonthBucket(DateTime.parse(row['date'] as String)),
            currency: (row['currency'] as String).toUpperCase(),
          ),
      };

      // Stored series the list no longer has. A series the sync delivered
      // (it carries a server revision) is removed only by the sync: the list
      // may be filtered, and a list that leaves a series out must not delete
      // it. Otherwise the sync and the list would undo each other.
      for (final stale in existingKeys.entries) {
        if (incomingIds.contains(stale.key)) continue;
        _db.execute(
          '''
          DELETE FROM local_transactions
          WHERE id = ?
            AND scope_key = ?
            AND is_recurring = 1
            AND sync_status = ?
            AND server_revision IS NULL
          ''',
          [stale.key, scope, localSyncStatusSynced],
        );
        if (_db.updatedRows > 0) touched.add(stale.value);
      }

      // A series identical to the stored one writes nothing, as in
      // [upsertTransactions].
      for (final entry in entries) {
        final didUpsert = _upsertTransaction(
          entry,
          syncStatus: localSyncStatusSynced,
        );
        if (!didUpsert) continue;
        touched.add(_SummaryKey.fromEntry(entry));
        final previousKey = existingKeys[entry.id];
        if (previousKey != null) touched.add(previousKey);
      }

      for (final key in touched) {
        _rebuildSummary(key);
      }
    });

    // A list equal to the stored rows changes nothing a reader can see.
    if (touched.isNotEmpty) _notifyChanged();
  }

  Future<List<ExpenseEntry>> getRecentTransactions({
    required String userId,
    required String? householdId,
    int limit = 60,
  }) async {
    final scope = localScopeKey(userId: userId, householdId: householdId);
    final rows = _db.select(
      '''
      SELECT *
      FROM local_transactions
      WHERE scope_key = ?
        AND deleted_at IS NULL
        -- Templates belong to the recurring-series reader. Recent rows are
        -- posted transactions, including materialized occurrences.
        AND is_recurring = 0
        AND sync_status != ?
        AND (
          sync_status != ?
          OR EXISTS (
            SELECT 1
            FROM local_mutation_outbox
            WHERE entity_type = 'transaction'
              AND entity_id = local_transactions.id
              AND status IN (?, ?, ?)
          )
          OR EXISTS (
            SELECT 1
            FROM local_mutation_outbox
            JOIN json_each(
              CASE
                WHEN json_valid(local_mutation_outbox.payload_json)
                  THEN local_mutation_outbox.payload_json
                ELSE '{}'
              END,
              '\$.transactionIds'
            ) AS batch_member
              ON batch_member.value = local_transactions.id
            WHERE entity_type = 'transaction'
              AND operation = 'batch_update_transaction'
              AND client_mutation_id = local_transactions.client_mutation_id
              AND status IN (?, ?, ?)
          )
        )
      ORDER BY date DESC, created_at DESC
      LIMIT ?
      ''',
      [
        scope,
        localSyncStatusFailed,
        localSyncStatusLocal,
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
        limit,
      ],
    );

    return rows.map(_entryFromTransactionRow).toList(growable: false);
  }

  Future<List<ExpenseEntry>> getTransactionsByScheduledOccurrenceRange({
    required String userId,
    required String? householdId,
    required DateTime startDate,
    required DateTime endDate,
    String? parentRecurringId,
  }) async {
    final conditions = <String>[
      'scope_key = ?',
      'deleted_at IS NULL',
      'sync_status != ?',
      'scheduled_occurrence_date >= ?',
      'scheduled_occurrence_date <= ?',
    ];
    final args = <Object?>[
      localScopeKey(userId: userId, householdId: householdId),
      localSyncStatusFailed,
      _dateOnly(startDate),
      _dateOnly(endDate),
    ];
    final recurringId = parentRecurringId?.trim();
    if (recurringId != null && recurringId.isNotEmpty) {
      conditions.add('parent_recurring_id = ?');
      args.add(recurringId);
    }

    final rows = _db.select('''
      SELECT *
      FROM local_transactions
      WHERE ${conditions.join(' AND ')}
      ORDER BY scheduled_occurrence_date DESC, created_at DESC, id DESC
      ''', args);
    return rows.map(_entryFromTransactionRow).toList(growable: false);
  }

  Future<List<ExpenseEntry>> getTransactionsByParentRecurringId({
    required String userId,
    required String? householdId,
    required String parentRecurringId,
  }) async {
    final rows = _db.select(
      '''
      SELECT *
      FROM local_transactions
      WHERE scope_key = ?
        AND parent_recurring_id = ?
        AND deleted_at IS NULL
        AND sync_status != ?
      ORDER BY date DESC, created_at DESC, id DESC
      ''',
      [
        localScopeKey(userId: userId, householdId: householdId),
        parentRecurringId,
        localSyncStatusFailed,
      ],
    );
    return rows.map(_entryFromTransactionRow).toList(growable: false);
  }

  Future<List<ExpenseEntry>> getRecurringTransactions({
    required String userId,
    required String? householdId,
    int limit = 250,
  }) async {
    final scope = localScopeKey(userId: userId, householdId: householdId);
    final rows = _db.select(
      '''
      SELECT *
      FROM local_transactions
      WHERE scope_key = ?
        AND deleted_at IS NULL
        AND sync_status != ?
        AND is_recurring = 1
      ORDER BY date DESC, created_at DESC
      LIMIT ?
      ''',
      [scope, localSyncStatusFailed, limit.clamp(1, 1000)],
    );

    final entries = rows.map(_entryFromTransactionRow).toList(growable: false);
    final reopened = reopenedRecurringSlots();
    if (reopened.isEmpty) return entries;
    return [
      for (final entry in entries)
        entry.copyWith(
          recurrenceRuleJson: _ruleWithReopenedSlots(
            entry.recurrenceRuleJson,
            entry.id,
            reopened,
          ),
        ),
    ];
  }

  Future<LocalRecurringMutationOverlay> getPendingRecurringMutationOverlay({
    required String userId,
    required String? householdId,
  }) async {
    final scope = localScopeKey(userId: userId, householdId: householdId);
    final upsertRows = _db.select(
      '''
      SELECT *
      FROM local_transactions
      WHERE scope_key = ?
        AND deleted_at IS NULL
        AND sync_status = ?
        AND is_recurring = 1
      ORDER BY created_at ASC, id ASC
      ''',
      [scope, localSyncStatusLocal],
    );
    final deleteRows = _db.select(
      '''
      SELECT entity_id
      FROM local_mutation_outbox
      WHERE entity_type = 'transaction'
        AND operation = 'delete_recurring_template'
        AND status IN (?, ?, ?)
      ''',
      [
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
      ],
    );
    return LocalRecurringMutationOverlay(
      upserts: upsertRows.map(_entryFromTransactionRow).toList(growable: false),
      deletedIds: deleteRows
          .expand(
            (row) => (row['entity_id']?.toString() ?? '')
                .split(',')
                .map((id) => id.trim()),
          )
          .where((id) => id.isNotEmpty)
          .toSet(),
    );
  }

  Future<LocalTransactionsFeedPage> getTransactionsFeedPage(
    LocalTransactionsFeedQuery query, {
    String? syncStatus,
  }) async {
    final filter = _localFeedFilter(query, includeCursor: true);
    final conditions = <String>[filter.whereSql];
    final args = <Object?>[...filter.args];
    if (syncStatus != null) {
      conditions.add('sync_status = ?');
      args.add(syncStatus);
    } else {
      conditions.add('sync_status != ?');
      args.add(localSyncStatusFailed);
    }
    final pageSize = query.pageSize.clamp(1, 500);
    final rows = _selectFeed(
      query,
      'sqlite.feed.page',
      '''
      SELECT *
      FROM local_transactions
      WHERE ${conditions.join(' AND ')}
      ORDER BY date DESC, created_at DESC, id DESC
      LIMIT ?
      ''',
      [...args, pageSize + 1],
      syncStatus: syncStatus,
    );

    final visibleRows = rows.take(pageSize).toList(growable: false);
    final items = PerformanceTrace.measureSync(
      'sqlite.feed.row-transform',
      () => visibleRows.map(_entryFromTransactionRow).toList(growable: false),
      identity: () => _feedTraceIdentity(query)..['rows'] = visibleRows.length,
    );
    final last = items.isEmpty ? null : items.last;

    return LocalTransactionsFeedPage(
      items: items,
      hasMore: rows.length > pageSize,
      nextCursor: last == null
          ? null
          : LocalTransactionFeedCursor(
              date: last.date,
              createdAt: last.createdAt,
              id: last.id,
            ),
    );
  }

  Future<List<ExpenseEntry>> getTransactionsFeedItems(
    LocalTransactionsFeedQuery query, {
    String? syncStatus,
  }) async {
    final items = <ExpenseEntry>[];
    LocalTransactionFeedCursor? cursor = query.cursor;
    var hasMore = true;
    while (hasMore) {
      final page = await getTransactionsFeedPage(
        query.copyWith(cursor: cursor, pageSize: query.pageSize),
        syncStatus: syncStatus,
      );
      items.addAll(page.items);
      hasMore = page.hasMore;
      cursor = page.nextCursor;
      if (page.items.isEmpty) break;
    }
    return items;
  }

  /// Every row [query] would list, carrying only what ledger arithmetic reads
  /// (wallet balances, period totals, net worth): date, amount, currency,
  /// wallet, bank account, type, analytics flags, scope, recurring flag,
  /// category and the mutation id. Same rows and order as [getTransactionsFeedItems], without
  /// building the full row for each, which dominates the cost of a long
  /// history.
  Future<List<ExpenseEntry>> getTransactionsLedgerItems(
    LocalTransactionsFeedQuery query,
  ) async {
    final filter = _localFeedFilter(query, includeCursor: false);
    final rows = _db.select(
      '''
      SELECT id, user_id, household_id, date, created_at, amount_cents,
        currency, category, bank_account_id, wallet_id, type,
        analytics_is_final, analytics_spending_multiplier,
        analytics_counts_toward_income, is_recurring, client_mutation_id
      FROM local_transactions
      WHERE ${filter.whereSql} AND sync_status != ?
      ORDER BY date DESC, created_at DESC, id DESC
      ''',
      [...filter.args, localSyncStatusFailed],
    );
    return [
      for (final row in rows)
        ExpenseEntry(
          id: row['id'] as String,
          userId: _nullIfEmpty(row['user_id'] as String?),
          householdId: row['household_id'] as String?,
          date: DateTime.parse(row['date'] as String),
          createdAt: DateTime.parse(row['created_at'] as String),
          amountCents: row['amount_cents'] as int,
          currency: row['currency'] as String?,
          category: row['category'] as String?,
          bankAccountId: row['bank_account_id'] as String?,
          walletId: row['wallet_id'] as String?,
          type: row['type'] as String?,
          analyticsIsFinal: (row['analytics_is_final'] as int? ?? 1) == 1,
          analyticsSpendingMultiplier:
              row['analytics_spending_multiplier'] as int?,
          analyticsCountsTowardIncome:
              row['analytics_counts_toward_income'] == null
              ? null
              : row['analytics_counts_toward_income'] as int == 1,
          isRecurring: (row['is_recurring'] as int? ?? 0) == 1,
          clientMutationId: row['client_mutation_id'] as String?,
        ),
    ];
  }

  Future<List<ExpenseEntry>> getPendingOwnedTransactions({
    required String userId,
    DateTime? startDate,
    DateTime? endDate,
    String? currency,
  }) async {
    final conditions = <String>[
      'user_id = ?',
      'deleted_at IS NULL',
      'sync_status = ?',
    ];
    final args = <Object?>[userId, localSyncStatusLocal];
    if (startDate != null) {
      conditions.add('date >= ?');
      args.add(_dateOnly(startDate));
    }
    if (endDate != null) {
      conditions.add('date <= ?');
      args.add(_dateOnly(endDate));
    }
    final normalizedCurrency = currency?.trim().toUpperCase();
    if (normalizedCurrency != null && normalizedCurrency.isNotEmpty) {
      conditions.add('UPPER(COALESCE(currency, \'\')) = ?');
      args.add(normalizedCurrency);
    }
    final rows = _db.select('''
      SELECT *
      FROM local_transactions
      WHERE ${conditions.join(' AND ')}
      ORDER BY date DESC, created_at DESC, id DESC
      ''', args);
    return rows.map(_entryFromTransactionRow).toList(growable: false);
  }

  Future<Set<String>> getActiveTransactionTombstoneIds({
    required String userId,
    String? householdId,
    bool includeAllHouseholds = false,
  }) async {
    final normalizedHouseholdId = householdId?.trim();
    final rows = includeAllHouseholds
        ? _db.select(
            '''
            SELECT transaction_id
            FROM local_transaction_tombstones
            WHERE user_id = ?
            ''',
            [userId],
          )
        : normalizedHouseholdId != null && normalizedHouseholdId.isNotEmpty
        ? _db.select(
            '''
                SELECT transaction_id
                FROM local_transaction_tombstones
                WHERE scope_key = ?
                ''',
            [localScopeKey(userId: userId, householdId: normalizedHouseholdId)],
          )
        : _db.select(
            '''
                SELECT transaction_id
                FROM local_transaction_tombstones
                WHERE user_id = ?
                  AND (household_id IS NULL OR TRIM(household_id) = '')
                ''',
            [userId],
          );
    return rows
        .map((row) => row['transaction_id']?.toString())
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet();
  }

  /// Returns only transaction deletes that have not reached the backend yet.
  ///
  /// Confirmed tombstones deliberately remain available through
  /// [getActiveTransactionTombstoneIds] for a short period so stale cached
  /// feeds cannot resurrect a deleted transaction. They must not, however,
  /// be applied to an authoritative financial calculation that already
  /// excludes the deleted transaction.
  Future<Set<String>> getPendingTransactionTombstoneIds({
    required String userId,
    String? householdId,
  }) async {
    final normalizedHouseholdId = householdId?.trim();
    final conditions = <String>['status IN (?, ?, ?)'];
    final args = <Object?>[
      localMutationStatusQueued,
      localMutationStatusSyncing,
      localMutationStatusFailed,
    ];
    if (normalizedHouseholdId != null && normalizedHouseholdId.isNotEmpty) {
      conditions.add('scope_key = ?');
      args.add(
        localScopeKey(userId: userId, householdId: normalizedHouseholdId),
      );
    } else {
      conditions.add('user_id = ?');
      conditions.add("(household_id IS NULL OR TRIM(household_id) = '')");
      args.add(userId);
    }
    final rows = _db.select('''
      SELECT transaction_id
      FROM local_transaction_tombstones
      WHERE ${conditions.join(' AND ')}
      ''', args);
    return rows
        .map((row) => row['transaction_id']?.toString())
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet();
  }

  Future<List<ExpenseEntry>> getSyncedTransactionsChangedSince({
    required String userId,
    required DateTime changedAfter,
    String? householdId,
    bool includeAllHouseholds = false,
  }) async {
    final conditions = <String>[
      'sync_status = ?',
      'deleted_at IS NULL',
      "COALESCE(local_updated_at, '') > ?",
    ];
    final args = <Object?>[
      localSyncStatusSynced,
      _instant(changedAfter.toUtc()),
    ];
    final normalizedHouseholdId = householdId?.trim();
    if (normalizedHouseholdId != null && normalizedHouseholdId.isNotEmpty) {
      conditions.add('scope_key = ?');
      args.add(
        localScopeKey(userId: userId, householdId: normalizedHouseholdId),
      );
    } else {
      conditions.add('user_id = ?');
      args.add(userId);
      if (!includeAllHouseholds) {
        conditions.add("(household_id IS NULL OR TRIM(household_id) = '')");
      }
    }
    final rows = _db.select('''
      SELECT *
      FROM local_transactions
      WHERE ${conditions.join(' AND ')}
      ORDER BY date DESC, created_at DESC, id DESC
      ''', args);
    return rows.map(_entryFromTransactionRow).toList(growable: false);
  }

  /// Transaction rows a queued create or edit changes. A batch edit stores
  /// `batch:<mutation>` as its entity ID and lists its rows in the payload.
  static Set<String> transactionMutationTargetIds(
    LocalMutationOutboxData mutation,
  ) {
    final Iterable<Object?> targets;
    if (mutation.operation == 'batch_update_transaction') {
      Object? payload;
      try {
        payload = jsonDecode(mutation.payloadJson);
      } on FormatException {
        payload = null;
      }
      final ids = payload is Map ? payload['transactionIds'] : null;
      targets = ids is List ? ids : const [];
    } else {
      targets = mutation.entityId.split(',');
    }
    return {
      for (final id in targets)
        if (id is String && id.trim().isNotEmpty) id.trim(),
    };
  }

  /// Unfinished manual creates, edits and batch edits queued by [userId], for
  /// the per-row sync state. Deletes are excluded because their rows are hidden.
  Future<List<LocalMutationOutboxData>> getActiveManualTransactionMutations(
    String userId,
  ) async {
    final rows = _db.select(
      '''
      SELECT *
      FROM local_mutation_outbox
      WHERE entity_type = 'transaction'
        AND operation IN ('create', 'update_transaction', 'batch_update_transaction')
        AND status IN (?, ?, ?)
      ORDER BY id
    ''',
      [
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
      ],
    );
    return [
      for (final row in rows)
        if (_tryDecodeJsonObject(row['payload_json'] as String)
            case final payload?
            when isManualTransactionOperation(
                  row['operation'] as String,
                  payload,
                ) &&
                transactionMutationOwner(payload) == userId)
          _mutationFromRow(row),
    ];
  }

  /// Stores the requests of one file import, all of them before the first is
  /// sent. Every row carries the key the server would give it
  /// (buildImportRequestKey), so it is saved once however often and wherever
  /// its batch is sent. A batch is sent whole and with its own
  /// `skipSemanticDuplicates`: the server leaves rows of the same request out
  /// when it looks for stored duplicates, so an identical row of the same
  /// file is never mistaken for one. Returns the mutation IDs.
  Future<List<String>> queueImportBatches(
    List<Map<String, dynamic>> requestBodies,
  ) async {
    final ids = <String>[];
    _runInTransaction(() {
      for (final body in requestBodies) {
        final traceId = body['debugTraceId'] as String;
        ids.add('import:$traceId');
        _enqueueMutationRow(
          clientMutationId: ids.last,
          entityType: importBatchEntityType,
          entityId: traceId,
          operation: importBatchEntityType,
          payload: {
            'userId': body['userId'],
            'requestBody': {
              ...body,
              'transactions': [
                for (final (index, row)
                    in (body['transactions'] as List).indexed)
                  {
                    ...row as Map<String, dynamic>,
                    'idempotencyKey': '$traceId:$index',
                  },
              ],
            },
          },
        );
      }
    });
    _outboxAttemptChanges.add(null);
    return ids;
  }

  /// Stores what the server's answer changed in a batch being sent: it is
  /// sent again (from [retryAfter]) or, with [reviewReason], held for the
  /// user. False when the batch changed meanwhile.
  Future<bool> updateSyncingImportBatch({
    required LocalMutationOutboxData mutation,
    required Map<String, dynamic> payload,
    String? reviewReason,
    DateTime? retryAfter,
  }) async {
    _db.execute(
      '''UPDATE local_mutation_outbox
         SET payload_json = ?, status = ?, last_error = ?, retry_after = ?,
             attempt_count = 0, updated_at = ?
         WHERE client_mutation_id = ? AND payload_json = ? AND status = ?''',
      [
        jsonEncode(payload),
        reviewReason == null
            ? localMutationStatusQueued
            : localMutationStatusNeedsReview,
        reviewReason,
        retryAfter == null ? null : _instant(retryAfter),
        _instant(DateTime.now()),
        mutation.clientMutationId,
        mutation.payloadJson,
        localMutationStatusSyncing,
      ],
    );
    final changed = _lastStatementChangedRow();
    if (changed) _outboxAttemptChanges.add(null);
    return changed;
  }

  /// Import batches of [userId] waiting to be sent.
  List<LocalMutationOutboxData> readPendingImportBatches(String userId) => [
    for (final row in _db.select(
      '''SELECT * FROM local_mutation_outbox
         WHERE entity_type = ? AND status IN (?, ?, ?) ORDER BY id''',
      [
        importBatchEntityType,
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
      ],
    ))
      if (_mutationFromRow(row) case final batch
          when transactionMutationOwner(
                _tryDecodeJsonObject(batch.payloadJson) ?? const {},
              ) ==
              userId)
        batch,
  ];

  /// Creates of [userId] held for review (an explicitly selected Pocket
  /// could not accept them): the draft is kept until the user corrects and
  /// retries it, or discards it.
  Future<List<LocalMutationOutboxData>> getReviewedTransactionCreates(
    String userId,
  ) async => readReviewedTransactionCreates(userId);

  List<LocalMutationOutboxData> readReviewedTransactionCreates(String userId) {
    final rows = _db.select(
      '''
      SELECT *
      FROM local_mutation_outbox
      WHERE (entity_type = 'transaction' AND operation = 'create'
          OR entity_type = '$importBatchEntityType')
        AND status = ?
      ORDER BY id
    ''',
      [localMutationStatusNeedsReview],
    );
    return [
      for (final row in rows)
        if (_tryDecodeJsonObject(row['payload_json'] as String)
            case final payload?
            when transactionMutationOwner(payload) == userId)
          _mutationFromRow(row),
    ];
  }

  /// Queues a corrected reviewed create again and shows the corrected entry
  /// locally, together, only while the review still owns the slot.
  Future<bool> requeueReviewedTransactionCreate({
    required String clientMutationId,
    required String expectedPayloadJson,
    required Map<String, dynamic> payload,
    // Null for an import batch: its rows are not shown until saved.
    required ExpenseEntry? entry,
    // [entry] already has the edits still waiting for this create.
    bool replacesEdits = false,
  }) async {
    var changed = false;
    _runInTransaction(() {
      _db.execute(
        '''UPDATE local_mutation_outbox
           SET payload_json = ?, status = ?, last_error = NULL, retry_after = NULL, updated_at = ?
           WHERE client_mutation_id = ? AND payload_json = ? AND status = ?''',
        [
          jsonEncode(payload),
          localMutationStatusQueued,
          _instant(DateTime.now()),
          clientMutationId,
          expectedPayloadJson,
          localMutationStatusNeedsReview,
        ],
      );
      changed = _lastStatementChangedRow();
      if (!changed || entry == null) return;
      if (replacesEdits) {
        _db.execute(
          '''UPDATE local_mutation_outbox SET status = ?, updated_at = ?
             WHERE entity_type = 'transaction' AND entity_id = ?
               AND operation = 'update_transaction' AND status IN (?, ?)''',
          [
            localMutationStatusCancelled,
            _instant(DateTime.now()),
            entry.id,
            localMutationStatusQueued,
            localMutationStatusFailed,
          ],
        );
      }
      final previousKey = _summaryKeyForTransactionId(entry.id);
      _upsertTransaction(entry, syncStatus: localSyncStatusLocal);
      for (final key in {?previousKey, _SummaryKey.fromEntry(entry)}) {
        _rebuildSummary(key);
      }
    });
    if (changed) _notifyChanged();
    return changed;
  }

  Future<Set<String>> getPendingTransactionUpdateIds() async {
    final rows = _db.select(
      '''
      SELECT *
      FROM local_mutation_outbox
      WHERE entity_type = 'transaction'
        AND operation IN ('update_transaction', 'batch_update_transaction', 'update_recurring_occurrence', 'skip_recurring_occurrence')
        AND status IN (?, ?, ?)
      ''',
      [
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
      ],
    );
    return {
      for (final mutation in rows.map(_mutationFromRow))
        // An answer about bank payments also names those it changes only on
        // the server.
        if (mutation.operation == 'batch_update_transaction')
          for (final entry in _originalEntriesFromMutationPayload(mutation))
            entry.id
        else
          ...transactionMutationTargetIds(mutation),
    };
  }

  Future<Set<String>> getActiveTransactionCreateMutationIds() async {
    final rows = _db.select(
      '''
      SELECT client_mutation_id
      FROM local_mutation_outbox
      WHERE entity_type = 'transaction'
        AND operation IN ('create', ?)
        AND status IN (?, ?, ?)
      ''',
      [
        localRecurringOccurrenceConfirmationMutationOperation,
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
      ],
    );
    return rows
        .map((row) => row['client_mutation_id']?.toString().trim())
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet();
  }

  /// Which of [entityIds] still have a change that waits to be sent, is being
  /// sent, failed, or is held for the user's review.
  Future<Set<String>> entityIdsWithWaitingMutations(
    Iterable<String> entityIds,
  ) async {
    final ids = entityIds.toSet().toList(growable: false);
    if (ids.isEmpty) return const <String>{};
    final rows = _db.select(
      '''
      SELECT DISTINCT entity_id
      FROM local_mutation_outbox
      WHERE status IN (?, ?, ?, ?)
        AND entity_id IN (${List.filled(ids.length, '?').join(', ')})
      ''',
      [
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
        localMutationStatusNeedsReview,
        ...ids,
      ],
    );
    return {for (final row in rows) row['entity_id'].toString()};
  }

  /// The changes of the entry [entityId] that [userId] made here and that
  /// still wait to be sent, as queued, oldest first.
  Future<List<Map<String, dynamic>>> getWaitingTransactionRequests({
    required String userId,
    required String entityId,
  }) async {
    final rows = _db.select(
      '''
      SELECT payload_json
      FROM local_mutation_outbox
      WHERE entity_type = 'transaction'
        AND entity_id = ?
        AND status IN (?, ?, ?, ?)
      ORDER BY id
      ''',
      [
        entityId,
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
        localMutationStatusNeedsReview,
      ],
    );
    return [
      for (final row in rows)
        if (_tryDecodeJsonObject(row['payload_json'] as String)
            case final payload?
            when transactionMutationOwner(payload) == userId)
          payload,
    ];
  }

  Future<bool> hasPendingTransactionUpdatesOrDeletes() async {
    if ((await getPendingTransactionUpdateIds()).isNotEmpty) return true;
    final row = _db.select(
      '''
      SELECT 1
      FROM local_mutation_outbox
      WHERE entity_type = 'transaction'
        AND operation IN (
          'delete_transaction',
          'delete_recurring_template',
          'unconfirm_recurring_occurrence'
        )
        AND status IN (?, ?, ?)
      LIMIT 1
      ''',
      [
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
      ],
    );
    return row.isNotEmpty;
  }

  Future<LocalMutationOutboxData> enqueueHouseholdSettlementMutation({
    required String userId,
    required String householdId,
    required String memberUserId,
    required String mode,
    required int amountCents,
    required String currency,
    required String? note,
    required String expectedSnapshotToken,
    required String clientMutationId,
  }) async {
    if (userId.trim().isEmpty ||
        (activeTransactionOwner != null && activeTransactionOwner != userId)) {
      throw StateError('Settlement session changed before commit');
    }
    final payload = LocalHouseholdSettlementMutationPayload(
      userId: userId,
      householdId: householdId,
      memberUserId: memberUserId,
      mode: mode,
      amountCents: amountCents,
      currency: currency,
      note: note,
      expectedSnapshotToken: expectedSnapshotToken,
      clientMutationId: clientMutationId,
    );
    final payloadMap = payload.toJson();
    final now = DateTime.now().toUtc();
    late LocalMutationOutboxData result;

    _runInTransaction(() {
      final existingRows = _db.select(
        '''
        SELECT *
        FROM local_mutation_outbox
        WHERE client_mutation_id = ?
        LIMIT 1
        ''',
        [payload.clientMutationId],
      );
      if (existingRows.isNotEmpty) {
        final existing = _mutationFromRow(existingRows.first);
        final existingPayload = _tryDecodeJsonObject(existing.payloadJson);
        final isSameImmutableAttempt =
            isDurableHouseholdSettlementMutation(existing) &&
            existing.entityId == payload.householdId &&
            existingPayload != null &&
            _settlementPayloadMapsEqual(existingPayload, payloadMap);
        if (!isSameImmutableAttempt) {
          throw StateError(
            'clientMutationId is already bound to a different immutable mutation',
          );
        }
        result = existing;
        return;
      }

      final unresolvedRows = _db.select(
        '''
        SELECT client_mutation_id
        FROM local_mutation_outbox
        WHERE entity_type = ?
          AND operation = ?
          AND entity_id = ?
          AND status IN (?, ?, ?)
        LIMIT 1
        ''',
        [
          localHouseholdSettlementMutationEntityType,
          localHouseholdSettlementMutationOperation,
          payload.householdId,
          localMutationStatusQueued,
          localMutationStatusSyncing,
          localMutationStatusFailed,
        ],
      );
      if (unresolvedRows.isNotEmpty) throw SettlementWaitsForPaymentError();

      _db.execute(
        '''
        INSERT INTO local_mutation_outbox (
          client_mutation_id, entity_type, entity_id, operation, payload_json,
          created_at, updated_at, status
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          payload.clientMutationId,
          localHouseholdSettlementMutationEntityType,
          payload.householdId,
          localHouseholdSettlementMutationOperation,
          jsonEncode(payloadMap),
          _instant(now),
          _instant(now),
          localMutationStatusQueued,
        ],
      );
      result = _mutationFromRow(
        _db
            .select(
              '''
          SELECT *
          FROM local_mutation_outbox
          WHERE client_mutation_id = ?
          LIMIT 1
          ''',
              [payload.clientMutationId],
            )
            .single,
      );
    });

    return result;
  }

  Future<LocalMutationOutboxData?> getHouseholdSettlementMutation(
    String clientMutationId,
  ) async {
    final normalizedClientMutationId = clientMutationId.trim();
    if (normalizedClientMutationId.isEmpty) return null;
    final rows = _db.select(
      '''
      SELECT *
      FROM local_mutation_outbox
      WHERE client_mutation_id = ?
        AND entity_type = ?
        AND operation = ?
      LIMIT 1
      ''',
      [
        normalizedClientMutationId,
        localHouseholdSettlementMutationEntityType,
        localHouseholdSettlementMutationOperation,
      ],
    );
    return rows.isEmpty ? null : _mutationFromRow(rows.first);
  }

  Future<List<LocalMutationOutboxData>> getPendingHouseholdSettlementMutations({
    required String householdId,
    String? memberUserId,
    String? currency,
  }) async {
    final normalizedHouseholdId = householdId.trim();
    if (normalizedHouseholdId.isEmpty) {
      return const <LocalMutationOutboxData>[];
    }
    final normalizedMemberUserId = memberUserId?.trim();
    final normalizedCurrency = currency?.trim().toUpperCase();
    _requeueExpiredSyncingMutations(DateTime.now().toUtc());

    final rows = _db.select(
      '''
      SELECT *
      FROM local_mutation_outbox
      WHERE entity_type = ?
        AND operation = ?
        AND entity_id = ?
        AND status IN (?, ?, ?)
      ORDER BY julianday(created_at) ASC, id ASC
      ''',
      [
        localHouseholdSettlementMutationEntityType,
        localHouseholdSettlementMutationOperation,
        normalizedHouseholdId,
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
      ],
    );

    return rows
        .map(_mutationFromRow)
        .where((mutation) {
          final decoded = _tryDecodeJsonObject(mutation.payloadJson);
          if (decoded == null) {
            // This is an accounting mutation with an unknown durable payload.
            // Keep it blocking for its household rather than risking a duplicate.
            return true;
          }
          try {
            final payload = LocalHouseholdSettlementMutationPayload.fromJson(
              decoded,
            );
            if (normalizedMemberUserId != null &&
                normalizedMemberUserId.isNotEmpty &&
                payload.memberUserId != normalizedMemberUserId) {
              return false;
            }
            if (normalizedCurrency != null &&
                normalizedCurrency.isNotEmpty &&
                payload.currency != normalizedCurrency) {
              return false;
            }
            return true;
          } catch (_) {
            // Malformed settlement attempts are unresolved and must fail closed.
            return true;
          }
        })
        .toList(growable: false);
  }

  /// The settlements of [userId] in any Space that the server has not answered
  /// yet, and those held because it did not record them.
  Future<List<LocalMutationOutboxData>> getOpenSettlements(
    String userId,
  ) async {
    final rows = _db.select(
      '''
      SELECT * FROM local_mutation_outbox
      WHERE entity_type = ? AND operation = ? AND status NOT IN (?, ?)
      ORDER BY id
      ''',
      [
        localHouseholdSettlementMutationEntityType,
        localHouseholdSettlementMutationOperation,
        localMutationStatusSynced,
        localMutationStatusCancelled,
      ],
    );
    return [
      for (final row in rows)
        if (_tryDecodeJsonObject(row['payload_json'] as String)
            case final payload? when payload['userId'] == userId)
          _mutationFromRow(row),
    ];
  }

  /// Set when a settlement was parked for nobody, until the user was told.
  bool hasNewSettlementWithoutOwner = false;
  static const _settlementDismissedBy = 'dismissed_by';

  /// Settlements that an earlier build stored without their owner and that
  /// nobody on this device can be proven to have recorded: kept, never sent.
  /// Without those [userId] cannot have recorded or has dismissed. What they
  /// say is left out, because they may be another account's.
  List<SettlementWithoutOwner> getSettlementsWithoutOwner(String userId) => [
    for (final row in _settlementsParkedForNobody(_parkedForNobody()))
      if (!(row[_settlementDismissedBy] as List? ?? const []).contains(userId))
        if (_tryDecodeJsonObject(row['payload_json'] as String)
            case final payload? when payload['memberUserId'] != userId)
          (
            clientMutationId: row['client_mutation_id'] as String,
            recordedAt: DateTime.parse(row['created_at'] as String),
          ),
  ];

  /// Hides one of [getSettlementsWithoutOwner] from [userId]. It stays for
  /// the device's other accounts, because it may be theirs.
  void dismissSettlementWithoutOwner(String userId, String clientMutationId) {
    final parked = _parkedForNobody();
    for (final row in _settlementsParkedForNobody(parked)) {
      if (row['client_mutation_id'] != clientMutationId) continue;
      row[_settlementDismissedBy] = [
        ...row[_settlementDismissedBy] as List? ?? const [],
        userId,
      ];
    }
    _db.execute("UPDATE $_logoutJournal SET snapshot = ? WHERE user_id = ''", [
      jsonEncode(parked),
    ]);
  }

  Map<String, dynamic> _parkedForNobody() {
    final raw = _db
        .select("SELECT snapshot FROM $_logoutJournal WHERE user_id = ''")
        .firstOrNull?['snapshot'];
    return raw is String ? jsonDecode(raw) as Map<String, dynamic> : const {};
  }

  Iterable<Map> _settlementsParkedForNobody(Map<String, dynamic> parked) =>
      (parked['local_mutation_outbox'] as List? ?? const [])
          .whereType<Map>()
          .where(
            (row) =>
                row['entity_type'] ==
                localHouseholdSettlementMutationEntityType,
          );

  Future<bool> hasPendingHouseholdSettlementMutations({
    required String householdId,
    String? memberUserId,
    String? currency,
    String? excludingClientMutationId,
  }) async {
    final excluded = excludingClientMutationId?.trim();
    final mutations = await getPendingHouseholdSettlementMutations(
      householdId: householdId,
      memberUserId: memberUserId,
      currency: currency,
    );
    return mutations.any(
      (mutation) =>
          excluded == null ||
          excluded.isEmpty ||
          mutation.clientMutationId != excluded,
    );
  }

  bool _settlementPayloadMapsEqual(
    Map<String, dynamic> left,
    Map<String, dynamic> right,
  ) {
    if (left.length != right.length) return false;
    for (final entry in right.entries) {
      if (!left.containsKey(entry.key) || left[entry.key] != entry.value) {
        return false;
      }
    }
    return true;
  }

  Future<bool> hasPendingHouseholdTransactionMutations(
    String householdId,
  ) async =>
      await getPendingHouseholdTransactionMutationBlocker(householdId) != null;

  /// Whether this device may still have unsent work for a Shared Space: a
  /// queued, syncing or failed mutation whose payload or entity id names the
  /// Space, a settlement queued for it, a transaction mutation tied to it only
  /// by its local row, or a mutation that names no Space at all (a Pocket
  /// assignment or wallet edit carries only its own id, so it may belong to
  /// the Space). Only work naming other Spaces alone is excluded. Items
  /// already held for review are not unsent work.
  Future<bool> hasPendingMutationsForHousehold(String householdId) async {
    final normalizedHouseholdId = householdId.trim();
    if (normalizedHouseholdId.isEmpty) return false;
    if (await hasPendingHouseholdTransactionMutations(normalizedHouseholdId) ||
        await hasPendingHouseholdSettlementMutations(
          householdId: normalizedHouseholdId,
        )) {
      return true;
    }
    final rows = _db.select(
      '''
      SELECT entity_id, payload_json
      FROM local_mutation_outbox
      WHERE status IN (?, ?, ?)
      ''',
      [
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
      ],
    );
    for (final row in rows) {
      if ((row['entity_id']?.toString() ?? '').contains(
        normalizedHouseholdId,
      )) {
        return true;
      }
      final householdIds = <String>{};
      try {
        _collectHouseholdIds(
          jsonDecode(row['payload_json']?.toString() ?? ''),
          householdIds,
        );
      } catch (_) {
        // An unreadable payload has an unknown scope.
        return true;
      }
      if (householdIds.isEmpty ||
          householdIds.contains(normalizedHouseholdId)) {
        return true;
      }
    }
    return false;
  }

  Future<LocalHouseholdTransactionMutationBlocker?>
  getPendingHouseholdTransactionMutationBlocker(String householdId) async {
    final normalizedHouseholdId = householdId.trim();
    if (normalizedHouseholdId.isEmpty) return null;

    _requeueExpiredSyncingMutations(DateTime.now().toUtc());

    // Deletes remove their local transaction row before they are dispatched,
    // so the tombstone is the durable source of household scope. A failed
    // delete can have a cancelled outbox row after retries are exhausted; its
    // failed tombstone must continue to block settlement until reconciled.
    final pendingDeleteRows = _db.select(
      '''
      SELECT transaction_id, client_mutation_id, status
      FROM local_transaction_tombstones
      WHERE household_id = ?
        AND status IN (?, ?, ?)
      LIMIT 1
      ''',
      [
        normalizedHouseholdId,
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
      ],
    );
    if (pendingDeleteRows.isNotEmpty) {
      final tombstone = pendingDeleteRows.first;
      return LocalHouseholdTransactionMutationBlocker(
        source: 'tombstone',
        entityId: tombstone['transaction_id']?.toString() ?? '',
        clientMutationId: tombstone['client_mutation_id']?.toString() ?? '',
        operation: 'delete',
        status: tombstone['status']?.toString() ?? '',
      );
    }

    final mutationRows = _db.select(
      '''
      SELECT *
      FROM local_mutation_outbox
      WHERE entity_type IN ('transaction', 'ai_input')
        AND status IN (?, ?, ?)
      ORDER BY julianday(created_at) ASC, id ASC
      ''',
      [
        localMutationStatusQueued,
        localMutationStatusSyncing,
        localMutationStatusFailed,
      ],
    );

    for (final mutation in mutationRows) {
      final payloadJson = mutation['payload_json']?.toString() ?? '';
      if (_mutationPayloadReferencesHousehold(
        payloadJson,
        normalizedHouseholdId,
      )) {
        return _householdTransactionMutationBlockerFromRow(mutation);
      }

      // Older queued transaction payloads were not required to embed their
      // scope. Keep the local row as a compatibility fallback for those rows;
      // update payloads still take precedence because they retain both the old
      // and new household scopes even after the local row has moved.
      if (mutation['entity_type'] == 'transaction' &&
          _transactionEntityReferencesHousehold(
            mutation['entity_id']?.toString() ?? '',
            normalizedHouseholdId,
          )) {
        return _householdTransactionMutationBlockerFromRow(mutation);
      }
    }

    return null;
  }

  LocalHouseholdTransactionMutationBlocker
  _householdTransactionMutationBlockerFromRow(Row row) {
    final mutation = _mutationFromRow(row);
    return LocalHouseholdTransactionMutationBlocker(
      source: 'outbox',
      entityId: mutation.entityId,
      clientMutationId: mutation.clientMutationId,
      operation: mutation.operation,
      status: mutation.status,
      attemptCount: mutation.attemptCount,
      lastError: mutation.lastError,
      retryAfter: mutation.retryAfter,
    );
  }

  bool _mutationPayloadReferencesHousehold(
    String payloadJson,
    String householdId,
  ) {
    if (payloadJson.isEmpty) return false;
    try {
      final householdIds = <String>{};
      _collectHouseholdIds(jsonDecode(payloadJson), householdIds);
      return householdIds.contains(householdId);
    } catch (_) {
      // A malformed legacy payload cannot be trusted for scope. Transaction
      // mutations still get the local-row compatibility fallback above.
      return false;
    }
  }

  void _collectHouseholdIds(Object? value, Set<String> householdIds) {
    if (value is Map) {
      for (final entry in value.entries) {
        final normalizedKey = entry.key
            .toString()
            .trim()
            .toLowerCase()
            .replaceAll('_', '');
        if (normalizedKey == 'householdid') {
          final householdId = entry.value?.toString().trim();
          if (householdId != null && householdId.isNotEmpty) {
            householdIds.add(householdId);
          }
        } else if (normalizedKey == 'householdids' && entry.value is Iterable) {
          for (final item in entry.value as Iterable) {
            final householdId = item?.toString().trim();
            if (householdId != null && householdId.isNotEmpty) {
              householdIds.add(householdId);
            }
          }
        }
        _collectHouseholdIds(entry.value, householdIds);
      }
      return;
    }

    if (value is Iterable) {
      for (final item in value) {
        _collectHouseholdIds(item, householdIds);
      }
    }
  }

  bool _transactionEntityReferencesHousehold(
    String entityId,
    String householdId,
  ) {
    if (entityId.trim().isEmpty) return false;
    final rows = _db.select(
      '''
      SELECT 1
      FROM local_transactions
      WHERE household_id = ?
        AND (
          id = ?
          OR instr(',' || ? || ',', ',' || id || ',') > 0
        )
      LIMIT 1
      ''',
      [householdId, entityId, entityId],
    );
    return rows.isNotEmpty;
  }

  Future<LocalTransactionsFeedSummary> getTransactionsFeedSummary(
    LocalTransactionsFeedQuery query,
  ) async {
    final filter = _localFeedFilter(query, includeCursor: false);
    final whereSql = '${filter.whereSql} AND sync_status != ?';
    final args = <Object?>[...filter.args, localSyncStatusFailed];
    final summaryWhereSql = '$whereSql AND id NOT LIKE ?';
    final summaryArgs = <Object?>[...args, 'transfer:%'];
    const spendingMultiplier =
        "COALESCE(analytics_spending_multiplier, "
        "CASE WHEN LOWER(COALESCE(type, 'expense')) = 'income' "
        "THEN 0 ELSE 1 END)";
    // One pass over the matching rows, grouped by every dimension a rollup
    // needs. The rollups below are sums over these groups.
    final groups = _selectFeed(query, 'sqlite.feed.summary', """
      SELECT currency_key, category_key, year_bucket, period_bucket,
        COUNT(*) AS row_count,
        SUM(income_cents) AS income_cents,
        SUM(spend_cents) AS spend_cents,
        SUM(is_spend) AS spend_count
      FROM (
        SELECT
          UPPER(COALESCE(currency, '')) AS currency_key,
          ${_foldedSql("COALESCE(NULLIF(TRIM(category), ''), 'uncategorized')")}
            AS category_key,
          SUBSTR(date, 1, 4) || '-01-01' AS year_bucket,
          ${_periodBucketExpression(query.intervalGranularity)}
            AS period_bucket,
          CASE WHEN COALESCE(analytics_is_final, 1) = 1
            AND COALESCE(analytics_counts_toward_income,
              CASE WHEN LOWER(COALESCE(type, 'expense')) = 'income'
                THEN 1 ELSE 0 END) = 1
            THEN ABS(amount_cents) ELSE 0 END AS income_cents,
          ABS(amount_cents) * CASE WHEN COALESCE(analytics_is_final, 1) = 1
            THEN $spendingMultiplier ELSE 0 END AS spend_cents,
          CASE WHEN COALESCE(analytics_is_final, 1) = 1
            AND $spendingMultiplier != 0 THEN 1 ELSE 0 END AS is_spend
        FROM local_transactions
        WHERE $summaryWhereSql
      )
      GROUP BY currency_key, category_key, year_bucket, period_bucket
      """, summaryArgs);

    var transactionCount = 0;
    var expenseTotalCents = 0;
    var incomeTotalCents = 0;
    final categories = <String, _SummaryRollup>{};
    final currencyCategories = <(String, String), _SummaryRollup>{};
    final years = <String, _SummaryRollup>{};
    final periods = <String, _SummaryRollup>{};
    final currencyYears = <(String, String), _SummaryRollup>{};
    final currencyPeriods = <(String, String), _SummaryRollup>{};
    final currencyTypes = <String, _SummaryRollup>{};
    final spendCurrencies = <String>{};

    for (final row in groups) {
      final currency = row['currency_key']?.toString() ?? '';
      final category = row['category_key']?.toString() ?? 'uncategorized';
      final year = row['year_bucket']?.toString() ?? '';
      final period = row['period_bucket']?.toString() ?? '';
      final rowCount = _rowInt(row['row_count']);
      final income = _rowInt(row['income_cents']);
      final spend = _rowInt(row['spend_cents']);
      final spendCount = _rowInt(row['spend_count']);

      transactionCount += rowCount;
      expenseTotalCents += spend;
      incomeTotalCents += income;
      (currencyTypes[currency] ??= _SummaryRollup())
        ..amountCents += spend
        ..incomeCents += income
        ..count += rowCount;
      // Only rows that count as spending appear in the spending rollups.
      if (spendCount == 0) continue;
      spendCurrencies.add(currency);
      for (final rollup in [
        categories[category] ??= _SummaryRollup(),
        currencyCategories[(category, currency)] ??= _SummaryRollup(),
        years[year] ??= _SummaryRollup(),
        periods[period] ??= _SummaryRollup(),
        currencyYears[(year, currency)] ??= _SummaryRollup(),
        currencyPeriods[(period, currency)] ??= _SummaryRollup(),
      ]) {
        rollup
          ..amountCents += spend
          ..count += spendCount;
      }
    }

    int byAmountThenName(int amountA, int amountB, int Function() byName) {
      final byAmount = amountB.compareTo(amountA);
      return byAmount != 0 ? byAmount : byName();
    }

    Map<DateTime, int> bucketTotals(Map<String, _SummaryRollup> buckets) {
      final totals = <DateTime, int>{};
      for (final bucket in buckets.keys.toList()..sort()) {
        final parsed = DateTime.tryParse(bucket);
        if (parsed == null) continue;
        totals[DateTime(parsed.year, parsed.month, parsed.day)] =
            buckets[bucket]!.amountCents;
      }
      return totals;
    }

    List<LocalTransactionCurrencyPeriodTotal> currencyBucketTotals(
      Map<(String, String), _SummaryRollup> buckets,
    ) {
      final keys = buckets.keys.toList()
        ..sort((a, b) {
          final byBucket = a.$1.compareTo(b.$1);
          return byBucket != 0 ? byBucket : a.$2.compareTo(b.$2);
        });
      return [
        for (final key in keys)
          LocalTransactionCurrencyPeriodTotal(
            bucketStart: DateTime.parse(key.$1),
            currency: key.$2,
            amountCents: buckets[key]!.amountCents,
          ),
      ];
    }

    final categoryKeys = categories.keys.toList()
      ..sort(
        (a, b) => byAmountThenName(
          categories[a]!.amountCents,
          categories[b]!.amountCents,
          () => a.compareTo(b),
        ),
      );
    final currencyCategoryKeys = currencyCategories.keys.toList()
      ..sort(
        (a, b) => byAmountThenName(
          currencyCategories[a]!.amountCents,
          currencyCategories[b]!.amountCents,
          () {
            final byCategory = a.$1.compareTo(b.$1);
            return byCategory != 0 ? byCategory : a.$2.compareTo(b.$2);
          },
        ),
      );

    return LocalTransactionsFeedSummary(
      transactionCount: transactionCount,
      expenseTotalCents: expenseTotalCents,
      incomeTotalCents: incomeTotalCents,
      // As on the server: more than one currency among the spending rows.
      hasMultipleCurrencies: spendCurrencies.length > 1,
      categorySummaries: [
        for (final key in categoryKeys)
          LocalTransactionCategorySummary(
            category: key,
            amountCents: categories[key]!.amountCents,
            transactionCount: categories[key]!.count,
          ),
      ],
      yearlyPeriodTotalsCents: bucketTotals(years),
      periodTotalsCents: bucketTotals(periods),
      currencyCategorySummaries: [
        for (final key in currencyCategoryKeys)
          LocalTransactionCurrencyCategorySummary(
            category: key.$1,
            currency: key.$2,
            amountCents: currencyCategories[key]!.amountCents,
            transactionCount: currencyCategories[key]!.count,
          ),
      ],
      currencyYearlyPeriodTotals: currencyBucketTotals(currencyYears),
      currencyPeriodTotals: currencyBucketTotals(currencyPeriods),
      currencyTypeTotals: [
        for (final currency in currencyTypes.keys.toList()..sort())
          LocalTransactionCurrencyTypeTotal(
            currency: currency,
            expenseTotalCents: currencyTypes[currency]!.amountCents,
            incomeTotalCents: currencyTypes[currency]!.incomeCents,
            transactionCount: currencyTypes[currency]!.count,
          ),
      ],
    );
  }

  Future<int> getTransactionsFeedCount(
    LocalTransactionsFeedQuery query, {
    String? syncStatus,
    bool excludeWalletTransferFeedRows = false,
  }) async {
    final filter = _localFeedFilter(query, includeCursor: false);
    final conditions = <String>[filter.whereSql];
    final args = <Object?>[...filter.args];
    if (syncStatus != null) {
      conditions.add('sync_status = ?');
      args.add(syncStatus);
    }
    if (excludeWalletTransferFeedRows) {
      conditions.add('id NOT LIKE ?');
      args.add('transfer:%');
    }

    final rows = _selectFeed(
      query,
      'sqlite.feed.count',
      '''
      SELECT COUNT(*) AS transaction_count
      FROM local_transactions
      WHERE ${conditions.join(' AND ')}
      ''',
      args,
      syncStatus: syncStatus,
      excludeWalletTransferFeedRows: excludeWalletTransferFeedRows,
    );

    return rows.isEmpty ? 0 : _rowInt(rows.first['transaction_count']);
  }

  Future<void> markTransactionsFeedCacheComplete(
    LocalTransactionsFeedQuery query, {
    required bool isComplete,
  }) async {
    final now = DateTime.now().toUtc();
    _db.execute(
      '''
      INSERT INTO local_transaction_feed_cache (
        query_key, is_complete, updated_at
      ) VALUES (?, ?, ?)
      ON CONFLICT(query_key) DO UPDATE SET
        is_complete = excluded.is_complete,
        updated_at = excluded.updated_at
      ''',
      [_feedCacheKey(query), isComplete ? 1 : 0, _instant(now)],
    );
  }

  Future<LocalJsonCacheEntry?> getJsonCache({
    required String namespace,
    required String cacheKey,
  }) async {
    final rows = _db.select(
      '''
      SELECT payload_json, cached_at
      FROM local_json_cache
      WHERE namespace = ? AND cache_key = ?
      LIMIT 1
      ''',
      [namespace, cacheKey],
    );
    if (rows.isEmpty) return null;

    final payloadJson = rows.first['payload_json']?.toString() ?? '';
    final cachedAtRaw = rows.first['cached_at']?.toString() ?? '';
    final payload = _tryDecodeJsonObject(payloadJson);
    final cachedAt = DateTime.tryParse(cachedAtRaw);
    if (payload == null || cachedAt == null) return null;
    return LocalJsonCacheEntry(payload: payload, cachedAt: cachedAt);
  }

  /// Whether a payment of a connected bank is stored here.
  Future<bool> hasBankPayments() async => _db
      .select(
        'SELECT 1 FROM local_transactions '
        'WHERE bank_account_id IS NOT NULL LIMIT 1',
      )
      .isNotEmpty;

  Future<List<Map<String, dynamic>>> getHouseholdSettlementAcknowledgements({
    required String actorUserId,
    required String householdId,
  }) async {
    final rows = _db.select(
      'SELECT payload_json FROM local_json_cache WHERE namespace = ? AND cache_key LIKE ?',
      [
        localHouseholdSettlementAcknowledgementNamespace,
        '$actorUserId|$householdId|%',
      ],
    );
    return rows
        .map(
          (row) => Map<String, dynamic>.from(
            jsonDecode(row['payload_json'] as String) as Map,
          ),
        )
        .toList(growable: false);
  }

  Future<void> deleteJsonCache({
    required String namespace,
    required String cacheKey,
  }) async {
    _db.execute(
      'DELETE FROM local_json_cache WHERE namespace = ? AND cache_key = ?',
      [namespace, cacheKey],
    );
  }

  Future<void> upsertJsonCache({
    required String namespace,
    required String cacheKey,
    required Map<String, dynamic> payload,
    DateTime? cachedAt,
  }) async {
    final now = DateTime.now().toUtc();
    final resolvedCachedAt = cachedAt ?? now;
    _db.execute(
      '''
      INSERT INTO local_json_cache (
        namespace, cache_key, payload_json, cached_at, updated_at
      ) VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(namespace, cache_key) DO UPDATE SET
        payload_json = excluded.payload_json,
        cached_at = excluded.cached_at,
        updated_at = excluded.updated_at
      ''',
      [
        namespace,
        cacheKey,
        jsonEncode(payload),
        _instant(resolvedCachedAt),
        _instant(now),
      ],
    );
  }

  Future<bool> upsertJsonCacheIfMutationMatches({
    required String namespace,
    required String cacheKey,
    required Map<String, dynamic> payload,
    required DateTime cachedAt,
    required String clientMutationId,
    required String expectedPayloadJson,
    required String expectedStatus,
  }) async {
    final now = DateTime.now().toUtc();
    _db.execute(
      '''
      INSERT INTO local_json_cache (
        namespace, cache_key, payload_json, cached_at, updated_at
      )
      SELECT ?, ?, ?, ?, ?
      WHERE EXISTS (
        SELECT 1
        FROM local_mutation_outbox
        WHERE client_mutation_id = ?
          AND payload_json = ?
          AND status = ?
      )
      ON CONFLICT(namespace, cache_key) DO UPDATE SET
        payload_json = excluded.payload_json,
        cached_at = excluded.cached_at,
        updated_at = excluded.updated_at
      ''',
      [
        namespace,
        cacheKey,
        jsonEncode(payload),
        _instant(cachedAt),
        _instant(now),
        clientMutationId,
        expectedPayloadJson,
        expectedStatus,
      ],
    );
    return _lastStatementChangedRow();
  }

  /// Rewrites the cached payloads of [namespace] whose key starts with
  /// [cacheKeyPrefix] in one transaction. [rewrite] returns the new payload,
  /// or null to keep it. A row is replaced only if it still holds the payload
  /// that was read, so a newer write (a fetched page) is never overwritten;
  /// the cache keeps its age.
  Future<List<Map<String, dynamic>>> getJsonCachesByPrefix({
    required String namespace,
    required String cacheKeyPrefix,
  }) async => [
    for (final row in _db.select(
      '''
      SELECT payload_json FROM local_json_cache
      WHERE namespace = ? AND cache_key LIKE ?
      ORDER BY julianday(cached_at) DESC
      ''',
      [namespace, '$cacheKeyPrefix%'],
    ))
      ?_tryDecodeJsonObject(row['payload_json']?.toString() ?? ''),
  ];

  Future<void> rewriteJsonCacheByPrefix({
    required String namespace,
    required String cacheKeyPrefix,
    required Map<String, dynamic>? Function(Map<String, dynamic> payload)
    rewrite,
  }) async {
    _runInTransaction(() {
      final rows = _db.select(
        '''
        SELECT cache_key, payload_json
        FROM local_json_cache
        WHERE namespace = ? AND cache_key LIKE ?
        ''',
        [namespace, '$cacheKeyPrefix%'],
      );
      for (final row in rows) {
        final read = row['payload_json']?.toString() ?? '';
        final payload = _tryDecodeJsonObject(read);
        final rewritten = payload == null ? null : rewrite(payload);
        if (rewritten == null) continue;
        _db.execute(
          '''
          UPDATE local_json_cache
          SET payload_json = ?, updated_at = ?
          WHERE namespace = ? AND cache_key = ? AND payload_json = ?
          ''',
          [
            jsonEncode(rewritten),
            _instant(DateTime.now().toUtc()),
            namespace,
            row['cache_key'],
            read,
          ],
        );
      }
    });
  }

  Future<void> deleteJsonCacheByPrefix({
    required String namespace,
    required String cacheKeyPrefix,
  }) async {
    _db.execute(
      '''
      DELETE FROM local_json_cache
      WHERE namespace = ? AND cache_key LIKE ?
      ''',
      [namespace, '$cacheKeyPrefix%'],
    );
  }

  Future<void> pruneJsonCacheNamespace({
    required String namespace,
    required int maxEntries,
    DateTime? olderThan,
  }) async {
    if (olderThan != null) {
      _db.execute(
        '''
        DELETE FROM local_json_cache
        WHERE namespace = ? AND updated_at < ?
        ''',
        [namespace, _instant(olderThan.toUtc())],
      );
    }
    if (maxEntries <= 0) {
      _db.execute('DELETE FROM local_json_cache WHERE namespace = ?', [
        namespace,
      ]);
      return;
    }
    _db.execute(
      '''
      DELETE FROM local_json_cache
      WHERE namespace = ?
        AND cache_key NOT IN (
          SELECT cache_key
          FROM local_json_cache
          WHERE namespace = ?
          ORDER BY updated_at DESC, rowid DESC
          LIMIT ?
        )
      ''',
      [namespace, namespace, maxEntries],
    );
  }

  static const _logoutJournal = 'local_transaction_logout_journal';
  static const _sessionTable = 'local_transaction_session_owner';
  static const _receiptNotices = 'local_transaction_receipt_notices';
  static String queuedReceiptOwnerFolder(String userId) =>
      'owner-${base64Url.encode(utf8.encode(userId))}';

  /// Names of the capture folders and receipt copies that [userId]'s saved AI
  /// inputs keep in the `pending_ai_inputs` folders, parked work included.
  Set<String> _ownedAiInputNames(String userId, Set<String> keptMutationIds) {
    _ensureLogoutJournal();
    final erased = <String>{};
    // The entries of one AI input share its photo.
    final protected = <String>{};
    void collect(Object? id, Object? type, Object? entityId, Object? raw) {
      final payload = raw is String ? _tryDecodeJsonObject(raw) : null;
      if (payload == null || transactionMutationOwner(payload) != userId) {
        return;
      }
      final names = keptMutationIds.contains(id) ? protected : erased;
      if (type == 'ai_input' && entityId is String) names.add(entityId);
      final receipt = payload['localReceiptImagePath'];
      if (receipt is String) names.add(p.basename(receipt));
    }

    for (final row in _db.select(
      '''
      SELECT client_mutation_id, entity_type, entity_id, payload_json
      FROM local_mutation_outbox
      ''',
    )) {
      collect(
        row['client_mutation_id'],
        row['entity_type'],
        row['entity_id'],
        row['payload_json'],
      );
    }
    for (final row in _db.select(
      'SELECT snapshot FROM $_logoutJournal WHERE user_id = ?',
      [userId],
    )) {
      final snapshot = _tryDecodeJsonObject(row['snapshot'] as String);
      final parked = snapshot?['local_mutation_outbox'];
      for (final item
          in (parked is List ? parked : const []).whereType<Map>()) {
        collect(
          item['client_mutation_id'],
          item['entity_type'],
          item['entity_id'],
          item['payload_json'],
        );
      }
    }
    return erased.difference(protected);
  }

  Future<void> _deleteAiInputs(Set<String> names) async {
    if (names.isEmpty) return;
    for (final root in [
      getApplicationSupportDirectory,
      getApplicationDocumentsDirectory,
    ]) {
      try {
        final folder = p.join((await root()).path, 'pending_ai_inputs');
        for (final name in names) {
          if (const {'', '.', '..'}.contains(name)) continue;
          if (p.basename(name) != name) continue;
          await _deleteAiInput(p.join(folder, name));
        }
      } catch (error) {
        // The rows are gone already, so failing here could not be retried.
        developer.log('AI input folder unavailable: ${error.runtimeType}');
      }
    }
  }

  Future<void> _deleteAiInput(String path) async {
    try {
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type == FileSystemEntityType.directory) {
        await Directory(path).delete(recursive: true);
      } else if (type == FileSystemEntityType.file) {
        await File(path).delete();
      }
    } on FileSystemException catch (error) {
      developer.log('AI input not deleted: ${error.runtimeType}');
    }
  }

  /// [clearedSpaceIds]: see [clearAllLocalData].
  Future<void> eraseOwnedQueuedReceipts(
    String userId, {
    Set<String>? clearedSpaceIds,
  }) async {
    _ensureLogoutJournal();
    final kept = _mutationsKeptByReset(userId, clearedSpaceIds);
    final active = _db.select('''
      SELECT client_mutation_id, payload_json FROM local_mutation_outbox
      WHERE entity_type = 'transaction'
      ''');
    final parked = _db.select('SELECT snapshot FROM $_logoutJournal');
    final paths = <String>{};
    final protected = <String>{};
    void collect(Object? id, Object? raw) {
      if (raw is! String) return;
      final payload = _tryDecodeJsonObject(raw);
      if (payload == null || payload['localReceiptImagePath'] is! String)
        return;
      final path = p.normalize(payload['localReceiptImagePath'] as String);
      final erased =
          transactionMutationOwner(payload) == userId && !kept.contains(id);
      (erased ? paths : protected).add(path);
    }

    for (final row in active) {
      collect(row['client_mutation_id'], row['payload_json']);
    }
    for (final row in parked) {
      final snapshot = jsonDecode(row['snapshot'] as String) as Map;
      for (final item
          in (snapshot['local_mutation_outbox'] as List).whereType<Map>()) {
        collect(item['client_mutation_id'], item['payload_json']);
      }
    }
    if (paths.isEmpty && activeTransactionOwner == null) return;
    final support = await getApplicationSupportDirectory();
    final root = p.normalize(p.join(support.path, 'queued_receipts'));
    if (await FileSystemEntity.type(root, followLinks: false) !=
        FileSystemEntityType.directory)
      return;
    final ownerFolder = p.join(root, queuedReceiptOwnerFolder(userId));
    if (await FileSystemEntity.type(ownerFolder, followLinks: false) ==
        FileSystemEntityType.directory) {
      await for (final item in Directory(
        ownerFolder,
      ).list(followLinks: false)) {
        if (item is File) paths.add(item.path);
      }
    }
    for (final path in paths.difference(protected)) {
      if ((p.dirname(path) == root || p.dirname(path) == ownerFolder) &&
          p.extension(path) == '.image' &&
          await FileSystemEntity.type(path, followLinks: false) ==
              FileSystemEntityType.file) {
        try {
          await File(path).delete();
        } on PathNotFoundException {
          // A concurrent reconciliation already retired the copy.
        }
      }
    }
  }

  bool needsReplacementReceipt(String userId, String transactionId) {
    if (activeTransactionOwner != null && activeTransactionOwner != userId)
      return false;
    _ensureLogoutJournal();
    return _db.select(
      'SELECT 1 FROM $_receiptNotices WHERE user_id = ? AND transaction_id = ?',
      [userId, transactionId],
    ).isNotEmpty;
  }

  String? activeTransactionOwner;
  int transactionSessionRevision = 0;
  static const _logoutTables = [
    'local_transactions',
    'local_mutation_outbox',
    'local_transaction_tombstones',
  ];

  void _ensureLogoutJournal() {
    _db.execute('''
    CREATE TABLE IF NOT EXISTS $_logoutJournal (
      user_id TEXT PRIMARY KEY, snapshot TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS $_sessionTable (
      id INTEGER PRIMARY KEY CHECK (id = 1), user_id TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS $_receiptNotices (
      user_id TEXT NOT NULL, transaction_id TEXT NOT NULL,
      PRIMARY KEY (user_id, transaction_id)
    );
    ''');
  }

  /// Signing out keeps the last owner's data in place and dispatches nothing.
  /// Only a different signed-in owner parks that work and clears active data.
  void bindTransactionSession(String userId) {
    if (activeTransactionOwner == userId) return;
    _ensureLogoutJournal();
    var ownerChanged = false;
    if (userId.isNotEmpty) {
      _runInTransaction(() {
        final dataOwner = _boundTransactionOwner() ?? _legacyTransactionOwner();
        if (dataOwner != null && dataOwner != userId) {
          _parkPendingTransactions(ownerless: dataOwner);
          _clearActiveFinancialData();
          ownerChanged = true;
        }
        _db.execute('INSERT OR REPLACE INTO $_sessionTable VALUES (1, ?)', [
          userId,
        ]);
        _restorePendingTransactions(userId);
        if (dataOwner != null) _nameOwnerlessMutations(userId);
      });
    }
    activeTransactionOwner = userId;
    if (ownerChanged) transactionSessionRevision++;
    _notifyChanged();
  }

  String? _boundTransactionOwner() =>
      _db
              .select('SELECT user_id FROM $_sessionTable WHERE id = 1')
              .firstOrNull?['user_id']
          as String?;

  /// Databases from before owner binding have no marker. Their pending manual
  /// work names its owner; several owners mean nobody may adopt the data.
  /// A settlement of that time names nobody: it belongs to the only account
  /// the device has work, Personal entries or stored lists of, and to nobody
  /// without one.
  String? _legacyTransactionOwner() {
    final owners = <String>{};
    var hasOwnerlessSettlement = false;
    for (final row in _db.select(
      'SELECT entity_type, status, payload_json FROM local_mutation_outbox',
    )) {
      final payload = _tryDecodeJsonObject(row['payload_json'] as String);
      if (payload == null) continue;
      if (_namedMutationOwner(payload) case final owner?) {
        owners.add(owner);
      } else if (row['entity_type'] ==
              localHouseholdSettlementMutationEntityType &&
          row['status'] != localMutationStatusSynced &&
          row['status'] != localMutationStatusCancelled) {
        hasOwnerlessSettlement = true;
      }
    }
    if (hasOwnerlessSettlement) {
      for (final row in _db.select(
        'SELECT DISTINCT user_id FROM local_transactions '
        'WHERE household_id IS NULL',
      )) {
        if (row['user_id'] case final String owner when owner.isNotEmpty) {
          owners.add(owner);
        }
      }
      for (final row in _db.select(
        'SELECT query_key FROM local_transaction_feed_cache',
      )) {
        if (_tryDecodeJsonObject(row['query_key'] as String)?['userId']
            case final String viewer when viewer.isNotEmpty) {
          owners.add(viewer);
        }
      }
      return owners.length == 1 ? owners.single : '';
    }
    owners.clear();
    for (final row in _db.select(
      '''
      SELECT operation, payload_json FROM local_mutation_outbox
      WHERE entity_type = 'transaction' AND status IN (?, ?, ?)
      ''',
      [
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusSyncing,
      ],
    )) {
      final payload = _tryDecodeJsonObject(row['payload_json'] as String);
      if (payload == null ||
          !isManualTransactionOperation(row['operation'] as String, payload)) {
        continue;
      }
      final owner = transactionMutationOwner(payload);
      if (owner != null) owners.add(owner);
    }
    return switch (owners.length) {
      0 => null,
      1 => owners.single,
      _ => '',
    };
  }

  /// Who made a queued change, when its payload says so. The owner of the
  /// entry it changes ([transactionMutationOwner]) can be another member.
  static String? _namedMutationOwner(Map<String, dynamic> payload) {
    final request = payload['requestBody'];
    final owner =
        payload['userId'] ?? (request is Map ? request['userId'] : null);
    return owner is String && owner.isNotEmpty ? owner : null;
  }

  /// Writes [userId] into the settlements and wallet changes of the active
  /// queue, proven to be theirs, that earlier builds stored without an owner.
  void _nameOwnerlessMutations(String userId) {
    for (final row in _db.select(
      '''
      SELECT client_mutation_id, payload_json FROM local_mutation_outbox
      WHERE entity_type IN (?, 'wallet') AND status NOT IN (?, ?)
      ''',
      [
        localHouseholdSettlementMutationEntityType,
        localMutationStatusSynced,
        localMutationStatusCancelled,
      ],
    )) {
      final payload = _tryDecodeJsonObject(row['payload_json'] as String);
      if (payload == null || _namedMutationOwner(payload) != null) continue;
      _db.execute(
        '''
        UPDATE local_mutation_outbox SET payload_json = ?
        WHERE client_mutation_id = ?
        ''',
        [
          jsonEncode({...payload, 'userId': userId}),
          row['client_mutation_id'],
        ],
      );
    }
  }

  static String? transactionMutationOwner(Map<String, dynamic> body) {
    final request = body['requestBody'];
    final original = body['originalEntry'] ?? body['transaction'];
    final owners = <String>{};
    final originals = body['originalEntries'];
    if (originals is List) {
      for (final entry in originals.whereType<Map>()) {
        if (entry['user_id'] case final String id when id.isNotEmpty)
          owners.add(id);
      }
    }
    final owner =
        body['userId'] ??
        (request is Map ? request['userId'] : null) ??
        (original is Map ? original['user_id'] : null) ??
        (owners.length == 1 ? owners.single : null);
    return owner is String && owner.isNotEmpty ? owner : null;
  }

  static bool isManualTransactionOperation(
    String operation,
    Map<String, dynamic> payload,
  ) => switch (operation) {
    'create' =>
      payload['aiCaptureId'] == null &&
          const {
            'save-expense',
            'save-income',
          }.contains(payload['functionName']),
    'update_transaction' ||
    'delete_transaction' ||
    'batch_update_transaction' ||
    localUnconfirmedSaveDeleteOperation => true,
    _ => false,
  };

  void restorePendingTransactionsAfterLogin(String userId) {
    if (userId.isEmpty ||
        (activeTransactionOwner != null && activeTransactionOwner != userId))
      return;
    _ensureLogoutJournal();
    _runInTransaction(() {
      _restorePendingTransactions(userId);
      if (_boundTransactionOwner() == userId) _nameOwnerlessMutations(userId);
    });
    _notifyChanged();
  }

  void _restorePendingTransactions(String userId) {
    // A reset fence rejects outbox inserts; keep the journal until it lifts.
    if (userId.isEmpty || activeResetOwner != null) return;
    final saved = _db.select(
      'SELECT snapshot FROM $_logoutJournal WHERE user_id = ?',
      [userId],
    );
    if (saved.isEmpty) return;
    final snapshot = jsonDecode(saved.single['snapshot'] as String) as Map;
    for (final table in _logoutTables) {
      final columns = _db
          .select('PRAGMA table_info($table)')
          .map((row) => row['name'])
          .toSet();
      for (final row in snapshot[table] as List) {
        final fields = (row as Map<String, dynamic>).entries
            .where((field) => columns.contains(field.key))
            .toList();
        _db.execute(
          'INSERT OR IGNORE INTO $table (${fields.map((field) => field.key).join(', ')}) VALUES (${List.filled(fields.length, '?').join(', ')})',
          fields.map((field) => field.value).toList(),
        );
        if (table == 'local_transactions') {
          final key = _summaryKeyForTransactionId(row['id'] as String);
          if (key != null) _rebuildSummary(key);
        }
      }
    }
    _db.execute('DELETE FROM $_logoutJournal WHERE user_id = ?', [userId]);
  }

  /// [clearedSpaceIds]: after a financial reset, the Spaces it cleared beside
  /// Personal. The unsent changes of [eraseParkedForUser] to other Spaces stay
  /// parked, until [removeResetJob] brings them back.
  Future<void> clearAllLocalData({
    String? parkPendingForUser,
    String? eraseParkedForUser,
    Set<String>? clearedSpaceIds,
  }) async {
    final kept = eraseParkedForUser == null
        ? const <String>{}
        : _mutationsKeptByReset(eraseParkedForUser, clearedSpaceIds);
    // Only these rows say whose media it is, so read them in the same turn.
    final aiInputs = eraseParkedForUser == null
        ? const <String>{}
        : _ownedAiInputNames(eraseParkedForUser, kept);
    _runInTransaction(() {
      _ensureLogoutJournal();
      final target = parkPendingForUser ?? eraseParkedForUser;
      final dataOwner = activeTransactionOwner?.isNotEmpty == true
          ? activeTransactionOwner
          : _boundTransactionOwner();
      final mayClearActive =
          dataOwner == null || dataOwner == target || target == null;
      if (mayClearActive && target != null) {
        _parkPendingTransactions(ownerless: target);
      }
      if (eraseParkedForUser != null) {
        _eraseParked(
          eraseParkedForUser,
          except: kept,
          clearedSpaceIds: clearedSpaceIds ?? const {},
        );
        _db.execute('DELETE FROM $_receiptNotices WHERE user_id = ?', [
          eraseParkedForUser,
        ]);
      }
      if (mayClearActive) _clearActiveFinancialData();
    });
    _notifyChanged();
    await _deleteAiInputs(aiInputs);
  }

  void _eraseParked(
    String userId, {
    required Set<String> except,
    required Set<String> clearedSpaceIds,
  }) {
    final raw = _db.select(
      'SELECT snapshot FROM $_logoutJournal WHERE user_id = ?',
      [userId],
    ).firstOrNull?['snapshot'];
    if (raw is! String) return;
    if (except.isEmpty) {
      _db.execute('DELETE FROM $_logoutJournal WHERE user_id = ?', [userId]);
      return;
    }
    final snapshot = jsonDecode(raw) as Map<String, dynamic>;
    for (final table in _logoutTables) {
      snapshot[table] = (snapshot[table] as List? ?? const [])
          .whereType<Map>()
          .where((row) => except.contains(row['client_mutation_id']))
          .map((row) => _withoutClearedAiDestinations(row, clearedSpaceIds))
          .toList();
    }
    _db.execute('UPDATE $_logoutJournal SET snapshot = ? WHERE user_id = ?', [
      jsonEncode(snapshot),
      userId,
    ]);
  }

  /// The unfinished operations of [userId] that a financial reset leaves. It
  /// cleared Personal and [clearedSpaceIds]; what is in another Space stays,
  /// sent or not.
  /// - An entry or series the server does not have yet belongs where it will
  ///   be saved, together with every change queued behind it.
  /// - Any other change belongs where the server has the entry or series,
  ///   which is where the first queued change of it found it.
  /// - A settlement stays, also in a cleared Space that others have left: so
  ///   does the debt it pays.
  ///
  /// A change that does not say where it belongs is kept when it only names
  /// something the server has, which refuses it if the reset removed that.
  Set<String> _mutationsKeptByReset(
    String userId,
    Set<String>? clearedSpaceIds,
  ) {
    if (clearedSpaceIds == null) return const {};
    bool isKeptSpace(Object? id) =>
        id is String &&
        id.trim().isNotEmpty &&
        !clearedSpaceIds.contains(id.trim());

    // Oldest first: what was parked waits longer than what is queued now.
    final changes = <_QueuedChange>[];
    void add(Map<String, Object?> row, List<Map> parkedRows) {
      final payload = _tryDecodeJsonObject(row['payload_json'] as String);
      if (payload == null ||
          const {
            localMutationStatusSynced,
            localMutationStatusCancelled,
          }.contains(row['status']) ||
          (transactionMutationOwner(payload) ?? userId) != userId) {
        return;
      }
      changes.add(_QueuedChange(row, payload, parkedRows));
    }

    for (final row in _db.select(
      'SELECT snapshot FROM $_logoutJournal WHERE user_id = ?',
      [userId],
    )) {
      final snapshot = _tryDecodeJsonObject(row['snapshot'] as String);
      List<Map> parked(String table) =>
          (snapshot?[table] as List? ?? const []).whereType<Map>().toList();
      final rows = [
        ...parked('local_transactions'),
        ...parked('local_transaction_tombstones'),
      ];
      for (final mutation in parked('local_mutation_outbox')) {
        add(mutation.cast<String, Object?>(), rows);
      }
    }
    for (final row in _db.select(
      'SELECT * FROM local_mutation_outbox ORDER BY id',
    )) {
      add(row, const []);
    }

    /// Null when nothing says where the change belongs.
    bool? isPlacedInKeptSpace(_QueuedChange change) {
      final payload = change.payload;
      if (change.entityType == 'ai_input') {
        final open = _openAiDestinations(payload);
        if (open.isNotEmpty) return open.values.any(isKeptSpace);
        if (payload['target'] case final Map target) {
          return isKeptSpace(target['householdId']);
        }
      }
      final spaces = <String>{};
      _collectHouseholdIds(
        change.originals.isEmpty ? payload : change.originals,
        spaces,
      );
      var isPlaced =
          change.originals.isNotEmpty || payload.containsKey('householdId');
      if (change.originals.isEmpty) {
        final entityId = change.entityId.split(':').first;
        final entryId = payload['expenseId']?.toString() ?? entityId;
        for (final row in [
          ...change.parkedRows.where(
            (row) =>
                row['client_mutation_id'] == change.id ||
                row['id'] == entityId ||
                row['id'] == entryId,
          ),
          ..._db.select(
            '''
            SELECT household_id FROM local_transactions
            WHERE client_mutation_id = ?1 OR id IN (?2, ?3)
            UNION ALL
            SELECT household_id FROM local_transaction_tombstones
            WHERE client_mutation_id = ?1
            ''',
            [change.id, entityId, entryId],
          ),
        ]) {
          isPlaced = true;
          if (row['household_id'] case final String space
              when space.isNotEmpty) {
            spaces.add(space);
          }
        }
      }
      if (spaces.isEmpty) return isPlaced ? false : null;
      return !clearedSpaceIds.containsAll(spaces);
    }

    // By entry, series, wallet or transfer.
    final keptEntries = <String, bool>{};
    for (final create in changes) {
      final request = create.payload['requestBody'];
      if (create.entityType != 'transaction' ||
          create.operation != 'create' ||
          request is! Map) {
        continue;
      }
      Object? destination = request['householdId'];
      // It is moved right after it is saved.
      for (final edit in changes) {
        final updates = edit.payload['updates'];
        if (edit.entityType == 'transaction' &&
            edit.entityId == create.entityId &&
            updates is Map &&
            updates.containsKey('household_id')) {
          destination = updates['household_id'];
        }
      }
      keptEntries[create.entityId] = isKeptSpace(destination);
    }
    for (final change in changes) {
      // A payment goes with its series.
      final series =
          change.operation ==
              localRecurringOccurrenceConfirmationMutationOperation
          ? keptEntries[change.entries.first]
          : null;
      for (final id in change.entries) {
        final original = change.originals
            .where((entry) => entry['id'] == id)
            .firstOrNull;
        final isKept =
            series ??
            (original == null
                ? isPlacedInKeptSpace(change)
                : isKeptSpace(original['household_id']));
        if (isKept != null) keptEntries.putIfAbsent(id, () => isKept);
      }
    }

    final kept = <String>{};
    for (final change in changes) {
      if (change.entityType == localHouseholdSettlementMutationEntityType) {
        kept.add(change.id);
        continue;
      }
      final entries = [for (final id in change.entries) ?keptEntries[id]];
      final namesOnlyItsTarget =
          const {
                'wallet',
                'recurring_occurrence',
                'pocket_assignment',
                'pocket_category',
              }.contains(change.entityType) &&
              change.payload['functionName'] != 'save-wallet' ||
          change.operation == 'delete_scenario_history';
      final isKept = change.entityType == 'pocket_assignment'
          // The entry may be gone although it was just moved here.
          ? keptEntries[change.payload['expenseId']] != false &&
                (isPlacedInKeptSpace(change) ?? true)
          : entries.isEmpty
          ? isPlacedInKeptSpace(change) ?? namesOnlyItsTarget
          : entries.contains(true);
      if (isKept) kept.add(change.id);
    }
    return kept;
  }

  /// The destinations an AI input still has to save to, by key, with their
  /// Space (null is Personal). Empty before it was read, and when everything
  /// goes to the Space it was made for.
  static Map<String, String?> _openAiDestinations(
    Map<String, dynamic> payload,
  ) {
    final completed = payload['completedDestinations'] as List? ?? const [];
    return {
      for (final key
          in (payload['destinationKeys'] as List? ?? const [])
              .whereType<String>())
        if (key != 'default' && !completed.contains(key))
          key: (jsonDecode(key) as List).first as String?,
    };
  }

  /// A kept AI input without its entries for what the reset cleared: they
  /// count as saved, so only the others are. They are also listed as cleared:
  /// nothing was written for them, so the input can still be discarded.
  static Map _withoutClearedAiDestinations(
    Map row,
    Set<String> clearedSpaceIds,
  ) {
    if (row['entity_type'] != 'ai_input') return row;
    final payload = _tryDecodeJsonObject(row['payload_json'] as String)!;
    final cleared = [
      for (final MapEntry(:key, value: space) in _openAiDestinations(
        payload,
      ).entries)
        if (space == null || clearedSpaceIds.contains(space)) key,
    ];
    if (cleared.isEmpty) return row;
    return {
      ...row,
      'payload_json': jsonEncode({
        ...payload,
        'completedDestinations': [
          ...payload['completedDestinations'] as List? ?? const [],
          ...cleared,
        ],
        aiInputClearedDestinationsKey: [
          ...payload[aiInputClearedDestinationsKey] as List? ?? const [],
          ...cleared,
        ],
      }),
    };
  }

  /// Parks every unfinished operation, from any feature, so an account change
  /// can neither send nor discard it. One that does not name its owner is of
  /// [ownerless], whose queue this is. Empty when that is not known: then it
  /// is of the entry's owner, or else kept for nobody and never sent.
  void _parkPendingTransactions({required String ownerless}) {
    final byOwner = <String, List<Map<String, Object?>>>{};
    for (final row in _db.select(
      'SELECT * FROM local_mutation_outbox WHERE status NOT IN (?, ?)',
      [localMutationStatusSynced, localMutationStatusCancelled],
    )) {
      final payload = _tryDecodeJsonObject(row['payload_json'] as String);
      if (payload == null) continue;
      final owner =
          _namedMutationOwner(payload) ??
          (ownerless.isNotEmpty
              ? ownerless
              : transactionMutationOwner(payload) ?? ownerless);
      if (owner.isEmpty &&
          row['entity_type'] == localHouseholdSettlementMutationEntityType) {
        hasNewSettlementWithoutOwner = true;
      }
      byOwner.putIfAbsent(owner, () => []).add({
        ...row,
        if (row['status'] == localMutationStatusSyncing)
          'status': localMutationStatusQueued,
      });
    }
    for (final group in byOwner.entries) {
      final owner = group.key;
      final prior = _db.select(
        'SELECT snapshot FROM $_logoutJournal WHERE user_id = ?',
        [owner],
      );
      final snapshot = prior.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(prior.single['snapshot'] as String)
                as Map<String, dynamic>;
      for (final table in _logoutTables) {
        final primaryKey = switch (table) {
          'local_transactions' => 'id',
          'local_transaction_tombstones' => 'transaction_id',
          _ => 'client_mutation_id',
        };
        final rows = <Object?, Map>{
          for (final row
              in (snapshot[table] as List? ?? const []).whereType<Map>())
            row[primaryKey]: row,
        };
        for (final mutation in group.value) {
          final matches = table == 'local_mutation_outbox'
              ? [mutation]
              : _db.select(
                  'SELECT * FROM $table WHERE client_mutation_id = ?',
                  [mutation['client_mutation_id']],
                );
          for (final row in matches) {
            rows[row[primaryKey]] = Map<String, Object?>.of(row);
          }
        }
        snapshot[table] = rows.values.toList();
      }
      _db.execute('INSERT OR REPLACE INTO $_logoutJournal VALUES (?, ?)', [
        owner,
        jsonEncode(snapshot),
      ]);
    }
  }

  void _clearActiveFinancialData() {
    _db.execute('DELETE FROM local_transactions');
    _db.execute('DELETE FROM local_mutation_outbox');
    _db.execute('DELETE FROM local_sync_cursors');
    _db.execute('DELETE FROM local_sync_scopes');
    _db.execute('DELETE FROM monthly_summaries');
    _db.execute('DELETE FROM category_monthly_summaries');
    _db.execute('DELETE FROM wallet_balance_snapshots');
    _db.execute('DELETE FROM local_transaction_tombstones');
    _db.execute('DELETE FROM local_transaction_feed_cache');
    _db.execute('DELETE FROM local_json_cache');
    _db.execute('DELETE FROM local_category_remaps');
    _db.execute('DELETE FROM local_category_preferences');
    _db.execute('DELETE FROM local_remembered_descriptions');
    _db.execute('DELETE FROM local_wallet_id_aliases');
  }

  Future<bool> isTransactionsFeedCacheComplete(
    LocalTransactionsFeedQuery query,
  ) async {
    final rows = _db.select(
      '''
      SELECT is_complete
      FROM local_transaction_feed_cache
      WHERE query_key = ?
      LIMIT 1
      ''',
      [_feedCacheKey(query)],
    );
    if (rows.isEmpty) return false;
    return _rowInt(rows.first['is_complete']) == 1;
  }

  Stream<List<ExpenseEntry>> watchRecentTransactions({
    required String userId,
    required String? householdId,
    int limit = 60,
  }) async* {
    yield await getRecentTransactions(
      userId: userId,
      householdId: householdId,
      limit: limit,
    );

    await for (final _ in _changes.stream) {
      yield await getRecentTransactions(
        userId: userId,
        householdId: householdId,
        limit: limit,
      );
    }
  }

  MonthlySummary? getMonthlySummarySync({
    required String scopeKey,
    required DateTime month,
    required String currency,
  }) {
    final rows = _db.select(
      '''
      SELECT *
      FROM monthly_summaries
      WHERE scope_key = ? AND month = ? AND currency = ?
      LIMIT 1
      ''',
      [scopeKey, _dateOnly(localMonthBucket(month)), currency.toUpperCase()],
    );
    if (rows.isEmpty) return null;
    return _monthlySummaryFromRow(rows.first);
  }

  Future<MonthlySummary?> getMonthlySummary({
    required String scopeKey,
    required DateTime month,
    required String currency,
  }) async => getMonthlySummarySync(
    scopeKey: scopeKey,
    month: month,
    currency: currency,
  );

  Future<DateTime?> getSyncCursor({
    required String entityName,
    required String scopeKey,
  }) async {
    final cursor = await getSyncCursorValue(
      entityName: entityName,
      scopeKey: scopeKey,
    );
    if (cursor == null || cursor.isEmpty) return null;

    final decodedCursor = _tryDecodeJsonObject(cursor);
    final changedAt = decodedCursor?['changedAt']?.toString();
    if (changedAt != null && changedAt.isNotEmpty) {
      return DateTime.tryParse(changedAt);
    }

    return DateTime.tryParse(cursor);
  }

  Future<String?> getSyncCursorValue({
    required String entityName,
    required String scopeKey,
  }) async {
    final rows = _db.select(
      '''
      SELECT cursor
      FROM local_sync_cursors
      WHERE entity_name = ? AND scope_key = ?
      LIMIT 1
      ''',
      [entityName, scopeKey],
    );
    if (rows.isEmpty) return null;
    return rows.first['cursor']?.toString();
  }

  Future<void> setSyncCursor({
    required String entityName,
    required String scopeKey,
    required DateTime? cursor,
  }) async {
    await setSyncCursorValue(
      entityName: entityName,
      scopeKey: scopeKey,
      cursor: cursor == null ? null : _instant(cursor),
    );
  }

  Future<void> setSyncCursorValue({
    required String entityName,
    required String scopeKey,
    required String? cursor,
  }) async {
    final now = DateTime.now().toUtc();
    _db.execute(
      '''
      INSERT INTO local_sync_cursors (
        entity_name, scope_key, cursor, updated_at
      ) VALUES (?, ?, ?, ?)
      ON CONFLICT(entity_name, scope_key) DO UPDATE SET
        cursor = excluded.cursor,
        updated_at = excluded.updated_at
      ''',
      [entityName, scopeKey, cursor, _instant(now)],
    );
  }

  /// [sendAfter]: until then [withdrawMutation] can take it back.
  Future<void> enqueueMutation({
    required String clientMutationId,
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> payload,
    DateTime? createdAt,
    DateTime? sendAfter,
  }) async {
    _enqueueMutationRow(
      clientMutationId: clientMutationId,
      entityType: entityType,
      entityId: entityId,
      operation: operation,
      payload: payload,
      createdAt: createdAt,
      sendAfter: sendAfter,
    );
  }

  /// Takes back a queued change that was never sent. False when it is too
  /// late for that.
  Future<bool> withdrawMutation(String clientMutationId) async {
    _db.execute(
      '''
      DELETE FROM local_mutation_outbox
      WHERE client_mutation_id = ? AND status = ? AND attempt_count = 0
      ''',
      [clientMutationId, localMutationStatusQueued],
    );
    return _db.updatedRows > 0;
  }

  /// Never replace an unresolved completion that the server might have seen.
  /// After undo, a deliberate second completion must have a fresh receipt ID.
  Future<LocalMutationOutboxData> enqueueReminderCompletion({
    required String actorId,
    required String seriesId,
    required String scheduledDate,
    required String completionDate,
    required String notes,
    required String requestId,
  }) async {
    late final LocalMutationOutboxData mutation;
    _runInTransaction(() {
      final pending = _db.select(
        '''
        SELECT * FROM local_mutation_outbox
        WHERE entity_type = 'recurring_occurrence' AND entity_id = ?
          AND operation = 'invoke_function' AND status IN (?, ?, ?)
          AND json_extract(payload_json, '\$.userId') = ?
          AND json_extract(payload_json, '\$.functionName') = 'recurring-lifecycle'
          AND json_extract(payload_json, '\$.requestBody.operation') = 'completeReminder'
          AND json_extract(payload_json, '\$.requestBody.scheduledOccurrenceDate') = ?
        ORDER BY id LIMIT 1
      ''',
        [
          seriesId,
          localMutationStatusQueued,
          localMutationStatusFailed,
          localMutationStatusSyncing,
          actorId,
          scheduledDate,
        ],
      );
      if (pending.isNotEmpty) {
        mutation = _mutationFromRow(pending.first);
        return;
      }
      _enqueueMutationRow(
        clientMutationId: requestId,
        entityType: 'recurring_occurrence',
        entityId: seriesId,
        operation: 'invoke_function',
        payload: {
          'userId': actorId,
          'functionName': 'recurring-lifecycle',
          'requestBody': {
            'operation': 'completeReminder',
            'recurringId': seriesId,
            'scheduledOccurrenceDate': scheduledDate,
            'completionDate': completionDate,
            'notes': notes,
            'idempotencyKey': requestId,
          },
        },
      );
      mutation = _mutationFromRow(
        _db.select(
          'SELECT * FROM local_mutation_outbox WHERE client_mutation_id = ?',
          [requestId],
        ).single,
      );
    });
    return mutation;
  }

  /// Build a replacement against the exact durable occupant of this slot.
  /// A concurrent editor cannot lose another Pocket's pending change between
  /// reading the preceding intent and writing its replacement.
  Future<Map<String, dynamic>> enqueuePocketMonthMutation({
    required String clientMutationId,
    required String entityId,
    required Map<String, dynamic> Function(List<LocalMutationOutboxData>) build,
  }) async {
    late Map<String, dynamic> payload;
    _runInTransaction(() {
      final rows = _db.select(
        'SELECT * FROM local_mutation_outbox WHERE client_mutation_id = ?',
        [clientMutationId],
      );
      payload = build(rows.map(_mutationFromRow).toList(growable: false));
      _enqueueMutationRow(
        clientMutationId: clientMutationId,
        entityType: 'pockets_month',
        entityId: entityId,
        operation: 'save_pockets_month',
        payload: payload,
      );
    });
    return payload;
  }

  /// Queues several Pocket month snapshots as one step, each already claimed
  /// (`syncing`) by the caller that sends them. All or none: when a [build]
  /// throws, nothing is queued. A crash leaves them `syncing`; the outbox
  /// requeues them once their lease expires.
  Future<void> enqueueClaimedPocketMonthMutations(
    List<
      ({
        String clientMutationId,
        String entityId,
        Map<String, dynamic> Function(List<LocalMutationOutboxData>) build,
      })
    >
    mutations,
  ) async {
    _runInTransaction(() {
      for (final mutation in mutations) {
        final rows = _db.select(
          'SELECT * FROM local_mutation_outbox WHERE client_mutation_id = ?',
          [mutation.clientMutationId],
        );
        final payload = mutation.build(
          rows.map(_mutationFromRow).toList(growable: false),
        );
        _enqueueMutationRow(
          clientMutationId: mutation.clientMutationId,
          entityType: 'pockets_month',
          entityId: mutation.entityId,
          operation: 'save_pockets_month',
          payload: payload,
        );
        _db.execute(
          '''
          UPDATE local_mutation_outbox SET status = ?, updated_at = ?
          WHERE client_mutation_id = ? AND status = ?
          ''',
          [
            localMutationStatusSyncing,
            _instant(DateTime.now()),
            mutation.clientMutationId,
            localMutationStatusQueued,
          ],
        );
        if (!_lastStatementChangedRow()) {
          throw StateError('Pocket copy was not claimed when queued');
        }
      }
    });
  }

  Future<void> saveCategoryRemapPreference({
    required String userId,
    required String fromCategory,
    required String toCategory,
    required String transactionType,
    required String clientMutationId,
    DateTime? usedAt,
  }) async {
    final normalizedUserId = userId.trim();
    final normalizedFrom = _normalizeCategoryRemapValue(fromCategory);
    final normalizedTo = _normalizeCategoryRemapValue(toCategory);
    final normalizedType = _normalizeCategoryRemapValue(transactionType);
    if (normalizedUserId.isEmpty ||
        normalizedFrom.isEmpty ||
        normalizedTo.isEmpty ||
        (normalizedType != 'expense' && normalizedType != 'income')) {
      return;
    }

    final now = DateTime.now().toUtc();
    final lastUsed = (usedAt ?? now).toUtc();
    final entityId = '$normalizedUserId:$normalizedType:$normalizedFrom';
    final existing = _db.select(
      '''
      SELECT use_count
      FROM local_category_remaps
      WHERE user_id = ? AND transaction_type = ? AND from_category_name = ?
      LIMIT 1
      ''',
      [normalizedUserId, normalizedType, normalizedFrom],
    );
    final existingUseCount = existing.isEmpty
        ? 0
        : ((existing.first['use_count'] as int?) ?? 0);
    final nextUseCount = existingUseCount + 1;

    _runInTransaction(() {
      final rollback = _categoryRuleRollbackFields(
        clientMutationId: clientMutationId,
        userId: normalizedUserId,
        transactionType: normalizedType,
        fromCategory: normalizedFrom,
      );
      _db.execute(
        '''
        INSERT INTO local_category_remaps (
          user_id, transaction_type, from_category_name, to_category_name,
          use_count, last_used_at, updated_at, held
        ) VALUES (?, ?, ?, ?, ?, ?, ?, 0)
        ON CONFLICT(user_id, transaction_type, from_category_name) DO UPDATE SET
          to_category_name = excluded.to_category_name,
          use_count = excluded.use_count,
          last_used_at = excluded.last_used_at,
          updated_at = excluded.updated_at,
          held = 0
        ''',
        [
          normalizedUserId,
          normalizedType,
          normalizedFrom,
          normalizedTo,
          nextUseCount,
          _instant(lastUsed),
          _instant(now),
        ],
      );
      _enqueueMutationRow(
        clientMutationId: clientMutationId,
        entityType: 'category_remap',
        entityId: entityId,
        operation: 'save_category_remap',
        payload: {
          'userId': normalizedUserId,
          'fromCategory': normalizedFrom,
          'toCategory': normalizedTo,
          'transactionType': normalizedType,
          'useCount': nextUseCount,
          'lastUsedAt': _instant(lastUsed),
          ...rollback,
        },
      );
    });
  }

  Future<void> deleteCategoryRemapPreference({
    required String userId,
    required String fromCategory,
    required String transactionType,
    required String clientMutationId,
  }) async {
    final normalizedUserId = userId.trim();
    final normalizedFrom = _normalizeCategoryRemapValue(fromCategory);
    final normalizedType = _normalizeCategoryRemapValue(transactionType);
    if (normalizedUserId.isEmpty ||
        normalizedFrom.isEmpty ||
        (normalizedType != 'expense' && normalizedType != 'income')) {
      return;
    }

    final entityId = '$normalizedUserId:$normalizedType:$normalizedFrom';
    _runInTransaction(() {
      final rollback = _categoryRuleRollbackFields(
        clientMutationId: clientMutationId,
        userId: normalizedUserId,
        transactionType: normalizedType,
        fromCategory: normalizedFrom,
      );
      _db.execute(
        '''
        DELETE FROM local_category_remaps
        WHERE user_id = ? AND transaction_type = ? AND from_category_name = ?
        ''',
        [normalizedUserId, normalizedType, normalizedFrom],
      );
      _enqueueMutationRow(
        clientMutationId: clientMutationId,
        entityType: 'category_remap',
        entityId: entityId,
        operation: 'delete_category_remap',
        payload: {
          'userId': normalizedUserId,
          'fromCategory': normalizedFrom,
          'transactionType': normalizedType,
          ...rollback,
        },
      );
    });
  }

  Future<String?> resolveCategoryRemap({
    required String userId,
    required String category,
    required String transactionType,
  }) async {
    final normalizedUserId = userId.trim();
    final normalizedCategory = _normalizeCategoryRemapValue(category);
    final normalizedType = _normalizeCategoryRemapValue(transactionType);
    if (normalizedUserId.isEmpty ||
        normalizedCategory.isEmpty ||
        (normalizedType != 'expense' && normalizedType != 'income')) {
      return null;
    }

    final rows = _db.select(
      '''
      SELECT to_category_name
      FROM local_category_remaps
      WHERE user_id = ? AND transaction_type = ? AND from_category_name = ?
        AND held = 0
      LIMIT 1
      ''',
      [normalizedUserId, normalizedType, normalizedCategory],
    );
    if (rows.isEmpty) return null;
    final mapped = rows.first['to_category_name']?.toString().trim();
    return mapped == null || mapped.isEmpty ? null : mapped;
  }

  Future<void> upsertCategoryRemapsFromRemote(
    Iterable<LocalCategoryRemapPreference> remaps,
  ) async {
    await replaceCategoryRemapsFromRemote(userId: null, remaps: remaps);
  }

  Future<void> replaceCategoryRemapsFromRemote({
    required String? userId,
    required Iterable<LocalCategoryRemapPreference> remaps,
  }) async {
    final normalizedSnapshotUserId = userId?.trim();
    // Only a mutation that can still reach the server may shadow server
    // state. A cancelled row is a rejected edit and must not hide it.
    final pendingRows = _db.select(
      '''
      SELECT entity_id, operation
      FROM local_mutation_outbox
      WHERE entity_type = ? AND status IN ($_activeMutationStatusSql)
      ''',
      ['category_remap'],
    );
    final pendingSaveEntityIds = <String>{};
    final pendingDeleteEntityIds = <String>{};
    for (final row in pendingRows) {
      final entityId = row['entity_id']?.toString();
      final operation = row['operation']?.toString();
      if (entityId == null || entityId.isEmpty) continue;
      if (operation == 'delete_category_remap') {
        pendingDeleteEntityIds.add(entityId);
      } else {
        pendingSaveEntityIds.add(entityId);
      }
    }

    final remoteRemaps = <String, LocalCategoryRemapPreference>{};
    for (final remap in remaps) {
      final normalizedUserId = remap.userId.trim();
      final normalizedFrom = _normalizeCategoryRemapValue(remap.fromCategory);
      final normalizedTo = _normalizeCategoryRemapValue(remap.toCategory);
      final normalizedType = _normalizeCategoryRemapValue(
        remap.transactionType,
      );
      if (normalizedUserId.isEmpty ||
          normalizedFrom.isEmpty ||
          normalizedTo.isEmpty ||
          (normalizedType != 'expense' && normalizedType != 'income')) {
        continue;
      }
      final entityId = _categoryRemapEntityId(
        normalizedUserId,
        normalizedType,
        normalizedFrom,
      );
      if (pendingDeleteEntityIds.contains(entityId)) continue;
      remoteRemaps[entityId] = remap;
    }

    _runInTransaction(() {
      if (normalizedSnapshotUserId != null &&
          normalizedSnapshotUserId.isNotEmpty) {
        final existingRows = _db.select(
          '''
          SELECT transaction_type, from_category_name
          FROM local_category_remaps
          WHERE user_id = ?
          ''',
          [normalizedSnapshotUserId],
        );
        for (final row in existingRows) {
          final type = _normalizeCategoryRemapValue(
            row['transaction_type']?.toString() ?? '',
          );
          final from = _normalizeCategoryRemapValue(
            row['from_category_name']?.toString() ?? '',
          );
          if (type.isEmpty || from.isEmpty) continue;
          final entityId = _categoryRemapEntityId(
            normalizedSnapshotUserId,
            type,
            from,
          );
          if (remoteRemaps.containsKey(entityId) ||
              pendingSaveEntityIds.contains(entityId)) {
            continue;
          }
          _db.execute(
            '''
            DELETE FROM local_category_remaps
            WHERE user_id = ? AND transaction_type = ? AND from_category_name = ?
            ''',
            [normalizedSnapshotUserId, type, from],
          );
        }
      }

      for (final entry in remoteRemaps.entries) {
        if (pendingSaveEntityIds.contains(entry.key)) continue;
        final remap = entry.value;
        final normalizedUserId = remap.userId.trim();
        final normalizedFrom = _normalizeCategoryRemapValue(remap.fromCategory);
        final normalizedTo = _normalizeCategoryRemapValue(remap.toCategory);
        final normalizedType = _normalizeCategoryRemapValue(
          remap.transactionType,
        );
        if (normalizedUserId.isEmpty ||
            normalizedFrom.isEmpty ||
            normalizedTo.isEmpty ||
            (normalizedType != 'expense' && normalizedType != 'income')) {
          continue;
        }

        final remoteLastUsed = remap.lastUsedAt.toUtc();
        _db.execute(
          '''
          INSERT INTO local_category_remaps (
            user_id, transaction_type, from_category_name, to_category_name,
            use_count, last_used_at, updated_at, held
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT(user_id, transaction_type, from_category_name) DO UPDATE SET
            to_category_name = excluded.to_category_name,
            use_count = excluded.use_count,
            last_used_at = excluded.last_used_at,
            updated_at = excluded.updated_at,
            held = excluded.held
          ''',
          [
            normalizedUserId,
            normalizedType,
            normalizedFrom,
            normalizedTo,
            remap.useCount < 1 ? 1 : remap.useCount,
            _instant(remoteLastUsed),
            _instant(DateTime.now().toUtc()),
            remap.held ? 1 : 0,
          ],
        );
      }
    });
  }

  String _categoryRemapEntityId(
    String userId,
    String transactionType,
    String fromCategory,
  ) =>
      '${userId.trim()}:${_normalizeCategoryRemapValue(transactionType)}:${_normalizeCategoryRemapValue(fromCategory)}';

  Future<List<LocalCategoryRemapPreference>> getCategoryRemapPreferences({
    required String userId,
  }) async {
    final normalizedUserId = userId.trim();
    if (normalizedUserId.isEmpty) return const <LocalCategoryRemapPreference>[];

    final rows = _db.select(
      '''
      SELECT transaction_type, from_category_name, to_category_name, use_count, last_used_at, held
      FROM local_category_remaps
      WHERE user_id = ?
      ORDER BY use_count DESC, last_used_at DESC
      ''',
      [normalizedUserId],
    );
    return rows
        .map((row) {
          final transactionType = _normalizeCategoryRemapValue(
            row['transaction_type']?.toString() ?? '',
          );
          final fromCategory = _normalizeCategoryRemapValue(
            row['from_category_name']?.toString() ?? '',
          );
          final toCategory = _normalizeCategoryRemapValue(
            row['to_category_name']?.toString() ?? '',
          );
          if (fromCategory.isEmpty ||
              toCategory.isEmpty ||
              (transactionType != 'expense' && transactionType != 'income')) {
            return null;
          }
          return LocalCategoryRemapPreference(
            userId: normalizedUserId,
            transactionType: transactionType,
            fromCategory: fromCategory,
            toCategory: toCategory,
            useCount: (row['use_count'] as int?) ?? 1,
            lastUsedAt:
                _parseNullableDate(row['last_used_at']?.toString()) ??
                DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
            held: row['held'] == 1,
          );
        })
        .whereType<LocalCategoryRemapPreference>()
        .toList(growable: false);
  }

  Future<Map<String, String>> getCategoryRemaps({
    required String userId,
    required String transactionType,
  }) async {
    final normalizedUserId = userId.trim();
    final normalizedType = _normalizeCategoryRemapValue(transactionType);
    if (normalizedUserId.isEmpty ||
        (normalizedType != 'expense' && normalizedType != 'income')) {
      return const <String, String>{};
    }

    final rows = _db.select(
      '''
      SELECT from_category_name, to_category_name
      FROM local_category_remaps
      WHERE user_id = ? AND transaction_type = ? AND held = 0
      ORDER BY last_used_at DESC
      ''',
      [normalizedUserId, normalizedType],
    );
    return {
      for (final row in rows)
        if ((row['from_category_name']?.toString().trim().isNotEmpty ??
                false) &&
            (row['to_category_name']?.toString().trim().isNotEmpty ?? false))
          row['from_category_name'].toString(): row['to_category_name']
              .toString(),
    };
  }

  Future<LocalMutationOutboxData?> getOutboxMutation(
    String clientMutationId,
  ) async {
    final rows = _db.select(
      'SELECT * FROM local_mutation_outbox WHERE client_mutation_id = ?',
      [clientMutationId],
    );
    return rows.isEmpty ? null : _mutationFromRow(rows.first);
  }

  Future<List<LocalMutationOutboxData>> getOutboxMutations() async {
    final rows = _db.select('''
      SELECT *
      FROM local_mutation_outbox
      ORDER BY julianday(created_at) ASC, id ASC
      ''');
    return rows.map(_mutationFromRow).toList(growable: false);
  }

  // An edit or delete cannot use a transaction's local ID on the server, nor
  // can a change of a recurring series (delete, stop, skipped or paid slot).
  // Reconciliation rewrites its target when the create receives a server ID.
  static const _hasResolvedCreate =
      '''
    (q.entity_type NOT IN ('transaction', 'recurring_occurrence')
     OR NOT EXISTS (
       SELECT 1 FROM local_mutation_outbox AS parent
       WHERE parent.entity_type = 'transaction' AND parent.operation = 'create'
         AND parent.status IN ('$localMutationStatusQueued', '$localMutationStatusFailed',
                               '$localMutationStatusSyncing', '$localMutationStatusNeedsReview')
         AND ((q.operation IN ('update_transaction', 'delete_transaction', 'delete_recurring_template')
               AND instr(',' || q.entity_id || ',', ',' || parent.entity_id || ',') > 0)
              OR parent.entity_id = CASE WHEN json_valid(q.payload_json)
                THEN json_extract(q.payload_json, '\$.requestBody.recurringId') END)
     ))
  ''';

  // A Pocket decision or policy change for an expense created offline waits
  // until its create is stored. A create held for review keeps it waiting
  // without blocking unrelated work behind it.
  static const _hasSettledPocketParent =
      '''
    (q.entity_type != 'pocket_assignment'
     OR NOT json_valid(q.payload_json)
     OR json_extract(q.payload_json, '\$.clientSaveKey') IS NULL
     OR NOT EXISTS (
       SELECT 1 FROM local_mutation_outbox AS parent
       WHERE parent.entity_type = 'transaction' AND parent.operation = 'create'
         AND parent.status IN ('$localMutationStatusQueued', '$localMutationStatusFailed',
                               '$localMutationStatusSyncing', '$localMutationStatusNeedsReview')
         AND parent.entity_id = json_extract(q.payload_json, '\$.expenseId')
     ))
  ''';

  // `set_preference` reads the category stored on the transaction, so it must
  // follow that transaction's own queued create or edit instead of racing it.
  static const _hasSettledPreferenceTransaction =
      '''
    (q.entity_type != '$localCategoryPreferenceEntityType'
     OR q.operation != 'set_preference'
     OR NOT EXISTS (
       SELECT 1 FROM local_mutation_outbox AS parent
       WHERE parent.entity_type = 'transaction'
         AND parent.status IN ('$localMutationStatusQueued', '$localMutationStatusFailed',
                               '$localMutationStatusSyncing')
         AND parent.entity_id = json_extract(q.payload_json, '\$.requestBody.expenseId')
     ))
  ''';

  static const _hasSettledEarlierTransactionUpdate =
      '''
    (q.entity_type != 'transaction' OR q.operation != 'update_transaction'
     OR NOT EXISTS (
       SELECT 1 FROM local_mutation_outbox AS earlier
       WHERE earlier.entity_type = q.entity_type
         AND earlier.entity_id = q.entity_id
         AND earlier.operation = q.operation
         AND earlier.id < q.id
         AND json_extract(earlier.payload_json, '\$.userId')
           IS json_extract(q.payload_json, '\$.userId')
         AND earlier.status IN ('$localMutationStatusQueued', '$localMutationStatusFailed',
                                '$localMutationStatusSyncing')
     ))
  ''';

  /// Every write not settled yet, also one waiting behind another.
  Future<List<LocalMutationOutboxData>> getActiveOutboxMutations() async => [
    for (final (mutation, _) in _activeMutationsInServerOrder()) mutation,
  ];

  Future<List<LocalMutationOutboxData>> getSchedulableOutboxMutations() async =>
      [
        for (final (mutation, ready) in _activeMutationsInServerOrder())
          if (ready) mutation,
      ];

  Future<LocalMutationOutboxData?> nextRetryableMutation(
    DateTime now, {
    bool Function(LocalMutationOutboxData)? accepts,
  }) async {
    final effectiveNow = now.toUtc();
    _requeueExpiredSyncingMutations(effectiveNow);
    for (final (mutation, ready) in _activeMutationsInServerOrder()) {
      if (ready &&
          mutation.status != localMutationStatusSyncing &&
          (mutation.retryAfter == null ||
              !mutation.retryAfter!.isAfter(effectiveNow)) &&
          (accepts == null || accepts(mutation))) {
        return mutation;
      }
    }
    return null;
  }

  /// True while an older pending write targets the same item as the queued
  /// [clientMutationId] (see [_serverOrderKeys]): the outbox sends it after
  /// that write, so nothing else may send it first. Also true when it names a
  /// wallet created on this device: only the outbox sends that wallet's
  /// stored ID ([resolveLocalWalletReferences]).
  Future<bool> mutationWaitsForEarlierWrite(String clientMutationId) async {
    for (final (mutation, ready) in _activeMutationsInServerOrder()) {
      if (mutation.clientMutationId == clientMutationId) {
        return !ready || _sentLocalWalletIds(mutation).isNotEmpty;
      }
    }
    return false;
  }

  /// True while a queued write of the stored entry [transactionId] has not
  /// reached the server (see [_serverOrderKeys]). A change of that entry sent
  /// past the outbox would arrive before it and be overwritten by it.
  Future<bool> hasUnsentTransactionWrite(String transactionId) async {
    final key = 'transaction:${transactionId.trim()}';
    return _activeMutationsInServerOrder().any(
      (item) => _serverOrderKeys(item.$1).contains(key),
    );
  }

  /// Active work in local order, flagged ready when the work it depends on has
  /// settled and no older pending write targets the same item. A retried older
  /// edit or category choice must never reach the server after a newer one.
  ///
  /// Local order is the stored instant, then the queue position: as text an
  /// instant with zero microseconds (written without them) sorts after a later
  /// one in the same millisecond.
  List<(LocalMutationOutboxData, bool)> _activeMutationsInServerOrder() {
    final rows = _db.select(
      '''
      SELECT q.*, ($_hasResolvedCreate
        AND $_hasSettledPreferenceTransaction
        AND $_hasSettledEarlierTransactionUpdate
        AND $_hasSettledPocketParent) AS dependencies_settled
      FROM local_mutation_outbox AS q
      WHERE q.status IN (?, ?, ?)
      ORDER BY julianday(q.created_at), q.id
      ''',
      [
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusSyncing,
      ],
    );
    final mutations = [for (final row in rows) _mutationFromRow(row)];
    // Age per item follows insertion order (`id`). The text `created_at` can
    // sort equal-millisecond writes out of order, and disagreeing with the
    // id-ordered dependency checks would let two edits block each other.
    final claimed = <String>{};
    // Edits a later queued delete supersedes: kept while that delete can still
    // be refused, without holding it up.
    final waiting = {..._editsOfDeletedPayments(mutations, mutations)};
    for (final mutation in [...mutations]..sort((a, b) => a.id - b.id)) {
      if (waiting.contains(mutation.id)) continue;
      final keys = _serverOrderKeys(mutation);
      // A write naming a wallet created on this device waits for that
      // wallet's queued create and changes, without holding up other writes
      // naming the same wallet.
      final walletKeys = _sentLocalWalletIds(
        mutation,
      ).map((id) => 'wallet:$id');
      if (keys.any(claimed.contains) || walletKeys.any(claimed.contains)) {
        waiting.add(mutation.id);
      }
      claimed.addAll(keys);
    }
    return [
      for (final (index, mutation) in mutations.indexed)
        (
          mutation,
          _rowInt(rows[index]['dependencies_settled']) == 1 &&
              !waiting.contains(mutation.id),
        ),
    ];
  }

  Set<String> _serverOrderKeys(LocalMutationOutboxData mutation) {
    if (mutation.entityType == localCategoryRuleEntityType ||
        mutation.entityType == localCategoryPreferenceEntityType ||
        mutation.entityType == localRememberedDescriptionEntityType) {
      return {'${mutation.entityType}:${mutation.entityId}'};
    }
    // A scenario's delete must not overtake its save, which would then store
    // the deleted scenario again.
    if (mutation.entityType == 'scenario_history') {
      return {'scenario:${mutation.entityId}'};
    }
    if (mutation.entityType == 'wallet') return _walletServerOrderKeys(mutation);
    if (mutation.entityType != 'transaction') return const {};
    final payload = _tryDecodeJsonObject(mutation.payloadJson) ?? const {};
    Iterable<String> ids(Object? value) => switch (value) {
      final String text => text.split(','),
      final List<dynamic> list => list.map((item) => '$item'),
      _ => const <String>[],
    };
    final targets = switch (mutation.operation) {
      'update_transaction' => [mutation.entityId, ...ids(payload['expenseId'])],
      'update_recurring_occurrence' => [mutation.entityId],
      'delete_recurring_template' => ids(mutation.entityId),
      'delete_transaction' => [
        ...ids(mutation.entityId),
        ...ids(payload['expenseIds']),
      ],
      'batch_update_transaction' => ids(payload['transactionIds']),
      _ => const <String>[],
    };
    return {
      for (final id in targets)
        if (id.trim().isNotEmpty) 'transaction:${id.trim()}',
      // Deleting a payment and paying its slot again must arrive in that
      // order, or the delete would take the new payment.
      ..._recurringSlotKeys(mutation.operation, payload),
    };
  }

  /// Changes of one wallet, and the create, edits and deletes of one
  /// transfer, reach the server in the order they were made: an archive
  /// queued after an edit, or a second transfer edit, must not overtake the
  /// earlier one. An edit or delete of a transfer whose create is still
  /// queued waits for it (it carries the transfer's local ID until the create
  /// is stored) instead of being picked and put back on every drain, which
  /// would hold up every unrelated change queued after it. A wallet's create
  /// comes before every write naming it (see [_sentLocalWalletIds]).
  Set<String> _walletServerOrderKeys(LocalMutationOutboxData mutation) {
    final payload = _tryDecodeJsonObject(mutation.payloadJson) ?? const {};
    return switch (payload['functionName']) {
      'save-wallet' ||
      'update-wallet' ||
      'archive-wallet' ||
      'restore-wallet' ||
      'update-wallet-balance' => {'wallet:${mutation.entityId}'},
      'create-wallet-transfer' ||
      'update-wallet-transfer' ||
      'delete-wallet-transfer' => {'wallet_transfer:${mutation.entityId}'},
      _ => const {},
    };
  }

  /// IDs of wallets created on this device that [mutation] sends to the
  /// server: in its request (`requestBody`, a transaction edit's `updates` or
  /// `extraBody`), under any field (`accountId`, `fromAccountId`, ...). The
  /// rows a rejection restores are not sent and do not count.
  Set<String> _sentLocalWalletIds(LocalMutationOutboxData mutation) {
    if (!mutation.payloadJson.contains(localWalletIdPrefix)) return const {};
    final payload = _tryDecodeJsonObject(mutation.payloadJson);
    if (payload == null) return const {};
    final ids = <String>{};
    void visit(Object? value) {
      switch (value) {
        case final Map<dynamic, dynamic> map:
          map.values.forEach(visit);
        case final List<dynamic> list:
          list.forEach(visit);
        case final String text when text.startsWith(localWalletIdPrefix):
          ids.add(text);
      }
    }

    for (final field in const ['requestBody', 'updates', 'extraBody']) {
      visit(payload[field]);
    }
    return ids;
  }

  /// The payload of a queued write as it may be sent: each wallet created on
  /// this device that it names replaced by the ID the server stored (null
  /// when it names none). Pending while such a wallet's create is still
  /// queued; refused when the create was refused or its stored ID is unknown,
  /// as the server would refuse the local ID.
  Future<({LocalWalletReferenceStatus status, Map<String, dynamic>? payload})>
  resolveLocalWalletReferences(LocalMutationOutboxData mutation) async {
    final localIds = _sentLocalWalletIds(mutation);
    if (localIds.isEmpty) {
      return (status: LocalWalletReferenceStatus.ready, payload: null);
    }
    final aliases = <String, String>{};
    var pending = false;
    for (final localId in localIds) {
      final alias = _db.select(
        'SELECT server_id FROM local_wallet_id_aliases WHERE local_id = ?',
        [localId],
      );
      if (alias.isNotEmpty) {
        aliases[localId] = alias.first['server_id'] as String;
      } else if (_hasActiveLocalWalletCreate(localId)) {
        pending = true;
      } else {
        return (status: LocalWalletReferenceStatus.refused, payload: null);
      }
    }
    if (pending) {
      return (status: LocalWalletReferenceStatus.pending, payload: null);
    }
    return (
      status: LocalWalletReferenceStatus.ready,
      payload: _withWalletIds(
        _tryDecodeJsonObject(mutation.payloadJson)!,
        aliases,
      ),
    );
  }

  /// Wallet edits still to be sent (all, or those of [walletId]) that carry an
  /// opening balance without saying that the user changed it: older builds
  /// sent the one shown on screen with every edit.
  Future<List<LocalMutationOutboxData>> readUnconfirmedOpeningBalanceEdits({
    String? walletId,
  }) async => _db
      .select(
        '''
        SELECT * FROM local_mutation_outbox
        WHERE entity_type = 'wallet' AND entity_id = COALESCE(?, entity_id)
          AND json_valid(payload_json)
          AND json_extract(payload_json, '\$.functionName') = 'update-wallet'
          AND json_type(payload_json, '\$.requestBody.openingBalanceCents')
            IS NOT NULL
          AND json_extract(payload_json, '\$.openingBalanceChanged') IS NOT 1
          AND status IN (?, ?, ?)
        ORDER BY id
        ''',
        [
          walletId,
          localMutationStatusQueued,
          localMutationStatusFailed,
          localMutationStatusSyncing,
        ],
      )
      .map(_mutationFromRow)
      .toList(growable: false);

  /// Replaces the payload of a queued write that did not change meanwhile.
  Future<void> rewriteWaitingMutationPayload(
    LocalMutationOutboxData mutation,
    Map<String, dynamic> payload,
  ) async => _db.execute(
    '''
    UPDATE local_mutation_outbox SET payload_json = ?
    WHERE client_mutation_id = ? AND payload_json = ? AND status IN (?, ?)
    ''',
    [
      jsonEncode(payload),
      mutation.clientMutationId,
      mutation.payloadJson,
      localMutationStatusQueued,
      localMutationStatusFailed,
    ],
  );

  bool _hasActiveLocalWalletCreate(String localWalletId) => _db
      .select(
        '''
    SELECT 1 FROM local_mutation_outbox
    WHERE entity_type = 'wallet' AND entity_id = ?
      AND json_valid(payload_json)
      AND json_extract(payload_json, '\$.functionName') = 'save-wallet'
      AND status IN (?, ?, ?)
    LIMIT 1
    ''',
        [
          localWalletId,
          localMutationStatusQueued,
          localMutationStatusFailed,
          localMutationStatusSyncing,
        ],
      )
      .isNotEmpty;

  /// The wallet created on this device as [localWalletId] was stored as
  /// [serverWalletId]. In one transaction: remembers the stored ID, moves
  /// every write still waiting to be sent (queued, failed or held for review;
  /// not one being sent) and every local row from the local ID to it, and,
  /// when [syncedClientMutationId] is given, marks that create synced. The
  /// rows' wallet binding then survives the create, and nothing sends the
  /// local ID. True when a queued write or local row named the local ID.
  Future<bool> retargetLocalWallet({
    required String localWalletId,
    required String serverWalletId,
    String? syncedClientMutationId,
  }) async {
    final localId = localWalletId.trim();
    final serverId = serverWalletId.trim();
    final retarget =
        localId.startsWith(localWalletIdPrefix) &&
        serverId.isNotEmpty &&
        serverId != localId;
    if (!retarget && syncedClientMutationId == null) return false;
    final touched = <_SummaryKey>{};
    var changed = false;
    _runInTransaction(() {
      if (retarget) {
        _db.execute(
          'INSERT OR REPLACE INTO local_wallet_id_aliases VALUES (?, ?, ?)',
          [localId, serverId, _instant(DateTime.now().toUtc())],
        );
        changed = _retargetPendingWalletReferences(
          localId: localId,
          serverId: serverId,
        );
        for (final row in _db.select(
          'SELECT id FROM local_transactions WHERE wallet_id = ?',
          [localId],
        )) {
          changed = true;
          final key = _summaryKeyForTransactionId(row['id'] as String);
          if (key != null) touched.add(key);
        }
        _db.execute(
          'UPDATE local_transactions SET wallet_id = ? WHERE wallet_id = ?',
          [serverId, localId],
        );
      }
      if (syncedClientMutationId != null) {
        _markMutationStatus(
          clientMutationId: syncedClientMutationId,
          status: localMutationStatusSynced,
        );
      }
      for (final key in touched) {
        _rebuildSummary(key);
      }
    });
    _notifyChanged();
    return changed;
  }

  /// True when a write was moved.
  bool _retargetPendingWalletReferences({
    required String localId,
    required String serverId,
  }) {
    var changed = false;
    final rows = _db.select(
      '''
      SELECT client_mutation_id, entity_type, entity_id, payload_json
      FROM local_mutation_outbox
      WHERE status IN (?, ?, ?)
        AND (entity_id = ? OR instr(payload_json, ?) > 0)
      ''',
      [
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusNeedsReview,
        localId,
        localId,
      ],
    );
    for (final row in rows) {
      final payload = _tryDecodeJsonObject(row['payload_json'] as String);
      if (payload == null) continue;
      // The create itself keeps its local ID; it is marked synced instead.
      if (row['entity_type'] == 'wallet' &&
          payload['functionName'] == 'save-wallet') {
        continue;
      }
      final entityId = row['entity_id'] as String;
      changed = true;
      _db.execute(
        '''
        UPDATE local_mutation_outbox
        SET entity_id = ?, payload_json = ?, updated_at = ?
        WHERE client_mutation_id = ?
        ''',
        [
          entityId == localId ? serverId : entityId,
          jsonEncode(_withWalletIds(payload, {localId: serverId})),
          _instant(DateTime.now().toUtc()),
          row['client_mutation_id'],
        ],
      );
    }
    return changed;
  }

  /// [payload] with every value naming a key of [walletIds] replaced by its
  /// value, at any depth (requests, queued rows, rows a rejection restores).
  static Map<String, dynamic> _withWalletIds(
    Map<String, dynamic> payload,
    Map<String, String> walletIds,
  ) {
    if (walletIds.isEmpty) return payload;
    Object? rewrite(Object? value) => switch (value) {
      final Map<dynamic, dynamic> map => {
        for (final entry in map.entries)
          entry.key.toString(): rewrite(entry.value),
      },
      final List<dynamic> list => list.map(rewrite).toList(growable: false),
      final String text => walletIds[text] ?? text,
      _ => value,
    };
    return Map<String, dynamic>.from(rewrite(payload) as Map);
  }

  void _requeueExpiredSyncingMutations(DateTime now) {
    final effectiveNow = now.toUtc();
    final leaseCutoff = effectiveNow.subtract(localMutationSyncLease);
    _db.execute(
      '''
      UPDATE local_mutation_outbox
      SET status = ?, retry_after = NULL, updated_at = ?
      WHERE status = ? AND updated_at <= ?
      ''',
      [
        localMutationStatusQueued,
        _instant(effectiveNow),
        localMutationStatusSyncing,
        _instant(leaseCutoff),
      ],
    );
  }

  Future<void> markMutationSyncing(String clientMutationId) async {
    _markMutationStatus(
      clientMutationId: clientMutationId,
      status: localMutationStatusSyncing,
    );
  }

  Future<bool> markMutationSyncingIfPayloadMatches({
    required String clientMutationId,
    required String expectedPayloadJson,
  }) async {
    return _markMutationStatusIfPayloadMatches(
      clientMutationId: clientMutationId,
      expectedPayloadJson: expectedPayloadJson,
      status: localMutationStatusSyncing,
      expectedStatuses: const [
        localMutationStatusQueued,
        localMutationStatusFailed,
      ],
    );
  }

  Future<void> deferMutation(String clientMutationId) async {
    _db.execute(
      '''
      UPDATE local_mutation_outbox
      SET status = ?, retry_after = NULL, updated_at = ?
      WHERE client_mutation_id = ?
      ''',
      [
        localMutationStatusQueued,
        _instant(DateTime.now().toUtc()),
        clientMutationId,
      ],
    );
  }

  Future<bool> deferMutationIfPayloadMatches({
    required String clientMutationId,
    required String expectedPayloadJson,
  }) async {
    _db.execute(
      '''
      UPDATE local_mutation_outbox
      SET status = ?, retry_after = NULL, updated_at = ?
      WHERE client_mutation_id = ?
        AND payload_json = ?
        AND status = ?
      ''',
      [
        localMutationStatusQueued,
        _instant(DateTime.now().toUtc()),
        clientMutationId,
        expectedPayloadJson,
        localMutationStatusSyncing,
      ],
    );
    return _lastStatementChangedRow();
  }

  Future<void> markMutationSynced(String clientMutationId) async {
    _markMutationStatus(
      clientMutationId: clientMutationId,
      status: localMutationStatusSynced,
    );
  }

  Future<bool> markMutationSyncedIfPayloadMatches({
    required String clientMutationId,
    required String expectedPayloadJson,
  }) async {
    final changed = _markMutationStatusIfPayloadMatches(
      clientMutationId: clientMutationId,
      expectedPayloadJson: expectedPayloadJson,
      status: localMutationStatusSynced,
      expectedStatuses: const [
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusSyncing,
      ],
    );
    if (changed && expectedPayloadJson.contains('"aiCaptureId"')) {
      _outboxAttemptChanges.add(null);
    }
    return changed;
  }

  Future<void> markMutationFailed({
    required String clientMutationId,
    required Object error,
    required DateTime retryAfter,
  }) async {
    _markMutationFailedRow(
      clientMutationId: clientMutationId,
      error: error,
      retryAfter: retryAfter,
    );
  }

  /// [countAttempt] false keeps the attempt count: the failure does not use
  /// up a limited number of attempts.
  Future<bool> markMutationFailedIfPayloadMatches({
    required String clientMutationId,
    required String expectedPayloadJson,
    required Object error,
    required DateTime retryAfter,
    bool countAttempt = true,
  }) async {
    _db.execute(
      '''
      UPDATE local_mutation_outbox
      SET status = ?,
          attempt_count = attempt_count + ?,
          last_error = ?,
          retry_after = ?,
          updated_at = ?
      WHERE client_mutation_id = ?
        AND payload_json = ?
        AND status = ?
      ''',
      [
        localMutationStatusFailed,
        countAttempt ? 1 : 0,
        error.toString(),
        _instant(retryAfter),
        _instant(DateTime.now()),
        clientMutationId,
        expectedPayloadJson,
        localMutationStatusSyncing,
      ],
    );
    final changed = _lastStatementChangedRow();
    if (changed && !_outboxAttemptChanges.isClosed) {
      _outboxAttemptChanges.add(null);
    }
    return changed;
  }

  Future<bool> markMutationNeedsReviewIfPayloadMatches({
    required String clientMutationId,
    required String expectedPayloadJson,
    required Object error,
  }) async {
    _db.execute(
      '''
      UPDATE local_mutation_outbox
      SET status = ?, last_error = ?, retry_after = NULL, updated_at = ?
      WHERE client_mutation_id = ?
        AND payload_json = ?
        AND status IN (?, ?, ?)
      ''',
      [
        localMutationStatusNeedsReview,
        error.toString(),
        _instant(DateTime.now()),
        clientMutationId,
        expectedPayloadJson,
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusSyncing,
      ],
    );
    final changed = _lastStatementChangedRow();
    // AI activity and sync badges follow a held write at once.
    if (changed && !_outboxAttemptChanges.isClosed) {
      _outboxAttemptChanges.add(null);
    }
    return changed;
  }

  Future<void> markMutationCancelled({
    required String clientMutationId,
    required Object error,
  }) async {
    _markMutationCancelledRow(clientMutationId: clientMutationId, error: error);
  }

  Future<bool> discardMutationReviewIfPayloadMatches({
    required String clientMutationId,
    required String expectedPayloadJson,
  }) async {
    _db.execute(
      '''UPDATE local_mutation_outbox
         SET status = ?, last_error = NULL, retry_after = NULL, updated_at = ?
         WHERE client_mutation_id = ? AND payload_json = ? AND status = ?''',
      [
        localMutationStatusCancelled,
        _instant(DateTime.now()),
        clientMutationId,
        expectedPayloadJson,
        localMutationStatusNeedsReview,
      ],
    );
    return _lastStatementChangedRow();
  }

  Future<bool> replacePendingMutationPayloadIfMatches({
    required String clientMutationId,
    required String expectedPayloadJson,
    required Map<String, dynamic> payload,
  }) async {
    _db.execute(
      '''UPDATE local_mutation_outbox
         SET payload_json = ?, status = ?, last_error = NULL, retry_after = NULL, updated_at = ?
         WHERE client_mutation_id = ? AND payload_json = ? AND status IN (?, ?, ?)''',
      [
        jsonEncode(payload),
        localMutationStatusQueued,
        _instant(DateTime.now()),
        clientMutationId,
        expectedPayloadJson,
        localMutationStatusQueued,
        localMutationStatusFailed,
        localMutationStatusSyncing,
      ],
    );
    return _lastStatementChangedRow();
  }

  /// [includeSyncing] false leaves a row that is being sent untouched, for a
  /// caller other than the drain that is sending it.
  Future<bool> markMutationCancelledIfPayloadMatches({
    required String clientMutationId,
    required String expectedPayloadJson,
    required Object error,
    bool includeSyncing = true,
  }) async {
    _db.execute(
      '''
      UPDATE local_mutation_outbox
      SET status = ?,
          last_error = ?,
          retry_after = NULL,
          updated_at = ?
      WHERE client_mutation_id = ?
        AND payload_json = ?
        AND status IN (?, ?, ?)
      ''',
      [
        localMutationStatusCancelled,
        error.toString(),
        _instant(DateTime.now()),
        clientMutationId,
        expectedPayloadJson,
        localMutationStatusQueued,
        localMutationStatusFailed,
        includeSyncing ? localMutationStatusSyncing : localMutationStatusFailed,
      ],
    );
    return _lastStatementChangedRow();
  }

  /// The first time an AI transaction create becomes synced, its payload
  /// records when (`\$.syncedAt`); later status writes leave it as it is.
  /// SET expressions read the row as it was before the update. Takes the new
  /// status and the time.
  static const _firstAiSaveConfirmation = '''
    CASE WHEN ? = 'synced' AND status != 'synced'
        AND entity_type = 'transaction' AND operation = 'create'
        AND json_valid(payload_json)
        AND json_extract(payload_json, '\$.aiCaptureId') IS NOT NULL
        AND json_extract(payload_json, '\$.syncedAt') IS NULL
      THEN json_set(payload_json, '\$.syncedAt', ?)
      ELSE payload_json END''';

  void _markMutationStatus({
    required String clientMutationId,
    required String status,
  }) {
    final now = _instant(DateTime.now());
    _db.execute(
      '''
      UPDATE local_mutation_outbox
      SET status = ?, updated_at = ?,
        payload_json = $_firstAiSaveConfirmation
      WHERE client_mutation_id = ?
      ''',
      [status, now, status, now, clientMutationId],
    );
  }

  bool _markMutationStatusIfPayloadMatches({
    required String clientMutationId,
    required String expectedPayloadJson,
    required String status,
    required List<String> expectedStatuses,
  }) {
    final statusPlaceholders = List.filled(
      expectedStatuses.length,
      '?',
    ).join(', ');
    final now = _instant(DateTime.now());
    _db.execute(
      '''
      UPDATE local_mutation_outbox
      SET status = ?, updated_at = ?,
        payload_json = $_firstAiSaveConfirmation
      WHERE client_mutation_id = ?
        AND payload_json = ?
        AND status IN ($statusPlaceholders)
      ''',
      [
        status,
        now,
        status,
        now,
        clientMutationId,
        expectedPayloadJson,
        ...expectedStatuses,
      ],
    );
    return _lastStatementChangedRow();
  }

  bool _lastStatementChangedRow() {
    final rows = _db.select('SELECT changes() AS changed_rows');
    return ((rows.first['changed_rows'] as int?) ?? 0) > 0;
  }

  void _markMutationFailedRow({
    required String clientMutationId,
    required Object error,
    required DateTime retryAfter,
  }) {
    _db.execute(
      '''
      UPDATE local_mutation_outbox
      SET status = ?,
          attempt_count = attempt_count + 1,
          last_error = ?,
          retry_after = ?,
          updated_at = ?
      WHERE client_mutation_id = ?
      ''',
      [
        localMutationStatusFailed,
        error.toString(),
        _instant(retryAfter),
        _instant(DateTime.now()),
        clientMutationId,
      ],
    );
  }

  void _markMutationCancelledRow({
    required String clientMutationId,
    required Object error,
  }) {
    _db.execute(
      '''
      UPDATE local_mutation_outbox
      SET status = ?,
          last_error = ?,
          retry_after = NULL,
          updated_at = ?
      WHERE client_mutation_id = ?
      ''',
      [
        localMutationStatusCancelled,
        error.toString(),
        _instant(DateTime.now()),
        clientMutationId,
      ],
    );
  }

  void _createSchema() {
    _db.execute('PRAGMA foreign_keys = ON;');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS local_transactions (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        contact_id TEXT,
        household_id TEXT,
        scope_key TEXT NOT NULL,
        date TEXT NOT NULL,
        transfer_time TEXT,
        transfer_fee_transfer_id TEXT,
        amount_cents INTEGER NOT NULL,
        currency TEXT NOT NULL,
        category TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT,
        local_updated_at TEXT NOT NULL DEFAULT '',
        raw_text TEXT,
        merchant TEXT,
        merchant_id TEXT,
        merchant_domain TEXT,
        merchant_logo_url TEXT,
         merchant_structured_name TEXT,
         category_icon_key TEXT,
        breakdown_json TEXT,
        receipt_image_url TEXT,
        local_receipt_image_path TEXT,
        shared_member_ids_json TEXT,
        split_group_id TEXT,
        parent_recurring_id TEXT,
        scheduled_occurrence_date TEXT,
        recurring_confirmed_at TEXT,
        recurring_confirmation_source TEXT,
        bank_account_id TEXT,
        wallet_id TEXT,
        account_name TEXT,
        account_icon TEXT,
        account_color TEXT,
        type TEXT NOT NULL DEFAULT 'expense',
        analytics_class TEXT,
        analytics_is_final INTEGER NOT NULL DEFAULT 1,
        analytics_spending_multiplier INTEGER,
        analytics_counts_toward_income INTEGER,
        provider_pending INTEGER,
        classification_source TEXT,
        has_bank_match INTEGER,
        is_recurring INTEGER NOT NULL DEFAULT 0,
        provider_recurring INTEGER NOT NULL DEFAULT 0,
        recurrence_rule_json TEXT,
        client_record_id TEXT,
        client_mutation_id TEXT,
        idempotency_key TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced',
        local_revision INTEGER NOT NULL DEFAULT 0,
        server_revision INTEGER,
        last_error TEXT,
        created_device_id TEXT,
        deleted_at TEXT
      );
    ''');
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_transactions_scope_date '
      'ON local_transactions(scope_key, date DESC, created_at DESC);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_transactions_search '
      'ON local_transactions(scope_key, merchant, raw_text, category);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_transactions_filter_currency '
      'ON local_transactions(scope_key, currency, date DESC, created_at DESC);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_transactions_filter_category '
      'ON local_transactions(scope_key, category, date DESC, created_at DESC);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_transactions_filter_wallet '
      'ON local_transactions(scope_key, wallet_id, date DESC, created_at DESC);',
    );
    _db.execute('''
      CREATE TABLE IF NOT EXISTS local_mutation_outbox (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        client_mutation_id TEXT NOT NULL UNIQUE,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        operation TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        attempt_count INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'queued',
        last_error TEXT,
        retry_after TEXT
      );
    ''');
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_outbox_retry '
      'ON local_mutation_outbox(status, retry_after, created_at);',
    );
    _db.execute('''
      CREATE TABLE IF NOT EXISTS local_sync_cursors (
        entity_name TEXT NOT NULL,
        scope_key TEXT NOT NULL,
        cursor TEXT,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (entity_name, scope_key)
      );
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS monthly_summaries (
        scope_key TEXT NOT NULL,
        month TEXT NOT NULL,
        currency TEXT NOT NULL,
        income_cents INTEGER NOT NULL DEFAULT 0,
        expense_cents INTEGER NOT NULL DEFAULT 0,
        transaction_count INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (scope_key, month, currency)
      );
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS category_monthly_summaries (
        scope_key TEXT NOT NULL,
        month TEXT NOT NULL,
        currency TEXT NOT NULL,
        category TEXT NOT NULL,
        type TEXT NOT NULL,
        amount_cents INTEGER NOT NULL DEFAULT 0,
        transaction_count INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (scope_key, month, currency, category, type)
      );
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS wallet_balance_snapshots (
        scope_key TEXT NOT NULL,
        wallet_id TEXT NOT NULL,
        currency TEXT NOT NULL,
        balance_cents INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (scope_key, wallet_id, currency)
      );
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS local_transaction_tombstones (
        transaction_id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        household_id TEXT,
        scope_key TEXT NOT NULL,
        client_mutation_id TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'queued',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );
    ''');
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_transaction_tombstones_scope '
      'ON local_transaction_tombstones(scope_key, updated_at DESC);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_transaction_tombstones_user '
      'ON local_transaction_tombstones(user_id, updated_at DESC);',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_transaction_tombstones_household '
      'ON local_transaction_tombstones(household_id, updated_at DESC) '
      'WHERE household_id IS NOT NULL;',
    );
    _db.execute('''
      CREATE TABLE IF NOT EXISTS local_transaction_feed_cache (
        query_key TEXT PRIMARY KEY,
        is_complete INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL
      );
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS local_json_cache (
        namespace TEXT NOT NULL,
        cache_key TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        cached_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (namespace, cache_key)
      );
    ''');
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_json_cache_namespace_updated '
      'ON local_json_cache(namespace, updated_at DESC);',
    );
    // Stored IDs of wallets and transfers created on this device, for a write
    // that still names the local ID after the create was stored.
    _db.execute('''
      CREATE TABLE IF NOT EXISTS local_wallet_id_aliases (
        local_id TEXT PRIMARY KEY,
        server_id TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS local_category_remaps (
        user_id TEXT NOT NULL,
        transaction_type TEXT NOT NULL,
        from_category_name TEXT NOT NULL,
        to_category_name TEXT NOT NULL,
        use_count INTEGER NOT NULL DEFAULT 1,
        last_used_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        held INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (user_id, transaction_type, from_category_name)
      );
    ''');
    // Learned preferences are isolated by user and Space. `space_key` is the
    // household id, or the empty string for the personal Space.
    _db.execute('''
      CREATE TABLE IF NOT EXISTS local_category_preferences (
        user_id TEXT NOT NULL,
        space_key TEXT NOT NULL,
        preference_id TEXT NOT NULL,
        transaction_type TEXT NOT NULL,
        anchor_kind TEXT NOT NULL,
        label TEXT NOT NULL,
        category_name TEXT NOT NULL,
        anchor_key TEXT,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (user_id, space_key, preference_id)
      );
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS local_remembered_descriptions (
        user_id TEXT NOT NULL,
        transaction_type TEXT NOT NULL,
        match_key TEXT NOT NULL,
        category_name TEXT NOT NULL,
        PRIMARY KEY (user_id, transaction_type, match_key)
      );
    ''');
    // Which Spaces hold a verified complete copy for the signed-in user.
    _db.execute('''
      CREATE TABLE IF NOT EXISTS local_sync_scopes (
        owner_user_id TEXT NOT NULL,
        kind TEXT NOT NULL,
        scope_key TEXT NOT NULL,
        is_complete INTEGER NOT NULL DEFAULT 0,
        verified_at TEXT,
        PRIMARY KEY (owner_user_id, kind, scope_key)
      );
    ''');
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_category_remaps_user_type '
      'ON local_category_remaps(user_id, transaction_type, last_used_at DESC);',
    );
    _migrateSchemaIfNeeded();
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_transactions_scope_scheduled_occurrence '
      'ON local_transactions(scope_key, scheduled_occurrence_date DESC) '
      'WHERE scheduled_occurrence_date IS NOT NULL;',
    );
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_local_transactions_receipt_record '
      'ON local_transactions(client_record_id, user_id) '
      'WHERE deleted_at IS NULL AND receipt_image_url IS NOT NULL;',
    );
  }

  void _migrateSchemaIfNeeded() {
    final version =
        _db.select('PRAGMA user_version').first['user_version'] as int;
    if (version >= _localDatabaseSchemaVersion) return;

    _runInTransaction(() {
      _ensureColumn('local_transactions', 'contact_id', 'TEXT');
      _ensureColumn('local_transactions', 'household_id', 'TEXT');
      _ensureColumn(
        'local_transactions',
        'scope_key',
        "TEXT NOT NULL DEFAULT ''",
      );
      _ensureColumn('local_transactions', 'updated_at', 'TEXT');
      _ensureColumn('local_transactions', 'raw_text', 'TEXT');
      _ensureColumn('local_transactions', 'merchant', 'TEXT');
      _ensureColumn('local_transactions', 'merchant_id', 'TEXT');
      _ensureColumn('local_transactions', 'merchant_domain', 'TEXT');
      _ensureColumn('local_transactions', 'merchant_logo_url', 'TEXT');
      _ensureColumn('local_transactions', 'merchant_structured_name', 'TEXT');
      _ensureColumn('local_transactions', 'category_icon_key', 'TEXT');
      _ensureColumn('local_transactions', 'breakdown_json', 'TEXT');
      _ensureColumn('local_transactions', 'receipt_image_url', 'TEXT');
      _ensureColumn('local_transactions', 'local_receipt_image_path', 'TEXT');
      _ensureColumn('local_transactions', 'shared_member_ids_json', 'TEXT');
      _ensureColumn('local_transactions', 'split_group_id', 'TEXT');
      _ensureColumn('local_transactions', 'parent_recurring_id', 'TEXT');
      _ensureColumn('local_transactions', 'scheduled_occurrence_date', 'TEXT');
      _ensureColumn('local_transactions', 'recurring_confirmed_at', 'TEXT');
      _ensureColumn(
        'local_transactions',
        'recurring_confirmation_source',
        'TEXT',
      );
      _ensureColumn('local_transactions', 'bank_account_id', 'TEXT');
      _ensureColumn('local_transactions', 'wallet_id', 'TEXT');
      _ensureColumn('local_transactions', 'account_name', 'TEXT');
      _ensureColumn('local_transactions', 'account_icon', 'TEXT');
      _ensureColumn('local_transactions', 'account_color', 'TEXT');
      _ensureColumn(
        'local_transactions',
        'type',
        "TEXT NOT NULL DEFAULT 'expense'",
      );
      _ensureColumn('local_transactions', 'analytics_class', 'TEXT');
      _ensureColumn(
        'local_transactions',
        'analytics_is_final',
        'INTEGER NOT NULL DEFAULT 1',
      );
      _ensureColumn(
        'local_transactions',
        'analytics_spending_multiplier',
        'INTEGER',
      );
      _ensureColumn(
        'local_transactions',
        'analytics_counts_toward_income',
        'INTEGER',
      );
      _ensureColumn('local_transactions', 'provider_pending', 'INTEGER');
      _ensureColumn('local_transactions', 'classification_source', 'TEXT');
      _ensureColumn('local_transactions', 'has_bank_match', 'INTEGER');
      _ensureColumn(
        'local_transactions',
        'is_recurring',
        'INTEGER NOT NULL DEFAULT 0',
      );
      _ensureColumn(
        'local_transactions',
        'provider_recurring',
        'INTEGER NOT NULL DEFAULT 0',
      );
      _ensureColumn('local_transactions', 'recurrence_rule_json', 'TEXT');
      _ensureColumn('local_transactions', 'client_record_id', 'TEXT');
      _ensureColumn('local_transactions', 'client_mutation_id', 'TEXT');
      _ensureColumn('local_transactions', 'idempotency_key', 'TEXT');
      _ensureColumn(
        'local_transactions',
        'sync_status',
        "TEXT NOT NULL DEFAULT 'synced'",
      );
      _ensureColumn(
        'local_transactions',
        'local_revision',
        'INTEGER NOT NULL DEFAULT 0',
      );
      _ensureColumn('local_transactions', 'server_revision', 'INTEGER');
      _ensureColumn('local_transactions', 'last_error', 'TEXT');
      _ensureColumn('local_transactions', 'created_device_id', 'TEXT');
      _ensureColumn('local_transactions', 'deleted_at', 'TEXT');
      _ensureColumn('local_transactions', 'transfer_time', 'TEXT');
      _ensureColumn('local_transactions', 'transfer_fee_transfer_id', 'TEXT');
      _ensureColumn(
        'local_transactions',
        'local_updated_at',
        "TEXT NOT NULL DEFAULT ''",
      );

      _ensureColumn(
        'local_mutation_outbox',
        'attempt_count',
        'INTEGER NOT NULL DEFAULT 0',
      );
      _ensureColumn(
        'local_mutation_outbox',
        'status',
        "TEXT NOT NULL DEFAULT 'queued'",
      );
      _ensureColumn('local_mutation_outbox', 'last_error', 'TEXT');
      _ensureColumn('local_mutation_outbox', 'retry_after', 'TEXT');
      _ensureColumn(
        'local_mutation_outbox',
        'ai_dispatch_started',
        'INTEGER NOT NULL DEFAULT 0',
      );
      _ensureColumn('local_transaction_tombstones', 'transaction_id', 'TEXT');
      _ensureColumn(
        'local_transaction_tombstones',
        'user_id',
        "TEXT NOT NULL DEFAULT ''",
      );
      _ensureColumn('local_transaction_tombstones', 'household_id', 'TEXT');
      _ensureColumn(
        'local_transaction_tombstones',
        'scope_key',
        "TEXT NOT NULL DEFAULT ''",
      );
      _ensureColumn(
        'local_transaction_tombstones',
        'client_mutation_id',
        "TEXT NOT NULL DEFAULT ''",
      );
      _ensureColumn(
        'local_transaction_tombstones',
        'status',
        "TEXT NOT NULL DEFAULT 'queued'",
      );
      _ensureColumn(
        'local_transaction_tombstones',
        'created_at',
        "TEXT NOT NULL DEFAULT ''",
      );
      _ensureColumn(
        'local_transaction_tombstones',
        'updated_at',
        "TEXT NOT NULL DEFAULT ''",
      );
      _ensureColumn('local_transaction_feed_cache', 'query_key', 'TEXT');
      _ensureColumn(
        'local_transaction_feed_cache',
        'is_complete',
        'INTEGER NOT NULL DEFAULT 0',
      );
      _ensureColumn(
        'local_transaction_feed_cache',
        'updated_at',
        "TEXT NOT NULL DEFAULT ''",
      );
      _ensureColumn(
        'local_category_remaps',
        'user_id',
        "TEXT NOT NULL DEFAULT ''",
      );
      _ensureColumn(
        'local_category_remaps',
        'transaction_type',
        "TEXT NOT NULL DEFAULT 'expense'",
      );
      _ensureColumn(
        'local_category_remaps',
        'from_category_name',
        "TEXT NOT NULL DEFAULT ''",
      );
      _ensureColumn(
        'local_category_remaps',
        'to_category_name',
        "TEXT NOT NULL DEFAULT ''",
      );
      _ensureColumn(
        'local_category_remaps',
        'use_count',
        'INTEGER NOT NULL DEFAULT 1',
      );
      _ensureColumn(
        'local_category_remaps',
        'last_used_at',
        "TEXT NOT NULL DEFAULT ''",
      );
      _ensureColumn(
        'local_category_remaps',
        'updated_at',
        "TEXT NOT NULL DEFAULT ''",
      );
      _ensureColumn(
        'local_category_remaps',
        'held',
        'INTEGER NOT NULL DEFAULT 0',
      );

      _db.execute('''
        UPDATE local_transactions
        SET scope_key = CASE
          WHEN household_id IS NOT NULL AND TRIM(household_id) != ''
            THEN 'household:' || household_id
          ELSE user_id || ':personal'
        END
        WHERE scope_key = ''
      ''');
      _db.execute('UPDATE local_transaction_feed_cache SET is_complete = 0');
      if (version > 0 && version < 16) {
        _ensureLogoutJournal();
        // Databases from before owner binding name their owner only in
        // queued manual work; keep that owner's own Space rows readable.
        _purgeSharedCopies(
          _boundTransactionOwner() ?? _legacyTransactionOwner(),
        );
      }
      if (version > 0 && version < 18) {
        // The old version may already hold the newest copy of a bank payment,
        // without the new columns: the next sync compares the Spaces and reads
        // every row without a revision again.
        _db.execute('''
          UPDATE local_transactions
          SET server_revision = NULL
          WHERE sync_status = '$localSyncStatusSynced'
            AND id NOT LIKE 'transfer:%'
            AND (bank_account_id IS NOT NULL
              OR analytics_class NOT IN ('consumer_spend', 'income'))
        ''');
        _db.execute(
          "UPDATE local_sync_scopes SET verified_at = '1970-01-01T00:00:00.000Z'",
        );
      }
      _db.execute('PRAGMA user_version = $_localDatabaseSchemaVersion');
    });
  }

  String _normalizeCategoryRemapValue(String value) =>
      value.trim().toLowerCase();

  void _ensureColumn(String tableName, String columnName, String definition) {
    final columns = _db
        .select('PRAGMA table_info($tableName)')
        .map((row) => row['name']?.toString())
        .toSet();
    if (columns.contains(columnName)) return;
    _db.execute('ALTER TABLE $tableName ADD COLUMN $columnName $definition');
  }

  void _runInTransaction(void Function() action) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      action();
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Queued creates, read once for a batch of server rows.
  List<_PendingCreateReceipt> _pendingCreateReceipts() {
    return _statement('''
      SELECT entity_id, client_mutation_id,
        json_extract(payload_json, '\$.requestBody.userId') AS user_id,
        json_extract(payload_json, '\$.requestBody.idempotencyKey')
          AS idempotency_key
      FROM local_mutation_outbox
      WHERE entity_type = 'transaction' AND operation = 'create'
        AND status IN (?, ?, ?)
        AND json_valid(payload_json)
      ''')
        .select([
          localMutationStatusQueued,
          localMutationStatusSyncing,
          localMutationStatusFailed,
        ])
        .map(
          (row) => _PendingCreateReceipt(
            entityId: row['entity_id'] as String,
            clientMutationId: row['client_mutation_id'] as String,
            userId: row['user_id']?.toString(),
            idempotencyKey: row['idempotency_key']?.toString(),
          ),
        )
        .toList(growable: false);
  }

  /// A canonical copy of a create whose reply was never reconciled would sit
  /// beside its local alias and count twice; the replay reconciles them.
  bool _hasUnreconciledCreateFor(
    ExpenseEntry entry,
    String userId, {
    List<_PendingCreateReceipt>? pendingCreates,
  }) {
    final key = entry.idempotencyKey?.trim();
    if (key == null || key.isEmpty) return false;
    if (pendingCreates != null) {
      return pendingCreates.any(
        (receipt) =>
            receipt.entityId != entry.id &&
            receipt.userId == userId &&
            (receipt.clientMutationId == key || receipt.idempotencyKey == key),
      );
    }
    return _db
        .select(
          '''
      SELECT 1 FROM local_mutation_outbox
      WHERE entity_type = 'transaction' AND operation = 'create'
        AND status IN (?, ?, ?) AND entity_id != ?
        AND json_valid(payload_json)
        AND json_extract(payload_json, '\$.requestBody.userId') = ?
        AND (client_mutation_id = ?
          OR json_extract(payload_json, '\$.requestBody.idempotencyKey') = ?)
      LIMIT 1
      ''',
          [
            localMutationStatusQueued,
            localMutationStatusSyncing,
            localMutationStatusFailed,
            entry.id,
            userId,
            key,
            key,
          ],
        )
        .isNotEmpty;
  }

  bool _upsertTransaction(
    ExpenseEntry entry, {
    required String syncStatus,
    bool preserveLocalPending = true,
    List<_PendingCreateReceipt>? pendingCreates,
  }) {
    // A Shared Space row can reach the device without an owner: it was saved
    // through a contact that no account is linked to. Its Space places it.
    final userId = entry.userId?.trim() ?? '';
    if (userId.isEmpty && entry.householdId?.trim().isNotEmpty != true) {
      throw ArgumentError('Local transactions require userId');
    }

    final currency =
        (entry.currency?.trim().isNotEmpty == true
                ? entry.currency!.trim()
                : 'USD')
            .toUpperCase();

    // The UTC suffix follows variable-width fractional seconds in Dart. The
    // statement strips it so equal-millisecond timestamps compare at
    // microsecond precision.
    final remoteWrite =
        preserveLocalPending && syncStatus == localSyncStatusSynced;
    if (remoteWrite &&
        _hasUnreconciledCreateFor(
          entry,
          userId,
          pendingCreates: pendingCreates,
        )) {
      return false;
    }
    _statement(
      remoteWrite ? _remoteTransactionUpsertSql : _localTransactionUpsertSql,
    ).execute([
      entry.id,
      userId,
      entry.contactId,
      entry.householdId,
      localScopeKey(userId: userId, householdId: entry.householdId),
      _dateOnly(entry.date),
      entry.amountCents,
      currency,
      entry.category,
      _instant(entry.createdAt),
      entry.updatedAt == null ? null : _instant(entry.updatedAt!),
      _instant(DateTime.now().toUtc()),
      entry.rawText,
      entry.merchant,
      _encodeStringList(entry.breakdown),
      entry.receiptImageUrl,
      entry.localReceiptImagePath,
      _encodeStringList(entry.sharedMemberIds),
      entry.splitGroupId,
      entry.parentRecurringId,
      entry.scheduledOccurrenceDate == null
          ? null
          : _dateOnly(entry.scheduledOccurrenceDate!),
      entry.recurringConfirmedAt == null
          ? null
          : _instant(entry.recurringConfirmedAt!),
      entry.recurringConfirmationSource,
      entry.bankAccountId,
      entry.walletId,
      entry.accountName,
      entry.accountIcon,
      entry.accountColor,
      entry.type ?? 'expense',
      entry.analyticsClass,
      entry.analyticsIsFinal ? 1 : 0,
      entry.analyticsSpendingMultiplier,
      _boolValue(entry.analyticsCountsTowardIncome),
      entry.isRecurring ? 1 : 0,
      entry.providerRecurring ? 1 : 0,
      _encodeJsonMap(entry.recurrenceRuleJson),
      entry.clientRecordId,
      entry.clientMutationId,
      entry.idempotencyKey,
      syncStatus,
      entry.merchantId,
      entry.merchantDomain,
      entry.merchantLogoUrl,
      entry.merchantStructuredName,
      entry.transferTime,
      entry.categoryIconKey,
      entry.transferFeeTransferId,
      _boolValue(entry.providerPending),
      entry.classificationSource,
      _boolValue(entry.hasBankMatch),
      if (remoteWrite) entry.syncRevision,
    ]);
    if (!remoteWrite &&
        syncStatus == localSyncStatusSynced &&
        entry.syncRevision != null) {
      // A confirmed save reply is the server row at this revision: a sync
      // page read before the save committed must not replace it. A restored
      // original never lowers the revision already recorded.
      _statement(
        _confirmedTransactionRevisionSql,
      ).execute([entry.id, entry.syncRevision]);
    }
    if (remoteWrite && _db.updatedRows == 0) {
      final revision = entry.syncRevision;
      if (revision != null) {
        _statement(_remoteTransactionRevisionSql).execute([
          entry.id,
          revision,
          entry.updatedAt == null ? null : _instant(entry.updatedAt!),
        ]);
      }
      return false;
    }
    if (remoteWrite) {
      // The server has the payment after all.
      _db.execute(
        'DELETE FROM local_transaction_tombstones WHERE transaction_id = ? '
        "AND status LIKE '$_droppedTombstonePrefix%'",
        [entry.id],
      );
    }
    // A confirmed receipt resolves the missing-attachment notice for good.
    if (syncStatus == localSyncStatusSynced &&
        entry.receiptImageUrl?.trim().isNotEmpty == true) {
      _db.execute('DELETE FROM $_receiptNotices WHERE transaction_id = ?', [
        entry.id,
      ]);
    }
    if (syncStatus == localSyncStatusSynced &&
        entry.id.startsWith('transfer:')) {
      // A wallet-scoped feed returns one direction. Both rows describe the same
      // recorded clock; synchronize an already-cached, non-pending counterpart.
      final separator = entry.id.lastIndexOf(':');
      final pairedId =
          '${entry.id.substring(0, separator + 1)}'
          '${entry.id.endsWith(':in') ? 'out' : 'in'}';
      final updatedAt = entry.updatedAt == null
          ? null
          : _instant(entry.updatedAt!);
      _db.execute(
        '''
        UPDATE local_transactions
        SET date = ?, transfer_time = ?, updated_at = ?, local_updated_at = ?
        WHERE id = ? AND sync_status = ?
          AND (? IS NULL OR updated_at IS NULL OR rtrim(?, 'Z') >= rtrim(updated_at, 'Z'))
          AND (date IS NOT ? OR transfer_time IS NOT ? OR updated_at IS NOT ?)
      ''',
        [
          _dateOnly(entry.date),
          entry.transferTime,
          updatedAt,
          _instant(DateTime.now().toUtc()),
          pairedId,
          localSyncStatusSynced,
          updatedAt,
          updatedAt,
          _dateOnly(entry.date),
          entry.transferTime,
          updatedAt,
        ],
      );
    }
    return true;
  }

  bool _isLocalPendingTransaction(String id) {
    final rows = _db.select(
      '''
      SELECT sync_status
      FROM local_transactions
      WHERE id = ?
      LIMIT 1
      ''',
      [id],
    );
    if (rows.isEmpty) return false;
    return rows.first['sync_status'] == localSyncStatusLocal;
  }

  bool _hasActiveTransactionTombstone(String id) {
    final rows = _db.select(
      '''
      SELECT status
      FROM local_transaction_tombstones
      WHERE transaction_id = ?
      LIMIT 1
      ''',
      [id],
    );
    if (rows.isEmpty) return false;
    final status = rows.first['status']?.toString();
    return status == localMutationStatusQueued ||
        status == localMutationStatusFailed ||
        status == localMutationStatusSyncing ||
        status == localMutationStatusSynced;
  }

  void _upsertTransactionTombstone({
    required ExpenseEntry entry,
    required String clientMutationId,
    required String status,
    String? fallbackUserId,
  }) {
    final actingUserId = fallbackUserId?.trim();
    final entryUserId = entry.userId?.trim();
    // Tombstones belong to the signed-in actor's local scope, including when
    // a household admin deletes another member's transaction.
    final userId = actingUserId?.isNotEmpty == true
        ? actingUserId
        : entryUserId;
    if (userId == null || userId.isEmpty) return;
    final now = _instant(DateTime.now().toUtc());
    _db.execute(
      '''
      INSERT INTO local_transaction_tombstones (
        transaction_id, user_id, household_id, scope_key, client_mutation_id,
        status, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(transaction_id) DO UPDATE SET
        user_id = excluded.user_id,
        household_id = excluded.household_id,
        scope_key = excluded.scope_key,
        client_mutation_id = excluded.client_mutation_id,
        status = excluded.status,
        updated_at = excluded.updated_at
      ''',
      [
        entry.id,
        userId,
        entry.householdId,
        localScopeKey(userId: userId, householdId: entry.householdId),
        clientMutationId,
        status,
        now,
        now,
      ],
    );
  }

  void _markTransactionTombstonesSynced(String clientMutationId) {
    final now = DateTime.now().toUtc();
    _db.execute(
      '''
      UPDATE local_transaction_tombstones
      SET status = ?, updated_at = ?
      WHERE client_mutation_id = ?
      ''',
      [localMutationStatusSynced, _instant(now), clientMutationId],
    );
    // Dashboard snapshots expire after two days. Keeping confirmed deletes
    // for a third day prevents stale-cache resurrection while bounding growth.
    _db.execute(
      '''
      DELETE FROM local_transaction_tombstones
      WHERE (status = ? OR status LIKE '$_droppedTombstonePrefix%')
        AND updated_at < ?
      ''',
      [
        localMutationStatusSynced,
        _instant(now.subtract(const Duration(days: 3))),
      ],
    );
  }

  void _deleteTransactionTombstone(String transactionId) {
    _db.execute(
      'DELETE FROM local_transaction_tombstones WHERE transaction_id = ?',
      [transactionId],
    );
  }

  String _feedCacheKey(LocalTransactionsFeedQuery query) {
    final currencies = _normalizedCurrencyList(query.currencies);
    return jsonEncode({
      'userId': query.userId,
      'householdId': query.householdId,
      'currency': currencies == null ? query.currency?.toUpperCase() : null,
      'currencies': currencies,
      'category': query.category?.toLowerCase(),
      'categories': query.categories
          ?.map((value) => value.toLowerCase())
          .toList(),
      'accountId': query.accountId,
      'includeUnassignedAccount': query.includeUnassignedAccount,
      'type': query.type.toLowerCase(),
      'searchQuery': query.searchQuery,
      'startDate': query.startDate == null ? null : _dateOnly(query.startDate!),
      'endDate': query.endDate == null ? null : _dateOnly(query.endDate!),
      'intervalGranularity': query.intervalGranularity,
    });
  }

  void _enqueueMutationRow({
    required String clientMutationId,
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> payload,
    DateTime? createdAt,
    DateTime? sendAfter,
  }) {
    final actor = activeTransactionOwner;
    if (actor != null &&
        entityType == 'transaction' &&
        isManualTransactionOperation(operation, payload) &&
        (actor.isEmpty || transactionMutationOwner(payload) != actor)) {
      throw StateError('Transaction session changed before commit');
    }
    final now = DateTime.now().toUtc();
    final created = createdAt ?? now;
    _db.execute(
      '''
      INSERT INTO local_mutation_outbox (
        client_mutation_id, entity_type, entity_id, operation, payload_json,
        created_at, updated_at, status, retry_after
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(client_mutation_id) DO UPDATE SET
        entity_type = excluded.entity_type,
        entity_id = excluded.entity_id,
        operation = excluded.operation,
        payload_json = excluded.payload_json,
        updated_at = excluded.updated_at,
        status = excluded.status,
        attempt_count = 0,
        last_error = NULL,
        retry_after = excluded.retry_after
      ''',
      [
        clientMutationId,
        entityType,
        entityId,
        operation,
        jsonEncode(payload),
        _instant(created),
        _instant(now),
        localMutationStatusQueued,
        sendAfter == null ? null : _instant(sendAfter),
      ],
    );
  }

  void _rebuildSummary(_SummaryKey key) {
    final nextMonth = DateTime(key.month.year, key.month.month + 1);
    final rows = _db.select(
      '''
      SELECT amount_cents, type, category, wallet_id, analytics_is_final,
        analytics_spending_multiplier, analytics_counts_toward_income
      FROM local_transactions
      WHERE scope_key = ?
        AND currency = ?
        AND date >= ?
        AND date < ?
        AND deleted_at IS NULL
        AND sync_status != ?
      ''',
      [
        key.scopeKey,
        key.currency,
        _dateOnly(key.month),
        _dateOnly(nextMonth),
        localSyncStatusFailed,
      ],
    );

    var expenseCents = 0;
    var incomeCents = 0;
    final categoryTotals = <_CategorySummaryKey, _CategorySummaryValue>{};
    final walletTotals = <String, int>{};

    for (final row in rows) {
      final amountCents = (row['amount_cents'] as int).abs();
      final type = row['type']?.toString().toLowerCase() == 'income'
          ? 'income'
          : 'expense';
      final isFinal = (row['analytics_is_final'] as int? ?? 1) == 1;
      final spendingMultiplier = isFinal
          ? (row['analytics_spending_multiplier'] as int? ??
                (type == 'income' ? 0 : 1))
          : 0;
      final countsTowardIncome =
          isFinal &&
          ((row['analytics_counts_toward_income'] as int?) == 1 ||
              (row['analytics_counts_toward_income'] == null &&
                  type == 'income'));
      if (countsTowardIncome) {
        incomeCents += amountCents;
      } else if (spendingMultiplier != 0) {
        expenseCents += amountCents * spendingMultiplier;
      }

      final category = row['category']?.toString().trim();
      if (category != null &&
          category.isNotEmpty &&
          (countsTowardIncome || spendingMultiplier != 0)) {
        final summaryType = countsTowardIncome ? 'income' : 'expense';
        final categoryKey = _CategorySummaryKey(category, summaryType);
        final current =
            categoryTotals[categoryKey] ?? const _CategorySummaryValue();
        categoryTotals[categoryKey] = current.adding(
          countsTowardIncome ? amountCents : amountCents * spendingMultiplier,
        );
      }

      final walletId = row['wallet_id']?.toString().trim();
      if (walletId != null && walletId.isNotEmpty) {
        final signedAmount = type == 'income' ? amountCents : -amountCents;
        walletTotals[walletId] = (walletTotals[walletId] ?? 0) + signedAmount;
      }
    }

    final now = _instant(DateTime.now());
    _db.execute(
      '''
      INSERT INTO monthly_summaries (
        scope_key, month, currency, income_cents, expense_cents,
        transaction_count, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(scope_key, month, currency) DO UPDATE SET
        income_cents = excluded.income_cents,
        expense_cents = excluded.expense_cents,
        transaction_count = excluded.transaction_count,
        updated_at = excluded.updated_at
      ''',
      [
        key.scopeKey,
        _dateOnly(key.month),
        key.currency,
        incomeCents,
        expenseCents,
        rows.length,
        now,
      ],
    );

    _db.execute(
      '''
      DELETE FROM category_monthly_summaries
      WHERE scope_key = ? AND month = ? AND currency = ?
      ''',
      [key.scopeKey, _dateOnly(key.month), key.currency],
    );
    for (final entry in categoryTotals.entries) {
      _db.execute(
        '''
        INSERT INTO category_monthly_summaries (
          scope_key, month, currency, category, type, amount_cents,
          transaction_count, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          key.scopeKey,
          _dateOnly(key.month),
          key.currency,
          entry.key.category,
          entry.key.type,
          entry.value.amountCents,
          entry.value.transactionCount,
          now,
        ],
      );
    }

    _db.execute(
      '''
      DELETE FROM wallet_balance_snapshots
      WHERE scope_key = ? AND currency = ?
      ''',
      [key.scopeKey, key.currency],
    );
    for (final entry in walletTotals.entries) {
      _db.execute(
        '''
        INSERT INTO wallet_balance_snapshots (
          scope_key, wallet_id, currency, balance_cents, updated_at
        ) VALUES (?, ?, ?, ?, ?)
        ''',
        [key.scopeKey, entry.key, key.currency, entry.value, now],
      );
    }
  }

  _SummaryKey? _summaryKeyForTransactionId(String id) {
    final rows = _db.select(
      '''
      SELECT user_id, household_id, date, currency
      FROM local_transactions
      WHERE id = ?
      LIMIT 1
      ''',
      [id],
    );
    if (rows.isEmpty) return null;

    final row = rows.first;
    return _SummaryKey(
      scopeKey: localScopeKey(
        userId: row['user_id'] as String,
        householdId: row['household_id'] as String?,
      ),
      month: localMonthBucket(DateTime.parse(row['date'] as String)),
      currency: (row['currency'] as String).toUpperCase(),
    );
  }

  Map<String, Object?> _feedTraceIdentity(LocalTransactionsFeedQuery query) {
    final fields = Map<String, Object?>.from(
      jsonDecode(_feedCacheKey(query)) as Map,
    );
    final search = fields.remove('searchQuery');
    return fields..addAll({
      'searchFingerprint': search?.hashCode,
      'revision': transactionRevision,
      'pageSize': query.pageSize,
      'cursor': query.cursor == null
          ? null
          : {
              'id': query.cursor!.id,
              'date': query.cursor!.date,
              'createdAt': query.cursor!.createdAt,
            },
    });
  }

  ResultSet _selectFeed(
    LocalTransactionsFeedQuery query,
    String readType,
    String sql,
    List<Object?> arguments, {
    String? syncStatus,
    bool? excludeWalletTransferFeedRows,
  }) {
    if (!PerformanceTrace.enabled) return _db.select(sql, arguments);
    return PerformanceTrace.measureSync(
      readType,
      () => _db.select(sql, arguments),
      identity: () => _feedTraceIdentity(query)
        ..addAll({
          'syncStatus': syncStatus,
          'excludeWalletTransferFeedRows': excludeWalletTransferFeedRows,
        }),
    );
  }

  void _notifyChanged() {
    _transactionRevision++;
    if (!_changes.isClosed) {
      _changes.add(null);
    }
    if (!_transactionChanges.isClosed) {
      _transactionChanges.add(null);
    }
  }
}

ExpenseEntry _entryFromTransactionRow(Row row) {
  return ExpenseEntry(
    id: row['id'] as String,
    contactId: row['contact_id'] as String?,
    userId: _nullIfEmpty(row['user_id'] as String?),
    householdId: row['household_id'] as String?,
    date: DateTime.parse(row['date'] as String),
    transferTime: row['transfer_time'] as String?,
    transferFeeTransferId: row['transfer_fee_transfer_id'] as String?,
    amountCents: row['amount_cents'] as int,
    currency: row['currency'] as String?,
    category: row['category'] as String?,
    createdAt: DateTime.parse(row['created_at'] as String),
    updatedAt: _parseNullableDate(row['updated_at'] as String?),
    rawText: row['raw_text'] as String?,
    merchant: row['merchant'] as String?,
    merchantId: row['merchant_id'] as String?,
    merchantDomain: row['merchant_domain'] as String?,
    merchantLogoUrl: row['merchant_logo_url'] as String?,
    merchantStructuredName: row['merchant_structured_name'] as String?,
    categoryIconKey: row['category_icon_key'] as String?,
    breakdown: _decodeStringList(row['breakdown_json'] as String?),
    receiptImageUrl: row['receipt_image_url'] as String?,
    localReceiptImagePath: row['local_receipt_image_path'] as String?,
    sharedMemberIds: _decodeStringList(
      row['shared_member_ids_json'] as String?,
    ),
    splitGroupId: row['split_group_id'] as String?,
    parentRecurringId: row['parent_recurring_id'] as String?,
    scheduledOccurrenceDate: _parseNullableDate(
      row['scheduled_occurrence_date'] as String?,
    ),
    recurringConfirmedAt: _parseNullableDate(
      row['recurring_confirmed_at'] as String?,
    ),
    recurringConfirmationSource:
        row['recurring_confirmation_source'] as String?,
    bankAccountId: row['bank_account_id'] as String?,
    walletId: row['wallet_id'] as String?,
    accountName: row['account_name'] as String?,
    accountIcon: row['account_icon'] as String?,
    accountColor: row['account_color'] as String?,
    type: row['type'] as String?,
    providerPending: _parseNullableBool(row['provider_pending'] as int?),
    analyticsClass: row['analytics_class'] as String?,
    classificationSource: row['classification_source'] as String?,
    hasBankMatch: _parseNullableBool(row['has_bank_match'] as int?),
    analyticsIsFinal: (row['analytics_is_final'] as int? ?? 1) == 1,
    analyticsSpendingMultiplier: row['analytics_spending_multiplier'] as int?,
    analyticsCountsTowardIncome: _parseNullableBool(
      row['analytics_counts_toward_income'] as int?,
    ),
    isRecurring: (row['is_recurring'] as int? ?? 0) == 1,
    providerRecurring: (row['provider_recurring'] as int? ?? 0) == 1,
    recurrenceRuleJson: _decodeJsonMap(row['recurrence_rule_json'] as String?),
    clientRecordId: row['client_record_id'] as String?,
    clientMutationId: row['client_mutation_id'] as String?,
    idempotencyKey: row['idempotency_key'] as String?,
    syncRevision: row['server_revision'] as int?,
  );
}

String? _nullIfEmpty(String? value) =>
    value == null || value.isEmpty ? null : value;

MonthlySummary _monthlySummaryFromRow(Row row) {
  return MonthlySummary(
    scopeKey: row['scope_key'] as String,
    month: DateTime.parse(row['month'] as String),
    currency: row['currency'] as String,
    incomeCents: row['income_cents'] as int,
    expenseCents: row['expense_cents'] as int,
    transactionCount: row['transaction_count'] as int,
    updatedAt: DateTime.parse(row['updated_at'] as String),
  );
}

LocalMutationOutboxData _mutationFromRow(Row row) {
  return LocalMutationOutboxData(
    id: row['id'] as int,
    clientMutationId: row['client_mutation_id'] as String,
    entityType: row['entity_type'] as String,
    entityId: row['entity_id'] as String,
    operation: row['operation'] as String,
    payloadJson: row['payload_json'] as String,
    createdAt: DateTime.parse(row['created_at'] as String),
    updatedAt: DateTime.parse(row['updated_at'] as String),
    attemptCount: row['attempt_count'] as int,
    status: row['status'] as String,
    lastError: row['last_error'] as String?,
    retryAfter: _parseNullableDate(row['retry_after'] as String?),
  );
}

String? _encodeStringList(List<String>? values) {
  if (values == null) return null;
  return jsonEncode(values);
}

List<String>? _decodeStringList(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final decoded = jsonDecode(raw);
  if (decoded is! List) return null;
  return decoded.map((value) => value.toString()).toList(growable: false);
}

String? _encodeJsonMap(Map<String, dynamic>? value) {
  if (value == null) return null;
  return jsonEncode(value);
}

Map<String, dynamic>? _decodeJsonMap(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    return Map<String, dynamic>.from(decoded);
  } catch (_) {
    return null;
  }
}

String _dateOnly(DateTime value) => formatDateOnlyYmd(value);

String _instant(DateTime value) => value.toUtc().toIso8601String();

int? _boolValue(bool? value) => value == null ? null : (value ? 1 : 0);

bool? _parseNullableBool(int? value) => value == null ? null : value == 1;

DateTime? _parseNullableDate(String? value) {
  if (value == null || value.isEmpty) return null;
  return DateTime.tryParse(value);
}

// The category a row is filtered by: its own, or 'uncategorized' when it has
// none. This is the server's rule, so a filter lists the same rows on both.
/// [expression] folded to lower case the way Dart folds it, in every script.
/// SQLite's lower() is exact for printable ASCII and is used for text that is
/// only that; anything else goes through `moneko_fold`. Same result, without
/// calling into Dart for most rows.
String _foldedSql(String expression) =>
    "CASE WHEN $expression GLOB '*[^ -~]*' "
    'THEN moneko_fold($expression) ELSE lower($expression) END';

final String _localCategoryKeySql = _foldedSql(
  "COALESCE(category, 'uncategorized')",
);

class _LocalFeedFilter {
  const _LocalFeedFilter({required this.whereSql, required this.args});

  final String whereSql;
  final List<Object?> args;
}

_LocalFeedFilter _localFeedFilter(
  LocalTransactionsFeedQuery query, {
  required bool includeCursor,
}) {
  final conditions = <String>[
    'scope_key = ?',
    'deleted_at IS NULL',
    // Recurring templates are read through the recurring provider and expanded
    // into occurrences by their consuming surface. Including them here makes a
    // confirmed actual and its template count as two transactions.
    'is_recurring = 0',
    '''
    (
      sync_status != ?
      OR EXISTS (
        SELECT 1
        FROM local_mutation_outbox
        WHERE entity_type = 'transaction'
          AND entity_id = local_transactions.id
          AND status IN (?, ?, ?)
      )
      OR EXISTS (
        SELECT 1
        FROM local_mutation_outbox
        JOIN json_each(
          CASE
            WHEN json_valid(local_mutation_outbox.payload_json)
              THEN local_mutation_outbox.payload_json
            ELSE '{}'
          END,
          '\$.transactionIds'
        ) AS batch_member
          ON batch_member.value = local_transactions.id
        WHERE entity_type = 'transaction'
          AND operation = 'batch_update_transaction'
          AND client_mutation_id = local_transactions.client_mutation_id
          AND status IN (?, ?, ?)
      )
      OR (
        (id LIKE 'transfer:%' OR transfer_fee_transfer_id IS NOT NULL)
        AND EXISTS (
          SELECT 1
          FROM local_mutation_outbox
          WHERE entity_type = 'wallet'
            AND client_mutation_id = local_transactions.client_mutation_id
            AND status IN (?, ?, ?)
        )
      )
    )
    ''',
  ];
  final args = <Object?>[
    localScopeKey(userId: query.userId, householdId: query.householdId),
    localSyncStatusLocal,
    localMutationStatusQueued,
    localMutationStatusSyncing,
    localMutationStatusFailed,
    localMutationStatusQueued,
    localMutationStatusSyncing,
    localMutationStatusFailed,
    localMutationStatusQueued,
    localMutationStatusSyncing,
    localMutationStatusFailed,
  ];

  final currencies =
      _normalizedCurrencyList(query.currencies) ??
      _normalizedCurrencyList(
        query.currency == null ? null : [query.currency!],
      );
  if (currencies != null && currencies.isNotEmpty) {
    conditions.add(
      'currency IN (${List.filled(currencies.length, '?').join(', ')})',
    );
    args.addAll(currencies);
  }

  final category = _normalizeTextFilter(query.category);
  if (category != null && category != 'all') {
    conditions.add("$_localCategoryKeySql = ?");
    args.add(category);
  }

  final categories = query.categories
      ?.map(_normalizeTextFilter)
      .whereType<String>()
      .where((value) => value != 'all')
      .toSet()
      .toList();
  if (categories != null && categories.isNotEmpty) {
    categories.sort();
    conditions.add(
      "$_localCategoryKeySql IN (${List.filled(categories.length, '?').join(', ')})",
    );
    args.addAll(categories);
  }

  final accountId = query.accountId?.trim();
  if (accountId != null && accountId.isNotEmpty) {
    if (query.includeUnassignedAccount) {
      conditions.add('''
        (
          wallet_id = ?
          OR bank_account_id = ?
          OR wallet_id IS NULL
          OR TRIM(wallet_id) = ''
        )
      ''');
      args.addAll([accountId, accountId]);
    } else {
      conditions.add('(wallet_id = ? OR bank_account_id = ?)');
      args.addAll([accountId, accountId]);
    }
  }

  final type = query.type.trim().toLowerCase();
  if (type == 'expense') {
    conditions.add('''
      COALESCE(analytics_is_final, 1) = 1
      AND COALESCE(analytics_spending_multiplier,
        CASE WHEN LOWER(COALESCE(type, 'expense')) = 'income' THEN 0 ELSE 1 END) != 0
    ''');
  } else if (type == 'income') {
    conditions.add('''
      COALESCE(analytics_is_final, 1) = 1
      AND COALESCE(analytics_counts_toward_income,
        CASE WHEN LOWER(COALESCE(type, 'expense')) = 'income' THEN 1 ELSE 0 END) = 1
    ''');
  }

  // The server's search rule (transaction_matches_search): the typed text,
  // taken literally and without regard to case, anywhere in the category,
  // the description, the merchant, or the amount written with two decimals.
  final search = query.searchQuery?.trim().toLowerCase();
  if (search != null && search.isNotEmpty) {
    conditions.add('''
      (
        instr($_localCategoryKeySql, ?) > 0
        OR instr(${_foldedSql("COALESCE(raw_text, '')")}, ?) > 0
        OR instr(${_foldedSql("COALESCE(merchant, '')")}, ?) > 0
        OR instr(
          printf('%d.%02d', ABS(amount_cents) / 100, ABS(amount_cents) % 100),
          ?
        ) > 0
      )
    ''');
    args.addAll([search, search, search, search]);
  }

  if (query.startDate != null) {
    conditions.add('date >= ?');
    args.add(_dateOnly(query.startDate!));
  }
  if (query.endDate != null) {
    conditions.add('date <= ?');
    args.add(_dateOnly(query.endDate!));
  }

  final cursor = query.cursor;
  if (includeCursor && cursor != null) {
    conditions.add('''
      (
        date < ?
        OR (
          date = ?
          AND (
            created_at < ?
            OR (created_at = ? AND id < ?)
          )
        )
      )
    ''');
    args.addAll([
      _dateOnly(cursor.date),
      _dateOnly(cursor.date),
      _instant(cursor.createdAt),
      _instant(cursor.createdAt),
      cursor.id,
    ]);
  }

  return _LocalFeedFilter(whereSql: conditions.join(' AND '), args: args);
}

String? _normalizeTextFilter(String? value) {
  final normalized = value?.trim().toLowerCase();
  if (normalized == null || normalized.isEmpty) return null;
  return normalized;
}

List<String>? _normalizedCurrencyList(List<String>? values) {
  if (values == null) return null;
  final normalized =
      values
          .map((value) => value.trim().toUpperCase())
          .where((value) => value.isNotEmpty)
          .toSet()
          .toList()
        ..sort();
  return normalized.isEmpty ? null : normalized;
}

String _periodBucketExpression(String intervalGranularity) {
  switch (intervalGranularity.trim().toLowerCase()) {
    case 'daily':
    case 'hourly':
      return 'date';
    case 'weekly':
      return "DATE(date, '-' || ((CAST(STRFTIME('%w', date) AS INTEGER) + 6) % 7) || ' days')";
    case 'monthly':
      return "SUBSTR(date, 1, 7) || '-01'";
    case 'yearly':
    default:
      return "SUBSTR(date, 1, 4) || '-01-01'";
  }
}

int _rowInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return num.tryParse(value)?.round() ?? 0;
  return 0;
}

/// Running totals of one summary rollup.
class _SummaryRollup {
  int amountCents = 0;
  int incomeCents = 0;
  int count = 0;
}

/// An unfinished operation, as a financial reset looks at it.
class _QueuedChange {
  _QueuedChange(Map<String, Object?> row, this.payload, this.parkedRows)
    : id = row['client_mutation_id'] as String,
      entityType = row['entity_type'] as String,
      entityId = '${row['entity_id']}',
      operation = row['operation'] as String;

  final String id;
  final String entityType;
  final String entityId;
  final String operation;
  final Map<String, dynamic> payload;

  /// The local rows parked with it by a sign-out.
  final List<Map> parkedRows;

  /// The entries as they were before it.
  late final List<Map> originals = [
    payload['originalEntry'],
    if (payload['originalEntries'] case final List entries) ...entries,
  ].whereType<Map>().toList();

  /// The entries, the series, the wallet or the transfer it changes. A
  /// recurring payment comes after its series.
  late final List<String> entries = () {
    final request = payload['requestBody'];
    final series =
        payload['recurringId'] ??
        (request is Map ? request['recurringId'] : null);
    return switch ((entityType, operation)) {
      ('transaction', 'create') || ('wallet', _) => [entityId],
      ('transaction', localRecurringOccurrenceConfirmationMutationOperation) =>
        [if (series is String) series, entityId],
      ('transaction', 'delete_recurring_template') ||
      ('recurring_occurrence', _) => [series is String ? series : entityId],
      ('transaction', _) => [
        for (final entry in originals)
          if (entry['id'] case final String id) id,
      ],
      _ => const <String>[],
    };
  }();
}

class _SummaryKey {
  const _SummaryKey({
    required this.scopeKey,
    required this.month,
    required this.currency,
  });

  factory _SummaryKey.fromEntry(ExpenseEntry entry) {
    final userId = entry.userId?.trim() ?? '';
    if (userId.isEmpty && entry.householdId?.trim().isNotEmpty != true) {
      throw ArgumentError('Local summary requires userId');
    }
    return _SummaryKey(
      scopeKey: localScopeKey(userId: userId, householdId: entry.householdId),
      month: localMonthBucket(entry.date),
      currency: (entry.currency ?? 'USD').toUpperCase(),
    );
  }

  final String scopeKey;
  final DateTime month;
  final String currency;

  @override
  bool operator ==(Object other) {
    return other is _SummaryKey &&
        other.scopeKey == scopeKey &&
        other.month == month &&
        other.currency == currency;
  }

  @override
  int get hashCode => Object.hash(scopeKey, month, currency);
}

class _CategorySummaryKey {
  const _CategorySummaryKey(this.category, this.type);

  final String category;
  final String type;

  @override
  bool operator ==(Object other) {
    return other is _CategorySummaryKey &&
        other.category == category &&
        other.type == type;
  }

  @override
  int get hashCode => Object.hash(category, type);
}

class _CategorySummaryValue {
  const _CategorySummaryValue({
    this.amountCents = 0,
    this.transactionCount = 0,
  });

  final int amountCents;
  final int transactionCount;

  _CategorySummaryValue adding(int amountCents) {
    return _CategorySummaryValue(
      amountCents: this.amountCents + amountCents,
      transactionCount: transactionCount + 1,
    );
  }
}
