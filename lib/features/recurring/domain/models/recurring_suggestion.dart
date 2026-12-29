import 'package:flutter/foundation.dart';

/// Whose suggestions: the user's own payments in Personal or in one Space.
typedef RecurringSuggestionScope = ({String userId, String? householdId});

/// A bill, subscription or income the server found in the user's own payments
/// (`recurring-read`, `listSuggestions`). It becomes a series only when the
/// user accepts it.
@immutable
class RecurringSuggestion {
  const RecurringSuggestion({
    required this.id,
    required this.transactionIds,
    required this.type,
    required this.currency,
    required this.merchant,
    required this.amountCents,
    required this.frequency,
    this.minAmountCents,
    this.maxAmountCents,
    this.interval = 1,
    this.nextDate,
    this.category,
    this.categoryIconKey,
    this.merchantId,
    this.merchantDomain,
    this.merchantLogoUrl,
    this.merchantStructuredName,
    this.isPending = false,
  });

  final String id;

  /// The payments it was found in, oldest first. They identify it: [id] can
  /// change when the list is read again.
  final List<String> transactionIds;

  /// 'income' or 'expense'.
  final String type;
  final String currency;
  final String merchant;
  final int amountCents;

  /// Set when the amount varies.
  final int? minAmountCents;
  final int? maxAmountCents;
  final String frequency;
  final int interval;

  /// Null when the next payment is already late.
  final DateTime? nextDate;
  final String? category;
  final String? categoryIconKey;
  final String? merchantId;
  final String? merchantDomain;
  final String? merchantLogoUrl;
  final String? merchantStructuredName;

  /// Accepted here, not yet confirmed by the server.
  final bool isPending;

  bool get isIncome => type == 'income';

  bool sharesPayment(Set<String> transactionIds) =>
      this.transactionIds.any(transactionIds.contains);

  factory RecurringSuggestion.fromJson(Map<String, dynamic> json) {
    final varies = json['amount_varies'] == true;
    return RecurringSuggestion(
      id: json['id'] as String,
      transactionIds: List<String>.from(json['transaction_ids'] as List),
      type: json['type'] as String,
      currency: json['currency'] as String,
      merchant: json['merchant'] as String,
      amountCents: json['amount_cents'] as int,
      minAmountCents: varies ? json['min_amount_cents'] as int : null,
      maxAmountCents: varies ? json['max_amount_cents'] as int : null,
      frequency: json['frequency'] as String,
      interval: json['interval'] as int? ?? 1,
      nextDate: DateTime.tryParse(json['next_date'] as String? ?? ''),
      category: json['category'] as String?,
      categoryIconKey: json['category_icon_key'] as String?,
      merchantId: json['merchant_id'] as String?,
      merchantDomain: json['merchant_domain'] as String?,
      merchantLogoUrl: json['merchant_logo_url'] as String?,
      merchantStructuredName: json['merchant_structured_name'] as String?,
    );
  }

  RecurringSuggestion asPending() => RecurringSuggestion(
    id: id,
    transactionIds: transactionIds,
    type: type,
    currency: currency,
    merchant: merchant,
    amountCents: amountCents,
    minAmountCents: minAmountCents,
    maxAmountCents: maxAmountCents,
    frequency: frequency,
    interval: interval,
    nextDate: nextDate,
    category: category,
    categoryIconKey: categoryIconKey,
    merchantId: merchantId,
    merchantDomain: merchantDomain,
    merchantLogoUrl: merchantLogoUrl,
    merchantStructuredName: merchantStructuredName,
    isPending: true,
  );
}
