import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/recurring/data/recurring_read_repository.dart';
import 'package:moneko/features/recurring/domain/models/recurring_suggestion.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';

/// A dismissal is permanent once it is sent, so it waits longer than Undo is
/// on screen (4 seconds), also on a slow phone.
const recurringSuggestionUndoWindow = Duration(seconds: 10);

final recurringSuggestionsProvider =
    AsyncNotifierProvider.family<
      RecurringSuggestionsNotifier,
      List<RecurringSuggestion>,
      RecurringSuggestionScope
    >(RecurringSuggestionsNotifier.new);

/// Suggested series: the last list read, then the server's, both with the
/// answers still queued here applied.
class RecurringSuggestionsNotifier
    extends
        FamilyAsyncNotifier<
          List<RecurringSuggestion>,
          RecurringSuggestionScope
        > {
  bool _isRefreshing = false;
  bool _isOutdated = false;

  Future<RecurringReadRepository> get _repository =>
      ref.read(recurringReadRepositoryProvider.future);

  @override
  Future<List<RecurringSuggestion>> build(RecurringSuggestionScope arg) async {
    ref.watch(recurringReadRefreshSignalProvider);
    final repository = await _repository;
    final cached = await repository.readCachedSuggestions(arg);
    if (cached == null) return repository.fetchSuggestions(arg);
    unawaited(Future<void>(refresh));
    return cached;
  }

  /// Reads once more after the running read, however often it is asked for
  /// meanwhile: the refresh signal comes in bursts.
  Future<void> refresh() async {
    _isOutdated = true;
    if (_isRefreshing) return;
    _isRefreshing = true;
    try {
      final repository = await _repository;
      while (_isOutdated) {
        _isOutdated = false;
        state = AsyncData(await repository.fetchSuggestions(arg));
      }
    } catch (_) {
      // Offline: what was read before stays until the next signal.
    } finally {
      _isRefreshing = false;
    }
  }

  /// Pending until the server has checked the payments again and made the
  /// series.
  Future<void> accept(RecurringSuggestion suggestion) =>
      _answer(suggestion, isAccept: true);

  /// [undoDismissal] takes it back for [recurringSuggestionUndoWindow].
  Future<void> dismiss(RecurringSuggestion suggestion) =>
      _answer(suggestion, isAccept: false);

  Future<void> undoDismissal(RecurringSuggestion suggestion) async {
    final database = await ref.read(localDatabaseProvider.future);
    if (await database.withdrawMutation(_mutationId(suggestion))) {
      await _showQueued();
    }
  }

  /// One answer per suggestion: a second tap replaces the first.
  String _mutationId(RecurringSuggestion suggestion) =>
      'suggestion:${suggestion.id}';

  Future<void> _answer(
    RecurringSuggestion suggestion, {
    required bool isAccept,
  }) async {
    final database = await ref.read(localDatabaseProvider.future);
    await database.enqueueMutation(
      clientMutationId: _mutationId(suggestion),
      entityType: 'recurring_occurrence',
      entityId: suggestion.id,
      operation: 'invoke_function',
      payload: RecurringSuggestionAnswer(
        scope: arg,
        isAccept: isAccept,
        transactionIds: suggestion.transactionIds.toSet(),
      ).toPayload(),
      sendAfter: isAccept
          ? null
          : DateTime.now().add(recurringSuggestionUndoWindow),
    );
    await _showQueued();
    unawaited(drainMobileOutbox(ref).catchError((Object _) => 0));
  }

  Future<void> _showQueued() async {
    final cached = await (await _repository).readCachedSuggestions(arg);
    if (cached != null) state = AsyncData(cached);
  }
}
