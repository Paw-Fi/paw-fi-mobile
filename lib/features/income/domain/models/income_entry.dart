/// Income entry model
/// Represents a single income transaction with privacy controls and household sharing

import 'dart:convert';

import 'package:moneko/core/utils/user_timezone.dart';

class IncomeEntry {
  final String id;
  final DateTime date;
  final String category;
  final String? categoryIconKey;
  final String? description;
  final String? source;
  final String? merchant;
  final String? merchantId;
  final String? merchantDomain;
  final String? merchantLogoUrl;
  final String? merchantStructuredName;
  final double amount; // In major units
  final String currency;
  final String ownerType; // 'me', 'partner', 'household'
  final String privacyScope; // 'private', 'balances_only', 'full'
  final String? householdId;
  final bool isAcknowledged;
  final int acknowledgedCount;
  final double? normalizedAmount; // Converted to base currency
  final String? baseCurrency;
  final double? fxRate;
  final bool isRecurring;
  final RecurrenceRule? recurrenceRule;
  final String? parentRecurringId;
  final List<Attachment> attachments;
  final DateTime createdAt;
  final DateTime? updatedAt;
  final bool privacyRedacted; // True if details are hidden due to privacy scope
  final String? bankAccountId;
  final bool analyticsIsFinal;

  bool get isProviderPending =>
      bankAccountId?.trim().isNotEmpty == true && !analyticsIsFinal;

  IncomeEntry({
    required this.id,
    required this.date,
    required this.category,
    this.categoryIconKey,
    this.description,
    this.source,
    this.merchant,
    this.merchantId,
    this.merchantDomain,
    this.merchantLogoUrl,
    this.merchantStructuredName,
    required this.amount,
    required this.currency,
    required this.ownerType,
    required this.privacyScope,
    this.householdId,
    required this.isAcknowledged,
    required this.acknowledgedCount,
    this.normalizedAmount,
    this.baseCurrency,
    this.fxRate,
    required this.isRecurring,
    this.recurrenceRule,
    this.parentRecurringId,
    required this.attachments,
    required this.createdAt,
    this.updatedAt,
    required this.privacyRedacted,
    this.bankAccountId,
    this.analyticsIsFinal = true,
  });

  factory IncomeEntry.fromJson(Map<String, dynamic> json) {
    // Support both the income endpoints' API shape (camelCase + major units)
    // and raw `expenses` table rows (snake_case + cents) returned by some
    // edge functions like `save-income`.

    double? asDouble(dynamic value) {
      if (value is num) return value.toDouble();
      return null;
    }

    String? asNonEmptyString(dynamic value) {
      if (value is String) {
        final trimmed = value.trim();
        return trimmed.isEmpty ? null : trimmed;
      }
      return null;
    }

    DateTime? parseDateTime(dynamic value) {
      final raw = asNonEmptyString(value);
      if (raw == null) return null;
      return DateTime.parse(raw);
    }

    List<dynamic> parseJsonList(dynamic value) {
      if (value is List) return value;
      if (value is String) {
        final trimmed = value.trim();
        if (trimmed.isEmpty) return const [];
        try {
          final decoded = jsonDecode(trimmed);
          return decoded is List ? decoded : const [];
        } catch (_) {
          return const [];
        }
      }
      return const [];
    }

    final dateStr = asNonEmptyString(json['date']) ??
        asNonEmptyString(json['created_at']) ??
        DateTime.now().toIso8601String();
    final parsedDate =
        parseCalendarDateFromFlexibleInput(dateStr) ?? DateTime.parse(dateStr);

    final createdAt =
        parseDateTime(json['createdAt'] ?? json['created_at']) ?? parsedDate;

    final amountMajor = asDouble(json['amountMajor']) ??
        asDouble(json['amount']) ??
        (() {
          final cents = asDouble(json['amountCents'] ?? json['amount_cents']);
          return cents == null ? null : (cents / 100.0);
        })() ??
        0.0;

    final normalizedAmountMajor = asDouble(json['normalizedAmountMajor']) ??
        asDouble(json['normalizedAmount']) ??
        (() {
          final cents = asDouble(
              json['normalizedAmountCents'] ?? json['normalized_amount_cents']);
          return cents == null ? null : (cents / 100.0);
        })();

    final recurrenceRaw = json['recurrenceRule'] ?? json['recurrence_rule'];
    final recurrenceRule = recurrenceRaw is Map
        ? RecurrenceRule.fromJson(Map<String, dynamic>.from(recurrenceRaw))
        : null;

    final attachmentsRaw = parseJsonList(json['attachments']);
    final attachments = attachmentsRaw
        .whereType<Map>()
        .map((e) => Attachment.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
    final merchantData = json['merchants'] is Map
        ? Map<String, dynamic>.from(json['merchants'] as Map)
        : null;

    final id = json['id'];
    if (id is! String || id.trim().isEmpty) {
      throw const FormatException('IncomeEntry.fromJson: missing id');
    }

    return IncomeEntry(
      id: id,
      date: parsedDate,
      category: (json['category'] as String?) ?? 'income',
      categoryIconKey: json['category_icon_key'] as String?,
      description: asNonEmptyString(json['description']) ??
          asNonEmptyString(json['raw_text']),
      source: asNonEmptyString(json['source']),
      merchant: asNonEmptyString(json['merchant']),
      merchantId: asNonEmptyString(json['merchantId']) ??
          asNonEmptyString(json['merchant_id']),
      merchantDomain: asNonEmptyString(json['merchantDomain']) ??
          asNonEmptyString(json['merchant_domain']) ??
          asNonEmptyString(merchantData?['domain']),
      merchantLogoUrl: asNonEmptyString(json['merchantLogoUrl']) ??
          asNonEmptyString(json['merchant_logo_url']) ??
          asNonEmptyString(merchantData?['logo_identifier']),
      merchantStructuredName:
          asNonEmptyString(json['merchantStructuredName']) ??
              asNonEmptyString(json['merchant_structured_name']),
      amount: amountMajor,
      currency: (json['currency'] as String?) ?? 'USD',
      ownerType: asNonEmptyString(json['ownerType']) ??
          asNonEmptyString(json['owner_type']) ??
          'me',
      privacyScope: asNonEmptyString(json['privacyScope']) ??
          asNonEmptyString(json['privacy_scope']) ??
          'full',
      householdId: asNonEmptyString(json['householdId']) ??
          asNonEmptyString(json['household_id']),
      isAcknowledged: (json['isAcknowledged'] as bool?) ??
          (json['is_acknowledged'] as bool?) ??
          false,
      acknowledgedCount: (json['acknowledgedCount'] as int?) ??
          (json['acknowledged_count'] as int?) ??
          0,
      normalizedAmount: normalizedAmountMajor,
      baseCurrency: asNonEmptyString(json['baseCurrency']) ??
          asNonEmptyString(json['base_currency']),
      fxRate: asDouble(json['fxRate']) ?? asDouble(json['fx_rate']),
      isRecurring: (json['isRecurring'] as bool?) ??
          (json['is_recurring'] as bool?) ??
          false,
      recurrenceRule: recurrenceRule,
      parentRecurringId: asNonEmptyString(json['parentRecurringId']) ??
          asNonEmptyString(json['parent_recurring_id']),
      attachments: attachments,
      createdAt: createdAt,
      updatedAt: parseDateTime(json['updatedAt'] ?? json['updated_at']),
      privacyRedacted: (json['privacyRedacted'] as bool?) ??
          (json['privacy_redacted'] as bool?) ??
          false,
      bankAccountId: asNonEmptyString(
        json['bankAccountId'] ?? json['bank_account_id'],
      ),
      analyticsIsFinal:
          (json['analyticsIsFinal'] ?? json['analytics_is_final']) is bool
              ? (json['analyticsIsFinal'] ?? json['analytics_is_final']) as bool
              : asNonEmptyString(
                    json['bankAccountId'] ?? json['bank_account_id'],
                  ) ==
                  null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'date': formatDateOnlyYmd(date),
      'category': category,
      'category_icon_key': categoryIconKey,
      'description': description,
      'source': source,
      'merchant': merchant,
      'merchant_id': merchantId,
      'merchant_domain': merchantDomain,
      'merchant_logo_url': merchantLogoUrl,
      'merchant_structured_name': merchantStructuredName,
      'amountMajor': amount,
      'currency': currency,
      'ownerType': ownerType,
      'privacyScope': privacyScope,
      'householdId': householdId,
      'isAcknowledged': isAcknowledged,
      'acknowledgedCount': acknowledgedCount,
      'normalizedAmountMajor': normalizedAmount,
      'baseCurrency': baseCurrency,
      'fxRate': fxRate,
      'isRecurring': isRecurring,
      'recurrenceRule': recurrenceRule?.toJson(),
      'parentRecurringId': parentRecurringId,
      'attachments': attachments.map((e) => e.toJson()).toList(),
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt?.toIso8601String(),
      'privacyRedacted': privacyRedacted,
      'bankAccountId': bankAccountId,
      'analyticsIsFinal': analyticsIsFinal,
    };
  }

  IncomeEntry copyWith({
    String? id,
    DateTime? date,
    String? category,
    String? description,
    String? source,
    String? merchant,
    String? merchantId,
    String? merchantDomain,
    String? merchantLogoUrl,
    String? merchantStructuredName,
    double? amount,
    String? currency,
    String? ownerType,
    String? privacyScope,
    String? householdId,
    bool? isAcknowledged,
    int? acknowledgedCount,
    double? normalizedAmount,
    String? baseCurrency,
    double? fxRate,
    bool? isRecurring,
    RecurrenceRule? recurrenceRule,
    String? parentRecurringId,
    List<Attachment>? attachments,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool? privacyRedacted,
    String? bankAccountId,
    bool? analyticsIsFinal,
  }) {
    return IncomeEntry(
      id: id ?? this.id,
      date: date ?? this.date,
      category: category ?? this.category,
      categoryIconKey: category == null || category == this.category
          ? categoryIconKey
          : null,
      description: description ?? this.description,
      source: source ?? this.source,
      merchant: merchant ?? this.merchant,
      merchantId: merchantId ?? this.merchantId,
      merchantDomain: merchantDomain ?? this.merchantDomain,
      merchantLogoUrl: merchantLogoUrl ?? this.merchantLogoUrl,
      merchantStructuredName:
          merchantStructuredName ?? this.merchantStructuredName,
      amount: amount ?? this.amount,
      currency: currency ?? this.currency,
      ownerType: ownerType ?? this.ownerType,
      privacyScope: privacyScope ?? this.privacyScope,
      householdId: householdId ?? this.householdId,
      isAcknowledged: isAcknowledged ?? this.isAcknowledged,
      acknowledgedCount: acknowledgedCount ?? this.acknowledgedCount,
      normalizedAmount: normalizedAmount ?? this.normalizedAmount,
      baseCurrency: baseCurrency ?? this.baseCurrency,
      fxRate: fxRate ?? this.fxRate,
      isRecurring: isRecurring ?? this.isRecurring,
      recurrenceRule: recurrenceRule ?? this.recurrenceRule,
      parentRecurringId: parentRecurringId ?? this.parentRecurringId,
      attachments: attachments ?? this.attachments,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      privacyRedacted: privacyRedacted ?? this.privacyRedacted,
      bankAccountId: bankAccountId ?? this.bankAccountId,
      analyticsIsFinal: analyticsIsFinal ?? this.analyticsIsFinal,
    );
  }
}

/// Recurrence rule for recurring income (v1.5)
class RecurrenceRule {
  final String
      frequency; // 'daily', 'weekly', 'biweekly', 'monthly', 'yearly', 'custom'
  final DateTime anchorDate;
  final DateTime? endDate;
  final String? dueTime;
  final int? interval; // For custom frequency (e.g., every 2 weeks)

  RecurrenceRule({
    required this.frequency,
    required this.anchorDate,
    this.endDate,
    this.dueTime,
    this.interval,
  });

  factory RecurrenceRule.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(dynamic value) {
      return parseCalendarDateFromFlexibleInput(value?.toString());
    }

    int? parseInt(dynamic value) {
      if (value is int) return value;
      if (value is num) return value.toInt();
      return null;
    }

    // "Every 15 days" used to be a frequency of its own; see the rule in
    // recurring_transaction.dart.
    final isSemiMonthly = json['frequency'] == 'semi_monthly';
    final interval = parseInt(json['interval']);
    return RecurrenceRule(
      frequency: isSemiMonthly
          ? 'daily'
          : (json['frequency'] as String?) ?? 'monthly',
      anchorDate: parseDate(json['anchor_date'] ?? json['anchorDate']) ??
          DateTime.now(),
      endDate: parseDate(json['end_date'] ?? json['endDate']),
      dueTime: json['due_time'] as String? ?? json['dueTime'] as String?,
      interval: isSemiMonthly ? 15 * (interval ?? 1) : interval,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'frequency': frequency,
      'anchor_date': formatDateOnlyYmd(anchorDate),
      'end_date': endDate == null ? null : formatDateOnlyYmd(endDate!),
      if (dueTime != null) 'due_time': dueTime,
      'interval': interval,
    };
  }
}

/// Attachment model for income documentation
class Attachment {
  final String url;
  final String type; // 'image', 'pdf', 'document'
  final String name;
  final int size; // In bytes

  Attachment({
    required this.url,
    required this.type,
    required this.name,
    required this.size,
  });

  factory Attachment.fromJson(Map<String, dynamic> json) {
    return Attachment(
      url: json['url'] as String,
      type: json['type'] as String,
      name: json['name'] as String,
      size: json['size'] as int,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'url': url,
      'type': type,
      'name': name,
      'size': size,
    };
  }
}
