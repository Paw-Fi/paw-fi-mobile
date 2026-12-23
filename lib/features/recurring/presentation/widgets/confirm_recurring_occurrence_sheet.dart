import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/widget_text_styles.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/ui/widgets/transaction_date_picker.dart';
import 'package:moneko/core/ui/widgets/transaction_selection_sheet.dart';
import 'package:moneko/core/utils/date_formatter.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/households/presentation/providers/space_transaction_permissions_provider.dart';
import 'package:moneko/features/recurring/presentation/utils/recurring_occurrence_schedule.dart';
import 'package:moneko/features/recurring/presentation/widgets/bulk_confirm_past_occurrences_sheet.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:moneko/shared/widgets/moneko_disclosure_row.dart';
import 'package:moneko/shared/widgets/moneko_input.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:moneko/shared/widgets/merchant_logo.dart';
import 'package:skeletonizer/skeletonizer.dart';

void _closeOccurrenceSheet(BuildContext sheetContext) {
  if (ModalRoute.of(sheetContext)?.isCurrent != true) return;
  Navigator.of(sheetContext).pop<void>();
}

/// Opens the single confirmation flow used by every recurring occurrence CTA.
Future<void> showConfirmRecurringOccurrenceSheet({
  required BuildContext context,
  required RecurringTransaction recurringTransaction,
  required DateTime scheduledOccurrenceDate,
  RecurringOccurrenceTimelineItem? existingOccurrence,
  bool allowNextPreconfirmation = false,
}) {
  if (existingOccurrence == null &&
      (recurringTransaction.recurrenceRule?.hasDatedTerms == true ||
          recurringTransaction.recurrenceRule?.isReminder == true)) {
    final userId = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(authProvider).uid;
    return showConfirmRecurringOccurrenceSheetById(
      context: context,
      userId: userId,
      recurringId: recurringTransaction.id,
      scheduledOccurrenceDate: scheduledOccurrenceDate,
    );
  }
  final isEditing = existingOccurrence?.isConfirmed == true;
  final isReminder =
      existingOccurrence?.isReminderCompleted == true ||
      recurringTransaction.recurrenceRule?.isReminder == true;
  return MonekoBottomSheet.show<void>(
    context: context,
    title: isReminder
        ? context.l10n.reminder
        : isEditing
        ? context.l10n.editPayment
        : context.l10n.confirmPayment,
    isScrollControlled: true,
    onCloseWithContext: _closeOccurrenceSheet,
    builder: (_) => _ConfirmRecurringOccurrenceForm(
      recurringTransaction: recurringTransaction,
      scheduledOccurrenceDate: scheduledOccurrenceDate,
      existingOccurrence: existingOccurrence,
      allowNextPreconfirmation: allowNextPreconfirmation,
    ),
  );
}

/// A notification carries occurrence identity, not a possibly stale template.
Future<void> showConfirmRecurringOccurrenceSheetById({
  required BuildContext context,
  required String userId,
  required String recurringId,
  required DateTime scheduledOccurrenceDate,
}) {
  ProviderScope.containerOf(context, listen: false).invalidate(
    recurringOccurrenceHistoryProvider(
      RecurringOccurrenceHistoryQuery(
        userId: userId,
        recurringId: recurringId,
        beforeScheduledDate: DateTime(
          scheduledOccurrenceDate.year,
          scheduledOccurrenceDate.month,
          scheduledOccurrenceDate.day + 1,
        ),
        pageSize: 1,
      ),
    ),
  );
  return MonekoBottomSheet.show<void>(
    context: context,
    title: context.l10n.confirmPayment,
    isScrollControlled: true,
    onCloseWithContext: _closeOccurrenceSheet,
    builder: (_) => _NotificationRecurringSeries(
      userId: userId,
      recurringId: recurringId,
      scheduledOccurrenceDate: scheduledOccurrenceDate,
    ),
  );
}

class _NotificationRecurringSeries extends ConsumerWidget {
  const _NotificationRecurringSeries({
    required this.userId,
    required this.recurringId,
    required this.scheduledOccurrenceDate,
  });

  final String userId;
  final String recurringId;
  final DateTime scheduledOccurrenceDate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = RecurringSeriesDetailQuery(
      userId: userId,
      recurringId: recurringId,
    );
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: ref
          .watch(recurringSeriesDetailProvider(query))
          .when(
            skipLoadingOnReload: true,
            data: (transaction) => _NotificationRecurringOccurrence(
              transaction: transaction,
              userId: userId,
              scheduledOccurrenceDate: scheduledOccurrenceDate,
            ),
            loading: () => const _RecurringOccurrenceEditorSkeleton(),
            error: (_, __) => Padding(
              padding: const EdgeInsets.all(24),
              child: PrimaryAdaptiveButton(
                onPressed: () =>
                    ref.invalidate(recurringSeriesDetailProvider(query)),
                child: Text(context.l10n.retry),
              ),
            ),
          ),
    );
  }
}

class _NotificationRecurringOccurrence extends ConsumerWidget {
  const _NotificationRecurringOccurrence({
    required this.transaction,
    required this.userId,
    required this.scheduledOccurrenceDate,
  });

  final RecurringTransaction transaction;
  final String userId;
  final DateTime scheduledOccurrenceDate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final historyQuery = RecurringOccurrenceHistoryQuery(
      userId: userId,
      recurringId: transaction.id,
      beforeScheduledDate: DateTime(
        scheduledOccurrenceDate.year,
        scheduledOccurrenceDate.month,
        scheduledOccurrenceDate.day + 1,
      ),
      pageSize: 1,
    );
    final materializationQuery = RecurringOccurrenceMaterializationQuery(
      userId: userId,
      householdId: transaction.householdId,
      recurringId: transaction.id,
      scheduledOccurrenceDate: scheduledOccurrenceDate,
    );
    final history = ref.watch(recurringOccurrenceHistoryProvider(historyQuery));
    final materialized = ref.watch(
      recurringOccurrenceMaterializedProvider(materializationQuery),
    );
    Widget content;
    if ((history.hasError && !history.hasValue) ||
        (materialized.hasError && !materialized.hasValue)) {
      content = Padding(
        key: const ValueKey('notification-occurrence-error'),
        padding: const EdgeInsets.all(24),
        child: PrimaryAdaptiveButton(
          onPressed: () {
            ref.invalidate(recurringOccurrenceHistoryProvider(historyQuery));
            ref.invalidate(
              recurringOccurrenceMaterializedProvider(materializationQuery),
            );
          },
          child: Text(context.l10n.retry),
        ),
      );
    } else if (!history.hasValue || !materialized.hasValue) {
      content = const _RecurringOccurrenceEditorSkeleton(
        key: ValueKey('notification-occurrence-loading'),
      );
    } else {
      final matching = history.requireValue.items.where(
        (item) =>
            formatDateOnlyYmd(item.scheduledOccurrenceDate) ==
            formatDateOnlyYmd(scheduledOccurrenceDate),
      );
      final occurrence = matching.isEmpty ? null : matching.first;
      if (materialized.requireValue ||
          occurrence?.status != 'pending' ||
          (transaction.recurrenceRule?.hasDatedTerms == true &&
              occurrence?.effectiveReminder == null)) {
        content = Padding(
          key: const ValueKey('notification-occurrence-resolved'),
          padding: const EdgeInsets.all(24),
          child: Text(context.l10n.recurringOccurrenceNotAvailable),
        );
      } else {
        final isRevalidating =
            history.hasError ||
            history.isLoading ||
            history.requireValue.isRefreshing;
        content = Column(
          key: ValueKey('notification-occurrence-${transaction.id}'),
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 3,
              child: isRevalidating && !history.hasError
                  ? const LinearProgressIndicator()
                  : null,
            ),
            Flexible(
              child: ExcludeFocus(
                excluding: isRevalidating,
                child: AbsorbPointer(
                  key: const ValueKey('notification-occurrence-revalidation'),
                  absorbing: isRevalidating,
                  child: _ConfirmRecurringOccurrenceForm(
                    recurringTransaction: occurrence?.effectiveReminder == null
                        ? transaction
                        : transaction.copyWith(
                            amount: (occurrence!.amountCents ?? 0) / 100,
                            currency: occurrence.currency,
                            category: occurrence.effectiveCategory,
                            merchant: occurrence.effectiveMerchant ?? '',
                            accountId: occurrence.effectiveAccountId,
                            clearAccountId:
                                occurrence.effectiveAccountId == null,
                            description: occurrence.effectiveNotes ?? '',
                            recurrenceRule: transaction.recurrenceRule
                                ?.copyWith(
                                  isReminder: occurrence.effectiveReminder,
                                  reminderEnabled: transaction.recurrenceRule
                                      ?.termsOn(scheduledOccurrenceDate)
                                      ?.rule
                                      .reminderEnabled,
                                  reminderValue: transaction.recurrenceRule
                                      ?.termsOn(scheduledOccurrenceDate)
                                      ?.rule
                                      .reminderValue,
                                  reminderUnit: transaction.recurrenceRule
                                      ?.termsOn(scheduledOccurrenceDate)
                                      ?.rule
                                      .reminderUnit,
                                ),
                          ),
                    scheduledOccurrenceDate: scheduledOccurrenceDate,
                    allowNextPreconfirmation: isNextFutureRecurringOccurrence(
                      transaction: transaction,
                      scheduledOccurrenceDate: scheduledOccurrenceDate,
                      userNow: effectiveNow(
                        preferredTimezone: ref.watch(
                          appPreferredTimezoneProvider,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (history.hasError)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: PrimaryAdaptiveButton(
                  isExpanded: false,
                  onPressed: () => ref.invalidate(
                    recurringOccurrenceHistoryProvider(historyQuery),
                  ),
                  child: Text(context.l10n.retry),
                ),
              ),
          ],
        );
      }
    }
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        child: content,
      ),
    );
  }
}

Future<void> showLazyRecurringOccurrenceSheet({
  required BuildContext context,
  required RecurringTransaction recurringTransaction,
  required RecurringOccurrenceTimelineItem occurrence,
}) {
  final occurrenceId = occurrence.occurrenceId;
  // Reminder history carries its own edit revision and completion data. Use
  // that snapshot when available so this nonfinancial editor can open offline.
  final requiresDetail =
      occurrence.isConfirmed ||
      (occurrence.isReminderCompleted && occurrence.updatedAt == null);
  if (!requiresDetail || occurrenceId == null) {
    return showConfirmRecurringOccurrenceSheet(
      context: context,
      recurringTransaction: recurringTransaction,
      scheduledOccurrenceDate: occurrence.scheduledOccurrenceDate,
      existingOccurrence: occurrence,
    );
  }
  return MonekoBottomSheet.show<void>(
    context: context,
    title: occurrence.isReminderCompleted
        ? context.l10n.reminder
        : context.l10n.editPayment,
    isScrollControlled: true,
    onCloseWithContext: _closeOccurrenceSheet,
    builder: (_) => _LazyRecurringOccurrenceEditor(
      recurringTransaction: recurringTransaction,
      occurrenceId: occurrenceId,
    ),
  );
}

class _LazyRecurringOccurrenceEditor extends ConsumerWidget {
  const _LazyRecurringOccurrenceEditor({
    required this.recurringTransaction,
    required this.occurrenceId,
  });

  final RecurringTransaction recurringTransaction;
  final String occurrenceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userId = ref.watch(authProvider).uid;
    final query = RecurringOccurrenceDetailQuery(
      userId: userId,
      occurrenceId: occurrenceId,
    );
    final detail = ref.watch(recurringOccurrenceDetailProvider(query));
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: detail.when(
        data: (value) {
          final transaction = value.transaction;
          final actual = transaction == null
              ? null
              : ExpenseEntry.fromJson(transaction);
          return _ConfirmRecurringOccurrenceForm(
            key: ValueKey(value.occurrence.id),
            recurringTransaction: recurringTransaction.copyWith(
              currency: actual?.currency,
              merchant: actual?.merchant,
              recurrenceRule: recurringTransaction.recurrenceRule?.copyWith(
                isReminder: switch (value.occurrence.status) {
                  'confirmed' => false,
                  'completed_no_transaction' => true,
                  _ => value.occurrence.effectiveReminder,
                },
              ),
            ),
            scheduledOccurrenceDate: value.occurrence.scheduledOccurrenceDate,
            existingOccurrence: RecurringOccurrenceTimelineItem(
              occurrenceId: value.occurrence.id,
              scheduledOccurrenceDate: value.occurrence.scheduledOccurrenceDate,
              status: value.occurrence.status,
              actualTransaction: actual,
              paidDate: value.occurrence.paidDate,
              completionDate: value.occurrence.completionDate,
              completionNotes: value.occurrence.completionNotes,
              updatedAt: value.occurrence.updatedAt,
              amountCents: value.occurrence.amountCents,
              currency: value.occurrence.currency,
              confirmedAt: value.occurrence.confirmedAt,
              confirmationSource: value.occurrence.confirmationSource,
              isSettlementLocked: value.isSettlementLocked,
              wasSkippedBeforeConfirmation:
                  value.occurrence.wasSkippedBeforeConfirmation,
            ),
          );
        },
        loading: () => const _RecurringOccurrenceEditorSkeleton(
          key: ValueKey('recurring-occurrence-detail-loading'),
        ),
        error: (_, __) => Center(
          key: const ValueKey('recurring-occurrence-detail-error'),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: PrimaryAdaptiveButton(
              isExpanded: false,
              onPressed: () =>
                  ref.invalidate(recurringOccurrenceDetailProvider(query)),
              child: Text(context.l10n.retry),
            ),
          ),
        ),
      ),
    );
  }
}

class _RecurringOccurrenceEditorSkeleton extends StatelessWidget {
  const _RecurringOccurrenceEditorSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Skeletonizer(
      enabled: true,
      effect: ShimmerEffect(
        baseColor: colorScheme.skeletonBase,
        highlightColor: colorScheme.skeletonHighlight,
      ),
      child: const Padding(
        padding: EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Bone(height: 52),
            SizedBox(height: 12),
            Bone(height: 52),
            SizedBox(height: 12),
            Bone(height: 52),
            SizedBox(height: 20),
            Bone(height: 48),
          ],
        ),
      ),
    );
  }
}

class _ConfirmRecurringOccurrenceForm extends ConsumerStatefulWidget {
  const _ConfirmRecurringOccurrenceForm({
    super.key,
    required this.recurringTransaction,
    required this.scheduledOccurrenceDate,
    this.existingOccurrence,
    this.allowNextPreconfirmation = false,
  });

  final RecurringTransaction recurringTransaction;
  final DateTime scheduledOccurrenceDate;
  final RecurringOccurrenceTimelineItem? existingOccurrence;
  final bool allowNextPreconfirmation;

  @override
  ConsumerState<_ConfirmRecurringOccurrenceForm> createState() =>
      _ConfirmRecurringOccurrenceFormState();
}

class _ConfirmRecurringOccurrenceFormState
    extends ConsumerState<_ConfirmRecurringOccurrenceForm> {
  late final TextEditingController _amountController;
  late final TextEditingController _notesController;
  late DateTime _paidDate;
  bool _hasEditedPaidDate = false;
  String? _accountId;
  // The user chose "No wallet".
  bool _clearsWallet = false;
  bool _updateFutureAmount = false;
  bool _isSubmitting = false;
  String? _error;

  bool get _isEditing =>
      widget.existingOccurrence?.isConfirmed == true ||
      widget.existingOccurrence?.isReminderCompleted == true;
  bool get _isReminder =>
      widget.existingOccurrence?.isReminderCompleted == true ||
      widget.recurringTransaction.recurrenceRule?.isReminder == true;
  // A new future amount changes another member's Space series: only its
  // creator, the Space owner or an admin. Unknown while the role loads: the
  // option stays and the server decides.
  bool _futureAmountRefused = false;
  bool get _canUpdateFutureAmount =>
      !_isReminder &&
      !_futureAmountRefused &&
      widget.recurringTransaction.recurrenceRule?.hasDatedTerms != true;
  // A payment opened without its occurrence record carries no settlement flag;
  // it is read separately and may arrive after the sheet opens.
  bool _isLockedByServer = false;
  bool get _isSettlementLocked =>
      _isLockedByServer ||
      widget.existingOccurrence?.isSettlementLocked == true;
  bool get _isSharedConfirmedOccurrence =>
      _isEditing &&
      (widget.existingOccurrence?.actualTransaction?.splitGroupId
                  ?.trim()
                  .isNotEmpty ==
              true ||
          widget.recurringTransaction.splitGroupId?.trim().isNotEmpty == true);
  bool get _isAmountLocked =>
      _isSettlementLocked || _isSharedConfirmedOccurrence;
  // Merchant identity belongs to the recurring template, not the occurrence.
  String get _merchant => widget.recurringTransaction.merchant ?? '';

  @override
  void initState() {
    super.initState();
    final existing = widget.existingOccurrence;
    _amountController = TextEditingController(
      text: existing?.amountCents != null
          ? (existing!.amountCents! / 100).toStringAsFixed(2)
          : widget.recurringTransaction.amount.toStringAsFixed(2),
    );
    _notesController = TextEditingController(
      text:
          (existing?.isReminderCompleted == true
              ? existing?.completionNotes ?? ''
              : null) ??
          existing?.actualTransaction?.rawText ??
          widget.recurringTransaction.description ??
          '',
    );
    _paidDate = _initialPaidDate();
    _accountId = existing?.actualTransaction != null
        ? existing!.actualTransaction!.walletId
        : widget.recurringTransaction.accountId;
  }

  DateTime _initialPaidDate() {
    final existing = widget.existingOccurrence;
    final today = effectiveToday(
      preferredTimezone: ref.read(appPreferredTimezoneProvider),
    );
    return existing?.completionDate ??
        existing?.paidDate ??
        (widget.allowNextPreconfirmation
            ? widget.scheduledOccurrenceDate
            : widget.scheduledOccurrenceDate.isAfter(today)
            ? today
            : widget.scheduledOccurrenceDate);
  }

  @override
  void dispose() {
    _amountController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  int? get _amountCents {
    if (widget.recurringTransaction.recurrenceRule?.isReminder == true) {
      return 0;
    }
    final normalized = _amountController.text.trim().replaceAll(',', '.');
    final amount = double.tryParse(normalized);
    if (amount == null || amount <= 0) return null;
    return (amount * 100).round();
  }

  Future<void> _submit() async {
    if (widget.existingOccurrence?.isReminderCompleted == true) {
      await _reviseReminder(undo: false);
      return;
    }
    final amountCents = _amountCents;
    final userId = ref.read(authProvider).uid;
    final today = effectiveToday(
      preferredTimezone: ref.read(appPreferredTimezoneProvider),
    );
    final userNow = effectiveNow(
      preferredTimezone: ref.read(appPreferredTimezoneProvider),
    );
    final isNextPreconfirmation =
        widget.allowNextPreconfirmation &&
        isNextFutureRecurringOccurrence(
          transaction: widget.recurringTransaction,
          scheduledOccurrenceDate: widget.scheduledOccurrenceDate,
          userNow: userNow,
        );
    if (!_isEditing && !widget.recurringTransaction.isManuallyConfirmable) {
      setState(() => _error = context.l10n.recurringOccurrenceNotAvailable);
      return;
    }
    if (!_isAmountLocked && amountCents == null) {
      setState(() => _error = context.l10n.recurringOccurrenceEnterAmount);
      return;
    }
    if (!_isEditing &&
        !isNextPreconfirmation &&
        !canConfirmOccurrenceAt(
          widget.recurringTransaction,
          widget.scheduledOccurrenceDate,
          userNow,
        )) {
      setState(() => _error = context.l10n.recurringOccurrenceNotAvailable);
      return;
    }
    // A saved payment keeps its wallet, archived or not.
    final keepsWallet =
        _isEditing &&
        _accountId != null &&
        _accountId == widget.existingOccurrence?.actualTransaction?.walletId;
    if (!_isSettlementLocked &&
        !keepsWallet &&
        widget.recurringTransaction.recurrenceRule?.isReminder != true) {
      final walletsAsync = ref.read(
        walletsByCurrencyStateProvider(
          WalletsCurrencyQuery(
            householdId: widget.recurringTransaction.householdId,
            currency: widget.recurringTransaction.currency,
          ),
        ),
      );
      final loadedWallets = walletsAsync.valueOrNull;
      if (loadedWallets == null) {
        setState(
          () => _error = walletsAsync.hasError
              ? context.l10n.recurringOccurrenceUnableToLoadWallets
              : context.l10n.recurringOccurrenceWalletsLoading,
        );
        return;
      }
      final activeWallets = loadedWallets
          .where((wallet) => !wallet.isArchived)
          .toList(growable: false);
      if (activeWallets.isEmpty) {
        if (_isEditing && _accountId != null) {
          setState(
            () =>
                _error = context.l10n.recurringOccurrenceChooseWalletInCurrency,
          );
          return;
        }
        _accountId = null;
      } else if (_accountId != null &&
          !activeWallets.any((wallet) => wallet.id == _accountId)) {
        setState(
          () => _error = context.l10n.recurringOccurrenceChooseWalletInCurrency,
        );
        return;
      }
      if (!_isEditing &&
          widget.recurringTransaction.recurrenceRule?.hasDatedTerms != true &&
          activeWallets.isNotEmpty &&
          !_clearsWallet &&
          (_accountId == null || _accountId!.isEmpty)) {
        setState(
          () => _error = context.l10n.recurringOccurrenceChooseWalletInCurrency,
        );
        return;
      }
    }
    // Like the server, only a date the user changed is checked: a payment
    // recorded early can be corrected before its day.
    final keepsPaidDate =
        _isEditing && DateUtils.isSameDay(_paidDate, _initialPaidDate());
    if (!_isSettlementLocked &&
        !isNextPreconfirmation &&
        !keepsPaidDate &&
        _paidDate.isAfter(today)) {
      setState(
        () => _error = context.l10n.recurringOccurrencePaidDateAfterToday,
      );
      return;
    }
    if (userId.isEmpty) {
      setState(() => _error = context.l10n.recurringOccurrenceSignInToConfirm);
      return;
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    final result = _isEditing
        ? await ref
              .read(recurringOccurrenceUpdateProvider)
              .update(
                RecurringOccurrenceUpdateCommand(
                  userId: userId,
                  recurringTransaction: widget.recurringTransaction,
                  occurrence: _isLockedByServer
                      ? RecurringOccurrenceTimelineItem.fromLocalEntry(
                          widget.existingOccurrence!.actualTransaction!,
                          isSettlementLocked: true,
                        )
                      : widget.existingOccurrence!,
                  paidDate: _paidDate,
                  amountCents: amountCents,
                  accountId: _accountId,
                  clearAccount: _clearsWallet,
                  merchant: _merchant,
                  description: _notesController.text,
                  updateFutureAmount:
                      _canUpdateFutureAmount && _updateFutureAmount,
                ),
              )
        : await ref
              .read(recurringOccurrenceConfirmationProvider)
              .confirm(
                RecurringOccurrenceConfirmationCommand(
                  userId: userId,
                  recurringTransaction: widget.recurringTransaction,
                  scheduledOccurrenceDate: widget.scheduledOccurrenceDate,
                  paidDate: _paidDate,
                  amountCents: amountCents!,
                  accountId: _accountId,
                  merchant: _merchant,
                  description: _notesController.text,
                  updateFutureAmount:
                      _canUpdateFutureAmount && _updateFutureAmount,
                  allowNextPreconfirmation: isNextPreconfirmation,
                ),
              );
    if (!mounted) return;
    if (!result.isQueued) {
      setState(() {
        _isSubmitting = false;
        _error =
            result.error ??
            (_isEditing
                ? context.l10n.recurringOccurrenceUnableToUpdate
                : context.l10n.recurringOccurrenceUnableToConfirm);
      });
      return;
    }
    List<DateTime> remainingPastOccurrences = const [];
    if (!_isEditing && widget.recurringTransaction.supportsBatchConfirmation) {
      final preferredTimezone = ref.read(appPreferredTimezoneProvider);
      final userNow = effectiveNow(preferredTimezone: preferredTimezone);
      final userToday = DateTime(userNow.year, userNow.month, userNow.day);

      final generated = getOccurrencesList(
        widget.recurringTransaction,
        userNow,
      );
      final confirmedDateStr = formatDateOnlyYmd(
        widget.scheduledOccurrenceDate,
      );

      final candidatePastOccurrences = generated.where((occ) {
        final occDate = DateTime(occ.year, occ.month, occ.day);
        return !occDate.isAfter(userToday) &&
            formatDateOnlyYmd(occ) != confirmedDateStr;
      }).toList();

      if (candidatePastOccurrences.isNotEmpty) {
        final timeline =
            ref
                .read(
                  recurringOccurrenceTimelineProvider(
                    RecurringOccurrenceTimelineQuery(
                      userId: userId,
                      householdId: widget.recurringTransaction.householdId,
                      recurringId: widget.recurringTransaction.id,
                      startDate: candidatePastOccurrences.first,
                      endDate: candidatePastOccurrences.last,
                    ),
                  ),
                )
                .valueOrNull ??
            const <RecurringOccurrenceTimelineItem>[];

        final confirmedDates = <String>{
          for (final item in timeline)
            if (item.isConfirmed)
              formatDateOnlyYmd(item.scheduledOccurrenceDate),
        };

        remainingPastOccurrences = candidatePastOccurrences
            .where((occ) => !confirmedDates.contains(formatDateOnlyYmd(occ)))
            .toList();
      }
    }

    Navigator.of(context).pop();

    if (!_isEditing &&
        widget.recurringTransaction.supportsBatchConfirmation &&
        // The batch always records in a wallet.
        !_clearsWallet &&
        remainingPastOccurrences.isNotEmpty) {
      showBulkConfirmPastOccurrencesSheet(
        context: context,
        recurringTransaction: widget.recurringTransaction,
        occurrences: remainingPastOccurrences,
        initialAccountId: _accountId,
      );
    } else {
      AppToast.success(
        context,
        _isEditing
            ? context.l10n.recurringOccurrenceUpdateSaved
            : context.l10n.recurringOccurrenceConfirmationSaved,
      );
    }
  }

  Future<void> _unconfirm() async {
    final userId = ref.read(authProvider).uid;
    final occurrence = widget.existingOccurrence;
    if (userId.isEmpty || occurrence == null) return;
    // A reminder undo removes no transaction; it only reopens the occurrence.
    final isReminderUndo = occurrence.isReminderCompleted;
    final confirmation = await MonekoAlertDialog.show(
      context: context,
      title: isReminderUndo
          ? context.l10n.recurringUndoCompletion
          : context.l10n.recurringOccurrenceUnconfirmQuestion,
      description: isReminderUndo
          ? null
          : context.l10n.recurringOccurrenceUnconfirmDescription,
      confirmLabel: isReminderUndo
          ? context.l10n.recurringUndoCompletion
          : context.l10n.recurringOccurrenceUnconfirm,
      cancelLabel: context.l10n.cancel,
      isDestructive: true,
    );
    if (!mounted ||
        confirmation?.confirmed != true ||
        ref.read(authProvider).uid != userId) {
      return;
    }
    if (occurrence.isReminderCompleted) {
      await _reviseReminder(undo: true);
      return;
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    final result = await ref
        .read(recurringOccurrenceUnconfirmProvider)
        .unconfirm(
          RecurringOccurrenceUnconfirmCommand(
            userId: userId,
            recurringTransaction: widget.recurringTransaction,
            occurrence: occurrence,
          ),
        );
    if (!mounted) return;
    if (!result.isQueued) {
      setState(() {
        _isSubmitting = false;
        _error =
            result.error ?? context.l10n.recurringOccurrenceUnableToUnconfirm;
      });
      return;
    }
    Navigator.of(context).pop();
    AppToast.success(context, context.l10n.recurringOccurrenceUnconfirmed);
  }

  Future<void> _reviseReminder({required bool undo}) async {
    final userId = ref.read(authProvider).uid;
    final revision = widget.existingOccurrence?.updatedAt;
    if (_isSubmitting) return;
    if (userId.isEmpty || revision == null) {
      setState(() => _error = context.l10n.recurringOccurrenceUnableToUpdate);
      return;
    }
    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    try {
      final db = await ref.read(localDatabaseProvider.future);
      if (!mounted) return;
      if (ref.read(authProvider).uid != userId) {
        throw StateError('Reminder outbox unavailable');
      }
      final id = widget.recurringTransaction.id;
      final scheduled = formatDateOnlyYmd(widget.scheduledOccurrenceDate);
      final key =
          'reminder:$id:$scheduled:${DateTime.now().microsecondsSinceEpoch}';
      await db.enqueueMutation(
        clientMutationId: key,
        entityType: 'recurring_occurrence',
        entityId: id,
        operation: 'invoke_function',
        payload: {
          'userId': userId,
          'functionName': 'recurring-lifecycle',
          'requestBody': {
            'operation': undo ? 'undoReminder' : 'editReminder',
            'recurringId': id,
            'scheduledOccurrenceDate': scheduled,
            'completionDate': formatDateOnlyYmd(_paidDate),
            'notes': _notesController.text,
            'expectedUpdatedAt': revision.toUtc().toIso8601String(),
            'idempotencyKey': key,
          },
        },
      );
      if (!mounted) return;
      ref.read(recurringReadRefreshSignalProvider.notifier).state += 1;
      scheduleMobileOutboxDrain(
        ProviderScope.containerOf(context, listen: false),
      );
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _error = context.l10n.recurringOccurrenceUnableToUpdate;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final transaction = widget.recurringTransaction;
    // The profile loaded while the form was open.
    ref.listen(appPreferredTimezoneProvider, (_, _) {
      if (_hasEditedPaidDate || _isSubmitting) return;
      setState(() => _paidDate = _initialPaidDate());
    });
    // Only a Space series with a known creator can be another member's.
    _futureAmountRefused =
        transaction.householdId != null &&
        transaction.userId != null &&
        ref.watch(
              canManageSpaceTransactionProvider((
                householdId: transaction.householdId,
                transactionUserId: transaction.userId,
              )),
            ) ==
            false;
    final existing = widget.existingOccurrence;
    _isLockedByServer =
        existing != null &&
        existing.occurrenceId == null &&
        existing.actualTransaction?.householdId != null &&
        existing.actualTransaction?.splitGroupId != null &&
        ref
                .watch(
                  recurringPaymentSettlementLockProvider((
                    userId: ref.watch(authProvider.select((user) => user.uid)),
                    recurringId: transaction.id,
                    scheduledDate: formatDateOnlyYmd(
                      existing.scheduledOccurrenceDate,
                    ),
                  )),
                )
                .valueOrNull ==
            true;
    final walletsAsync = _isReminder
        ? const AsyncData(<WalletEntity>[])
        : ref.watch(
            walletsByCurrencyStateProvider(
              WalletsCurrencyQuery(
                householdId: transaction.householdId,
                currency: transaction.currency,
              ),
            ),
          );
    final loadedWallets = walletsAsync.valueOrNull;
    final wallets = (loadedWallets ?? const <WalletEntity>[])
        .where((wallet) => !wallet.isArchived)
        .toList(growable: false);
    final existingWalletId =
        widget.existingOccurrence?.actualTransaction?.walletId;
    var selectedWallet = wallets
        .where((wallet) => wallet.id == _accountId)
        .firstOrNull;
    // An unresolved read must not erase the template, actual, or chosen wallet.
    // A saved payment never moves to another wallet on its own: one missing
    // from the list is archived, and the user decides.
    // Nor does a new one take the first wallet when the series' own is archived.
    final isSeriesWalletArchived =
        !_isEditing &&
        transaction.accountId != null &&
        wallets.isNotEmpty &&
        !wallets.any((wallet) => wallet.id == transaction.accountId);
    if (transaction.recurrenceRule?.hasDatedTerms != true &&
        loadedWallets != null &&
        selectedWallet == null &&
        !isSeriesWalletArchived &&
        !_isEditing) {
      selectedWallet = wallets.firstOrNull;
      _accountId = selectedWallet?.id;
    }
    final unlistedWallet =
        _isEditing &&
            existingWalletId != null &&
            !wallets.any((wallet) => wallet.id == existingWalletId)
        ? (
            id: existingWalletId,
            name:
                widget.existingOccurrence?.actualTransaction?.accountName ??
                context.l10n.wallet,
          )
        : null;
    final amountChanged =
        !_isAmountLocked &&
        _amountCents != null &&
        _amountCents != (transaction.amount * 100).round();
    final dateLabel = _isReminder
        ? context.l10n.date
        : transaction.type == 'income'
        ? context.l10n.recurringOccurrenceDateReceived
        : context.l10n.recurringOccurrenceDatePaid;
    final walletName =
        selectedWallet?.name ??
        (loadedWallets == null
            ? (walletsAsync.hasError
                  ? context.l10n.recurringOccurrenceWalletsUnavailable
                  : context.l10n.recurringOccurrenceLoadingWallets)
            : unlistedWallet != null && _accountId == unlistedWallet.id
            ? unlistedWallet.name
            : wallets.isEmpty ||
                  _clearsWallet ||
                  (_isEditing && existingWalletId == null && _accountId == null)
            ? context.l10n.noWallet
            : context.l10n.recurringOccurrenceChooseWallet);

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 28,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _OccurrenceIdentityHeader(
            recurringTransaction: widget.recurringTransaction,
          ),
          if (!_isReminder)
            GestureDetector(
              onTap:
                  _isSubmitting ||
                      _isAmountLocked ||
                      transaction.recurrenceRule?.isReminder == true
                  ? null
                  : () async {
                      final amount = await showCalculatorKeypadSheet(
                        context: context,
                        initialValue: _amountController.text,
                        prefix: resolveCurrencySymbol(transaction.currency),
                        currency: transaction.currency,
                      );
                      if (amount != null && mounted) {
                        setState(() {
                          _amountController.text = amount;
                          _error = null;
                        });
                      }
                    },
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  children: [
                    Text(
                      '${resolveCurrencySymbol(transaction.currency)}${_amountController.text}',
                      textAlign: TextAlign.center,
                      style: WidgetTextStyles.roundedNumber(
                        Theme.of(context),
                        baseStyle: TextStyle(
                          fontSize: 44,
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurface,
                          letterSpacing: 0,
                          height: 1.1,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _isAmountLocked
                          ? context.l10n.recurringOccurrenceActualAmount
                          : context.l10n.tapToEditAmount,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          MonekoInput(
            child: _ReadOnlyRow(
              label: context.l10n.recurringOccurrenceScheduledDate,
              value: formatLocalizedDate(
                context,
                widget.scheduledOccurrenceDate,
              ),
            ),
          ),
          const SizedBox(height: 12),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            alignment: Alignment.topCenter,
            child: _isSettlementLocked
                ? const SizedBox(width: double.infinity)
                : MonekoInput(
                    child: Column(
                      children: [
                        MonekoDisclosureRow(
                          label: dateLabel,
                          value: formatLocalizedDate(context, _paidDate),
                          isFirst: true,
                          onTap: _isSubmitting
                              ? () {}
                              : () async {
                                  final lastDate =
                                      widget.allowNextPreconfirmation
                                      ? DateTime(2100, 12, 31)
                                      : effectiveToday(
                                          preferredTimezone: ref.read(
                                            appPreferredTimezoneProvider,
                                          ),
                                        );
                                  final selected =
                                      await showTransactionDatePicker(
                                        context: context,
                                        // Later than today once the zone has
                                        // changed.
                                        currentDate: _paidDate.isAfter(lastDate)
                                            ? lastDate
                                            : _paidDate,
                                        lastDate: lastDate,
                                      );
                                  if (selected != null && mounted) {
                                    setState(() {
                                      _paidDate = selected;
                                      _hasEditedPaidDate = true;
                                    });
                                  }
                                },
                        ),
                        if (!_isReminder) const Divider(height: 1),
                        if (!_isReminder)
                          MonekoDisclosureRow(
                            label: context.l10n.wallet,
                            value: walletName,
                            isLast: true,
                            isValuePlaceholder: _accountId == null,
                            onTap:
                                _isSubmitting ||
                                    loadedWallets == null ||
                                    (wallets.isEmpty && unlistedWallet == null)
                                ? null
                                : () async {
                                    // A saved payment may lose its wallet; a new
                                    // confirmation still needs one, unless the
                                    // series' own is archived.
                                    final choices =
                                        <({String? id, String name})>[
                                          if (_isEditing ||
                                              isSeriesWalletArchived)
                                            (
                                              id: null,
                                              name: context.l10n.noWallet,
                                            ),
                                          ?unlistedWallet,
                                          for (final wallet in wallets)
                                            (id: wallet.id, name: wallet.name),
                                        ];
                                    final selected =
                                        await showTransactionSelectionSheet<
                                          ({String? id, String name})
                                        >(
                                          context: context,
                                          items: choices,
                                          getLabel: (choice) => choice.name,
                                          initial: choices.firstWhere(
                                            (choice) => choice.id == _accountId,
                                            orElse: () => choices.first,
                                          ),
                                        );
                                    if (selected != null && mounted) {
                                      setState(() {
                                        _accountId = selected.id;
                                        _clearsWallet = selected.id == null;
                                      });
                                    }
                                  },
                          ),
                      ],
                    ),
                  ),
          ),
          const SizedBox(height: 12),
          MonekoInput(
            child: InkWell(
              onTap: _isSubmitting
                  ? null
                  : () async {
                      final result = await MonekoAlertDialog.show(
                        context: context,
                        title: context.l10n.notes,
                        description: null,
                        confirmLabel: context.l10n.save,
                        cancelLabel: context.l10n.cancel,
                        inputConfig: MonekoAlertDialogInputConfig(
                          initialValue: _notesController.text.trim(),
                          placeholder: context.l10n.addANote,
                          isRequired: false,
                          keyboardType: TextInputType.multiline,
                        ),
                      );
                      if (mounted &&
                          result?.confirmed == true &&
                          result?.text != null) {
                        setState(
                          () => _notesController.text = result!.text!.trim(),
                        );
                      }
                    },
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10n.notes,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        _notesController.text.trim().isEmpty
                            ? context.l10n.addANote
                            : _notesController.text.trim(),
                        textAlign: TextAlign.end,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          color: _notesController.text.trim().isEmpty
                              ? colorScheme.onSurface.withValues(alpha: 0.4)
                              : colorScheme.onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      Icons.chevron_right,
                      size: 20,
                      color: colorScheme.onSurface.withValues(alpha: 0.2),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_isSettlementLocked) ...[
            const SizedBox(height: 12),
            Text(
              context.l10n.recurringOccurrenceSettlementLocked,
              style: TextStyle(color: colorScheme.mutedForeground),
            ),
          ],
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            child: amountChanged && _canUpdateFutureAmount
                ? CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _updateFutureAmount,
                    onChanged: _isSubmitting
                        ? null
                        : (value) => setState(
                            () => _updateFutureAmount = value ?? false,
                          ),
                    title: Text(
                      context.l10n.recurringOccurrenceUpdateFutureAmount,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          const SizedBox(height: 18),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: _error == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      _error!,
                      key: ValueKey(_error),
                      style: TextStyle(color: colorScheme.destructive),
                    ),
                  ),
          ),
          FilledButton.icon(
            onPressed: _isSubmitting ? null : _submit,
            icon: _isSubmitting
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check_rounded),
            label: Text(
              _isSubmitting
                  ? (_isEditing
                        ? context.l10n.saving
                        : context.l10n.recurringOccurrenceConfirming)
                  : (_isEditing
                        ? context.l10n.saveChanges
                        : _isReminder
                        ? context.l10n.recurringMarkDone
                        : context.l10n.confirmPayment),
            ),
          ),
          if (_isEditing && !_isSettlementLocked) ...[
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _isSubmitting ? null : _unconfirm,
              child: Text(
                _isReminder
                    ? context.l10n.recurringUndoCompletion
                    : context.l10n.recurringOccurrenceUnconfirmPayment,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _OccurrenceIdentityHeader extends StatelessWidget {
  const _OccurrenceIdentityHeader({required this.recurringTransaction});

  final RecurringTransaction recurringTransaction;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final category = recurringTransaction.category;
    final hasResolvableMerchantLogo =
        buildMerchantLogoUrl(
          logoUrl: recurringTransaction.merchantLogoUrl,
          merchantId: recurringTransaction.merchantId,
          domain: recurringTransaction.merchantDomain,
          merchantStructuredName: recurringTransaction.merchantStructuredName,
          merchantName: recurringTransaction.merchant,
        ) !=
        null;
    final categoryIcon = buildCategoryIcon(category, size: 64);

    return Column(
      children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: Container(
            key: ValueKey(
              '${recurringTransaction.merchantId ?? ''}|'
              '${recurringTransaction.merchantDomain ?? ''}|$category',
            ),
            width: 80,
            height: 80,
            padding: hasResolvableMerchantLogo
                ? EdgeInsets.zero
                : const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: colorScheme.onSurface.withValues(alpha: 0.08),
              shape: BoxShape.circle,
            ),
            child: ClipOval(
              child: MerchantLogo(
                merchantId: recurringTransaction.merchantId,
                domain: recurringTransaction.merchantDomain,
                logoUrl: recurringTransaction.merchantLogoUrl,
                merchantStructuredName:
                    recurringTransaction.merchantStructuredName,
                merchantName: recurringTransaction.merchant,
                fallback: Center(child: categoryIcon),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ReadOnlyRow extends StatelessWidget {
  const _ReadOnlyRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: colorScheme.onSurface,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 16,
                color: colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
