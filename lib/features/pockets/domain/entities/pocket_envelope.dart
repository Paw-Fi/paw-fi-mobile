import 'package:flutter/material.dart';
import 'package:moneko/core/theme/app_theme.dart';

/// Domain model representing a single budget pocket/envelope.
class PocketEnvelope {
  PocketEnvelope({
    required this.id,
    required this.name,
    required this.budgetAmountCents,
    required this.spent,
    required this.currency,
    this.icon,
    this.color,
    this.logoUrl,
    this.budgetId,
    this.householdId,
    this.rolloverGroupId,
    this.rolloverEnabled = false,
    this.rolloverNegative = false,
    this.rolloverCapCents,
    this.openingRolloverCents = 0,
    this.rolloverFromPreviousCents = 0,
    this.automaticIncomingCents,
    this.carryOverrideCents,
    bool hasCarryOverrideFields = false,
    this.hasRolloverFields = true,
    int? availableBudgetCents,
    int? remainingCents,
    required this.lastUpdated,
    this.currencyTracking,
    this.calculationMode = 'legacy',
    this.manualMemberCount = 0,
    this.fxMissingCount = 0,
    this.fxEstimatedCount = 0,
    this.fxProvisionalCount = 0,
    this.serverSpentCents,
    this.pendingFxMissingCount = 0,
    this.pendingFxEstimatedCount = 0,
  })  : hasCarryOverrideFields = hasCarryOverrideFields ||
            automaticIncomingCents != null ||
            carryOverrideCents != null,
        availableBudgetCents = availableBudgetCents ?? budgetAmountCents,
        remainingCents = remainingCents ??
            ((availableBudgetCents ?? budgetAmountCents) -
                (spent * 100).round());

  factory PocketEnvelope.fromJson(Map<String, dynamic> json) {
    final hasRolloverFields = json['has_rollover_fields'] == true ||
        json.containsKey('rollover_group_id') ||
        json.containsKey('rollover_enabled') ||
        json.containsKey('rollover_negative') ||
        json.containsKey('rollover_cap_cents') ||
        json.containsKey('opening_rollover_cents') ||
        json.containsKey('rollover_from_previous_cents');

    return PocketEnvelope(
      id: json['id'] as String,
      name: json['name'] as String,
      budgetAmountCents: (json['budget_amount_cents'] as num?)?.toInt() ?? 0,
      spent: ((json['spent_cents'] as num?) ?? 0.0).toDouble() / 100.0,
      currency: json['currency'] as String? ?? 'USD',
      icon: json['icon'] as String?,
      color: json['color'] as String?,
      logoUrl: _nullableTrimmedString(json['logo_url']),
      budgetId: json['budget_id'] as String?,
      householdId: json['household_id'] as String?,
      rolloverGroupId: json['rollover_group_id'] as String?,
      rolloverEnabled: json['rollover_enabled'] == true,
      rolloverNegative: json['rollover_negative'] == true,
      rolloverCapCents: (json['rollover_cap_cents'] as num?)?.toInt(),
      openingRolloverCents:
          (json['opening_rollover_cents'] as num?)?.toInt() ?? 0,
      rolloverFromPreviousCents:
          (json['rollover_from_previous_cents'] as num?)?.toInt() ?? 0,
      automaticIncomingCents:
          (json['automatic_incoming_cents'] as num?)?.toInt(),
      carryOverrideCents: (json['carry_override_cents'] as num?)?.toInt(),
      hasCarryOverrideFields: json.containsKey('carry_override_cents'),
      hasRolloverFields: hasRolloverFields,
      availableBudgetCents: (json['available_budget_cents'] as num?)?.toInt(),
      remainingCents: (json['remaining_cents'] as num?)?.toInt(),
      lastUpdated: json['last_updated'] != null
          ? DateTime.parse(json['last_updated'] as String)
          : DateTime.now(),
      currencyTracking: _parseCurrencyTracking(json['currency_tracking']),
      calculationMode:
          json['calculation_mode'] == 'v2' ? 'v2' : 'legacy',
      manualMemberCount: (json['manual_member_count'] as num?)?.toInt() ?? 0,
      fxMissingCount: (json['fx_missing_count'] as num?)?.toInt() ?? 0,
      fxEstimatedCount: (json['fx_estimated_count'] as num?)?.toInt() ?? 0,
      fxProvisionalCount:
          (json['fx_provisional_count'] as num?)?.toInt() ?? 0,
      serverSpentCents: (json['server_spent_cents'] as num?)?.toInt(),
      pendingFxMissingCount:
          (json['pending_fx_missing_count'] as num?)?.toInt() ?? 0,
      pendingFxEstimatedCount:
          (json['pending_fx_estimated_count'] as num?)?.toInt() ?? 0,
    );
  }

  final String id;
  final String name;
  final int budgetAmountCents;
  final double spent; // Spent amount in major units
  final String currency;
  final String? icon;
  final String? color;
  final String? logoUrl;
  final String? budgetId;
  final String? householdId;
  final String? rolloverGroupId;
  final bool rolloverEnabled;
  final bool rolloverNegative;
  final int? rolloverCapCents;
  final int openingRolloverCents;
  final int rolloverFromPreviousCents;
  final int? automaticIncomingCents;
  final int? carryOverrideCents;
  final bool hasCarryOverrideFields;

  /// Pockets V2 currency policy: null (unknown/legacy) or 'base' counts only
  /// the Pocket currency; 'all' converts every currency into it.
  final String? currencyTracking;

  /// 'v2' when the server applied explicit assignments or currency
  /// conversion to this Pocket's spending; 'legacy' otherwise.
  final String calculationMode;
  final int manualMemberCount;
  final int fxMissingCount;
  final int fxEstimatedCount;
  final int fxProvisionalCount;

  /// Pockets V2: the server's spending for this instance (native cents),
  /// the base local pending changes are estimated on until the next read.
  /// Null for legacy Pockets.
  final int? serverSpentCents;

  /// Pending local changes converted with today's cached rates (estimated)
  /// or without any rate (missing: still a member, not counted yet).
  final int pendingFxMissingCount;
  final int pendingFxEstimatedCount;

  int get missingConversionCount => fxMissingCount + pendingFxMissingCount;
  int get estimatedConversionCount =>
      fxEstimatedCount + pendingFxEstimatedCount;

  bool get tracksAllCurrencies => currencyTracking == 'all';

  bool get usesV2Calculation => calculationMode == 'v2';

  /// True when the spending total excludes or estimates a converted amount.
  bool get hasIncompleteConversion =>
      missingConversionCount > 0 ||
      estimatedConversionCount > 0 ||
      fxProvisionalCount > 0;

  int get inheritedCarryCents =>
      automaticIncomingCents ?? rolloverFromPreviousCents;

  int get effectiveCarryCents => rolloverEnabled
      ? carryOverrideCents ?? (inheritedCarryCents + openingRolloverCents)
      : 0;

  PocketEnvelope withCarryOverride(int? cents) {
    final available = budgetAmountCents +
        (rolloverEnabled
            ? cents ?? (inheritedCarryCents + openingRolloverCents)
            : 0);
    return copyWith(
      carryOverrideCents: cents,
      clearCarryOverride: cents == null,
      availableBudgetCents: available,
    );
  }

  final bool hasRolloverFields;
  final int availableBudgetCents;
  final int remainingCents;
  final DateTime lastUpdated;

  /// Calculate the actual limit based on total budget
  double getLimit(double totalBudget) {
    return availableBudgetCents / 100.0;
  }

  int getLimitFromTotalBudgetCents(int totalBudgetCents) {
    return availableBudgetCents;
  }

  double get baseBudget => budgetAmountCents / 100.0;

  double get rolloverFromPrevious => rolloverFromPreviousCents / 100.0;

  double get openingRollover => openingRolloverCents / 100.0;

  double get availableBudget => availableBudgetCents / 100.0;

  double get remaining => remainingCents / 100.0;

  bool get hasRolloverBreakdown =>
      rolloverEnabled &&
      (effectiveCarryCents != 0 ||
          openingRolloverCents != 0 ||
          carryOverrideCents != null ||
          inheritedCarryCents != 0);

  double getProgress(double totalBudget) {
    final limit = getLimit(totalBudget);
    return limit == 0 ? 1.0 : (spent / limit).clamp(0.0, 1.0);
  }

  bool isOverBudget(double totalBudget) => spent > getLimit(totalBudget);

  bool isNearLimit(double totalBudget) {
    final limit = getLimit(totalBudget);
    return !isOverBudget(totalBudget) && spent >= limit * 0.85;
  }

  Color statusColor(Color safeColor, double totalBudget) {
    if (isOverBudget(totalBudget)) return AppTheme.danger;
    if (isNearLimit(totalBudget)) return AppTheme.warning;
    return safeColor;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'budget_amount_cents': budgetAmountCents,
      'spent_cents': (spent * 100).round(),
      'currency': currency,
      'icon': icon,
      'color': color,
      'logo_url': logoUrl,
      'budget_id': budgetId,
      'household_id': householdId,
      'has_rollover_fields': hasRolloverFields,
      if (hasRolloverFields) ...{
        'rollover_group_id': rolloverGroupId,
        'rollover_enabled': rolloverEnabled,
        'rollover_negative': rolloverNegative,
        'rollover_cap_cents': rolloverCapCents,
        'opening_rollover_cents': openingRolloverCents,
        'rollover_from_previous_cents': rolloverFromPreviousCents,
      },
      if (hasCarryOverrideFields) ...{
        'carry_override_cents': carryOverrideCents,
        'automatic_incoming_cents': automaticIncomingCents,
      },
      'available_budget_cents': availableBudgetCents,
      'remaining_cents': remainingCents,
      'last_updated': lastUpdated.toIso8601String(),
      if (currencyTracking != null) 'currency_tracking': currencyTracking,
      if (usesV2Calculation) 'calculation_mode': calculationMode,
      if (manualMemberCount != 0) 'manual_member_count': manualMemberCount,
      if (fxMissingCount != 0) 'fx_missing_count': fxMissingCount,
      if (fxEstimatedCount != 0) 'fx_estimated_count': fxEstimatedCount,
      if (fxProvisionalCount != 0) 'fx_provisional_count': fxProvisionalCount,
      if (serverSpentCents != null) 'server_spent_cents': serverSpentCents,
      if (pendingFxMissingCount != 0)
        'pending_fx_missing_count': pendingFxMissingCount,
      if (pendingFxEstimatedCount != 0)
        'pending_fx_estimated_count': pendingFxEstimatedCount,
    };
  }

  PocketEnvelope copyWith({
    String? id,
    int? budgetAmountCents,
    double? spent,
    String? currency,
    String? icon,
    String? color,
    String? logoUrl,
    bool clearLogoUrl = false,
    String? budgetId,
    String? rolloverGroupId,
    bool? rolloverEnabled,
    bool? rolloverNegative,
    int? rolloverCapCents,
    bool clearRolloverCap = false,
    int? openingRolloverCents,
    int? rolloverFromPreviousCents,
    int? automaticIncomingCents,
    int? carryOverrideCents,
    bool clearCarryOverride = false,
    bool? hasRolloverFields,
    int? availableBudgetCents,
    int? remainingCents,
    String? currencyTracking,
    int? pendingFxMissingCount,
    int? pendingFxEstimatedCount,
  }) {
    final nextBudgetAmountCents = budgetAmountCents ?? this.budgetAmountCents;
    final nextRolloverEnabled = rolloverEnabled ?? this.rolloverEnabled;
    final currentRolloverAdjustmentCents = availableBudgetCents != null
        ? 0
        : this.availableBudgetCents - this.budgetAmountCents;
    final nextAvailableBudgetCents = availableBudgetCents ??
        (budgetAmountCents != null
            ? nextBudgetAmountCents +
                (nextRolloverEnabled ? currentRolloverAdjustmentCents : 0)
            : this.availableBudgetCents);
    final rolloverFieldsWereUpdated = rolloverGroupId != null ||
        rolloverEnabled != null ||
        rolloverNegative != null ||
        rolloverCapCents != null ||
        clearRolloverCap ||
        openingRolloverCents != null ||
        rolloverFromPreviousCents != null;
    final nextHasRolloverFields = hasRolloverFields ??
        (this.hasRolloverFields || rolloverFieldsWereUpdated);
    return PocketEnvelope(
      id: id ?? this.id,
      name: name,
      budgetAmountCents: nextBudgetAmountCents,
      spent: spent ?? this.spent,
      currency: currency ?? this.currency,
      icon: icon ?? this.icon,
      color: color ?? this.color,
      logoUrl: clearLogoUrl ? null : (logoUrl ?? this.logoUrl),
      budgetId: budgetId ?? this.budgetId,
      householdId: householdId,
      rolloverGroupId: rolloverGroupId ?? this.rolloverGroupId,
      rolloverEnabled: nextRolloverEnabled,
      rolloverNegative: rolloverNegative ?? this.rolloverNegative,
      rolloverCapCents:
          clearRolloverCap ? null : (rolloverCapCents ?? this.rolloverCapCents),
      openingRolloverCents: openingRolloverCents ?? this.openingRolloverCents,
      rolloverFromPreviousCents:
          rolloverFromPreviousCents ?? this.rolloverFromPreviousCents,
      automaticIncomingCents:
          automaticIncomingCents ?? this.automaticIncomingCents,
      carryOverrideCents: clearCarryOverride
          ? null
          : carryOverrideCents ?? this.carryOverrideCents,
      hasCarryOverrideFields: hasCarryOverrideFields || clearCarryOverride,
      hasRolloverFields: nextHasRolloverFields,
      availableBudgetCents: nextAvailableBudgetCents,
      remainingCents: remainingCents ??
          (availableBudgetCents != null ||
                  budgetAmountCents != null ||
                  spent != null
              ? nextAvailableBudgetCents - ((spent ?? this.spent) * 100).round()
              : this.remainingCents),
      lastUpdated: lastUpdated,
      currencyTracking: currencyTracking ?? this.currencyTracking,
      calculationMode: calculationMode,
      manualMemberCount: manualMemberCount,
      fxMissingCount: fxMissingCount,
      fxEstimatedCount: fxEstimatedCount,
      fxProvisionalCount: fxProvisionalCount,
      serverSpentCents: serverSpentCents,
      pendingFxMissingCount:
          pendingFxMissingCount ?? this.pendingFxMissingCount,
      pendingFxEstimatedCount:
          pendingFxEstimatedCount ?? this.pendingFxEstimatedCount,
    );
  }
}

String? _parseCurrencyTracking(Object? raw) {
  final value = raw?.toString().trim().toLowerCase();
  return value == 'all' || value == 'base' ? value : null;
}

String? _nullableTrimmedString(dynamic value) {
  if (value == null) return null;
  final result = value.toString().trim();
  return result.isEmpty ? null : result;
}
