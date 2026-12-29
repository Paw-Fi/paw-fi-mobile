import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/models/user_contact.dart';
import 'package:moneko/features/home/presentation/widgets/pocket_save_review_sheet.dart';
import 'package:moneko/features/home/presentation/widgets/unified_transaction_sheet.dart';
import 'package:moneko/features/recurring/domain/models/recurring_transaction.dart';
import 'package:moneko/features/recurring/domain/utils/recurring_projection.dart';
import 'package:moneko/features/recurring/presentation/widgets/add_recurring_sheet.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/widgets/confirm_recurring_occurrence_sheet.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/domain/entities/wallet_transfer.dart';
import 'package:moneko/features/wallets/presentation/widgets/wallet_transfer_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;

/// English fallback until the strings in translations.json are exported to
/// the localization catalogs.
extension TransactionDetailsSheetRouterL10nX on AppLocalizations {
  String get recurringPaymentCouldNotOpen =>
      "Couldn't open this recurring payment. Check your connection and try "
      'again.';

  String get recurringPaymentNoLongerExists =>
      'This recurring payment no longer exists.';
}

/// Which editor the router opened; used only by tests through
/// [debugTransactionDetailsSheetOpener].
@visibleForTesting
enum TransactionDetailsSheetKind {
  recurringEditor,
  recurringOccurrence,
  confirmRecurringOccurrence,
  walletTransfer,
  transaction,
}

/// Replaces the sheet presentation in tests so routing can be asserted
/// without building every editor.
@visibleForTesting
Future<bool?> Function(
  TransactionDetailsSheetKind kind,
  RecurringTransaction? recurringTransaction,
)?
debugTransactionDetailsSheetOpener;

Future<bool?> _open(
  TransactionDetailsSheetKind kind,
  RecurringTransaction? recurringTransaction,
  Future<bool?> Function() open,
) {
  final override = debugTransactionDetailsSheetOpener;
  return override == null ? open() : override(kind, recurringTransaction);
}

Future<bool?> showTransactionDetailsSheet(
  BuildContext context, {
  required ExpenseEntry expense,
  required Map<String, RecurringTransaction> recurringTransactionsById,
  RecurringOccurrenceTimelineItem? recurringOccurrence,
  String? recurringIdForOccurrence,
  UserContact? contact,
  List<WalletEntity> transferWallets = const <WalletEntity>[],
  ValueChanged<WalletTransfer>? onTransferUpdated,
  ValueChanged<WalletTransfer>? onTransferDeleted,
}) async {
  // A save held because its explicit Pocket could not accept it opens its
  // review: the draft is corrected and saved again, or discarded.
  if (expense.id.startsWith('optimistic_') &&
      await PocketSaveReviewSheet.showIfHeld(
        context,
        transactionId: expense.id,
      )) {
    return false;
  }
  if (!context.mounted) return false;

  // A projected (upcoming) row always opens its recurring editor; it is never
  // an ordinary transaction, so it must not fall through to that editor.
  final recurringId = extractRecurringTransactionIdFromProjectedExpenseId(
    expense.id,
  );
  if (recurringId != null) {
    final resolution = await _resolveRecurringTemplate(
      context,
      recurringId: recurringId,
      recurringTransactionsById: recurringTransactionsById,
    );
    if (!context.mounted) return false;
    final template = resolution.template;
    if (template == null) {
      _showRecurringUnavailableToast(context, resolution);
      return false;
    }
    return _open(
      TransactionDetailsSheetKind.recurringEditor,
      template,
      () => showAddRecurringSheet(
        context,
        type: template.type,
        existingTransaction: template,
      ),
    );
  }

  // Confirmed occurrences are materialized transactions, but they retain a
  // distinct edit contract. Prefer the occurrence ledger when it is available
  // so legacy feed rows that have not yet been hydrated with provenance still
  // open the occurrence editor rather than the normal transaction editor.
  final isLinked =
      expense.isLinkedToRecurring || recurringOccurrence?.isLinked == true;
  if (recurringOccurrence != null && !isLinked) {
    final recurringTransaction =
        recurringTransactionsById[recurringIdForOccurrence?.trim() ??
            recurringOccurrence.actualTransaction?.parentRecurringId ??
            expense.parentRecurringId ??
            ''];
    if (recurringTransaction != null) {
      await _open(
        TransactionDetailsSheetKind.recurringOccurrence,
        recurringTransaction,
        () async {
          await showLazyRecurringOccurrenceSheet(
            context: context,
            recurringTransaction: recurringTransaction,
            occurrence: recurringOccurrence,
          );
          return false;
        },
      );
      return false;
    }
  }

  // A materialized occurrence keeps its occurrence editor. A paginated or
  // stale parent map can miss the template, so resolve it before routing.
  final actualRecurringId = expense.parentRecurringId?.trim();
  final scheduledOccurrenceDate = expense.scheduledOccurrenceDate;
  if (!isLinked &&
      actualRecurringId != null &&
      actualRecurringId.isNotEmpty &&
      scheduledOccurrenceDate != null) {
    final resolution = await _resolveRecurringTemplate(
      context,
      recurringId: actualRecurringId,
      recurringTransactionsById: recurringTransactionsById,
    );
    if (!context.mounted) return false;
    final template = resolution.template;
    if (template != null) {
      await _open(
        TransactionDetailsSheetKind.confirmRecurringOccurrence,
        template,
        () async {
          await showConfirmRecurringOccurrenceSheet(
            context: context,
            recurringTransaction: template,
            scheduledOccurrenceDate: scheduledOccurrenceDate,
            existingOccurrence: RecurringOccurrenceTimelineItem.fromLocalEntry(
              expense,
            ),
          );
          return false;
        },
      );
      return false;
    }
    // A paid occurrence is a real transaction: when its series cannot be
    // loaded, it stays viewable and editable as an ordinary row.
  }

  if (!context.mounted) return false;
  // A transfer's fee is edited with its transfer, so the fee, both amounts
  // and the rate stay consistent.
  if (isWalletTransferExpenseEntry(expense) ||
      isWalletTransferFeeExpenseEntry(expense)) {
    return _open(
      TransactionDetailsSheetKind.walletTransfer,
      null,
      () => showWalletTransferEditorForExpense(
        context,
        transferExpense: expense,
        wallets: transferWallets,
        onUpdated: onTransferUpdated,
        onDeleted: onTransferDeleted,
      ),
    );
  }

  if (!context.mounted) return false;
  return _open(
    TransactionDetailsSheetKind.transaction,
    null,
    () => showUnifiedTransactionSheet(
      context,
      existingExpense: expense,
      contact: contact,
    ),
  );
}

class _RecurringTemplateResolution {
  const _RecurringTemplateResolution.found(RecurringTransaction this.template)
    : isGone = false;
  const _RecurringTemplateResolution.unavailable()
    : template = null,
      isGone = false;
  const _RecurringTemplateResolution.gone() : template = null, isGone = true;

  final RecurringTransaction? template;

  /// The server reported the template missing or not readable by this user.
  final bool isGone;
}

/// Resolves a recurring template by id: the caller's map, then the local
/// SQLite copy, then the signed-in user's series read (cached or remote).
Future<_RecurringTemplateResolution> _resolveRecurringTemplate(
  BuildContext context, {
  required String recurringId,
  required Map<String, RecurringTransaction> recurringTransactionsById,
}) async {
  final fromMap = recurringTransactionsById[recurringId];
  if (fromMap != null) return _RecurringTemplateResolution.found(fromMap);

  final container = ProviderScope.containerOf(context, listen: false);
  try {
    final database = await container.read(localDatabaseProvider.future);
    final local = await database.getTransactionByIdOrClientRecordId(
      recurringId,
      visibleOnly: true,
    );
    if (local != null && local.isRecurring) {
      return _RecurringTemplateResolution.found(
        recurringTransactionFromExpenseEntry(local),
      );
    }
  } catch (_) {
    // The local copy is an optimization; the series read below decides.
  }

  // The series read only answers for the signed-in user; another member's
  // row is read as that user, never as the row's creator.
  final signedInUserId = container.read(currentUserIdProvider);
  if (signedInUserId == null) {
    return const _RecurringTemplateResolution.unavailable();
  }
  final provider = recurringSeriesDetailProvider(
    RecurringSeriesDetailQuery(
      userId: signedInUserId,
      recurringId: recurringId,
    ),
  );
  try {
    return _RecurringTemplateResolution.found(
      await container.read(provider.future),
    );
  } catch (error) {
    // A failed read must not stay cached, so a later tap retries.
    container.invalidate(provider);
    if (error is FunctionException &&
        (error.status == 403 || error.status == 404)) {
      return const _RecurringTemplateResolution.gone();
    }
    return const _RecurringTemplateResolution.unavailable();
  }
}

void _showRecurringUnavailableToast(
  BuildContext context,
  _RecurringTemplateResolution resolution,
) {
  final l10n = context.l10n;
  AppToast.error(
    context,
    resolution.isGone
        ? l10n.recurringPaymentNoLongerExists
        : l10n.recurringPaymentCouldNotOpen,
    offerReport: false,
  );
}
