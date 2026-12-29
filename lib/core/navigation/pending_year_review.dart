import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/year_review/year_review_page.dart';

const pendingYearReviewKey = 'pending_year_review_v1';

/// The Year in Review a link asked for, as its location in the app.
///
/// Stored on the device the moment the link arrives, so sign-in, setup, app
/// lock or a restart cannot lose it. It names a year and no account: whoever
/// is signed in when it opens sees their own year.
class PendingYearReviewNotifier extends Notifier<String?> {
  @override
  String? build() =>
      ref.watch(sharedPreferencesProvider).getString(pendingYearReviewKey);

  Future<void> open(String location) async {
    state = location;
    await ref
        .read(sharedPreferencesProvider)
        .setString(pendingYearReviewKey, location);
  }

  /// Forgets [location], unless another link has arrived since.
  Future<void> finish(String location) async {
    if (state != location) return;
    state = null;
    await ref.read(sharedPreferencesProvider).remove(pendingYearReviewKey);
  }
}

final pendingYearReviewProvider =
    NotifierProvider<PendingYearReviewNotifier, String?>(
      PendingYearReviewNotifier.new,
    );

/// Opens a waiting link as soon as it [canOpen]: somebody is signed in, the app
/// is unlocked and this is not the demo.
void usePendingYearReview(WidgetRef ref, {required bool canOpen}) {
  final context = useContext();
  final link = ref.watch(pendingYearReviewProvider);
  useEffect(() {
    if (link == null || !canOpen) return null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) return;
      unawaited(ref.read(pendingYearReviewProvider.notifier).finish(link));
      YearReviewPage.open(context, link);
    });
    return null;
  }, [link, canOpen]);
}
