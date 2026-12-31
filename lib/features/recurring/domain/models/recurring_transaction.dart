/// Recurring transaction model
/// Represents a recurring income or expense transaction

import 'dart:convert';

import 'package:moneko/core/utils/calendar_days.dart';
import 'package:moneko/core/utils/text_sanitizer.dart';
import 'package:moneko/core/utils/user_timezone.dart';

DateTime? _parseRecurrenceCalendarDate(dynamic value) {
  return parseCalendarDateFromFlexibleInput(value?.toString());
}

String _sanitizeRequired(String value, {String fallback = ''}) {
  if (value.isEmpty) return fallback;
  return sanitizeUtf16(value);
}

String? _sanitizeOptional(String? value) {
  if (value == null || value.isEmpty) return value;
  return sanitizeUtf16(value);
}

class RecurringTransaction {
  final String id;
  final String? userId;
  final DateTime date;
  final String category;
  final String? description;
  final String? merchant;
  final String? merchantId;
  final String? merchantDomain;
  final String? merchantLogoUrl;
  final String? merchantStructuredName;
  final String? source; // For income
  final double amount; // In major units
  final String currency;
  final String ownerType; // 'me', 'partner', 'household'
  final String privacyScope; // 'private', 'balances_only', 'full'
  final String? householdId;
  final String? payerUserId; // Who paid (household sharing)
  final String? splitGroupId;
  final String? accountId;
  final String? bankAccountId;
  final bool providerRecurring;
  bool get isManuallyConfirmable => recurrenceRule != null;

  bool get supportsBatchConfirmation =>
      isManuallyConfirmable &&
      recurrenceRule?.isReminder != true &&
      recurrenceRule?.hasDatedTerms != true;
  final RecurrenceRule? recurrenceRule; // Nullable - for parsing safety
  final String type; // 'income' or 'expense'
  final List<Attachment> attachments;
  final DateTime createdAt;
  final DateTime? updatedAt;
  final String? analyticsClass;
  final bool analyticsIsFinal;
  final int? analyticsSpendingMultiplier;
  final bool? analyticsCountsTowardIncome;
  final DateTime? serverNextOccurrenceDate;
  final bool? hasHistory;

  /// The server's answer for a series whose history is only payments that
  /// existed before it: deleting it leaves them. See [isDeletable].
  final bool? canDelete;
  final int? scheduledElapsed;
  final DateTime? serverLatestActionableOccurrenceDate;

  /// Any other established series is stopped. The server decides on one whose
  /// history is not known here.
  bool get isDeletable => hasHistory != true || canDelete == true;

  RecurringTransaction({
    required this.id,
    this.userId,
    required this.date,
    required this.category,
    this.description,
    this.merchant,
    this.merchantId,
    this.merchantDomain,
    this.merchantLogoUrl,
    this.merchantStructuredName,
    this.source,
    required this.amount,
    required this.currency,
    required this.ownerType,
    required this.privacyScope,
    this.householdId,
    this.payerUserId,
    this.splitGroupId,
    this.accountId,
    this.bankAccountId,
    this.providerRecurring = false,
    this.recurrenceRule, // Not required anymore
    required this.type,
    required this.attachments,
    required this.createdAt,
    this.updatedAt,
    this.analyticsClass,
    this.analyticsIsFinal = true,
    this.analyticsSpendingMultiplier,
    this.analyticsCountsTowardIncome,
    this.serverNextOccurrenceDate,
    this.hasHistory,
    this.canDelete,
    this.scheduledElapsed,
    this.serverLatestActionableOccurrenceDate,
  });

  factory RecurringTransaction.fromJson(Map<String, dynamic> json) {
    final merchantData = json['merchants'] is Map
        ? Map<String, dynamic>.from(json['merchants'] as Map)
        : null;
    // Infer type from source field (income) or default to expense
    // Backend doesn't always return 'type' field, so we need to infer it
    String inferredType;
    if (json['type'] != null) {
      inferredType = json['type'] as String;
    } else if (json['source'] != null) {
      // If source field exists, it's income
      inferredType = 'income';
    } else {
      // Default to expense
      inferredType = 'expense';
    }

    // Parse recurrence_rule - handle both string and Map formats
    dynamic recurrenceRuleData =
        json['recurrenceRule'] ?? json['recurrence_rule'];

    RecurrenceRule? parsedRecurrenceRule;
    if (recurrenceRuleData != null) {
      if (recurrenceRuleData is String) {
        // Backend returned JSONB as string - parse it first
        try {
          final parsed = jsonDecode(recurrenceRuleData);
          if (parsed is Map<String, dynamic>) {
            parsedRecurrenceRule = RecurrenceRule.fromJson(parsed);
          }
        } catch (e) {}
      } else if (recurrenceRuleData is Map<String, dynamic>) {
        // Already a map, parse directly
        parsedRecurrenceRule = RecurrenceRule.fromJson(recurrenceRuleData);
      }
    }

    // Normalize amount from various possible fields
    final amountMajor = (json['amountMajor'] as num?)?.toDouble();
    final amountCentsNum = (json['amount_cents'] as num?);
    final amountFromCents = amountCentsNum != null
        ? amountCentsNum.toDouble() / 100
        : null;
    final amountLegacy = (json['amount'] as num?)?.toDouble();

    DateTime parseDateOnly(dynamic value) {
      final parsed = parseCalendarDateFromFlexibleInput(value?.toString());
      return parsed ?? DateTime.fromMillisecondsSinceEpoch(0);
    }

    final rawCategory = json['category'] as String? ?? 'Uncategorized';
    final providerFields = _parseJsonObject(json['provider_fields']);
    final sanitizedDescription =
        _sanitizeOptional(json['description'] as String?) ??
        _sanitizeOptional(json['raw_text'] as String?);

    return RecurringTransaction(
      id: json['id'] as String,
      userId: json['userId'] as String? ?? json['user_id'] as String?,
      date: parseDateOnly(json['date']),
      category: _sanitizeRequired(rawCategory, fallback: 'Uncategorized'),
      description: sanitizedDescription,
      merchant: _sanitizeOptional(json['merchant'] as String?),
      merchantId: _sanitizeOptional(json['merchant_id'] as String?),
      merchantDomain: _sanitizeOptional(
        json['merchant_domain'] as String? ??
            merchantData?['domain'] as String?,
      ),
      merchantLogoUrl: _sanitizeOptional(
        json['merchant_logo_url'] as String? ??
            merchantData?['logo_identifier'] as String?,
      ),
      merchantStructuredName: _sanitizeOptional(
        json['merchant_structured_name'] as String?,
      ),
      source: _sanitizeOptional(json['source'] as String?),
      amount: amountMajor ?? amountFromCents ?? amountLegacy ?? 0.0,
      currency: json['currency'] as String? ?? 'USD',
      ownerType:
          json['ownerType'] as String? ?? json['owner_type'] as String? ?? 'me',
      privacyScope:
          json['privacyScope'] as String? ??
          json['privacy_scope'] as String? ??
          'full',
      householdId:
          json['householdId'] as String? ?? json['household_id'] as String?,
      payerUserId:
          json['payerUserId'] as String? ?? json['payer_user_id'] as String?,
      splitGroupId:
          json['splitGroupId'] as String? ?? json['split_group_id'] as String?,
      accountId: json['accountId'] as String? ?? json['account_id'] as String?,
      bankAccountId:
          json['bankAccountId'] as String? ??
          json['bank_account_id'] as String? ??
          providerFields?['bank_account_id'] as String?,
      providerRecurring:
          json['provider_recurring'] == true ||
          providerFields?['source'] == 'plaid_recurring_template',
      recurrenceRule: parsedRecurrenceRule,
      type: inferredType,
      attachments: _parseAttachments(json['attachments']),
      createdAt: DateTime.parse(
        json['createdAt'] as String? ?? json['created_at'] as String,
      ),
      updatedAt: json['updatedAt'] != null
          ? DateTime.parse(json['updatedAt'] as String)
          : (json['updated_at'] != null
                ? DateTime.parse(json['updated_at'] as String)
                : null),
      analyticsClass: json['analytics_class'] as String?,
      analyticsIsFinal: json['analytics_is_final'] as bool? ?? true,
      analyticsSpendingMultiplier:
          (json['analytics_spending_multiplier'] as num?)?.toInt(),
      analyticsCountsTowardIncome:
          json['analytics_counts_toward_income'] as bool?,
      serverNextOccurrenceDate: _parseRecurrenceCalendarDate(
        json['next_occurrence_date'],
      ),
      hasHistory: json['has_history'] as bool?,
      canDelete: json['can_delete'] as bool?,
      scheduledElapsed: (json['scheduled_elapsed'] as num?)?.toInt(),
      serverLatestActionableOccurrenceDate: _parseRecurrenceCalendarDate(
        json['latest_actionable_occurrence_date'],
      ),
    );
  }

  static Map<String, dynamic>? _parseJsonObject(dynamic value) {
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

  /// Parse attachments from various formats (List, String, null)
  static List<Attachment> _parseAttachments(dynamic value) {
    if (value == null) {
      return [];
    }

    if (value is String) {
      // Backend might return JSON string, parse it
      if (value.isEmpty || value == '[]') {
        return [];
      }
      try {
        final parsed = jsonDecode(value);
        if (parsed is List) {
          return parsed
              .map((e) => Attachment.fromJson(e as Map<String, dynamic>))
              .toList();
        }
      } catch (e) {
        return [];
      }
      return [];
    }

    if (value is List) {
      try {
        return value
            .map((e) => Attachment.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (e) {
        return [];
      }
    }

    return [];
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'userId': userId,
      'date': formatDateOnlyYmd(date),
      'category': category,
      'description': description,
      'merchant': merchant,
      'merchant_id': merchantId,
      'merchant_domain': merchantDomain,
      'merchant_logo_url': merchantLogoUrl,
      'merchant_structured_name': merchantStructuredName,
      'source': source,
      'amountMajor': amount,
      'currency': currency,
      'ownerType': ownerType,
      'privacyScope': privacyScope,
      'householdId': householdId,
      'payerUserId': payerUserId,
      'splitGroupId': splitGroupId,
      'accountId': accountId,
      'bankAccountId': bankAccountId,
      'provider_recurring': providerRecurring,
      if (recurrenceRule != null)
        'recurrenceRule': recurrenceRule?.toJson(), // Safe null access
      'type': type,
      'attachments': attachments.map((e) => e.toJson()).toList(),
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt?.toIso8601String(),
      'analytics_class': analyticsClass,
      'analytics_is_final': analyticsIsFinal,
      'analytics_spending_multiplier': analyticsSpendingMultiplier,
      'analytics_counts_toward_income': analyticsCountsTowardIncome,
      'next_occurrence_date': serverNextOccurrenceDate == null
          ? null
          : formatDateOnlyYmd(serverNextOccurrenceDate!),
      if (hasHistory != null) 'has_history': hasHistory,
      if (canDelete != null) 'can_delete': canDelete,
      if (scheduledElapsed != null) 'scheduled_elapsed': scheduledElapsed,
      'latest_actionable_occurrence_date':
          serverLatestActionableOccurrenceDate == null
          ? null
          : formatDateOnlyYmd(serverLatestActionableOccurrenceDate!),
    };
  }

  RecurringTransaction copyWith({
    String? id,
    String? userId,
    DateTime? date,
    String? category,
    String? description,
    String? merchant,
    String? merchantId,
    String? merchantDomain,
    String? merchantLogoUrl,
    String? merchantStructuredName,
    String? source,
    double? amount,
    String? currency,
    String? ownerType,
    String? privacyScope,
    String? householdId,
    String? payerUserId,
    String? splitGroupId,
    String? accountId,
    String? bankAccountId,
    bool? providerRecurring,
    RecurrenceRule? recurrenceRule,
    String? type,
    List<Attachment>? attachments,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? analyticsClass,
    bool? analyticsIsFinal,
    int? analyticsSpendingMultiplier,
    bool? analyticsCountsTowardIncome,
    DateTime? serverNextOccurrenceDate,
    DateTime? serverLatestActionableOccurrenceDate,
    bool? hasHistory,
    bool? canDelete,
    bool clearServerNextOccurrenceDate = false,
    bool clearAccountId = false,
    bool clearServerLatestActionableOccurrenceDate = false,
  }) {
    return RecurringTransaction(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      date: date ?? this.date,
      category: category ?? this.category,
      description: description ?? this.description,
      merchant: merchant ?? this.merchant,
      merchantId: merchantId ?? this.merchantId,
      merchantDomain: merchantDomain ?? this.merchantDomain,
      merchantLogoUrl: merchantLogoUrl ?? this.merchantLogoUrl,
      merchantStructuredName:
          merchantStructuredName ?? this.merchantStructuredName,
      source: source ?? this.source,
      amount: amount ?? this.amount,
      currency: currency ?? this.currency,
      ownerType: ownerType ?? this.ownerType,
      privacyScope: privacyScope ?? this.privacyScope,
      householdId: householdId ?? this.householdId,
      payerUserId: payerUserId ?? this.payerUserId,
      splitGroupId: splitGroupId ?? this.splitGroupId,
      accountId: clearAccountId ? null : accountId ?? this.accountId,
      bankAccountId: bankAccountId ?? this.bankAccountId,
      providerRecurring: providerRecurring ?? this.providerRecurring,
      recurrenceRule: recurrenceRule ?? this.recurrenceRule,
      type: type ?? this.type,
      attachments: attachments ?? this.attachments,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      analyticsClass: analyticsClass ?? this.analyticsClass,
      analyticsIsFinal: analyticsIsFinal ?? this.analyticsIsFinal,
      analyticsSpendingMultiplier:
          analyticsSpendingMultiplier ?? this.analyticsSpendingMultiplier,
      analyticsCountsTowardIncome:
          analyticsCountsTowardIncome ?? this.analyticsCountsTowardIncome,
      serverNextOccurrenceDate: clearServerNextOccurrenceDate
          ? null
          : serverNextOccurrenceDate ?? this.serverNextOccurrenceDate,
      hasHistory: hasHistory ?? this.hasHistory,
      canDelete: canDelete ?? this.canDelete,
      scheduledElapsed: scheduledElapsed,
      serverLatestActionableOccurrenceDate:
          clearServerLatestActionableOccurrenceDate
          ? null
          : serverLatestActionableOccurrenceDate ??
                this.serverLatestActionableOccurrenceDate,
    );
  }

  /// Get the next occurrence date from a reference date
  DateTime getNextOccurrence([DateTime? from, int skippedOccurrenceSteps = 0]) {
    // If no recurrence rule, return the transaction date
    if (recurrenceRule == null) {
      return date;
    }

    final rule = recurrenceRule!; // Safe after null check
    final reference = from ?? DateTime.now();

    bool isExcluded(DateTime occurrence) => rule.excludedDates.any(
      (excludedDate) =>
          excludedDate.year == occurrence.year &&
          excludedDate.month == occurrence.month &&
          excludedDate.day == occurrence.day,
    );

    DateTime nextNonExcluded(DateTime occurrence) {
      if (!isExcluded(occurrence) ||
          skippedOccurrenceSteps >= rule.excludedDates.length) {
        return occurrence;
      }
      return getNextOccurrence(occurrence, skippedOccurrenceSteps + 1);
    }

    // Recurring schedules are calendar-based. In practice we've seen cases where
    // `recurrence_rule.anchor_date` drifts from the intended calendar date due to
    // timezone serialization/parsing differences (e.g. an ISO string with `Z`).
    // The `expenses.date` field is a date-only value and often reflects the
    // intended day more reliably.
    //
    // To prevent showing the next occurrence a day (or more) early, we pick the
    // later of:
    // - the date-only value from `recurrence_rule.anchor_date`
    // - the date-only value from the row's `date` column
    // while preserving the time-of-day from the recurrence anchor.
    final ruleAnchor = rule.anchorDate;

    DateTime dateOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

    int clampDayOfMonth({
      required int year,
      required int month,
      required int day,
    }) {
      final lastDay = DateTime(year, month + 1, 0).day;
      return day <= lastDay ? day : lastDay;
    }

    DateTime buildDatePreservingTime({
      required int year,
      required int month,
      required int day,
    }) {
      return DateTime(
        year,
        month,
        day,
        ruleAnchor.hour,
        ruleAnchor.minute,
        ruleAnchor.second,
        ruleAnchor.millisecond,
        ruleAnchor.microsecond,
      );
    }

    final anchorDayFromRule = dateOnly(ruleAnchor);
    final anchorDayFromRowDate = dateOnly(date);
    final pickedAnchorDay = anchorDayFromRowDate.isAfter(anchorDayFromRule)
        ? anchorDayFromRowDate
        : anchorDayFromRule;
    final anchor = buildDatePreservingTime(
      year: pickedAnchorDay.year,
      month: pickedAnchorDay.month,
      day: pickedAnchorDay.day,
    );

    // If reference is before anchor, return anchor
    if (reference.isBefore(anchor)) {
      return nextNonExcluded(anchor);
    }

    // If there's an end date and we're past it, return the anchor (no more occurrences)
    if (rule.unusableInterval != null ||
        (rule.endDate != null && reference.isAfter(rule.endDate!))) {
      return anchor;
    }

    // Calculate next occurrence based on frequency
    switch (rule.frequency) {
      case 'daily':
        final configuredInterval = rule.interval ?? 1;
        final intervalDays = configuredInterval > 0 ? configuredInterval : 1;
        final anchorDay = dateOnly(anchor);
        final referenceDay = dateOnly(reference);

        final daysBetween = calendarDaysBetween(anchorDay, referenceDay);
        final alignedDays = (daysBetween ~/ intervalDays) * intervalDays;
        var candidate = addCalendarDays(anchor, alignedDays);
        if (!candidate.isAfter(reference)) {
          candidate = addCalendarDays(candidate, intervalDays);
        }
        return nextNonExcluded(candidate);

      case 'weekly':
        final configuredInterval = rule.interval ?? 1;
        final intervalWeeks = configuredInterval > 0 ? configuredInterval : 1;
        final intervalDays = intervalWeeks * 7;
        final anchorDay = dateOnly(anchor);
        final referenceDay = dateOnly(reference);

        final daysBetween = calendarDaysBetween(anchorDay, referenceDay);
        final alignedDays = (daysBetween ~/ intervalDays) * intervalDays;
        var candidate = addCalendarDays(anchor, alignedDays);
        if (!candidate.isAfter(reference)) {
          candidate = addCalendarDays(candidate, intervalDays);
        }
        return nextNonExcluded(candidate);

      case 'biweekly':
        const intervalDays = 14;
        final anchorDay = dateOnly(anchor);
        final referenceDay = dateOnly(reference);

        final daysBetween = calendarDaysBetween(anchorDay, referenceDay);
        final alignedDays = (daysBetween ~/ intervalDays) * intervalDays;
        var candidate = addCalendarDays(anchor, alignedDays);
        if (!candidate.isAfter(reference)) {
          candidate = addCalendarDays(candidate, intervalDays);
        }
        return nextNonExcluded(candidate);

      case 'monthly':
        final configuredInterval = rule.interval ?? 1;
        final interval = configuredInterval > 0 ? configuredInterval : 1;
        var nextDate = buildDatePreservingTime(
          year: anchor.year,
          month: anchor.month,
          day: clampDayOfMonth(
            year: anchor.year,
            month: anchor.month,
            day: anchor.day,
          ),
        );
        while (nextDate.isBefore(reference) ||
            nextDate.isAtSameMomentAs(reference)) {
          final newMonth = nextDate.month + interval;
          final newYear = nextDate.year + (newMonth - 1) ~/ 12;
          final adjustedMonth = ((newMonth - 1) % 12) + 1;
          nextDate = buildDatePreservingTime(
            year: newYear,
            month: adjustedMonth,
            day: clampDayOfMonth(
              year: newYear,
              month: adjustedMonth,
              day: anchor.day,
            ),
          );
        }
        return nextNonExcluded(nextDate);

      case 'yearly':
        final configuredInterval = rule.interval ?? 1;
        final interval = configuredInterval > 0 ? configuredInterval : 1;
        var nextDate = buildDatePreservingTime(
          year: anchor.year,
          month: anchor.month,
          day: clampDayOfMonth(
            year: anchor.year,
            month: anchor.month,
            day: anchor.day,
          ),
        );
        while (nextDate.isBefore(reference) ||
            nextDate.isAtSameMomentAs(reference)) {
          final nextYear = nextDate.year + interval;
          nextDate = buildDatePreservingTime(
            year: nextYear,
            month: anchor.month,
            day: clampDayOfMonth(
              year: nextYear,
              month: anchor.month,
              day: anchor.day,
            ),
          );
        }
        return nextNonExcluded(nextDate);

      default:
        return nextNonExcluded(anchor);
    }
  }

  /// Check if the recurring transaction is still active
  bool get isActive => isActiveOn(DateTime.now());

  bool isActiveOn(DateTime reference) {
    if (recurrenceRule?.stoppedAt != null) return false;
    if (recurrenceRule?.unusableInterval != null) return false;
    final endDate = recurrenceRule?.endDate;
    return endDate == null ||
        !DateTime(
          reference.year,
          reference.month,
          reference.day,
        ).isAfter(DateTime(endDate.year, endDate.month, endDate.day));
  }

  /// Get human-readable frequency text
  String get frequencyText {
    if (recurrenceRule == null) return 'One-time';

    final rule = recurrenceRule!; // Safe after null check
    switch (rule.frequency) {
      case 'daily':
        return rule.interval != null && rule.interval! > 1
            ? 'Every ${rule.interval} days'
            : 'Daily';
      case 'weekly':
        return rule.interval != null && rule.interval! > 1
            ? 'Every ${rule.interval} weeks'
            : 'Weekly';
      case 'biweekly':
        return 'Every 2 weeks';
      case 'monthly':
        return rule.interval != null && rule.interval! > 1
            ? 'Every ${rule.interval} months'
            : 'Monthly';
      case 'yearly':
        return rule.interval != null && rule.interval! > 1
            ? 'Every ${rule.interval} years'
            : 'Yearly';
      case 'custom':
        return 'Custom';
      default:
        return 'Unknown';
    }
  }

  DateTime? getNextSkippableOccurrence([DateTime? from]) {
    if (recurrenceRule == null) {
      return date;
    }

    final rule = recurrenceRule!;
    final endDate = rule.endDate == null
        ? null
        : DateTime(rule.endDate!.year, rule.endDate!.month, rule.endDate!.day);
    final excludedDateKeys = rule.excludedDates
        .map((date) => formatDateOnlyYmd(date))
        .toSet();

    var searchFrom = from ?? DateTime.now();
    if (!isActiveOn(searchFrom)) return null;
    DateTime? previousCandidate;

    for (var attempt = 0; attempt < 1000; attempt++) {
      final candidate = getNextOccurrence(searchFrom);
      final candidateDay = DateTime(
        candidate.year,
        candidate.month,
        candidate.day,
      );

      if (endDate != null && candidateDay.isAfter(endDate)) {
        return null;
      }

      if (previousCandidate != null && !candidate.isAfter(previousCandidate)) {
        return null;
      }

      if (!excludedDateKeys.contains(formatDateOnlyYmd(candidate))) {
        return candidate;
      }

      previousCandidate = candidate;
      searchFrom = candidate.add(const Duration(microseconds: 1));
    }

    return null;
  }
}

/// Recurrence rule for recurring transactions
class RecurringEffectiveTerms {
  const RecurringEffectiveTerms({
    required this.throughDate,
    required this.amountCents,
    required this.currency,
    required this.category,
    required this.accountId,
    required this.rule,
    this.description,
    this.analyticsClass,
    this.analyticsIsFinal,
    this.analyticsSpendingMultiplier,
    this.analyticsCountsTowardIncome,
  });

  final DateTime throughDate;
  final int amountCents;
  final String currency;
  final String? category;
  final String? accountId;
  final RecurrenceRule rule;
  final String? description;
  final String? analyticsClass;
  final bool? analyticsIsFinal;
  final int? analyticsSpendingMultiplier;
  final bool? analyticsCountsTowardIncome;

  static RecurringEffectiveTerms? tryParse(Object? input) {
    if (input is! Map<String, dynamic>) return null;
    final through = _parseRecurrenceCalendarDate(input['through_date']);
    final cents = input['amount_cents'];
    final currency = input['currency'];
    final rule = input['recurrence_rule'];
    if (through == null ||
        cents is! int ||
        currency is! String ||
        currency.trim().isEmpty ||
        rule is! Map<String, dynamic>) {
      return null;
    }
    try {
      return RecurringEffectiveTerms(
        throughDate: through,
        amountCents: cents,
        currency: currency,
        category: input['category'] as String?,
        accountId: input['account_id'] as String?,
        description: input['raw_text'] as String?,
        analyticsClass: input['analytics_class'] as String?,
        analyticsIsFinal: input['analytics_is_final'] as bool?,
        analyticsSpendingMultiplier:
            (input['analytics_spending_multiplier'] as num?)?.toInt(),
        analyticsCountsTowardIncome:
            input['analytics_counts_toward_income'] as bool?,
        rule: RecurrenceRule.fromJson({...rule}..remove('effective_terms')),
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Map<String, dynamic> toJson() => {
    'through_date': formatDateOnlyYmd(throughDate),
    'amount_cents': amountCents,
    'currency': currency,
    'category': category,
    'account_id': accountId,
    'raw_text': description,
    'analytics_class': analyticsClass,
    'analytics_is_final': analyticsIsFinal,
    'analytics_spending_multiplier': analyticsSpendingMultiplier,
    'analytics_counts_toward_income': analyticsCountsTowardIncome,
    'recurrence_rule': rule.toJson(),
  };
}

class RecurrenceRule {
  /// Frequencies the server expands slot by slot. Only these support an
  /// occurrence limit or a recurring reminder.
  static const lifecycleFrequencies = {
    'daily',
    'weekly',
    'biweekly',
    'monthly',
    'yearly',
  };

  static DateTime? finalSlotDate(
    DateTime anchor,
    String frequency,
    int interval,
    int count,
  ) {
    if (count < 1 ||
        count > 2147483647 ||
        interval < 1 ||
        interval > 2147483647) {
      return null;
    }
    final steps = count - 1;
    final periods = steps * interval;
    if (frequency == 'monthly' || frequency == 'yearly') {
      if (periods > (frequency == 'yearly' ? 9998 : 119987)) return null;
      final month = DateTime.utc(
        anchor.year,
        anchor.month + periods * (frequency == 'yearly' ? 12 : 1),
      );
      if (month.year > 9999) return null;
      final lastDay = DateTime.utc(month.year, month.month + 1, 0).day;
      return DateTime(
        month.year,
        month.month,
        anchor.day <= lastDay ? anchor.day : lastDay,
      );
    }
    final days = switch (frequency) {
      'daily' => periods,
      'weekly' when periods <= 521722 => periods * 7,
      'weekly' => -1,
      'biweekly' => steps * 14,
      // Like the server, other frequencies only schedule their anchor.
      _ => count == 1 ? 0 : -1,
    };
    final utcAnchor = DateTime.utc(anchor.year, anchor.month, anchor.day);
    if (days < 0 ||
        days > DateTime.utc(9999, 12, 31).difference(utcAnchor).inDays) {
      return null;
    }
    final end = utcAnchor.add(Duration(days: days));
    return DateTime(end.year, end.month, end.day);
  }

  /// Latest scheduled slot on or before [day], honoring the end date.
  DateTime? latestSlotOnOrBefore(DateTime day) {
    if (unusableInterval != null) return null;
    final anchor = DateTime(anchorDate.year, anchorDate.month, anchorDate.day);
    var limit = DateTime(day.year, day.month, day.day);
    final end = endDate;
    if (end != null) {
      final endDay = DateTime(end.year, end.month, end.day);
      if (endDay.isBefore(limit)) limit = endDay;
    }
    if (limit.isBefore(anchor)) return null;
    final step = (interval ?? 1) < 1 ? 1 : interval ?? 1;
    if (frequency == 'monthly' || frequency == 'yearly') {
      final months =
          (limit.year - anchor.year) * 12 + limit.month - anchor.month;
      var ordinal = months ~/ (step * (frequency == 'yearly' ? 12 : 1)) + 1;
      var slot = finalSlotDate(anchor, frequency, step, ordinal);
      if (slot != null && slot.isAfter(limit)) {
        ordinal -= 1;
        slot = ordinal < 1
            ? null
            : finalSlotDate(anchor, frequency, step, ordinal);
      }
      return slot;
    }
    final stepDays = switch (frequency) {
      'daily' => step,
      'weekly' => 7 * step,
      'biweekly' => 14,
      _ => null,
    };
    if (stepDays == null) return anchor;
    return finalSlotDate(
      anchor,
      frequency,
      step,
      calendarDaysBetween(anchor, limit) ~/ stepDays + 1,
    );
  }

  final String
  frequency; // 'daily', 'weekly', 'biweekly', 'monthly', 'yearly', 'custom'
  final DateTime anchorDate;
  final DateTime? endDate;
  final int? occurrenceCount;
  final DateTime? stoppedAt;
  final bool isReminder;
  final bool _hasDatedTerms;
  final List<RecurringEffectiveTerms> effectiveTerms;
  bool get hasDatedTerms => _hasDatedTerms || effectiveTerms.isNotEmpty;

  RecurringEffectiveTerms? termsOn(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    for (final terms in effectiveTerms) {
      if (!day.isAfter(terms.throughDate)) return terms;
    }
    return null;
  }

  final String? dueTime;
  final int? interval; // For custom frequency (e.g., every 2 weeks)

  /// A stored interval that is not a whole number (every 1.5 months), as it
  /// is stored. Like on the server, such a series is never due.
  final Object? unusableInterval;
  final bool? reminderEnabled;
  final int? reminderValue;
  final String? reminderUnit;
  final bool projectionEnabled;
  final List<DateTime>
  excludedDates; // Dates to skip (for "delete this occurrence")

  RecurrenceRule({
    required this.frequency,
    required this.anchorDate,
    this.endDate,
    this.occurrenceCount,
    this.stoppedAt,
    this.isReminder = false,
    bool hasDatedTerms = false,
    this.effectiveTerms = const [],
    this.dueTime,
    this.interval,
    this.unusableInterval,
    this.reminderEnabled,
    this.reminderValue,
    this.reminderUnit,
    this.projectionEnabled = true,
    this.excludedDates = const [],
  }) : _hasDatedTerms = hasDatedTerms;

  factory RecurrenceRule.fromJson(Map<String, dynamic> json) {
    final reminder = json['reminder'] as Map<String, dynamic>?;
    final excludedRaw = json['excluded_dates'] as List<dynamic>?;
    final rawTerms = json['effective_terms'];
    final terms = rawTerms is List
        ? (rawTerms
              .map(RecurringEffectiveTerms.tryParse)
              .whereType<RecurringEffectiveTerms>()
              .toList()
            ..sort((a, b) => a.throughDate.compareTo(b.throughDate)))
        : <RecurringEffectiveTerms>[];
    // "Every 15 days" is daily with an interval of 15. It used to be a
    // frequency of its own, which a copy saved on this device can still have.
    final isSemiMonthly = json['frequency'] == 'semi_monthly';
    final storedInterval = json['interval'] == '' ? null : json['interval'];
    final number = storedInterval is num
        ? storedInterval
        : num.tryParse('$storedInterval');
    final interval = number != null && number % 1 == 0 ? number.toInt() : null;
    return RecurrenceRule(
      frequency: isSemiMonthly ? 'daily' : json['frequency'] as String,
      anchorDate: DateTime.parse(json['anchor_date'] as String),
      endDate: _parseRecurrenceCalendarDate(json['end_date']),
      occurrenceCount: json['occurrence_count'] as int?,
      stoppedAt: json['stopped_at'] is String
          ? DateTime.tryParse(json['stopped_at'] as String)
          : null,
      isReminder: json['is_reminder'] == true,
      hasDatedTerms:
          json['has_dated_terms'] == true ||
          (rawTerms is List && rawTerms.isNotEmpty),
      effectiveTerms: List.unmodifiable(terms),
      dueTime: json['due_time'] as String?,
      interval: isSemiMonthly ? 15 * (interval ?? 1) : interval,
      unusableInterval: interval == null ? storedInterval : null,
      reminderEnabled: reminder?['enabled'] as bool?,
      reminderValue: reminder?['value'] as int?,
      reminderUnit: reminder?['unit'] as String?,
      projectionEnabled: json['projection_enabled'] != false,
      excludedDates:
          excludedRaw?.map((e) => DateTime.parse(e as String)).toList() ??
          const [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'frequency': frequency,
      'anchor_date': formatDateOnlyYmd(anchorDate),
      'end_date': endDate == null ? null : formatDateOnlyYmd(endDate!),
      if (occurrenceCount != null) 'occurrence_count': occurrenceCount,
      if (stoppedAt != null) 'stopped_at': stoppedAt!.toUtc().toIso8601String(),
      if (isReminder) 'is_reminder': true,
      if (hasDatedTerms) 'has_dated_terms': true,
      if (effectiveTerms.isNotEmpty)
        'effective_terms': effectiveTerms
            .map((terms) => terms.toJson())
            .toList(),
      if (dueTime != null) 'due_time': dueTime,
      'interval': unusableInterval ?? interval,
      'projection_enabled': projectionEnabled,
      if (reminderEnabled != null ||
          reminderValue != null ||
          reminderUnit != null)
        'reminder': {
          if (reminderEnabled != null) 'enabled': reminderEnabled,
          if (reminderValue != null) 'value': reminderValue,
          if (reminderUnit != null) 'unit': reminderUnit,
        },
      if (excludedDates.isNotEmpty)
        'excluded_dates': excludedDates.map(formatDateOnlyYmd).toList(),
    };
  }

  RecurrenceRule copyWith({
    bool? isReminder,
    String? frequency,
    DateTime? anchorDate,
    DateTime? endDate,
    String? dueTime,
    int? interval,
    bool? reminderEnabled,
    int? reminderValue,
    String? reminderUnit,
    bool? projectionEnabled,
    List<DateTime>? excludedDates,
  }) {
    return RecurrenceRule(
      frequency: frequency ?? this.frequency,
      anchorDate: anchorDate ?? this.anchorDate,
      endDate: endDate ?? this.endDate,
      occurrenceCount: occurrenceCount,
      stoppedAt: stoppedAt,
      isReminder: isReminder ?? this.isReminder,
      hasDatedTerms: hasDatedTerms,
      effectiveTerms: effectiveTerms,
      dueTime: dueTime ?? this.dueTime,
      interval: interval ?? this.interval,
      unusableInterval: interval == null ? unusableInterval : null,
      reminderEnabled: reminderEnabled ?? this.reminderEnabled,
      reminderValue: reminderValue ?? this.reminderValue,
      reminderUnit: reminderUnit ?? this.reminderUnit,
      projectionEnabled: projectionEnabled ?? this.projectionEnabled,
      excludedDates: excludedDates ?? this.excludedDates,
    );
  }
}

/// Attachment model for transaction documentation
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
    return {'url': url, 'type': type, 'name': name, 'size': size};
  }
}
