import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// One Pocket month to read, as `read_pocket_months_v1` takes it.
class PocketsMonthAsk {
  const PocketsMonthAsk({
    required this.userId,
    required this.scope,
    required this.householdId,
    required this.budgetMonth,
    required this.currency,
    required this.allowCurrencyFallback,
  });

  final String userId;
  final String scope;
  final String? householdId;
  final String budgetMonth;
  final String currency;
  final bool allowCurrencyFallback;
}

/// The answer for one month: the month or an error. Neither means it was not
/// read and has to be asked again.
typedef PocketsMonthReply = ({Map<String, dynamic>? month, Object? error});

/// Reads several Pocket months with one request.
///
/// The server calculates every month anew each time. It only leaves out the
/// months that are exactly what this reader got last, so a kept answer is
/// never used unless the server has just confirmed it, or the caller knows
/// that nothing changed there ([kept]).
class PocketsMonthsReader {
  PocketsMonthsReader(this._request);

  /// The server takes 24 and starts no further month after two seconds.
  static const maxMonths = 12;

  static const _maxKept = 32;

  final Future<Object?> Function(
    String userId,
    List<Map<String, Object?>> months,
  )
  _request;

  /// Latest answers by month, the least recently used first.
  var _kept = <String, ({int read, String tag, Map<String, dynamic> month})>{};
  int _reads = 0;
  bool _isAvailable = true;

  /// False once a server without this function has answered; months are then
  /// read one by one until the app starts again.
  bool get isAvailable => _isAvailable;

  /// Drops every kept answer, also those of requests still running.
  void forget() => _kept = {};

  /// The latest answer for the month of this key, if there is one.
  Map<String, dynamic>? kept(String key) => _kept[key]?.month;

  /// One reply per month of [months] (its key and what to ask), all of the
  /// same account.
  Future<List<PocketsMonthReply>> read(
    List<(String, PocketsMonthAsk)> months,
  ) async {
    final kept = _kept;
    final read = ++_reads;
    final known = [for (final (key, _) in months) kept[key]];
    Object? replies;
    try {
      replies = await _request(months.first.$2.userId, [
        for (final (index, (_, ask)) in months.indexed)
          {
            'scope': ask.scope,
            'household_id': ask.householdId,
            'budget_month': ask.budgetMonth,
            'currency': ask.currency,
            'allow_currency_fallback': ask.allowCurrencyFallback,
            'known': known[index]?.tag,
          },
      ]);
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202' && error.code != '42883') rethrow;
    }
    if (replies is! List || replies.length != months.length) {
      _isAvailable = false;
      return [for (final _ in months) (month: null, error: null)];
    }

    final results = <PocketsMonthReply>[];
    for (final (index, (key, _)) in months.indexed) {
      final reply = replies[index] as Map;
      final error = reply['error'] as Map?;
      final tag = reply['tag'] as String?;
      final month = reply['month'] as Map?;
      if (error != null || tag == null) {
        results.add((
          month: null,
          error: error == null
              ? null
              : PostgrestException(
                  message: error['message'].toString(),
                  code: error['code']?.toString(),
                ),
        ));
        continue;
      }
      final answer = month == null
          ? known[index]!.month
          : Map<String, dynamic>.from(month);
      results.add((month: answer, error: null));
      // Two reads may overtake each other: what the later one brought stays.
      if ((kept[key]?.read ?? 0) > read) continue;
      kept
        ..remove(key)
        ..[key] = (read: read, tag: tag, month: answer);
      if (kept.length > _maxKept) kept.remove(kept.keys.first);
    }
    return results;
  }
}
