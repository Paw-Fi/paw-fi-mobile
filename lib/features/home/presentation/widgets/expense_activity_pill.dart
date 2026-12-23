import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/features/home/data/repositories/expense_activity_transaction_repository.dart';
import 'package:moneko/features/home/presentation/expense_activity_l10n.dart';
import 'package:moneko/features/home/presentation/widgets/pocket_save_review_sheet.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_cancellation_provider.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/providers/expense_activity_provider.dart';
import 'package:moneko/features/home/presentation/widgets/transaction_receipt_image.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/transaction_category_avatar.dart';
import 'package:moneko/shared/widgets/transaction_details_sheet_router.dart';

typedef _Counts = ({
  int processing,
  int attention,
  int added,
  bool confirmation,
});

typedef _AddedTransaction = ({String captureId, ExpenseActivity activity});

typedef _PillState = ({_Counts counts, _AddedTransaction? transaction});

_Counts _counts(Iterable<ExpenseActivity> rows) {
  var processing = 0, attention = 0, added = 0;
  var confirmation = false;
  for (final row in rows) {
    added += row.saved;
    confirmation |= row.showConfirmation;
    if (needsExpenseAttention(row.status)) {
      attention++;
    } else if (row.status != ExpenseActivityStatus.added) {
      processing++;
    }
  }
  return (
    processing: processing,
    attention: attention,
    added: added,
    confirmation: confirmation,
  );
}

_AddedTransaction? _singleAddedTransaction(Map<String, ExpenseActivity> rows) {
  if (rows.length != 1) return null;
  final MapEntry(key: captureId, value: row) = rows.entries.single;
  if (row.status != ExpenseActivityStatus.added ||
      row.saved != 1 ||
      row.transactionId == null ||
      row.transactionIsRecurring) {
    return null;
  }
  return (captureId: captureId, activity: row);
}

String _addedTransactionLabel(
  BuildContext context,
  ExpenseActivity row,
  String fallback,
) {
  final currency = row.currency == null
      ? null
      : canonicalizeCurrencyCode(row.currency!);
  final amount = row.amount != null && currency != null
      ? formatCurrency(row.amount!, currency, context: context)
      : null;
  final label = [
    if (row.title != null) row.title!,
    if (amount != null) amount,
    if (row.space != null) row.space!,
  ].join(' \u00b7 ');
  return label.isEmpty ? fallback : label;
}

/// Opens the transaction an added entry advertises. A save still being
/// written or confirmed is not an error; only a transaction that is gone for
/// the owner is reported as deleted, and the entry then stops advertising it.
Future<void> _openActivityTransaction(
  BuildContext context, {
  required String userId,
  required String captureId,
  required ExpenseActivity activity,
}) async {
  if (activity.transactionId == null) return;
  final container = ProviderScope.containerOf(context, listen: false);
  bool ownsUnlockedActor() =>
      container.read(authProvider).uid == userId &&
      !container.read(appLockControllerProvider).shouldBlockApp;
  if (!context.mounted || !ownsUnlockedActor()) return;
  final opening = container.read(
    expenseActivityOpeningProvider(userId).notifier,
  );
  if (opening.state != null) return;
  opening.state = captureId;
  void finishOpening() {
    if (opening.mounted && opening.state == captureId) opening.state = null;
  }

  try {
    final repository = await container.read(
      expenseActivityTransactionRepositoryProvider.future,
    );
    if (!context.mounted || !ownsUnlockedActor()) return;
    final result = await repository.resolve(
      userId: userId,
      captureId: captureId,
      transactionId: activity.transactionId,
    );
    finishOpening();
    if (!context.mounted || !ownsUnlockedActor()) return;
    final l10n = context.l10n;
    switch (result.status) {
      case ExpenseActivityTransactionStatus.found:
        await showTransactionDetailsSheet(
          context,
          expense: result.entry!,
          recurringTransactionsById: const {},
          contact: container.read(appUserContactProvider),
        );
      case ExpenseActivityTransactionStatus.saving:
        AppToast.info(context, l10n.expenseActivityStillSaving);
      case ExpenseActivityTransactionStatus.unavailable:
        AppToast.warning(context, l10n.expenseNotFoundOrDeleted);
      case ExpenseActivityTransactionStatus.unreachable:
        AppToast.warning(context, l10n.expenseActivityCouldNotOpen);
    }
  } catch (_) {
    if (context.mounted && ownsUnlockedActor()) {
      AppToast.error(context, context.l10n.errorLoadingData);
    }
  } finally {
    finishOpening();
  }
}

class ExpenseActivityPill extends ConsumerWidget {
  const ExpenseActivityPill({
    super.key,
    required this.userId,
    required this.onOpen,
    required this.onAdd,
    required this.onResolve,
  });

  final String userId;
  final VoidCallback onOpen;
  final VoidCallback onAdd;
  final Future<void> Function(String) onResolve;

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    onOpen();
    TransitionRoute<dynamic>? route;
    final result = await MonekoBottomSheet.show<({String? captureId})>(
      context: context,
      title: context.l10n.expenseActivityTitle,
      isScrollControlled: true,
      onCloseWithContext: (ctx) {
        if (ModalRoute.isCurrentOf(ctx) == true) Navigator.of(ctx).pop();
      },
      builder: (ctx) {
        route = ModalRoute.of(ctx);
        return _ActivitySheet(userId: userId);
      },
    );
    if (result == null) return;
    await route?.completed;
    if (!context.mounted || ref.read(authProvider).uid != userId) return;
    final id = result.captureId;
    if (id == null) {
      onAdd();
      return;
    }
    // A save held because its Pocket or its Space refused it: this capture's,
    // or one listed by its own key.
    final review = ref.read(pocketSaveReviewProvider);
    final held =
        await review.findForCapture(id) ??
        await review.find(clientMutationId: id);
    if (!context.mounted || ref.read(authProvider).uid != userId) return;
    if (held != null) {
      await PocketSaveReviewSheet.show(context, held);
    } else {
      await onResolve(id);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final activity = expenseActivityProvider(userId);
    final _PillState state = ref.watch(
      activity.select((async) {
        final rows = async.valueOrNull ?? const <String, ExpenseActivity>{};
        return (
          counts: _counts(rows.values),
          transaction: _singleAddedTransaction(rows),
        );
      }),
    );
    final isOpening = ref.watch(expenseActivityOpeningProvider(userId)) != null;
    final counts = state.counts;
    final addedFallback = l10n.expenseActivityAdded(counts.added);
    final label = counts.attention > 0
        ? l10n.expenseActivityAttention(counts.attention)
        : counts.processing > 0
        ? l10n.expenseActivityProcessing(counts.processing)
        : counts.confirmation
        ? state.transaction == null
              ? addedFallback
              : _addedTransactionLabel(
                  context,
                  state.transaction!.activity,
                  addedFallback,
                )
        : null;
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final icon = counts.attention > 0
        ? Icon(Icons.info_outline, color: colors.primary, size: 15)
        : counts.processing > 0
        ? const _ActivitySpinner()
        : Icon(Icons.check_rounded, color: colors.primary, size: 15);
    return AnimatedSwitcher(
      duration: motion,
      child: label == null
          ? const SizedBox.shrink()
          : Padding(
              key: const ValueKey('expense-activity-pill'),
              padding: const EdgeInsets.only(right: 10),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: (MediaQuery.sizeOf(context).width - 100)
                      .clamp(0, 230)
                      .toDouble(),
                ),
                child: Semantics(
                  liveRegion: true,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(24),
                    onTap: () {
                      final transaction = state.transaction;
                      if (transaction == null) {
                        _open(context, ref);
                        return;
                      }
                      onOpen();
                      _openActivityTransaction(
                        context,
                        userId: userId,
                        captureId: transaction.captureId,
                        activity: transaction.activity,
                      );
                    },
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Align(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: Material(
                          color: colors.cardSurface,
                          shape: StadiumBorder(
                            side: BorderSide(color: colors.controlBorder),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                icon,
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    label,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium
                                        ?.copyWith(color: colors.foreground),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                SizedBox.square(
                                  dimension: 16,
                                  child: AnimatedSwitcher(
                                    duration: motion,
                                    switchInCurve: Curves.easeOut,
                                    switchOutCurve: Curves.easeIn,
                                    child: isOpening
                                        ? const Center(
                                            key: ValueKey('opening'),
                                            child: _ActivitySpinner(),
                                          )
                                        : Icon(
                                            Icons.chevron_right,
                                            key: const ValueKey('chevron'),
                                            size: 16,
                                            color: colors.mutedForeground,
                                          ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

class _ActivitySheet extends ConsumerWidget {
  const _ActivitySheet({required this.userId});
  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(authProvider.select((user) => user.uid)) != userId)
      return const SizedBox.shrink();
    final provider = expenseActivityProvider(userId);
    final ids = ref.watch(
      provider.select((value) => value.valueOrNull?.keys.join(' ')),
    );
    final counts = ref.watch(
      provider.select(
        (value) => _counts(value.valueOrNull?.values ?? const []),
      ),
    );
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final keys = ids == null || ids.isEmpty ? const <String>[] : ids.split(' ');
    final summary = [
      if (counts.processing > 0)
        l10n.expenseActivityProcessing(counts.processing),
      if (counts.added > 0) l10n.expenseActivityAdded(counts.added),
      if (counts.attention > 0) l10n.expenseActivityAttention(counts.attention),
    ].join(' \u00b7 ');
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Text(
              ids == null
                  ? l10n.loading
                  : summary.isEmpty
                  ? l10n.expenseActivityCaughtUp
                  : summary,
              style: TextStyle(color: colors.mutedForeground),
              textAlign: TextAlign.center,
            ),
          ),
          Flexible(
            child: AnimatedSize(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              alignment: Alignment.topCenter,
              child: keys.isEmpty
                  ? const SizedBox.shrink()
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: keys.length,
                      separatorBuilder: (_, __) =>
                          Divider(height: 1, indent: 56, color: colors.border),
                      itemBuilder: (_, index) => _ActivityRow(
                        key: ValueKey(keys[index]),
                        userId: userId,
                        id: keys[index],
                      ),
                    ),
            ),
          ),
          TextButton.icon(
            onPressed: () {
              if (ModalRoute.isCurrentOf(context) == true)
                Navigator.of(context).pop((captureId: null));
            },
            icon: const Icon(Icons.add, size: 18),
            label: Text(l10n.expenseActivityAddAnother),
          ),
        ],
      ),
    );
  }
}

/// Discards an AI input that is waiting or failed (see
/// [AiInputCancellation.discardCapture]); shared by the activity list and the
/// pending rows.
Future<void> discardAiInput(
  BuildContext context,
  WidgetRef ref, {
  required String userId,
  required String captureId,
}) async {
  try {
    await ref
        .read(aiInputCancellationProvider)
        .discardCapture(userId: userId, captureId: captureId);
  } catch (error, stackTrace) {
    if (context.mounted && ref.read(authProvider).uid == userId) {
      AppToast.error(
        context,
        context.l10n.failedToDelete,
        originalError: error,
        stackTrace: stackTrace,
      );
    }
  }
}

class _ActivityRow extends ConsumerWidget {
  const _ActivityRow({super.key, required this.userId, required this.id});
  final String userId;
  final String id;

  Future<void> _discard(BuildContext context, WidgetRef ref) =>
      discardAiInput(context, ref, userId: userId, captureId: id);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final row = ref.watch(
      expenseActivityProvider(userId).select((value) => value.valueOrNull?[id]),
    );
    final isOpening = ref.watch(expenseActivityOpeningProvider(userId)) == id;
    if (row == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final (icon, fallback) = switch (row.source) {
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
    final status = switch (row.status) {
      ExpenseActivityStatus.queued => l10n.expenseActivityQueued,
      ExpenseActivityStatus.analyzing =>
        row.source == ExpenseActivitySource.receipt
            ? l10n.analyzingReceipt
            : l10n.analyzingExpense,
      ExpenseActivityStatus.saving => l10n.saving,
      ExpenseActivityStatus.offline => l10n.aiInputSavedForLater,
      ExpenseActivityStatus.review => l10n.expenseActivityAttention(1),
      ExpenseActivityStatus.retry => l10n.failedToAnalyze,
      ExpenseActivityStatus.rejected => l10n.expenseActivitySaveFailed,
      ExpenseActivityStatus.added => l10n.expenseActivityAdded(row.saved),
    };
    final currency = row.currency == null
        ? null
        : canonicalizeCurrencyCode(row.currency!);
    final details = [
      status,
      if (row.status == ExpenseActivityStatus.rejected && row.saved > 0)
        l10n.expenseActivityAdded(row.saved),
      if (row.amount != null && currency != null)
        formatCurrency(row.amount!, currency, context: context),
    ].join(' \u00b7 ');
    final sourceIcon = Icon(icon, color: colors.mutedForeground);
    final resolveButton = IconButton(
      tooltip: row.status == ExpenseActivityStatus.retry
          ? l10n.retry
          : l10n.viewDetails,
      icon: Icon(
        row.status == ExpenseActivityStatus.retry
            ? Icons.refresh
            : Icons.chevron_right,
      ),
      onPressed: () {
        if (ref.read(aiInputResumeControllerProvider).isActive) return;
        if (ModalRoute.isCurrentOf(context) == true)
          Navigator.of(context).pop((captureId: id));
      },
    );
    const thumbnailSize = 36.0;
    final transactionVisual = row.transactionVisual;
    final fallbackLeading = row.imagePath == null && row.imageUrl == null
        ? sourceIcon
        : ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox.square(
              dimension: thumbnailSize,
              child: TransactionReceiptImage(
                localImagePath: row.imagePath,
                imageUrl: row.imageUrl,
                fit: BoxFit.cover,
                cacheWidth:
                    (thumbnailSize * MediaQuery.devicePixelRatioOf(context))
                        .ceil(),
                placeholder: (_) => Center(child: sourceIcon),
                unavailable: (_) => Center(child: sourceIcon),
              ),
            ),
          );
    final canOpenTransaction =
        row.status == ExpenseActivityStatus.added &&
        row.saved == 1 &&
        row.transactionId != null &&
        !row.transactionIsRecurring;
    return ListTile(
      onTap: canOpenTransaction
          ? () => _openActivityTransaction(
              context,
              userId: userId,
              captureId: id,
              activity: row,
            )
          : null,
      leading: transactionVisual == null
          ? fallbackLeading
          : TransactionCategoryAvatar(
              category: transactionVisual.category ?? 'other',
              categoryIconKey: transactionVisual.categoryIconKey,
              merchantId: transactionVisual.merchantId,
              merchantDomain: transactionVisual.merchantDomain,
              merchantLogoUrl: transactionVisual.merchantLogoUrl,
              merchantStructuredName: transactionVisual.merchantStructuredName,
              merchantName: transactionVisual.merchant,
              useCustomCategoryStyleOverrides:
                  transactionVisual.householdId?.trim().isEmpty ?? true,
            ),
      title: Text(
        row.title ?? fallback,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(details),
      trailing: switch (row.status) {
        ExpenseActivityStatus.review => resolveButton,
        ExpenseActivityStatus.retry => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            resolveButton,
            if (row.canDiscard)
              IconButton(
                tooltip: l10n.remove,
                icon: Icon(Icons.close, color: colors.destructive),
                onPressed: () => _discard(context, ref),
              ),
          ],
        ),
        ExpenseActivityStatus.rejected => IconButton(
          tooltip: l10n.dismiss,
          icon: Icon(Icons.close, color: colors.destructive),
          onPressed: () async {
            final repository = await ref.read(
              aiInputCaptureRepositoryProvider.future,
            );
            if (context.mounted && ref.read(authProvider).uid == userId) {
              repository.database.dismissSettledAiExpenseActivity(userId, id);
            }
          },
        ),
        ExpenseActivityStatus.added => AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          child: isOpening
              ? const _ActivitySpinner(key: ValueKey('opening'))
              : Icon(
                  Icons.check_rounded,
                  key: const ValueKey('added'),
                  color: colors.primary,
                ),
        ),
        ExpenseActivityStatus.offline || ExpenseActivityStatus.queued => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              row.status == ExpenseActivityStatus.offline
                  ? Icons.cloud_off_outlined
                  : Icons.schedule,
              color: colors.mutedForeground,
            ),
            if (row.canDiscard)
              IconButton(
                tooltip: l10n.remove,
                icon: Icon(Icons.close, color: colors.destructive),
                onPressed: () => _discard(context, ref),
              ),
          ],
        ),
        _ => const _ActivitySpinner(),
      },
    );
  }
}

class _ActivitySpinner extends StatelessWidget {
  const _ActivitySpinner({super.key});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return MediaQuery.disableAnimationsOf(context)
        ? Icon(Icons.schedule, size: 14, color: color)
        : SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: color),
          );
  }
}
