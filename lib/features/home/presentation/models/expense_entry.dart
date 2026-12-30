import 'dart:convert';

import 'package:moneko/features/utils/currency_codes.dart';
import 'package:moneko/core/utils/text_sanitizer.dart';
import 'package:moneko/core/utils/calendar_date.dart';

String? _sanitizeNullable(String? value) =>
    value == null ? null : sanitizeUtf16(value);

Map<String, dynamic>? _parseJsonMap(dynamic value) {
  if (value == null) return null;
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  if (value is String && value.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }
  }
  return null;
}

/// Represents a single transaction from expenses table (type = 'expense' or 'income')
class ExpenseEntry {
  final String id;
  final String? contactId;
  final String? userId;
  final String? userName; // From users.full_name
  final String? userAvatarUrl; // From users.avatar_url
  final String? householdId;
  final DateTime date;
  final String? transferTime;

  /// The wallet transfer that owns this expense as its fee.
  final String? transferFeeTransferId;
  final int amountCents;
  final String? currency;
  final String? category;
  final String? categoryIconKey;
  final DateTime createdAt;
  final DateTime? updatedAt;
  final String? rawText;
  final String? merchant;
  final String? merchantId;
  final String? merchantDomain;
  final String? merchantLogoUrl;
  final String? merchantStructuredName;
  final List<String>? breakdown;
  final String? receiptImageUrl;
  final String? localReceiptImagePath;
  final List<String>? sharedMemberIds;
  final String? splitGroupId;
  final String? parentRecurringId;
  final DateTime? scheduledOccurrenceDate;
  final DateTime? recurringConfirmedAt;
  final String? recurringConfirmationSource;
  final String? bankAccountId;
  final String? walletId;
  final String? accountName;
  final String? accountIcon;
  final String? accountColor;
  final String? type; // 'expense' | 'income'
  final bool? providerPending;
  final bool providerRecurring;
  final String? analyticsClass;

  /// Who decided [analyticsClass]: the bank, the user or Moneko. Null until the
  /// server has said it.
  final String? classificationSource;

  /// The user had recorded this payment and the bank reported it as well: both
  /// are one transaction. Null when the reply did not say.
  final bool? hasBankMatch;
  final bool analyticsIsFinal;
  final int? analyticsSpendingMultiplier;
  final bool? analyticsCountsTowardIncome;
  final bool isRecurring;
  final Map<String, dynamic>? recurrenceRuleJson;
  final String? clientRecordId;
  final String? clientMutationId;
  final String? idempotencyKey;

  /// The server's revision of this record: it grows with every server write.
  /// Null for a row that did not come from the server with one.
  final int? syncRevision;

  ExpenseEntry({
    required this.id,
    this.contactId,
    this.userId,
    this.userName,
    this.userAvatarUrl,
    this.householdId,
    required this.date,
    this.transferTime,
    this.transferFeeTransferId,
    required this.amountCents,
    this.currency,
    this.category,
    this.categoryIconKey,
    required this.createdAt,
    this.updatedAt,
    this.rawText,
    this.merchant,
    this.merchantId,
    this.merchantDomain,
    this.merchantLogoUrl,
    this.merchantStructuredName,
    this.breakdown,
    this.receiptImageUrl,
    this.localReceiptImagePath,
    this.sharedMemberIds,
    this.splitGroupId,
    this.parentRecurringId,
    this.scheduledOccurrenceDate,
    this.recurringConfirmedAt,
    this.recurringConfirmationSource,
    this.bankAccountId,
    this.walletId,
    this.accountName,
    this.accountIcon,
    this.accountColor,
    this.type,
    this.providerPending,
    this.providerRecurring = false,
    this.analyticsClass,
    this.classificationSource,
    this.hasBankMatch,
    this.analyticsIsFinal = true,
    this.analyticsSpendingMultiplier,
    this.analyticsCountsTowardIncome,
    this.isRecurring = false,
    this.recurrenceRuleJson,
    this.clientRecordId,
    this.clientMutationId,
    this.idempotencyKey,
    this.syncRevision,
  });

  double get amount => amountCents / 100.0;

  int get effectiveSpendingMultiplier {
    if (!analyticsIsFinal) return 0;
    return analyticsSpendingMultiplier ??
        ((type ?? 'expense').toLowerCase() == 'income' ? 0 : 1);
  }

  bool get countsTowardIncome =>
      analyticsIsFinal &&
      (analyticsCountsTowardIncome ??
          (type ?? 'expense').toLowerCase() == 'income');

  /// Recorded before the series that counts it as paid: it stays an ordinary
  /// transaction, also when the series is deleted.
  bool get isLinkedToRecurring => recurringConfirmationSource == 'linked';

  /// Reported by a bank, also when that bank is no longer connected.
  bool get isBankPayment =>
      bankAccountId?.trim().isNotEmpty == true ||
      (classificationSource ?? 'manual') != 'manual';

  bool get isProviderPending =>
      bankAccountId?.trim().isNotEmpty == true &&
      (providerPending ?? !analyticsIsFinal);

  double get spendingEffect => amount.abs() * effectiveSpendingMultiplier;

  factory ExpenseEntry.fromJson(Map<String, dynamic> json) {
    // Extract user data from nested users object if available
    final userData = json['users'] as Map<String, dynamic>?;
    final merchantData = _parseJsonMap(json['merchants']);

    String stringOrEmpty(dynamic value) =>
        value == null ? '' : value.toString();

    DateTime parseDateOnly(dynamic value) {
      final parsed = parseCalendarDateFromFlexibleInput(value?.toString());
      return parsed ?? DateTime.fromMillisecondsSinceEpoch(0);
    }

    DateTime parseInstant(dynamic value) {
      final s = value?.toString();
      if (s == null || s.isEmpty) {
        return DateTime.fromMillisecondsSinceEpoch(0);
      }
      return DateTime.tryParse(s) ?? DateTime.fromMillisecondsSinceEpoch(0);
    }

    int parseAmountCents(dynamic value) {
      if (value is int) return value;
      if (value is num) return value.round();
      if (value is String) {
        final parsed = num.tryParse(value);
        if (parsed != null) return parsed.round();
      }
      return 0;
    }

    final bankAccountId = json['bank_account_id'] as String?;
    final rawProviderPending = json['provider_pending'];
    final providerPending =
        rawProviderPending is bool ? rawProviderPending : null;
    final hasBankProvenance = bankAccountId?.trim().isNotEmpty == true;
    final rawAnalyticsIsFinal = json['analytics_is_final'];
    final analyticsIsFinal =
        rawAnalyticsIsFinal is bool ? rawAnalyticsIsFinal : !hasBankProvenance;

    return ExpenseEntry(
      id: stringOrEmpty(json['id']),
      contactId: json['contact_id'] as String?,
      userId: json['user_id'] as String?,
      userName: _sanitizeNullable(
        (userData?['full_name'] as String?) ?? (json['user_name'] as String?),
      ),
      userAvatarUrl: (userData?['avatar_url'] as String?) ??
          (json['user_avatar_url'] as String?),
      householdId: json['household_id'] as String?,
      date: parseDateOnly(json['date']),
      transferTime: json['transfer_time'] as String?,
      transferFeeTransferId: json['transfer_fee_transfer_id'] as String?,
      amountCents: parseAmountCents(json['amount_cents']),
      currency: canonicalizeCurrencyCode(json['currency'] as String?),
      category: _sanitizeNullable(json['category'] as String?),
      categoryIconKey: json['category_icon_key'] as String?,
      createdAt: parseInstant(json['created_at']),
      updatedAt:
          json['updated_at'] != null ? parseInstant(json['updated_at']) : null,
      rawText: _sanitizeNullable(json['raw_text'] as String?),
      merchant: _sanitizeNullable(json['merchant'] as String?),
      merchantId: _sanitizeNullable(json['merchant_id'] as String?),
      merchantDomain: _sanitizeNullable(
        json['merchant_domain'] as String? ??
            merchantData?['domain'] as String?,
      ),
      merchantLogoUrl: _sanitizeNullable(
        json['merchant_logo_url'] as String? ??
            merchantData?['logo_identifier'] as String?,
      ),
      merchantStructuredName:
          _sanitizeNullable(json['merchant_structured_name'] as String?),
      breakdown: json['breakdown'] != null
          ? (json['breakdown'] as List)
              .map((e) => sanitizeUtf16(e.toString()))
              .toList()
          : null,
      receiptImageUrl: json['receipt_image_url'] as String?,
      localReceiptImagePath: json['localReceiptImagePath'] as String? ??
          json['local_receipt_image_path'] as String?,
      sharedMemberIds: json['shared_member_ids'] != null
          ? List<String>.from(json['shared_member_ids'] as List)
          : null,
      splitGroupId: json['split_group_id'] as String?,
      parentRecurringId: json['parent_recurring_id'] as String? ??
          json['parentRecurringId'] as String?,
      scheduledOccurrenceDate: json['scheduled_occurrence_date'] != null
          ? parseDateOnly(json['scheduled_occurrence_date'])
          : json['scheduledOccurrenceDate'] != null
              ? parseDateOnly(json['scheduledOccurrenceDate'])
              : null,
      recurringConfirmedAt: json['recurring_confirmed_at'] != null
          ? parseInstant(json['recurring_confirmed_at'])
          : json['recurringConfirmedAt'] != null
              ? parseInstant(json['recurringConfirmedAt'])
              : null,
      recurringConfirmationSource:
          json['recurring_confirmation_source'] as String? ??
              json['recurringConfirmationSource'] as String?,
      bankAccountId: bankAccountId,
      walletId: json['account_id'] as String?,
      accountName: _sanitizeNullable(json['account_name'] as String?),
      accountIcon: _sanitizeNullable(json['account_icon'] as String?),
      accountColor: _sanitizeNullable(json['account_color'] as String?),
      type: json['type'] as String?,
      providerPending: providerPending,
      providerRecurring: json['provider_recurring'] == true,
      analyticsClass: json['analytics_class'] as String?,
      classificationSource: json['classification_source'] as String?,
      hasBankMatch: json['has_bank_match'] as bool?,
      analyticsIsFinal: analyticsIsFinal,
      analyticsSpendingMultiplier:
          (json['analytics_spending_multiplier'] as num?)?.toInt(),
      analyticsCountsTowardIncome:
          json['analytics_counts_toward_income'] as bool?,
      isRecurring: json['is_recurring'] == true,
      recurrenceRuleJson:
          _parseJsonMap(json['recurrence_rule'] ?? json['recurrenceRule']),
      clientRecordId: json['client_record_id'] as String? ??
          json['clientRecordId'] as String?,
      clientMutationId: json['client_mutation_id'] as String? ??
          json['clientMutationId'] as String?,
      idempotencyKey: json['idempotency_key'] as String? ??
          json['idempotencyKey'] as String?,
      syncRevision: (json['sync_revision'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'contact_id': contactId,
      'user_id': userId,
      'user_name': userName,
      'user_avatar_url': userAvatarUrl,
      'household_id': householdId,
      'date': formatDateOnlyYmd(date),
      if (id.startsWith('transfer:')) 'transfer_time': transferTime,
      if (transferFeeTransferId != null)
        'transfer_fee_transfer_id': transferFeeTransferId,
      'amount_cents': amountCents,
      'currency': currency,
      'category': category,
      'category_icon_key': categoryIconKey,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt?.toIso8601String(),
      'raw_text': rawText,
      'merchant': merchant,
      'merchant_id': merchantId,
      'merchant_domain': merchantDomain,
      'merchant_logo_url': merchantLogoUrl,
      'merchant_structured_name': merchantStructuredName,
      'breakdown': breakdown,
      'receipt_image_url': receiptImageUrl,
      'localReceiptImagePath': localReceiptImagePath,
      'shared_member_ids': sharedMemberIds,
      'split_group_id': splitGroupId,
      'parent_recurring_id': parentRecurringId,
      'scheduled_occurrence_date': scheduledOccurrenceDate == null
          ? null
          : formatDateOnlyYmd(scheduledOccurrenceDate!),
      'recurring_confirmed_at': recurringConfirmedAt?.toIso8601String(),
      'recurring_confirmation_source': recurringConfirmationSource,
      'bank_account_id': bankAccountId,
      'account_id': walletId,
      'account_name': accountName,
      'account_icon': accountIcon,
      'account_color': accountColor,
      'type': type,
      'provider_pending': providerPending,
      'provider_recurring': providerRecurring,
      'analytics_class': analyticsClass,
      if (classificationSource != null)
        'classification_source': classificationSource,
      if (hasBankMatch != null) 'has_bank_match': hasBankMatch,
      'analytics_is_final': analyticsIsFinal,
      'analytics_spending_multiplier': analyticsSpendingMultiplier,
      'analytics_counts_toward_income': analyticsCountsTowardIncome,
      'is_recurring': isRecurring,
      'recurrence_rule': recurrenceRuleJson,
      'client_record_id': clientRecordId,
      'client_mutation_id': clientMutationId,
      'idempotency_key': idempotencyKey,
      if (syncRevision != null) 'sync_revision': syncRevision,
    };
  }

  /// Create a copy of this ExpenseEntry with some fields replaced
  ExpenseEntry copyWith({
    String? id,
    String? contactId,
    String? userId,
    String? userName,
    String? userAvatarUrl,
    String? householdId,
    String? transferFeeTransferId,
    DateTime? date,
    int? amountCents,
    String? currency,
    String? category,
    String? categoryIconKey,
    bool clearCategoryIcon = false,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? rawText,
    String? merchant,
    String? merchantId,
    String? merchantDomain,
    String? merchantLogoUrl,
    String? merchantStructuredName,
    List<String>? breakdown,
    String? receiptImageUrl,
    String? localReceiptImagePath,
    List<String>? sharedMemberIds,
    String? splitGroupId,
    bool clearSplitGroupId = false,
    String? parentRecurringId,
    DateTime? scheduledOccurrenceDate,
    DateTime? recurringConfirmedAt,
    String? recurringConfirmationSource,
    String? bankAccountId,
    String? accountId,
    String? accountName,
    String? accountIcon,
    String? accountColor,
    String? type,
    bool? providerPending,
    bool? providerRecurring,
    String? analyticsClass,
    String? classificationSource,
    bool? hasBankMatch,
    bool? analyticsIsFinal,
    int? analyticsSpendingMultiplier,
    bool? analyticsCountsTowardIncome,
    bool? isRecurring,
    Map<String, dynamic>? recurrenceRuleJson,
    String? clientRecordId,
    String? clientMutationId,
    String? idempotencyKey,
    int? syncRevision,
  }) {
    return ExpenseEntry(
      id: id ?? this.id,
      contactId: contactId ?? this.contactId,
      userId: userId ?? this.userId,
      userName: userName ?? this.userName,
      userAvatarUrl: userAvatarUrl ?? this.userAvatarUrl,
      householdId: householdId ?? this.householdId,
      date: date ?? this.date,
      transferTime: transferTime,
      transferFeeTransferId:
          transferFeeTransferId ?? this.transferFeeTransferId,
      amountCents: amountCents ?? this.amountCents,
      currency: currency ?? this.currency,
      category: category ?? this.category,
      categoryIconKey: clearCategoryIcon
          ? null
          : categoryIconKey ??
              (category == null || category == this.category
                  ? this.categoryIconKey
                  : null),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rawText: rawText ?? this.rawText,
      merchant: merchant ?? this.merchant,
      merchantId: merchantId ?? this.merchantId,
      merchantDomain: merchantDomain ?? this.merchantDomain,
      merchantLogoUrl: merchantLogoUrl ?? this.merchantLogoUrl,
      merchantStructuredName:
          merchantStructuredName ?? this.merchantStructuredName,
      breakdown: breakdown ?? this.breakdown,
      receiptImageUrl: receiptImageUrl ?? this.receiptImageUrl,
      localReceiptImagePath:
          localReceiptImagePath ?? this.localReceiptImagePath,
      sharedMemberIds: sharedMemberIds ?? this.sharedMemberIds,
      splitGroupId:
          clearSplitGroupId ? null : splitGroupId ?? this.splitGroupId,
      parentRecurringId: parentRecurringId ?? this.parentRecurringId,
      scheduledOccurrenceDate:
          scheduledOccurrenceDate ?? this.scheduledOccurrenceDate,
      recurringConfirmedAt: recurringConfirmedAt ?? this.recurringConfirmedAt,
      recurringConfirmationSource:
          recurringConfirmationSource ?? this.recurringConfirmationSource,
      bankAccountId: bankAccountId ?? this.bankAccountId,
      walletId: accountId ?? walletId,
      accountName: accountName ?? this.accountName,
      accountIcon: accountIcon ?? this.accountIcon,
      accountColor: accountColor ?? this.accountColor,
      type: type ?? this.type,
      providerPending: providerPending ?? this.providerPending,
      providerRecurring: providerRecurring ?? this.providerRecurring,
      analyticsClass: analyticsClass ?? this.analyticsClass,
      classificationSource: classificationSource ?? this.classificationSource,
      hasBankMatch: hasBankMatch ?? this.hasBankMatch,
      analyticsIsFinal: analyticsIsFinal ?? this.analyticsIsFinal,
      analyticsSpendingMultiplier:
          analyticsSpendingMultiplier ?? this.analyticsSpendingMultiplier,
      analyticsCountsTowardIncome:
          analyticsCountsTowardIncome ?? this.analyticsCountsTowardIncome,
      isRecurring: isRecurring ?? this.isRecurring,
      recurrenceRuleJson: recurrenceRuleJson ?? this.recurrenceRuleJson,
      clientRecordId: clientRecordId ?? this.clientRecordId,
      clientMutationId: clientMutationId ?? this.clientMutationId,
      idempotencyKey: idempotencyKey ?? this.idempotencyKey,
      syncRevision: syncRevision ?? this.syncRevision,
    );
  }
}
