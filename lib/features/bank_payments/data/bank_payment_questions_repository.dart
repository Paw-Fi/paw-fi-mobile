import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_questions.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final bankPaymentQuestionsRepositoryProvider =
    FutureProvider<BankPaymentQuestionsRepository>(
      (ref) async => BankPaymentQuestionsRepository(
        await ref.watch(localDatabaseProvider.future),
        ref.watch(supabaseClientProvider),
      ),
    );

/// The open questions: the list the server gave last, less what was answered
/// here since.
class BankPaymentQuestionsRepository {
  BankPaymentQuestionsRepository(this._database, this._client);

  static const _namespace = 'bank_payment_questions';

  final MonekoDatabase _database;
  final SupabaseClient _client;
  int _removals = 0;

  /// Null before the first read.
  Future<BankPaymentQuestions?> readCached(String userId) async {
    final list = await _readList(userId);
    if (list == null) return null;
    // Oldest first: the last answer to a question holds.
    final answers = <String, String?>{};
    for (final mutation in await _database.getActiveOutboxMutations()) {
      final answer = BankPaymentAnswer.of(mutation);
      if (answer?.userId == userId) answers[answer!.key] = answer.value;
    }
    return BankPaymentQuestions.fromJson(list).without({
      for (final MapEntry(:key, :value) in answers.entries)
        if (value != null) key,
    });
  }

  /// What the last list asks that [key] answers, also when it was answered.
  Future<BankPaymentItem?> readItem(String userId, String key) async =>
      switch (await _readList(userId)) {
        final list? => BankPaymentQuestions.fromJson(list).itemOf(key),
        null => null,
      };

  Future<BankPaymentQuestions> fetch(String userId) async {
    final removals = _removals;
    final list = await _client
        .rpc<Map<String, dynamic>>('get_bank_payment_questions_v1')
        .timeout(const Duration(seconds: 30));
    // The server may have made this list before it took an answer meanwhile.
    if (removals == _removals) await _storeList(userId, list);
    return (await readCached(userId))!;
  }

  /// The server has the answer: it does not ask again.
  Future<void> removeAnswered(BankPaymentAnswer answer) async {
    final list = await _readList(answer.userId);
    if (list == null) return;
    _removals++;
    await _storeList(answer.userId, {
      ...list,
      for (final part in const ['questions', 'pairs', 'transfers'])
        part: [
          for (final item in list[part] as List)
            if (!_isAnsweredBy(item as Map, answer.key)) item,
        ],
    });
  }

  /// Whether the user has payments of a bank here at all.
  Future<bool> hasBankPayments() => _database.hasBankPayments();

  /// Lets AI find a category where the bank gave none, for as long as
  /// [mayGoOn] says so. Returns whether it found any.
  Future<bool> sortWithAi({required bool Function() mayGoOn}) async {
    var hasSorted = false;
    // One run takes a hundred payees; the first import of a bank can bring a
    // few hundred.
    for (var run = 0; run < 10 && mayGoOn(); run++) {
      final response = await _client.functions
          .invoke('sort-bank-payments')
          .timeout(const Duration(seconds: 90));
      final result = response.data as Map;
      hasSorted |= (result['sorted'] as num) > 0;
      if (result['hasMore'] != true) break;
    }
    return hasSorted;
  }

  /// Takes an entry of the user and the bank's payment apart that count as
  /// one. Returns the key of the pair, null when they were two already.
  Future<String?> separate(String expenseId) async {
    final result = await _client
        .rpc<Map<String, dynamic>>(
          'separate_bank_payment_v1',
          params: {'p_expense_id': expenseId},
        )
        .timeout(const Duration(seconds: 30));
    final paymentId = result['bank_expense_id'] as String?;
    return paymentId == null ? null : '$expenseId,$paymentId';
  }

  Future<Map<String, dynamic>?> _readList(String userId) async =>
      (await _database.getJsonCache(
        namespace: _namespace,
        cacheKey: userId,
      ))?.payload;

  Future<void> _storeList(String userId, Map<String, dynamic> list) => _database
      .upsertJsonCache(namespace: _namespace, cacheKey: userId, payload: list);

  /// As [BankPaymentItem.isAnsweredBy].
  static bool _isAnsweredBy(Map<dynamic, dynamic> item, String key) =>
      switch (item) {
        {'entry': final Map entry, 'payment': final Map payment} =>
          key == '${entry['expense_id']},${payment['expense_id']}',
        _ => (item['expense_ids'] as List).contains(key),
      };
}
