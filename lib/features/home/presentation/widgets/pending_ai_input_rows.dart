import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/providers/expense_activity_provider.dart';
import 'package:moneko/features/home/presentation/widgets/expense_activity_pill.dart';
import 'package:moneko/features/home/presentation/widgets/home_ai_fab.dart';
import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the string in translations.json is exported to the
/// localization catalogs.
extension PendingAiInputL10nX on AppLocalizations {
  String get aiInputWaitingToAnalyze => 'Waiting to analyze';
  String get aiInputBusyWithAnotherInput =>
      'Another input is being analyzed. This one will follow.';
}

typedef PendingAiInput = ({String captureId, ExpenseActivity activity});

/// AI inputs that have no transactions yet: still waiting for analysis (for
/// example held while offline), being analysed, or waiting for the user.
/// Shown where entries are listed so a held input is not entered again.
final pendingAiInputsActivityProvider =
    Provider.autoDispose<List<PendingAiInput>>((ref) {
      final String userId;
      try {
        userId = ref.watch(authProvider.select((user) => user.uid));
      } catch (_) {
        // No usable session yet: nothing of this user's can be pending.
        return const [];
      }
      if (userId.isEmpty) return const [];
      final activity = ref.watch(expenseActivityProvider(userId)).valueOrNull;
      if (activity == null) return const [];
      // Offline, the activity also says "saved for later" for an input that
      // is already analysed or handed off. Its transactions show it (or are
      // about to), so only inputs with nothing to save yet are listed here.
      return [
        for (final entry in activity.entries)
          if (entry.value.awaitingAnalysis &&
              switch (entry.value.status) {
                ExpenseActivityStatus.queued ||
                ExpenseActivityStatus.offline ||
                ExpenseActivityStatus.analyzing ||
                ExpenseActivityStatus.retry ||
                ExpenseActivityStatus.review => true,
                _ => false,
              })
            (captureId: entry.key, activity: entry.value),
      ];
    });

/// Rows for [pendingAiInputsActivityProvider]. Rows grow and shrink in place
/// so the list below does not jump when an input is held or resolved.
class PendingAiInputRows extends ConsumerWidget {
  const PendingAiInputRows({super.key, this.padding = EdgeInsets.zero});

  final EdgeInsetsGeometry padding;

  static const _duration = Duration(milliseconds: 250);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(pendingAiInputsActivityProvider);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedSize(
      duration: reduceMotion ? Duration.zero : _duration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: pending.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: padding,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final item in pending)
                    _PendingAiInputRow(
                      key: ValueKey('pending-ai-input-${item.captureId}'),
                      captureId: item.captureId,
                      activity: item.activity,
                    ),
                ],
              ),
            ),
    );
  }
}

class _PendingAiInputRow extends ConsumerWidget {
  const _PendingAiInputRow({
    super.key,
    required this.captureId,
    required this.activity,
  });

  final String captureId;
  final ExpenseActivity activity;

  /// Opens the input, or says why it cannot run now: it is offline with
  /// nothing to review, or another input is being analysed.
  void _open(BuildContext context, WidgetRef ref) {
    final activeId = ref.read(aiInputResumeControllerProvider).activeId;
    if (activity.status == ExpenseActivityStatus.offline) {
      AppToast.info(context, context.l10n.aiInputSavedForLater);
      return;
    }
    if (activeId != null && activeId != captureId) {
      AppToast.info(context, context.l10n.aiInputBusyWithAnotherInput);
      return;
    }
    unawaited(
      resumePendingAiInputs(
        context,
        ref,
        captureId: captureId,
      ).catchError((Object _) {}),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final (sourceIcon, fallbackTitle) = switch (activity.source) {
      ExpenseActivitySource.receipt => (
        Icons.receipt_long_outlined,
        l10n.expenseActivityReceipt,
      ),
      ExpenseActivitySource.audio => (
        Icons.mic_none,
        l10n.expenseActivityVoice,
      ),
      ExpenseActivitySource.file => (Icons.description_outlined, l10n.files),
      ExpenseActivitySource.text => (
        Icons.notes_rounded,
        l10n.expenseActivityTitle,
      ),
    };
    final status = switch (activity.status) {
      ExpenseActivityStatus.analyzing =>
        activity.source == ExpenseActivitySource.receipt
            ? l10n.analyzingReceipt
            : l10n.analyzingExpense,
      ExpenseActivityStatus.review => l10n.expenseActivityAttention(1),
      ExpenseActivityStatus.retry => l10n.failedToAnalyze,
      _ => l10n.aiInputWaitingToAnalyze,
    };
    final needsUser =
        activity.status == ExpenseActivityStatus.review ||
        activity.status == ExpenseActivityStatus.retry;
    final statusColor = needsUser ? colors.warning : colors.mutedForeground;
    final space = activity.space;
    final Widget trailing = switch (activity.status) {
      ExpenseActivityStatus.analyzing =>
        reduceMotion
            ? Icon(Icons.schedule, size: 18, color: colors.primary)
            : SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.primary,
                ),
              ),
      ExpenseActivityStatus.offline => Icon(
        Icons.cloud_off_outlined,
        size: 18,
        color: colors.mutedForeground,
      ),
      ExpenseActivityStatus.retry => Icon(
        Icons.refresh,
        size: 18,
        color: colors.warning,
      ),
      ExpenseActivityStatus.review => Icon(
        Icons.chevron_right,
        size: 18,
        color: colors.warning,
      ),
      _ => Icon(Icons.schedule, size: 18, color: colors.mutedForeground),
    };
    final userId = ref.read(authProvider).uid;
    void discard() => unawaited(
      discardAiInput(context, ref, userId: userId, captureId: captureId),
    );
    final canOpen = activity.status != ExpenseActivityStatus.analyzing;
    return Semantics(
      container: true,
      label: '${activity.title ?? fallbackTitle}, $status',
      // Its children are excluded, so the row itself carries their actions.
      excludeSemantics: true,
      button: canOpen,
      onTap: canOpen ? () => _open(context, ref) : null,
      customSemanticsActions: activity.canDiscard
          ? {CustomSemanticsAction(label: l10n.remove): discard}
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Material(
          type: MaterialType.transparency,
          child: ListTile(
            dense: true,
            minVerticalPadding: 6,
            contentPadding: EdgeInsets.zero,
            onTap: canOpen ? () => _open(context, ref) : null,
            leading: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: colors.muted,
                shape: BoxShape.circle,
              ),
              child: Icon(sourceIcon, size: 20, color: colors.mutedForeground),
            ),
            title: Text(
              activity.title ?? fallbackTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: colors.foreground,
              ),
            ),
            subtitle: AnimatedSwitcher(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              layoutBuilder: (current, previous) => Stack(
                alignment: AlignmentDirectional.centerStart,
                children: [...previous, if (current != null) current],
              ),
              child: Text(
                space == null ? status : '$status · $space',
                key: ValueKey(status),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: statusColor),
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedSwitcher(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 200),
                  child: KeyedSubtree(
                    key: ValueKey(activity.status),
                    child: trailing,
                  ),
                ),
                // Removing a waiting input reuses the activity list's action.
                AnimatedSize(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 200),
                  child: activity.canDiscard
                      ? IconButton(
                          tooltip: l10n.remove,
                          visualDensity: VisualDensity.compact,
                          icon: Icon(
                            Icons.close,
                            size: 18,
                            color: colors.destructive,
                          ),
                          onPressed: discard,
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
