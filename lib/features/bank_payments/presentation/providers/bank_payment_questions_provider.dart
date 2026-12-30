import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/bank_payments/data/bank_payment_questions_repository.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_questions.dart';
import 'package:moneko/features/home/presentation/state/ai_quick_log.dart';
import 'package:moneko/features/home/presentation/state/transaction_edit_notifier.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_provider.dart';

/// What is left to ask about the user's bank payments, as read last. Null
/// before the first read. It is only read again when asked to: nothing waits
/// for these answers.
final bankPaymentQuestionsProvider =
    AsyncNotifierProvider<BankPaymentQuestionsNotifier, BankPaymentQuestions?>(
      BankPaymentQuestionsNotifier.new,
    );

class BankPaymentQuestionsNotifier
    extends AsyncNotifier<BankPaymentQuestions?> {
  /// How long payments AI could not sort are left alone.
  static const _sortingPause = Duration(minutes: 10);

  Future<void>? _refreshing;
  bool _isOutdated = false;
  bool _isSorting = false;
  DateTime? _sortAgainAt;

  Future<BankPaymentQuestionsRepository> get _repository =>
      ref.read(bankPaymentQuestionsRepositoryProvider.future);

  @override
  Future<BankPaymentQuestions?> build() async {
    final userId = ref.watch(authProvider.select((user) => user.uid));
    _sortAgainAt = null;
    if (userId.isEmpty) return null;
    final repository = await ref.watch(
      bankPaymentQuestionsRepositoryProvider.future,
    );
    return repository.readCached(userId);
  }

  /// Reads the list again, and once more when asked for meanwhile. Offline,
  /// the last one stays.
  Future<void> refresh() {
    _isOutdated = true;
    return _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  }

  /// After rows on this device changed, by the bank or by the user. Asks for
  /// nothing on a device without payments of a bank.
  Future<void> refreshAfterSync() async {
    try {
      final open = (await future)?.openCount ?? 0;
      if (open > 0 || await (await _repository).hasBankPayments()) {
        await refresh();
      }
    } catch (_) {
      // Without local storage there is nothing to show either.
    }
  }

  Future<void> _refresh() async {
    try {
      if (!state.hasError) await future;
      while (_isOutdated) {
        _isOutdated = false;
        final userId = ref.read(authProvider).uid;
        if (userId.isEmpty) return;
        final questions = await (await _repository).fetch(userId);
        if (ref.read(authProvider).uid != userId) {
          _isOutdated = true;
        } else {
          state = AsyncData(questions);
        }
      }
    } catch (error, stackTrace) {
      if (state.valueOrNull == null) state = AsyncError(error, stackTrace);
      return;
    }
    if (state.valueOrNull?.hasUnsorted == true &&
        _sortAgainAt?.isAfter(DateTime.now()) != true) {
      unawaited(sortWithAi());
    }
  }

  /// Lets AI name the category of payments whose bank gave none. Does nothing
  /// on a device whose user has not agreed to AI.
  Future<void> sortWithAi() async {
    if (_isSorting) return;
    _isSorting = true;
    try {
      final userId = ref.read(authProvider).uid;
      final consent = ref.read(aiProcessingConsentProvider.notifier);
      if (!await consent.refresh()) return;
      // What is still unsorted afterwards is not sent again right away.
      _sortAgainAt = DateTime.now().add(_sortingPause);
      final hasSorted = await (await _repository).sortWithAi(
        mayGoOn: () => ref.read(authProvider).uid == userId,
      );
      if (hasSorted) unawaited(ref.read(serverSavedRowsPullProvider)());
      await refresh();
      if (state.valueOrNull?.hasUnsorted == false) _sortAgainAt = null;
    } catch (_) {
      // The payments count already. They only have no category yet.
    } finally {
      _isSorting = false;
    }
  }

  /// Answers for every payment that [key] stands for, see
  /// [BankPaymentItem.key]: every total counts them that way from now on. A
  /// [value] of null takes the answer back, also when it was sent already.
  /// [item] is what was asked, when the list no longer has it. Returns the ID
  /// of the queued change.
  Future<String> answer(
    String key,
    String? value, {
    BankPaymentItem? item,
  }) async {
    final userId = ref.read(authProvider).uid;
    final repository = await _repository;
    item ??= await repository.readItem(userId, key);
    final answer = BankPaymentAnswer(
      userId: userId,
      key: key,
      value: value,
      expenseIds: {...key.split(','), ...?item?.expenseIds}.toList(),
    );
    final mutationId = buildTransactionMutationMetadataForRecord(
      clientRecordId: key,
      operation: 'bank_payment_answer',
    ).clientMutationId;
    final database = await ref.read(localDatabaseProvider.future);
    final changed = await database.writeBankPaymentAnswer(
      clientMutationId: mutationId,
      userId: userId,
      questionKey: key,
      value: value,
      expenseIds: answer.expenseIds,
      shownOn: answer.shownOn,
    );
    if (changed.isNotEmpty) {
      await ref.read(transactionEditProvider.notifier).showStored(changed);
    }
    final cached = await repository.readCached(userId);
    if (cached != null) state = AsyncData(cached);
    unawaited(drainMobileOutbox(ref).catchError((Object _) => 0));
    return mutationId;
  }

  /// Makes two payments again of an entry of the user and what the bank
  /// reported. Returns the key that joins them, see [answer].
  Future<String?> separate(String expenseId) async {
    final key = await (await _repository).separate(expenseId);
    unawaited(ref.read(serverSavedRowsPullProvider)());
    // What the bank reported counts by itself again, and may be asked about.
    unawaited(refresh());
    return key;
  }
}

/// The list as it is on screen.
@immutable
class BankPaymentReview {
  const BankPaymentReview({required this.items, required this.answers});

  final BankPaymentQuestions items;

  /// What was answered during this visit, by [BankPaymentItem.key].
  final Map<String, String> answers;
}

/// Keeps what is answered in its place until the page is left, so a tap can
/// take it back.
final bankPaymentReviewProvider =
    NotifierProvider.autoDispose<BankPaymentReviewNotifier, BankPaymentReview?>(
      BankPaymentReviewNotifier.new,
    );

class _ReviewAnswer {
  _ReviewAnswer(this.value);

  /// Null for an answer taken back: its question is open again before the
  /// server lists it again.
  final String? value;

  /// The change that carries it, once it is queued.
  String? mutationId;
}

class BankPaymentReviewNotifier
    extends AutoDisposeNotifier<BankPaymentReview?> {
  final _answers = <String, _ReviewAnswer>{};

  /// Built once per visit: a refusal that came between two builds would be
  /// missed.
  @override
  BankPaymentReview? build() {
    ref.listen(appMutationErrorProvider, (_, error) {
      if (error?.feature != bankPaymentAnswerRefusedFeature) return;
      _answers.removeWhere((_, answer) => answer.mutationId == error!.id);
      state = _merge();
    });
    ref.listen(bankPaymentQuestionsProvider, (_, _) => state = _merge());
    return _merge();
  }

  Future<void> answer(String key, String? value) async {
    final answer = _answers[key] = _ReviewAnswer(value);
    try {
      answer.mutationId = await ref
          .read(bankPaymentQuestionsProvider.notifier)
          .answer(key, value, item: stateOrNull?.items.itemOf(key));
    } catch (_) {
      if (_answers[key] == answer) _answers.remove(key);
      rethrow;
    }
  }

  BankPaymentReview? _merge() {
    final open = ref.read(bankPaymentQuestionsProvider).valueOrNull;
    if (open == null) return null;
    final shown = stateOrNull?.items ?? const BankPaymentQuestions();
    List<T> merge<T extends BankPaymentItem>(List<T> shown, List<T> open) {
      final byKey = {for (final item in open) item.key: item};
      return [
        for (final item in shown)
          if (byKey.remove(item.key) case final current?)
            current
          else if (_answers.containsKey(item.key))
            item,
        ...byKey.values,
      ];
    }

    return BankPaymentReview(
      items: BankPaymentQuestions(
        questions: merge(shown.questions, open.questions),
        pairs: merge(shown.pairs, open.pairs),
        transfers: merge(shown.transfers, open.transfers),
        hasUnsorted: open.hasUnsorted,
      ),
      answers: {
        for (final MapEntry(:key, value: answer) in _answers.entries)
          key: ?answer.value,
      },
    );
  }
}
