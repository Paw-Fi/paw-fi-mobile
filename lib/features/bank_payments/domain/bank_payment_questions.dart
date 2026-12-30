import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/utils/calendar_date.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/models/transaction_update_projection.dart';

typedef BankPaymentTotal = ({String currency, int amountCents});

/// Something the user can answer.
abstract interface class BankPaymentItem {
  /// Names it together with its answer.
  String get key;

  /// The Space it belongs to, null for Personal.
  String? get householdId;

  /// Every payment an answer is about.
  List<String> get expenseIds;

  /// Whether an answer to [key] is one to this: its [key], or for a payee any
  /// of the payments.
  bool isAnsweredBy(String key);
}

/// Payments of one payee that go the same way: what nobody can explain, or
/// money that was only moved, borrowed or paid back.
@immutable
class BankPaymentQuestion implements BankPaymentItem {
  const BankPaymentQuestion({
    required this.expenseId,
    required this.expenseIds,
    required this.householdId,
    required this.payee,
    required this.details,
    required this.isIncome,
    required this.analyticsClass,
    required this.paymentCount,
    required this.totals,
    required this.firstDate,
    required this.lastDate,
  });

  factory BankPaymentQuestion.fromJson(Map<String, dynamic> json) =>
      BankPaymentQuestion(
        expenseId: json['expense_id'] as String,
        expenseIds: (json['expense_ids'] as List).cast<String>(),
        householdId: json['household_id'] as String?,
        payee: _nameOf(json),
        details: _detailsOf(json),
        isIncome: json['direction'] == 'in',
        analyticsClass: json['analytics_class'] as String,
        paymentCount: (json['payment_count'] as num).toInt(),
        totals: [
          for (final total in json['totals'] as List)
            (
              currency: total['currency'] as String,
              amountCents: (total['amount_cents'] as num).toInt(),
            ),
        ],
        firstDate: _dateOf(json['first_date']),
        lastDate: _dateOf(json['last_date']),
      );

  /// The latest payment. An answer for it is one for all of them.
  final String expenseId;
  @override
  final List<String> expenseIds;
  @override
  final String? householdId;

  /// Null when the bank sent no name at all.
  final String? payee;

  /// The bank's own words, where they say more than the name. That can be only
  /// the app that everybody is paid through.
  final String? details;
  final bool isIncome;

  /// What they count as in the meantime.
  final String analyticsClass;
  final int paymentCount;

  /// One per currency, the largest first.
  final List<BankPaymentTotal> totals;
  final DateTime firstDate;
  final DateTime lastDate;

  @override
  String get key => expenseId;

  @override
  bool isAnsweredBy(String key) => expenseIds.contains(key);
}

typedef BankPaymentPairSide = ({
  String expenseId,
  String? name,
  String? category,
  DateTime date,
  String? walletId,
});

/// An entry of the user and a payment of the bank that can be the same one.
@immutable
class BankPaymentPair implements BankPaymentItem {
  const BankPaymentPair({
    required this.householdId,
    required this.entry,
    required this.payment,
    required this.isIncome,
    required this.amountCents,
    required this.currency,
  });

  factory BankPaymentPair.fromJson(Map<String, dynamic> json) {
    BankPaymentPairSide side(Object? value) {
      final row = Map<String, dynamic>.from(value as Map);
      return (
        expenseId: row['expense_id'] as String,
        name: _nameOf(row),
        category: row['category'] as String?,
        date: _dateOf(row['date']),
        walletId: row['account_id'] as String?,
      );
    }

    return BankPaymentPair(
      householdId: json['household_id'] as String?,
      entry: side(json['entry']),
      payment: side(json['payment']),
      isIncome: json['direction'] == 'in',
      amountCents: (json['amount_cents'] as num).toInt(),
      currency: json['currency'] as String,
    );
  }

  @override
  final String? householdId;
  final BankPaymentPairSide entry;
  final BankPaymentPairSide payment;
  final bool isIncome;
  final int amountCents;
  final String currency;

  @override
  String get key => '${entry.expenseId},${payment.expenseId}';

  @override
  List<String> get expenseIds => [entry.expenseId, payment.expenseId];

  @override
  bool isAnsweredBy(String key) => key == this.key;
}

/// What is worth a look among the user's bank payments, in Personal and every
/// Space. All of it counts already, answered or not.
@immutable
class BankPaymentQuestions {
  const BankPaymentQuestions({
    this.questions = const [],
    this.pairs = const [],
    this.transfers = const [],
    this.hasUnsorted = false,
  });

  factory BankPaymentQuestions.fromJson(Map<String, dynamic> json) {
    List<T> items<T>(String key, T Function(Map<String, dynamic>) parse) => [
      for (final item in json[key] as List)
        parse(Map<String, dynamic>.from(item as Map)),
    ];
    return BankPaymentQuestions(
      questions: items('questions', BankPaymentQuestion.fromJson),
      pairs: items('pairs', BankPaymentPair.fromJson),
      transfers: items('transfers', BankPaymentQuestion.fromJson),
      hasUnsorted: json['has_unsorted'] == true,
    );
  }

  final List<BankPaymentQuestion> questions;
  final List<BankPaymentPair> pairs;

  /// Money that only moved, as far as the bank knows. It counts as nothing.
  final List<BankPaymentQuestion> transfers;

  /// AI could still find a category for some payments.
  final bool hasUnsorted;

  /// How many things are asked, everywhere or in one Space. The transfers are
  /// only listed.
  int get openCount => questions.length + pairs.length;
  int openCountIn(String? householdId) => [
    ...questions,
    ...pairs,
  ].where((item) => item.householdId == householdId).length;

  BankPaymentItem? itemOf(String key) => <BankPaymentItem>[
    ...questions,
    ...pairs,
    ...transfers,
  ].where((item) => item.isAnsweredBy(key)).firstOrNull;

  BankPaymentQuestions without(Set<String> answered) {
    List<T> open<T extends BankPaymentItem>(List<T> items) => [
      for (final item in items)
        if (!answered.any(item.isAnsweredBy)) item,
    ];
    return BankPaymentQuestions(
      questions: open(questions),
      pairs: open(pairs),
      transfers: open(transfers),
      hasUnsorted: hasUnsorted,
    );
  }
}

/// What the user says about a question or a pair, while it waits to be sent.
@immutable
class BankPaymentAnswer {
  const BankPaymentAnswer({
    required this.userId,
    required this.key,
    required this.value,
    required this.expenseIds,
  });

  /// The two of a pair are one payment, or two.
  static const same = 'same';
  static const separate = 'separate';

  final String userId;

  /// The [BankPaymentItem.key] it belongs to.
  final String key;

  /// An analytics class for the payments of a payee, or [same] or [separate].
  /// Null takes back what was answered before.
  final String? value;

  /// The payments it is about, as far as this device knows.
  final List<String> expenseIds;

  /// The answer a queued change carries, or null for any other change.
  static BankPaymentAnswer? of(LocalMutationOutboxData mutation) {
    if (mutation.operation != 'batch_update_transaction') return null;
    return switch (jsonDecode(mutation.payloadJson)) {
      {
        'userId': final String userId,
        'transactionIds': final List<dynamic> expenseIds,
        'bankPaymentAnswer': {'key': final String key, 'value': final value},
      } =>
        BankPaymentAnswer(
          userId: userId,
          key: key,
          value: value as String?,
          expenseIds: expenseIds.cast<String>(),
        ),
      _ => null,
    };
  }

  /// [payment] as it counts with this answer. Null where only the server knows:
  /// when an answer is taken back, or for what the user decided by itself.
  ExpenseEntry? shownOn(ExpenseEntry payment) => switch (value) {
    null || separate => null,
    // The bank's payment goes into the user's entry, which counts for both.
    same =>
      key.endsWith(',${payment.id}')
          ? payment.copyWith(
              analyticsSpendingMultiplier: 0,
              analyticsCountsTowardIncome: false,
            )
          : null,
    _
        when payment.id != key &&
            const {
              'user_override',
              'user_category',
            }.contains(payment.classificationSource) =>
      null,
    final analyticsClass => applyTransactionUpdate(payment, {
      'analytics_class': analyticsClass,
    }).copyWith(classificationSource: 'payee_answer'),
  };

  /// The database function that takes the answer.
  ({String function, Map<String, dynamic> params}) get request {
    if (key.split(',') case [final entryId, final paymentId]) {
      final pair = {'p_expense_id': entryId, 'p_bank_expense_id': paymentId};
      return value == same
          ? (function: 'join_bank_payment_v1', params: pair)
          : (
              function: 'separate_bank_payment_v1',
              params: {...pair, 'p_ask_again': value == null},
            );
    }
    return (
      function: 'set_transaction_analytics_override_group_v1',
      params: {
        'p_user_id': userId,
        'p_expense_id': key,
        'p_analytics_class': value ?? 'provider',
      },
    );
  }
}

String? _nameOf(Map<String, dynamic> row) {
  for (final key in const ['merchant', 'raw_text']) {
    final name = (row[key] as String?)?.trim() ?? '';
    if (name.isNotEmpty) return name;
  }
  return null;
}

String? _detailsOf(Map<String, dynamic> row) {
  final name = _nameOf(row)?.toLowerCase();
  final text = (row['raw_text'] as String?)?.trim() ?? '';
  return name == null || name.contains(text.toLowerCase()) ? null : text;
}

DateTime _dateOf(Object? value) =>
    tryParseDateOnlyYmd(value as String?) ??
    (throw FormatException('Not a date', value));
