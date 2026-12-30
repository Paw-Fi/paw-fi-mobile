/// Entries of get_bank_payment_questions_v1, with the fields and the nulls the
/// function really sends.
Map<String, dynamic> questionJson(
  String id, {
  String? merchant = 'PayPal',
  String? rawText = 'PAYPAL *RENT 4711',
  String direction = 'out',
  int count = 2,
  Map<String, int> totals = const {'CAD': 240100},
  String first = '2026-11-27',
  String last = '2026-12-27',
  String? householdId,
  String analyticsClass = 'unknown',
  List<String>? expenseIds,
}) => {
  'expense_id': id,
  'expense_ids':
      expenseIds ?? [id, for (var more = 1; more < count; more++) '$id-$more'],
  'household_id': householdId,
  'merchant': merchant,
  'raw_text': rawText,
  'direction': direction,
  'payment_count': count,
  'totals': [
    for (final MapEntry(:key, :value) in totals.entries)
      {'currency': key, 'amount_cents': value},
  ],
  'first_date': first,
  'last_date': last,
  'analytics_class': analyticsClass,
};

Map<String, dynamic> transferJson(
  String id, {
  String merchant = 'E-Transfer Sam',
  String direction = 'out',
  String? householdId,
  String? analyticsClass,
}) => questionJson(
  id,
  merchant: merchant,
  rawText: merchant,
  direction: direction,
  count: 1,
  totals: const {'CAD': 3100},
  first: '2026-12-20',
  last: '2026-12-20',
  householdId: householdId,
  analyticsClass:
      analyticsClass ?? (direction == 'in' ? 'transfer_in' : 'transfer_out'),
);

Map<String, dynamic> pairJson(
  String entryId,
  String paymentId, {
  String? entryName = 'Dinner',
  String entryCategory = 'dining',
  String? entryWalletId = 'wallet_cash',
  String? paymentName = 'SQ *KIRO 88',
  String? paymentWalletId = 'wallet_bank',
  String entryDate = '2026-12-19',
  String paymentDate = '2026-12-20',
  String direction = 'out',
  int amountCents = 4500,
  String currency = 'CAD',
  String? householdId,
}) => {
  'household_id': householdId,
  'direction': direction,
  'currency': currency,
  'amount_cents': amountCents,
  'entry': {
    'expense_id': entryId,
    'date': entryDate,
    'merchant': entryName,
    'raw_text': null,
    'category': entryCategory,
    'account_id': entryWalletId,
  },
  'payment': {
    'expense_id': paymentId,
    'date': paymentDate,
    'merchant': paymentName,
    'raw_text': paymentName,
    'category': 'dining out',
    'account_id': paymentWalletId,
  },
};

Map<String, dynamic> listJson({
  List<Map<String, dynamic>> questions = const [],
  List<Map<String, dynamic>> pairs = const [],
  List<Map<String, dynamic>> transfers = const [],
  bool hasUnsorted = false,
}) => {
  'questions': questions,
  'pairs': pairs,
  'transfers': transfers,
  'question_count': questions.length,
  'transfer_count': transfers.length,
  'has_unsorted': hasUnsorted,
};
