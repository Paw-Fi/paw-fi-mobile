import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/providers/expense_activity_provider.dart';

enum ExpenseActivityHaptic { success, warning }

/// Tracks only feedback already observed this session, not transaction state.
class ExpenseActivityHaptics {
  var _outstanding = <String>{};
  var _warned = <String>{};
  var _interrupted = false;

  ExpenseActivityHaptic? update(
    Map<String, ExpenseActivity> activity, {
    required bool initial,
  }) {
    final pending = activity.entries
        .where((entry) => entry.value.status != ExpenseActivityStatus.added)
        .map((entry) => entry.key)
        .toSet();
    final failures = activity.entries
        .where(
          (entry) => switch (entry.value.status) {
            ExpenseActivityStatus.retry ||
            ExpenseActivityStatus.rejected => true,
            _ => false,
          },
        )
        .map((entry) => entry.key)
        .toSet();
    final warning = failures.difference(_warned).isNotEmpty;
    final finished = _outstanding.difference(pending);
    final missingReceipt = finished.any(
      (id) =>
          activity[id]?.status != ExpenseActivityStatus.added ||
          (activity[id]?.saved ?? 0) == 0,
    );
    final success =
        _outstanding.isNotEmpty &&
        pending.isEmpty &&
        !_interrupted &&
        !missingReceipt &&
        finished.any((id) => activity[id]?.showConfirmation == true);

    _warned = {..._warned.intersection(activity.keys.toSet()), ...failures};
    _outstanding = pending;
    _interrupted =
        !initial && pending.isNotEmpty && (_interrupted || missingReceipt);
    if (initial) return null;
    return warning
        ? ExpenseActivityHaptic.warning
        : success
        ? ExpenseActivityHaptic.success
        : null;
  }
}

final expenseActivityHapticsProvider = Provider.autoDispose
    .family<void, String>((ref, userId) {
      final feedback = ExpenseActivityHaptics();
      const channel = OptionalMethodChannel('moneko/expense_haptics');
      ref.listen(expenseActivityProvider(userId), (previous, next) {
        final activity = next.asData?.value;
        if (activity == null || next.isLoading) return;
        final event = feedback.update(
          activity,
          initial: previous?.asData == null || previous!.isLoading,
        );
        if (event == null ||
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed ||
            ref.read(authProvider).uid != userId ||
            ref.read(appLockControllerProvider).shouldBlockApp) {
          return;
        }
        unawaited(channel.invokeMethod<void>(event.name));
      }, fireImmediately: true);
    });
