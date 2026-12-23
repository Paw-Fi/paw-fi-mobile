class WalletEntity {
  final String id;
  final String userId;
  final String? householdId;
  final String name;
  final String icon;
  final String color;
  final String? logoUrl;
  final String currency;
  final int openingBalanceCents;
  final int? goalAmountCents;
  final bool isDefault;
  final bool isSystem;
  final bool isArchived;
  final int currentBalanceCents;
  final bool hasProviderBalance;
  final String? linkedBankAccountId;

  /// Day of the first imported entry of a bank wallet. Its past balances are
  /// worked out backwards from today's bank balance and are unknown before it.
  final DateTime? bankHistoryStart;
  final bool excludeFromAnalytics;

  const WalletEntity({
    required this.id,
    required this.userId,
    required this.householdId,
    required this.name,
    required this.icon,
    required this.color,
    this.logoUrl,
    this.currency = 'USD',
    required this.openingBalanceCents,
    required this.goalAmountCents,
    required this.isDefault,
    required this.isSystem,
    required this.isArchived,
    required this.currentBalanceCents,
    this.hasProviderBalance = false,
    this.linkedBankAccountId,
    this.bankHistoryStart,
    this.excludeFromAnalytics = false,
  });

  factory WalletEntity.fromJson(Map<String, dynamic> json) {
    return WalletEntity(
      id: json['id'] as String,
      userId: json['user_id'] as String,
      householdId: json['household_id'] as String?,
      name: (json['name'] as String?)?.trim() ?? '',
      icon: (json['icon'] as String?)?.trim() ?? 'wallet',
      color: (json['color'] as String?)?.trim() ?? '#6B7280',
      logoUrl: _nullableTrimmedString(json['logo_url']),
      currency: (json['currency'] as String?)?.trim().toUpperCase() ?? 'USD',
      openingBalanceCents:
          (json['opening_balance_cents'] as num?)?.round() ?? 0,
      goalAmountCents: (json['goal_amount_cents'] as num?)?.round(),
      isDefault: json['is_default'] == true,
      isSystem: json['is_system'] == true,
      isArchived: json['is_archived'] == true,
      currentBalanceCents:
          (json['current_balance_cents'] as num?)?.round() ?? 0,
      hasProviderBalance: json['has_provider_balance'] == true,
      linkedBankAccountId: _nullableTrimmedString(
        json['linked_bank_account_id'],
      ),
      bankHistoryStart: DateTime.tryParse(
        json['bank_history_start']?.toString() ?? '',
      ),
      excludeFromAnalytics: json['exclude_from_analytics'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'user_id': userId,
      'household_id': householdId,
      'name': name,
      'icon': icon,
      'color': color,
      'logo_url': logoUrl,
      'currency': currency,
      'opening_balance_cents': openingBalanceCents,
      'goal_amount_cents': goalAmountCents,
      'is_default': isDefault,
      'is_system': isSystem,
      'is_archived': isArchived,
      'current_balance_cents': currentBalanceCents,
      'has_provider_balance': hasProviderBalance,
      'linked_bank_account_id': linkedBankAccountId,
      'bank_history_start': bankHistoryStart
          ?.toIso8601String()
          .substring(0, 10),
      'exclude_from_analytics': excludeFromAnalytics,
    };
  }

  WalletEntity copyWith({
    String? id,
    String? userId,
    String? householdId,
    String? name,
    String? icon,
    String? color,
    String? logoUrl,
    bool clearLogoUrl = false,
    String? currency,
    int? openingBalanceCents,
    int? goalAmountCents,
    bool? isDefault,
    bool? isSystem,
    bool? isArchived,
    int? currentBalanceCents,
    bool? hasProviderBalance,
    String? linkedBankAccountId,
    DateTime? bankHistoryStart,
    bool? excludeFromAnalytics,
  }) {
    return WalletEntity(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      householdId: householdId ?? this.householdId,
      name: name ?? this.name,
      icon: icon ?? this.icon,
      color: color ?? this.color,
      logoUrl: clearLogoUrl ? null : (logoUrl ?? this.logoUrl),
      currency: currency ?? this.currency,
      openingBalanceCents: openingBalanceCents ?? this.openingBalanceCents,
      goalAmountCents: goalAmountCents ?? this.goalAmountCents,
      isDefault: isDefault ?? this.isDefault,
      isSystem: isSystem ?? this.isSystem,
      isArchived: isArchived ?? this.isArchived,
      currentBalanceCents: currentBalanceCents ?? this.currentBalanceCents,
      hasProviderBalance: hasProviderBalance ?? this.hasProviderBalance,
      linkedBankAccountId: linkedBankAccountId ?? this.linkedBankAccountId,
      bankHistoryStart: bankHistoryStart ?? this.bankHistoryStart,
      excludeFromAnalytics: excludeFromAnalytics ?? this.excludeFromAnalytics,
    );
  }
}

String? _nullableTrimmedString(dynamic value) {
  if (value == null) return null;
  final result = value.toString().trim();
  return result.isEmpty ? null : result;
}
