import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/core/theme/widget_text_styles.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/core/ui/widgets/custom_text_field.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_refusal.dart';
import 'package:moneko/core/utils/money_parser.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/domain/entities/wallet_transfer.dart';
import 'package:moneko/features/wallets/presentation/state/wallet_transfer_draft.dart';
import 'package:moneko/features/wallets/presentation/widgets/wallet_transfer_conversion_fields.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_wall_time.dart';
import 'package:moneko/features/wallets/presentation/utils/wallet_transfer_feed_entries.dart';
import 'package:moneko/features/wallets/presentation/widgets/wallet_icon_resolver.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:moneko/shared/widgets/blocking_processing_dialog.dart';
import 'package:moneko/shared/widgets/destructive_adaptive_button.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';
import 'package:moneko/shared/widgets/modal_sheet_handle.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/transaction_edit_handlers.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final RegExp _walletTransferExpenseIdPattern = RegExp(
  r'^transfer:([^:]+):(in|out)$',
);

String? extractWalletTransferIdFromExpenseId(String expenseId) =>
    _walletTransferExpenseIdPattern.firstMatch(expenseId)?.group(1);

bool isWalletTransferExpenseEntry(ExpenseEntry expense) =>
    extractWalletTransferIdFromExpenseId(expense.id) != null;

/// A transfer's fee expense: it is edited through its transfer.
bool isWalletTransferFeeExpenseEntry(ExpenseEntry expense) =>
    expense.transferFeeTransferId != null;

/// A transfer row, or its fee, that another Space member recorded: the server
/// lets only the recorder change or delete a transfer. An unknown recorder
/// is left to the server.
bool isAnotherMembersWalletTransfer(
  ExpenseEntry expense,
  String? currentUserId,
) {
  final recorder = expense.userId?.trim() ?? '';
  return (isWalletTransferExpenseEntry(expense) ||
          isWalletTransferFeeExpenseEntry(expense)) &&
      recorder.isNotEmpty &&
      currentUserId != null &&
      currentUserId.isNotEmpty &&
      recorder != currentUserId;
}

class _AnimatedAmountText extends StatelessWidget {
  final double value;
  final String symbol;
  final TextStyle style;

  const _AnimatedAmountText({
    required this.value,
    required this.symbol,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: value, end: value),
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeOutCubic,
      builder: (context, val, child) {
        return Text(
          '$symbol${formatLocalizedNumber(context, double.parse(formatAmount(val)))}',
          style: style,
        );
      },
    );
  }
}

class WalletTransferResult {
  final String fromAccountId;
  final String toAccountId;
  final int amountCents;
  final String currency;

  /// What the destination wallet receives, in its currency, at [exchangeRate].
  final int? toAmountCents;
  final String? toCurrency;
  final String? exchangeRate;

  /// The fee in the source currency.
  final int feeAmountCents;
  final DateTime date;
  final String? time;
  final String? note;

  const WalletTransferResult({
    required this.fromAccountId,
    required this.toAccountId,
    required this.amountCents,
    required this.currency,
    required this.date,
    this.toAmountCents,
    this.toCurrency,
    this.exchangeRate,
    this.feeAmountCents = 0,
    this.time,
    this.note,
  });
}

typedef WalletTransferSubmit =
    Future<void> Function(WalletTransferResult result);
typedef WalletTransferDelete = Future<void> Function();

Future<WalletTransferResult?> showWalletTransferSheet(
  BuildContext context, {
  required List<WalletEntity> wallets,
  String? defaultFromWalletId,
  WalletTransfer? initialTransfer,
  WalletTransferSubmit? onSubmit,
  WalletTransferDelete? onDelete,
  bool readOnly = false,
}) {
  if (wallets.length < 2) {
    return Future.value(null);
  }

  return showModalBottomSheet<WalletTransferResult>(
    context: context,
    barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.5),
    // An edit may have unsaved fields. Keep dismissal inside the sheet so it
    // can ask for confirmation instead of silently dropping those fields.
    enableDrag: initialTransfer == null,
    isDismissible: initialTransfer == null,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) => _WalletTransferSheet(
      wallets: wallets,
      defaultFromWalletId: defaultFromWalletId,
      initialTransfer: initialTransfer,
      onSubmit: onSubmit,
      onDelete: onDelete,
      readOnly: readOnly,
    ),
  );
}

/// Opens the normal transfer editor for a synthetic transfer feed row, without
/// its actions when another member recorded the transfer.
///
/// The transfer is resolved before the editor opens, so a tap never detours
/// through a read-only details sheet. The callback is invoked only after the
/// SQLite-first update has been accepted, allowing the visible feed row to be
/// replaced immediately by its caller.
Future<bool> showWalletTransferEditorForExpense(
  BuildContext context, {
  required ExpenseEntry transferExpense,
  required List<WalletEntity> wallets,
  ValueChanged<WalletTransfer>? onUpdated,
  ValueChanged<WalletTransfer>? onDeleted,
}) async {
  final transfer = await loadWalletTransferForExpense(
    context,
    transferExpense.transferFeeTransferId == null
        ? transferExpense.id
        : 'transfer:${transferExpense.transferFeeTransferId}:out',
    wallets: wallets,
  );
  // The supplied list may be filtered to some currencies; a transfer may join
  // wallets of two currencies in the same Space.
  var availableWallets = wallets;
  if (transfer != null && context.mounted) {
    try {
      final spaceWallets = await readTransferWallets(
        ProviderScope.containerOf(context, listen: false),
        householdId: transferExpense.householdId,
      );
      final spaceWalletIds = spaceWallets.map((wallet) => wallet.id).toSet();
      availableWallets = [
        ...spaceWallets,
        for (final wallet in wallets)
          if (!spaceWalletIds.contains(wallet.id)) wallet,
      ];
    } catch (_) {
      // The wallets already supplied are all there is.
    }
    if (!context.mounted) return false;
    availableWallets = [
      ...availableWallets,
      ...await _missingTransferWallets(context, transfer, availableWallets),
    ];
  }
  if (transfer == null) {
    if (context.mounted) {
      AppToast.error(context, context.l10n.failedToLoad);
    }
    return false;
  }
  if (!context.mounted) return false;

  var updated = false;
  await showWalletTransferSheet(
    context,
    wallets: availableWallets,
    initialTransfer: transfer,
    readOnly: isAnotherMembersWalletTransfer(
      transferExpense,
      ProviderScope.containerOf(
        context,
        listen: false,
      ).read(currentUserIdProvider),
    ),
    onSubmit: (result) async {
      final updatedTransfer = WalletTransfer(
        id: transfer.id,
        fromAccountId: result.fromAccountId,
        toAccountId: result.toAccountId,
        amountCents: result.amountCents,
        currency: result.currency,
        toAmountCents: result.toAmountCents,
        toCurrency: result.toCurrency,
        exchangeRate: result.exchangeRate,
        feeAmountCents: result.feeAmountCents,
        feeExpenseId: transfer.feeExpenseId,
        transferContractVersion: 2,
        date: result.date,
        time: result.time,
        note: result.note,
      );
      final outcome = await ProviderScope.containerOf(context, listen: false)
          .read(walletActionsProvider)
          .updateTransfer(
            existingTransfer: transfer,
            fromAccountId: result.fromAccountId,
            toAccountId: result.toAccountId,
            amountCents: result.amountCents,
            currency: result.currency,
            toAmountCents: result.toAmountCents,
            toCurrency: result.toCurrency,
            exchangeRate: result.exchangeRate,
            feeAmountCents: result.feeAmountCents,
            transferWallets: availableWallets,
            date: result.date,
            time: result.time,
            note: result.note,
          );
      updated = true;
      // The transfer had changed elsewhere and the server kept it: the app
      // says so, and the caller shows the stored transfer, not this edit.
      if (outcome == WalletTransferUpdateResult.keptNewer) return;
      onUpdated?.call(updatedTransfer);
      if (!context.mounted) return;
      if (outcome == WalletTransferUpdateResult.queued) {
        // Not confirmed yet: it may still turn out to have changed elsewhere.
        AppToast.info(context, context.l10n.pending);
      } else {
        AppToast.success(context, context.l10n.transferUpdatedSuccessfully);
      }
    },
    onDelete: () async {
      await ProviderScope.containerOf(
        context,
        listen: false,
      ).read(walletActionsProvider).deleteTransfer(transfer);
      updated = true;
      onDeleted?.call(transfer);
      if (context.mounted) {
        AppToast.success(context, context.l10n.transferDeletedSuccessfully);
      }
    },
  );
  return updated;
}

/// The wallets of [transfer] that [wallets] lacks because they are archived,
/// named as the transfer's rows on this device name them. Only this transfer's
/// editor offers them.
Future<List<WalletEntity>> _missingTransferWallets(
  BuildContext context,
  WalletTransfer transfer,
  List<WalletEntity> wallets,
) async {
  final fallbackName = context.l10n.wallet;
  final database = await ProviderScope.containerOf(
    context,
    listen: false,
  ).read(localDatabaseProvider.future);
  final missing = <WalletEntity>[];
  for (final (direction, walletId, currency) in [
    ('out', transfer.fromAccountId, transfer.currency),
    ('in', transfer.toAccountId, transfer.receivedCurrency),
  ]) {
    if (wallets.any((wallet) => wallet.id == walletId)) continue;
    final row = await database.getTransactionByIdOrClientRecordId(
      'transfer:${transfer.id}:$direction',
    );
    missing.add(
      WalletEntity(
        id: walletId,
        userId: row?.userId ?? '',
        householdId: row?.householdId,
        name: row?.accountName ?? fallbackName,
        icon: row?.accountIcon ?? 'wallet',
        color: row?.accountColor ?? '',
        currency: currency,
        openingBalanceCents: 0,
        goalAmountCents: null,
        isDefault: false,
        isSystem: false,
        isArchived: true,
        currentBalanceCents: 0,
      ),
    );
  }
  return missing;
}

class _WalletTransferSheet extends HookConsumerWidget {
  const _WalletTransferSheet({
    required this.wallets,
    this.defaultFromWalletId,
    this.initialTransfer,
    this.onSubmit,
    this.onDelete,
    this.readOnly = false,
  });

  final bool readOnly;
  final List<WalletEntity> wallets;
  final String? defaultFromWalletId;
  final WalletTransfer? initialTransfer;
  final WalletTransferSubmit? onSubmit;
  final WalletTransferDelete? onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;

    // Initialize from wallet - use defaultFromWalletId if provided, otherwise first wallet
    final fromIdState = useState<String>(
      initialTransfer?.fromAccountId ?? defaultFromWalletId ?? wallets.first.id,
    );
    final initialFromWallet = wallets.firstWhere(
      (w) => w.id == fromIdState.value,
      orElse: () => wallets.first,
    );

    // Initialize to wallet - first non-from wallet
    // Initialize to wallet - first other wallet, the same currency first
    final initialToWallet = wallets.firstWhere(
      (w) =>
          w.id != fromIdState.value && w.currency == initialFromWallet.currency,
      orElse: () => wallets.firstWhere(
        (w) => w.id != fromIdState.value,
        orElse: () => wallets.length > 1 ? wallets[1] : wallets.first,
      ),
    );
    final toIdState = useState<String>(
      initialTransfer?.toAccountId ?? initialToWallet.id,
    );

    // Amounts, rate and fee: one draft keeps them consistent.
    final seed = useMemoized(() {
      final targetCurrency = wallets
          .firstWhere(
            (w) => w.id == toIdState.value,
            orElse: () => initialToWallet,
          )
          .currency;
      final transfer = initialTransfer;
      final sameCurrency = initialFromWallet.currency == targetCurrency;
      return WalletTransferDraft(
        sourceCurrency: initialFromWallet.currency,
        targetCurrency: targetCurrency,
        sourceCents: transfer?.amountCents,
        targetCents: transfer?.receivedAmountCents,
        rate: sameCurrency
            ? '1'
            : transfer == null
            ? null
            : normalizeTransferRate(transfer.exchangeRate ?? '') ??
                  deriveTransferRate(
                    transfer.amountCents,
                    transfer.receivedAmountCents,
                  ),
        feeCents: transfer?.feeAmountCents ?? 0,
      );
    });
    final draft = ref.watch(walletTransferDraftProvider(seed));
    final draftController = ref.read(
      walletTransferDraftProvider(seed).notifier,
    );
    final noteController = useTextEditingController(
      text: initialTransfer?.note?.trim() ?? '',
    );
    useListenable(noteController);
    final preferredTimezone = ref.watch(appPreferredTimezoneProvider);
    final initialWallNow = useMemoized(
      () => walletTransferWallNow(preferredTimezone: preferredTimezone),
    );
    final selectedDate = useState<DateTime>(
      initialTransfer?.date ??
          DateTime(
            initialWallNow.year,
            initialWallNow.month,
            initialWallNow.day,
          ),
    );
    final selectedTime = useState<String?>(
      initialTransfer != null
          ? initialTransfer!.time
          : _formatTransferTime(TimeOfDay.fromDateTime(initialWallNow)),
    );
    final isSaving = useState<bool>(false);
    final hasEditedDateOrTime = useRef(false);
    // The profile loaded while the sheet was open. An edited date and time
    // stay as they are, so the two never come from different zones.
    // The same holds for a value being picked when the zone changes.
    final isPickingDateOrTime = useRef(false);
    void adoptTimezone(String? timezone) {
      if (initialTransfer != null ||
          hasEditedDateOrTime.value ||
          isPickingDateOrTime.value ||
          isSaving.value) {
        return;
      }
      final now = walletTransferWallNow(preferredTimezone: timezone);
      selectedDate.value = DateTime(now.year, now.month, now.day);
      selectedTime.value = _formatTransferTime(TimeOfDay.fromDateTime(now));
    }

    ref.listen(
      appPreferredTimezoneProvider,
      (_, timezone) => adoptTimezone(timezone),
    );
    Future<void> pickInShownTimezone(Future<void> Function() pick) async {
      final openedIn = ref.read(appPreferredTimezoneProvider);
      isPickingDateOrTime.value = true;
      try {
        await pick();
      } finally {
        isPickingDateOrTime.value = false;
        if (context.mounted) {
          final timezone = ref.read(appPreferredTimezoneProvider);
          if (timezone != openedIn) adoptTimezone(timezone);
        }
      }
    }

    final editingTransfer = initialTransfer;
    final isEditing = editingTransfer != null;
    final allowCloseWithUnsavedChanges = useState<bool>(false);
    final hasUnsavedChanges =
        isEditing &&
        (fromIdState.value != editingTransfer.fromAccountId ||
            toIdState.value != editingTransfer.toAccountId ||
            draft.sourceCents != editingTransfer.amountCents ||
            draft.targetCents != editingTransfer.receivedAmountCents ||
            draft.feeCents != editingTransfer.feeAmountCents ||
            draft.rate != seed.rate ||
            !_isSameCalendarDay(selectedDate.value, editingTransfer.date) ||
            selectedTime.value != editingTransfer.time ||
            _normalizedNote(noteController.text) !=
                _normalizedNote(editingTransfer.note));

    Future<void> requestClose() async {
      if (!hasUnsavedChanges) {
        Navigator.of(context).pop();
        return;
      }
      final confirmation = await MonekoAlertDialog.show(
        context: context,
        title: context.l10n.unsavedChanges,
        description: context.l10n.leaveWithoutSavingChanges,
        confirmLabel: context.l10n.leave,
        cancelLabel: context.l10n.cancel,
        isDestructive: true,
      );
      if (confirmation?.confirmed == true && context.mounted) {
        allowCloseWithUnsavedChanges.value = true;
        Navigator.of(context).pop();
      }
    }

    // Get current wallet names for display
    final fromWallet = wallets.firstWhere(
      (w) => w.id == fromIdState.value,
      orElse: () => wallets.first,
    );
    final toWallet = wallets.firstWhere(
      (w) => w.id == toIdState.value,
      orElse: () => wallets.first,
    );
    final currencyCode = fromWallet.currency;
    final symbol = resolveCurrencySymbol(currencyCode);

    // Parse amount from text
    double getAmountValue() {
      return (draft.sourceCents ?? 0) / 100.0;
    }

    Future<void> handleEditAmount() async {
      final fromColor = parseWalletColor(fromWallet.color, colorScheme.primary);
      final toColor = parseWalletColor(toWallet.color, colorScheme.primary);

      final nameStyle = TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: colorScheme.foreground,
      );
      final header = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(resolveWalletIcon(fromWallet.icon), size: 14, color: fromColor),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              fromWallet.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: nameStyle,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Icon(
              Icons.arrow_forward_rounded,
              size: 14,
              color: colorScheme.mutedForeground,
            ),
          ),
          Icon(resolveWalletIcon(toWallet.icon), size: 14, color: toColor),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              toWallet.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: nameStyle,
            ),
          ),
        ],
      );

      final result = await showCalculatorKeypadSheet(
        context: context,
        initialValue: draft.sourceCents == null
            ? ''
            : (draft.sourceCents! / 100).toStringAsFixed(2),
        prefix: symbol,
        currency: currencyCode,
        header: header,
      );
      if (result != null) {
        draftController.setSource(tryParseMoneyToCents(result));
      }
    }

    Future<void> handleEditDate() async {
      final now = walletTransferWallNow(preferredTimezone: preferredTimezone);
      final lastDate = selectedDate.value.isAfter(now)
          ? selectedDate.value
          : now;
      final firstDate = selectedDate.value.isBefore(DateTime(2020))
          ? selectedDate.value
          : DateTime(2020);
      final result = await showDatePicker(
        context: context,
        initialDate: selectedDate.value,
        firstDate: firstDate,
        lastDate: lastDate,
      );
      if (result != null) {
        hasEditedDateOrTime.value = true;
        selectedDate.value = result;
      }
    }

    Future<void> handleEditTime() async {
      final result = await TransactionEditHandlers.editTime(
        context,
        currentTime: selectedTime.value == null
            ? TimeOfDay.fromDateTime(
                walletTransferWallNow(preferredTimezone: preferredTimezone),
              )
            : _parseTransferTime(selectedTime.value!),
      );
      if (result != null && context.mounted) {
        hasEditedDateOrTime.value = true;
        selectedTime.value = _formatTransferTime(result);
      }
    }

    void handleSwapDirection() {
      final temp = fromIdState.value;
      fromIdState.value = toIdState.value;
      toIdState.value = temp;
      draftController.swap();
    }

    Future<void> handleSave() async {
      // Validation
      if (fromIdState.value == toIdState.value) {
        AppToast.error(context, context.l10n.cannotTransferSameWallet);
        return;
      }
      if (!draft.isValid) {
        AppToast.error(context, context.l10n.pleaseEnterValidAmount);
        return;
      }

      final result = WalletTransferResult(
        fromAccountId: fromIdState.value,
        toAccountId: toIdState.value,
        amountCents: draft.sourceCents!,
        currency: fromWallet.currency,
        toAmountCents: draft.targetCents!,
        toCurrency: toWallet.currency,
        exchangeRate: draft.rate,
        feeAmountCents: draft.feeCents,
        date: selectedDate.value,
        time: selectedTime.value,
        note: noteController.text.trim().isEmpty
            ? null
            : noteController.text.trim(),
      );
      final submit = onSubmit;
      if (submit == null) {
        allowCloseWithUnsavedChanges.value = true;
        Navigator.of(context).pop(result);
        return;
      }

      isSaving.value = true;
      showBlockingProcessingDialog(
        context: context,
        message: context.l10n.paywallProcessing,
      );
      try {
        await WidgetsBinding.instance.endOfFrame;
        await submit(result);
        if (!context.mounted) return;
        Navigator.of(context, rootNavigator: true).pop();
        allowCloseWithUnsavedChanges.value = true;
        Navigator.of(context).pop(result);
      } catch (error) {
        if (!context.mounted) return;
        Navigator.of(context, rootNavigator: true).pop();
        isSaving.value = false;
        AppToast.error(
          context,
          walletTransferErrorMessage(context.l10n, error),
        );
      }
    }

    Future<void> handleDelete() async {
      final delete = onDelete;
      if (delete == null || isSaving.value) return;
      final confirmation = await MonekoAlertDialog.show(
        context: context,
        title: context.l10n.delete,
        description: context.l10n.areYouSureYouWantToDeleteThisTransaction,
        confirmLabel: context.l10n.delete,
        cancelLabel: context.l10n.cancel,
        isDestructive: true,
      );
      if (confirmation?.confirmed != true || !context.mounted) return;
      isSaving.value = true;
      try {
        await delete();
        if (!context.mounted) return;
        allowCloseWithUnsavedChanges.value = true;
        Navigator.of(context).pop();
      } catch (error) {
        if (context.mounted) {
          isSaving.value = false;
          AppToast.error(
            context,
            walletTransferErrorMessage(context.l10n, error),
          );
        }
      }
    }

    Future<void> handleSelectFromWallet() async {
      final selected = await _showWalletSelectionSheet(
        context,
        ref: ref,
        wallets: wallets,
        currentId: fromIdState.value,
        title: context.l10n.fromWallet,
      );
      if (selected != null && selected != fromIdState.value) {
        fromIdState.value = selected;
        final nextFromWallet = wallets.firstWhere(
          (w) => w.id == selected,
          orElse: () => fromWallet,
        );
        if (toIdState.value == selected) {
          final otherWallet = wallets.firstWhere(
            (w) => w.id != selected && w.currency == nextFromWallet.currency,
            orElse: () => wallets.firstWhere(
              (w) => w.id != selected,
              orElse: () => wallets.first,
            ),
          );
          toIdState.value = otherWallet.id;
        }
        draftController.changeCurrencies(
          nextFromWallet.currency,
          wallets.firstWhere((w) => w.id == toIdState.value).currency,
        );
      }
    }

    Future<void> handleSelectToWallet() async {
      final selected = await _showWalletSelectionSheet(
        context,
        ref: ref,
        wallets: wallets
            .where((wallet) => wallet.id != fromWallet.id)
            .toList(growable: false),
        currentId: toIdState.value,
        title: context.l10n.toWallet,
      );
      if (selected != null && selected != toIdState.value) {
        toIdState.value = selected;
        draftController.changeCurrencies(
          fromWallet.currency,
          wallets.firstWhere((w) => w.id == selected).currency,
        );
      }
    }

    final isBusy = isSaving.value || readOnly;
    final hairlineColor = _hairlineColor(colorScheme);

    return PopScope(
      canPop:
          !isSaving.value &&
          (!hasUnsavedChanges || allowCloseWithUnsavedChanges.value),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !isSaving.value) {
          requestClose();
        }
      },
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.9,
        ),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colorScheme.sheetBackground,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => FocusScope.of(context).unfocus(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ModalSheetHandle(),
                  MonekoSheetHeader(
                    title: context.l10n.transfer,
                    closeButton: MonekoSheetCloseButton(
                      icon: Icons.close,
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).closeButtonTooltip,
                      onPressed: isSaving.value ? null : requestClose,
                    ),
                    confirmButton: readOnly
                        ? null
                        : _SaveIconButton(
                            isSaving: isBusy,
                            tooltip: isEditing
                                ? context.l10n.saveChanges
                                : context.l10n.transfer,
                            onPressed: isBusy ? null : handleSave,
                          ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.only(bottom: 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Amount Hero Section
                          _AmountHero(
                            symbol: symbol,
                            amount: getAmountValue(),
                            onTap: isBusy ? null : handleEditAmount,
                          ),

                          _TransferRoute(
                            fromWallet: fromWallet,
                            toWallet: toWallet,
                            onSelectFrom: isBusy
                                ? null
                                : () => handleSelectFromWallet(),
                            onSelectTo: isBusy
                                ? null
                                : () => handleSelectToWallet(),
                            onSwap: isBusy ? null : handleSwapDirection,
                          ),
                          const SizedBox(height: 8),

                          WalletTransferConversionFields(
                            seed: seed,
                            disabled: isBusy,
                          ),

                          Divider(
                            height: 0.5,
                            thickness: 0.5,
                            indent: _sheetGutter,
                            endIndent: _sheetGutter,
                            color: hairlineColor,
                          ),
                          _SplitRow(
                            dividerColor: hairlineColor,
                            start: _ValueCell(
                              label: context.l10n.date,
                              value: DateFormat.yMMMd(
                                Localizations.localeOf(context).toString(),
                              ).format(selectedDate.value),
                              onTap: isBusy
                                  ? null
                                  : () => pickInShownTimezone(handleEditDate),
                            ),
                            end: _ValueCell(
                              key: const ValueKey('wallet-transfer-time'),
                              label: context.l10n.time,
                              value: selectedTime.value == null
                                  ? context.l10n.notSet
                                  : _parseTransferTime(
                                      selectedTime.value!,
                                    ).format(context),
                              isPlaceholder: selectedTime.value == null,
                              onTap: isBusy
                                  ? null
                                  : () => pickInShownTimezone(handleEditTime),
                            ),
                          ),
                          Divider(
                            height: 0.5,
                            thickness: 0.5,
                            indent: _sheetGutter,
                            endIndent: _sheetGutter,
                            color: hairlineColor,
                          ),

                          // Note Field
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              _sheetGutter,
                              18,
                              _sheetGutter,
                              0,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  context.l10n.noteOptional,
                                  style: _fieldLabelStyle(colorScheme),
                                ),
                                const SizedBox(height: 8),
                                CustomTextField(
                                  controller: noteController,
                                  placeholder:
                                      context.l10n.addNoteAboutTransfer,
                                  maxLines: 2,
                                  readOnly: readOnly,
                                ),
                              ],
                            ),
                          ),

                          if (!readOnly)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                _sheetGutter,
                                28,
                                _sheetGutter,
                                0,
                              ),
                              child: Column(
                                children: [
                                  // Save Button
                                  PrimaryAdaptiveButton(
                                    onPressed: isBusy ? null : handleSave,
                                    child: isBusy
                                        ? SizedBox(
                                            width: 20,
                                            height: 20,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              valueColor:
                                                  AlwaysStoppedAnimation<Color>(
                                                    colorScheme.onPrimary,
                                                  ),
                                            ),
                                          )
                                        : Text(
                                            isEditing
                                                ? context.l10n.saveChanges
                                                : context.l10n.transfer,
                                          ),
                                  ),
                                  if (isEditing && onDelete != null) ...[
                                    const SizedBox(height: 12),
                                    DestructiveAdaptiveButton(
                                      onPressed: isBusy ? null : handleDelete,
                                      child: Text(context.l10n.delete),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<String?> _showWalletSelectionSheet(
    BuildContext context, {
    required WidgetRef ref,
    required List<WalletEntity> wallets,
    required String currentId,
    required String title,
  }) async {
    final colorScheme = Theme.of(context).colorScheme;

    return showModalBottomSheet<String>(
      context: context,
      barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.5),
      enableDrag: true,
      useSafeArea: true,
      builder: (context) {
        return Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: colorScheme.sheetBackground,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ModalSheetHandle(),
                  MonekoSheetHeader(
                    title: title,
                    closeButton: MonekoSheetCloseButton(
                      icon: Icons.arrow_back,
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).backButtonTooltip,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: 8),
                      itemCount: wallets.length,
                      separatorBuilder: (context, _) => Divider(
                        height: 0.5,
                        thickness: 0.5,
                        indent: _sheetGutter + 40 + 12,
                        endIndent: _sheetGutter,
                        color: _hairlineColor(colorScheme),
                      ),
                      itemBuilder: (context, index) {
                        final wallet = wallets[index];
                        return _WalletOptionRow(
                          wallet: wallet,
                          isSelected: wallet.id == currentId,
                          onTap: () => Navigator.of(context).pop(wallet.id),
                        );
                      },
                    ),
                  ),
                  SizedBox(height: MediaQuery.of(context).padding.bottom),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

const double _sheetGutter = 20;

Color _hairlineColor(ColorScheme colorScheme) =>
    colorScheme.mutedForeground.withValues(alpha: 0.2);

TextStyle _fieldLabelStyle(ColorScheme colorScheme) => TextStyle(
  fontSize: 13,
  fontWeight: FontWeight.w500,
  color: colorScheme.mutedForeground,
);

Duration _motionDuration(BuildContext context, int milliseconds) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : Duration(milliseconds: milliseconds);

class _SaveIconButton extends StatelessWidget {
  const _SaveIconButton({
    required this.isSaving,
    required this.tooltip,
    required this.onPressed,
  });

  final bool isSaving;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final background = colorScheme.primary.withValues(alpha: 0.12);

    return SizedBox.square(
      dimension: 40,
      child: IconButton(
        onPressed: onPressed,
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        icon: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: isSaving
              ? SizedBox(
                  key: const ValueKey('save-loading'),
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      colorScheme.primary,
                    ),
                  ),
                )
              : Icon(
                  Icons.check,
                  key: const ValueKey('save-ready'),
                  size: 24,
                  color: colorScheme.primary,
                ),
        ),
        style: IconButton.styleFrom(
          padding: EdgeInsets.zero,
          fixedSize: const Size.square(40),
          backgroundColor: background,
          disabledBackgroundColor: background,
        ),
      ),
    );
  }
}

class _AmountHero extends StatelessWidget {
  const _AmountHero({
    required this.symbol,
    required this.amount,
    required this.onTap,
  });

  final String symbol;
  final double amount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final formatted = formatLocalizedNumber(
      context,
      double.parse(formatAmount(amount)),
    );
    // An amount not entered yet reads as a placeholder, not as a value.
    final amountColor = amount > 0
        ? colorScheme.foreground
        : colorScheme.foreground.withValues(alpha: 0.3);

    return Semantics(
      button: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            _sheetGutter,
            12,
            _sheetGutter,
            26,
          ),
          child: MonekoTextScale(
            mode: MonekoTextScaling.constrained,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  AnimatedSwitcher(
                    duration: _motionDuration(context, 220),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeIn,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(
                        scale: Tween<double>(
                          begin: 0.94,
                          end: 1,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: symbol,
                            style: TextStyle(
                              fontSize: 28,
                              letterSpacing: 3,
                              color: amount > 0
                                  ? colorScheme.mutedForeground
                                  : amountColor,
                            ),
                          ),
                          TextSpan(text: formatted),
                        ],
                      ),
                      key: ValueKey('$symbol$formatted'),
                      maxLines: 1,
                      textAlign: TextAlign.center,
                      style: WidgetTextStyles.roundedNumber(
                        theme,
                        baseStyle: TextStyle(
                          fontSize: 56,
                          fontWeight: FontWeight.w600,
                          color: amountColor,
                          letterSpacing: -1,
                          height: 1.1,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Icon(
                    Icons.edit_outlined,
                    size: 22,
                    color: colorScheme.mutedForeground,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The two wallets as one route: the source above, the destination below,
/// joined on the leading edge, with the direction swap beside them.
class _TransferRoute extends StatelessWidget {
  const _TransferRoute({
    required this.fromWallet,
    required this.toWallet,
    required this.onSelectFrom,
    required this.onSelectTo,
    required this.onSwap,
  });

  final WalletEntity fromWallet;
  final WalletEntity toWallet;
  final VoidCallback? onSelectFrom;
  final VoidCallback? onSelectTo;
  final VoidCallback? onSwap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isLargeText = MonekoTextScale.isAtLeast(context, 1.5);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: colorScheme.sheetElementBackground,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Expanded(
              child: Stack(
                alignment: AlignmentDirectional.centerStart,
                children: [
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // From Wallet Section
                      _RouteStop(
                        label: context.l10n.from,
                        wallet: fromWallet,
                        entersFromBelow: true,
                        onTap: onSelectFrom,
                      ),
                      // To Wallet Section
                      _RouteStop(
                        label: context.l10n.to,
                        wallet: toWallet,
                        entersFromBelow: false,
                        onTap: onSelectTo,
                      ),
                    ],
                  ),
                  if (!isLargeText)
                    IgnorePointer(
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start:
                              _RouteStop.startInset +
                              _RouteStop.iconExtent / 2 -
                              1,
                        ),
                        child: Container(
                          width: 2,
                          height: 12,
                          decoration: BoxDecoration(
                            color: colorScheme.mutedForeground.withValues(
                              alpha: 0.3,
                            ),
                            borderRadius: BorderRadius.circular(1),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // Swap Direction Button
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: _SwapButton(
                tooltip: context.l10n.swapDirection,
                onPressed: onSwap,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RouteStop extends StatelessWidget {
  const _RouteStop({
    required this.label,
    required this.wallet,
    required this.entersFromBelow,
    required this.onTap,
  });

  static const double startInset = 16;
  static const double iconExtent = 40;

  final String label;
  final WalletEntity wallet;

  /// A wallet arriving in this stop slides in from the stop it left.
  final bool entersFromBelow;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isLargeText = MonekoTextScale.isAtLeast(context, 1.5);
    final walletColor = parseWalletColor(wallet.color, colorScheme.primary);
    final switchDuration = _motionDuration(context, 260);
    final balance = _AnimatedAmountText(
      value: wallet.currentBalanceCents / 100.0,
      symbol: resolveCurrencySymbol(wallet.currency),
      style: WidgetTextStyles.roundedNumber(
        theme,
        baseStyle: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: colorScheme.mutedForeground,
        ),
      ),
    );

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(startInset, 14, 12, 14),
        child: Row(
          children: [
            AnimatedContainer(
              duration: switchDuration,
              curve: Curves.easeOutCubic,
              width: iconExtent,
              height: iconExtent,
              decoration: BoxDecoration(
                color: walletColor.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: AnimatedSwitcher(
                duration: switchDuration,
                child: Icon(
                  resolveWalletIcon(wallet.icon),
                  key: ValueKey('${wallet.id}-${wallet.icon}'),
                  color: walletColor,
                  size: 20,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // The balance shares the label's line, so the name below
                  // keeps the full width.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          style: _fieldLabelStyle(colorScheme),
                        ),
                      ),
                      if (!isLargeText) balance,
                    ],
                  ),
                  const SizedBox(height: 2),
                  AnimatedSwitcher(
                    duration: switchDuration,
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeIn,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: Offset(0, entersFromBelow ? 0.4 : -0.4),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    layoutBuilder: (currentChild, previousChildren) => Stack(
                      alignment: AlignmentDirectional.centerStart,
                      children: <Widget>[
                        ...previousChildren,
                        if (currentChild != null) currentChild,
                      ],
                    ),
                    child: Row(
                      key: ValueKey('${wallet.id}-${wallet.name}'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            wallet.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.2,
                              color: colorScheme.foreground,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          Icons.expand_more_rounded,
                          size: 18,
                          color: colorScheme.mutedForeground.withValues(
                            alpha: 0.7,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (isLargeText) ...[const SizedBox(height: 2), balance],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SwapButton extends HookWidget {
  const _SwapButton({required this.tooltip, required this.onPressed});

  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // Each swap turns the arrows half a turn further.
    final halfTurns = useState<int>(0);
    final background = colorScheme.foreground.withValues(alpha: 0.06);

    return IconButton(
      onPressed: onPressed == null
          ? null
          : () {
              halfTurns.value++;
              onPressed!();
            },
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      icon: AnimatedRotation(
        turns: halfTurns.value / 2,
        duration: _motionDuration(context, 320),
        curve: Curves.easeOutCubic,
        child: Icon(Icons.swap_vert, size: 22, color: colorScheme.foreground),
      ),
      style: IconButton.styleFrom(
        padding: EdgeInsets.zero,
        fixedSize: const Size.square(40),
        backgroundColor: background,
        disabledBackgroundColor: background,
      ),
    );
  }
}

/// Two fields side by side; stacked when the text is too large for that.
class _SplitRow extends StatelessWidget {
  const _SplitRow({
    required this.start,
    required this.end,
    required this.dividerColor,
  });

  final Widget start;
  final Widget end;
  final Color dividerColor;

  @override
  Widget build(BuildContext context) {
    if (MonekoTextScale.isAtLeast(context, 1.5)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          start,
          Divider(
            height: 0.5,
            thickness: 0.5,
            indent: _sheetGutter,
            endIndent: _sheetGutter,
            color: dividerColor,
          ),
          end,
        ],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: start),
          VerticalDivider(
            width: 0.5,
            thickness: 0.5,
            indent: 12,
            endIndent: 12,
            color: dividerColor,
          ),
          Expanded(child: end),
        ],
      ),
    );
  }
}

class _ValueCell extends StatelessWidget {
  const _ValueCell({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.isPlaceholder = false,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;
  final bool isPlaceholder;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(_sheetGutter, 14, 12, 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, style: _fieldLabelStyle(colorScheme)),
                  const SizedBox(height: 3),
                  AnimatedSwitcher(
                    duration: _motionDuration(context, 200),
                    layoutBuilder: (currentChild, previousChildren) => Stack(
                      alignment: AlignmentDirectional.centerStart,
                      children: <Widget>[
                        ...previousChildren,
                        if (currentChild != null) currentChild,
                      ],
                    ),
                    child: FittedBox(
                      key: ValueKey(value),
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        value,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w500,
                          letterSpacing: -0.2,
                          color: isPlaceholder
                              ? colorScheme.foreground.withValues(alpha: 0.4)
                              : colorScheme.foreground,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.chevron_right,
              size: 18,
              color: colorScheme.mutedForeground.withValues(alpha: 0.5),
            ),
          ],
        ),
      ),
    );
  }
}

class _WalletOptionRow extends StatelessWidget {
  const _WalletOptionRow({
    required this.wallet,
    required this.isSelected,
    required this.onTap,
  });

  final WalletEntity wallet;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isLargeText = MonekoTextScale.isAtLeast(context, 1.5);
    final walletColor = parseWalletColor(wallet.color, colorScheme.primary);
    final symbol = resolveCurrencySymbol(wallet.currency);
    final balance = Text(
      '$symbol${formatLocalizedNumber(context, double.parse(formatAmount(wallet.currentBalanceCents / 100.0)))}',
      style: WidgetTextStyles.roundedNumber(
        theme,
        baseStyle: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w500,
          color: isSelected
              ? colorScheme.foreground
              : colorScheme.mutedForeground,
        ),
      ),
    );

    return Semantics(
      selected: isSelected,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            _sheetGutter,
            12,
            _sheetGutter - 8,
            12,
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: walletColor.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  resolveWalletIcon(wallet.icon),
                  color: walletColor,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      wallet.name,
                      maxLines: isLargeText ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                        color: colorScheme.foreground,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      wallet.currency,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.4,
                        color: colorScheme.mutedForeground,
                      ),
                    ),
                    if (isLargeText) ...[const SizedBox(height: 2), balance],
                  ],
                ),
              ),
              if (!isLargeText) ...[const SizedBox(width: 12), balance],
              // Reserved, so every balance ends on the same edge.
              SizedBox(
                width: 28,
                child: isSelected
                    ? Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: Icon(
                          Icons.check_rounded,
                          size: 20,
                          color: colorScheme.primary,
                        ),
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<WalletTransfer?> loadWalletTransferForExpense(
  BuildContext context,
  String transferExpenseId, {
  List<WalletEntity> wallets = const [],
}) => loadWalletTransfer(
  ProviderScope.containerOf(context, listen: false),
  transferExpenseId,
  wallets: wallets,
);

/// The transfer behind a transfer or fee row. [storedFirst] takes the rows on
/// this device when it has both, for a caller that needs only the transfer's
/// identity: a delete must not wait for the network.
Future<WalletTransfer?> loadWalletTransfer(
  ProviderContainer container,
  String transferExpenseId, {
  List<WalletEntity> wallets = const [],
  bool storedFirst = false,
}) async {
  final database = await container.read(localDatabaseProvider.future);
  // A fee row names its transfer.
  final transferId =
      extractWalletTransferIdFromExpenseId(transferExpenseId) ??
      (await database.getTransactionByIdOrClientRecordId(
        transferExpenseId,
      ))?.transferFeeTransferId;
  if (transferId == null) return null;
  final pendingOutgoing = await database.getTransactionByIdOrClientRecordId(
    'transfer:$transferId:out',
    syncStatus: localSyncStatusLocal,
  );
  final pendingIncoming = await database.getTransactionByIdOrClientRecordId(
    'transfer:$transferId:in',
    syncStatus: localSyncStatusLocal,
  );
  if (pendingOutgoing?.walletId != null && pendingIncoming?.walletId != null) {
    return _transferFromLocalRows(
      database,
      transferId,
      pendingOutgoing!,
      pendingIncoming!,
    );
  }

  Future<WalletTransfer?> stored() async {
    final outgoing = await database.getTransactionByIdOrClientRecordId(
      'transfer:$transferId:out',
    );
    final incoming = await database.getTransactionByIdOrClientRecordId(
      'transfer:$transferId:in',
    );
    if (outgoing?.walletId == null || incoming?.walletId == null) return null;
    return _transferFromLocalRows(database, transferId, outgoing!, incoming!);
  }

  if (storedFirst) {
    final transfer = await stored();
    if (transfer != null) return transfer;
  }

  try {
    final row = await Supabase.instance.client
        .from('account_transfers')
        .select(
          'id, from_account_id, to_account_id, amount_cents, currency, to_amount_cents, to_currency, exchange_rate::text, fee_amount_cents, fee_expense_id, transfer_contract_version, date, time, note, created_by_user_id, household_id, created_at, updated_at',
        )
        .eq('id', transferId)
        .maybeSingle();
    if (row is Map<String, dynamic>) {
      final transfer = WalletTransfer.fromJson(row);
      // The legs only: the fee expense arrives with the sync, with the
      // details its owner gave it.
      await database.upsertTransactions(
        buildWalletTransferFeedEntries(
          transferJson: row,
          fallbackUserId: row['created_by_user_id'] as String,
          fromWallet: wallets
              .where((wallet) => wallet.id == transfer.fromAccountId)
              .firstOrNull,
          toWallet: wallets
              .where((wallet) => wallet.id == transfer.toAccountId)
              .firstOrNull,
        ).where((entry) => entry.transferFeeTransferId == null).toList(),
      );
      // The stored transfer, with its exact rate.
      return transfer;
    }
  } catch (_) {
    // Offline reads and locally queued transfers use the paired SQLite rows.
  }
  return stored();
}

/// A transfer from its rows on this device: each leg is native to its
/// wallet and the fee is its own row. Without the server's record the rate
/// is known only between equal currencies; the editor derives one from the
/// two amounts otherwise, and the edit's baseline leaves it out.
Future<WalletTransfer> _transferFromLocalRows(
  MonekoDatabase database,
  String transferId,
  ExpenseEntry outgoing,
  ExpenseEntry incoming,
) async {
  final fee = (await database.getWalletTransferEntries(
    transferId,
  )).where((entry) => entry.transferFeeTransferId != null).firstOrNull;
  final currency = outgoing.currency ?? incoming.currency ?? 'USD';
  final toCurrency = incoming.currency ?? currency;
  return WalletTransfer(
    id: transferId,
    fromAccountId: outgoing.walletId!,
    toAccountId: incoming.walletId!,
    amountCents: outgoing.amountCents,
    currency: currency,
    toAmountCents: incoming.amountCents,
    toCurrency: toCurrency,
    exchangeRate: currency == toCurrency ? '1' : null,
    feeAmountCents: fee?.amountCents ?? 0,
    feeExpenseId: fee?.id,
    transferContractVersion: currency == toCurrency && fee == null ? 1 : 2,
    date: outgoing.date,
    time: outgoing.transferTime,
    createdAt: outgoing.createdAt,
    updatedAt: outgoing.updatedAt,
    note: _normalizedNote(outgoing.rawText),
  );
}

bool _isSameCalendarDay(DateTime left, DateTime right) =>
    left.year == right.year &&
    left.month == right.month &&
    left.day == right.day;

TimeOfDay _parseTransferTime(String time) {
  final parts = time.split(':');
  return TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1]));
}

String _formatTransferTime(TimeOfDay time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:00';

String? _normalizedNote(String? value) {
  final note = value?.trim();
  if (note == null || note.isEmpty) return null;
  final normalized = note.toLowerCase();
  return normalized == 'transfer in' || normalized == 'transfer out'
      ? null
      : note;
}
