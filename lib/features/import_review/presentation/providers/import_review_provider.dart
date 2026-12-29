import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/locale_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/import_review/data/import_review_repository.dart';
import 'package:moneko/features/import_review/domain/import_review_models.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final importReviewRepositoryProvider = Provider<ImportReviewRepository>(
  (ref) => SupabaseImportReviewRepository(Supabase.instance.client),
);

final importReviewLaunchProvider = Provider<ImportReviewLaunch>(
  (ref) => throw StateError('Import review launch is not configured'),
);

final importReviewProvider =
    AsyncNotifierProvider.autoDispose<ImportReviewNotifier, ImportReview>(
      ImportReviewNotifier.new,
      dependencies: [importReviewLaunchProvider],
    );

class ImportReviewLaunch {
  const ImportReviewLaunch({required this.reviewId, required this.token});

  final String reviewId;

  /// The secret of the email link; null when the owner comes from inside the
  /// app.
  final String? token;
}

class ImportReviewNotifier extends AutoDisposeAsyncNotifier<ImportReview> {
  late ImportReviewLaunch _launch;
  late Future<void> Function() _pullSavedRows;
  var _isDisposed = false;

  @override
  Future<ImportReview> build() {
    _launch = ref.watch(importReviewLaunchProvider);
    _pullSavedRows = ref.watch(serverSavedRowsPullProvider);
    ref.onDispose(() => _isDisposed = true);
    return _inspectUntilSettled();
  }

  /// Loads a review again whose first load failed.
  Future<void> reload() async {
    state = const AsyncLoading();
    final review = await AsyncValue.guard(_inspectUntilSettled);
    if (!_isDisposed) state = review;
  }

  Future<void> submit(
    Map<String, List<String>?> selections, {
    String? destinationId,
  }) async {
    final review = state.valueOrNull;
    if (review == null || review.isSubmitting) return;
    state = AsyncData(
      review.copyWith(isSubmitting: true, clearSubmissionError: true),
    );
    try {
      final result = await ref
          .read(importReviewRepositoryProvider)
          .submit(
            reviewId: _launch.reviewId,
            token: _launch.token,
            version: review.version,
            selections: selections,
            destinationId: destinationId,
          );
      if (result.status != 'processing') {
        _showSavedRows(result);
        state = AsyncData(result);
        return;
      }
      final inspected = await _inspectUntilSettled();
      if (!_isDisposed) state = AsyncData(inspected);
    } catch (_) {
      if (_isDisposed) return;
      state = AsyncData(
        review.copyWith(
          submissionError:
              currentAppLocalizations().importReviewConfirmFailed,
        ),
      );
    }
  }

  Future<ImportReview> _inspectUntilSettled() async {
    var inspected = await ref
        .read(importReviewRepositoryProvider)
        .inspect(reviewId: _launch.reviewId, token: _launch.token);
    while (!_isDisposed && inspected.status == 'processing') {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      if (_isDisposed) return inspected;
      inspected = await ref
          .read(importReviewRepositoryProvider)
          .inspect(reviewId: _launch.reviewId, token: _launch.token);
    }
    _showSavedRows(inspected);
    return inspected;
  }

  /// The rows a review saved are on the server only: the lists get them now, as
  /// on Desktop, not with the next sync.
  void _showSavedRows(ImportReview review) {
    if (review.status == 'completed' || review.status == 'failed') {
      unawaited(_pullSavedRows());
    }
  }
}
