import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/household_settlement_outbox_dispatcher.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/domain/entities/former_space_balance.dart';
import 'package:moneko/features/households/domain/entities/settlement_v2.dart';
import 'package:moneko/features/households/presentation/held_settlement_l10n.dart';
import 'package:moneko/features/households/presentation/providers/former_space_balances_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';
import 'package:uuid/uuid.dart';

typedef _OpenSettlement = ({
  LocalMutationOutboxData mutation,
  LocalHouseholdSettlementMutationPayload payment,
});

/// Balances with people in Spaces the user left or was removed from. Each one
/// can be marked as settled; nothing else of those Spaces is shown. Below
/// them, payments of any Space that were not recorded, until the user
/// dismisses them. Hidden while there is nothing to show (or known yet, as
/// offline or just back online); a failed read says so.
class FormerSpaceBalancesSection extends ConsumerStatefulWidget {
  const FormerSpaceBalancesSection({super.key});

  @override
  ConsumerState<FormerSpaceBalancesSection> createState() =>
      _FormerSpaceBalancesSectionState();
}

class _FormerSpaceBalancesSectionState
    extends ConsumerState<FormerSpaceBalancesSection> {
  final Set<String> _pending = <String>{};

  @override
  Widget build(BuildContext context) {
    final read = ref.watch(formerSpaceBalancesProvider);
    final balances = read.valueOrNull ?? const <FormerSpaceBalance>[];
    final hasReadError =
        read.hasError &&
        !read.isReloading &&
        ref.watch(networkReachabilityProvider).valueOrNull != false;
    final open = <_OpenSettlement>[
      for (final mutation
          in ref.watch(openSettlementsProvider).valueOrNull ??
              const <LocalMutationOutboxData>[])
        (
          mutation: mutation,
          payment: LocalHouseholdSettlementMutationPayload.fromJson(
            jsonDecode(mutation.payloadJson) as Map<String, dynamic>,
          ),
        ),
    ];
    bool isHeld(_OpenSettlement settlement) =>
        settlement.mutation.status == localMutationStatusNeedsReview;
    final held = open.where(isHeld).toList(growable: false);
    final waiting = open.where((settlement) => !isHeld(settlement));
    final withoutOwner =
        ref.watch(settlementsWithoutOwnerProvider).valueOrNull ??
        const <SettlementWithoutOwner>[];
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child:
            balances.isEmpty &&
                !hasReadError &&
                held.isEmpty &&
                withoutOwner.isEmpty
            ? const SizedBox(width: double.infinity)
            : _buildList(
                context,
                balances,
                waiting,
                held,
                withoutOwner,
                hasReadError: hasReadError,
                isReading: read.isLoading,
              ),
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    List<FormerSpaceBalance> balances,
    Iterable<_OpenSettlement> waiting,
    List<_OpenSettlement> held,
    List<SettlementWithoutOwner> withoutOwner, {
    required bool hasReadError,
    required bool isReading,
  }) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    Widget heading(String text) => Text(
      text,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: colorScheme.foreground,
      ),
    );
    return Padding(
      key: const ValueKey('former-space-balances'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (balances.isNotEmpty || hasReadError)
            heading(l10n.formerSpaceBalancesTitle),
          if (hasReadError)
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.errorLoadingData,
                    style: TextStyle(color: colorScheme.destructive),
                  ),
                ),
                TextButton(
                  onPressed: isReading
                      ? null
                      : () => ref.invalidate(formerSpaceBalancesProvider),
                  child: Text(l10n.retry),
                ),
              ],
            ),
          if (balances.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              l10n.formerSpaceBalancesDescription,
              style: TextStyle(
                fontSize: 13,
                color: colorScheme.mutedForeground,
              ),
            ),
            const SizedBox(height: 8),
          ],
          for (final balance in balances)
            _FormerSpaceBalanceRow(
              key: ValueKey(balance.key),
              balance: balance,
              isPending: _pending.contains(balance.key),
              isWaiting: waiting.any(
                (settlement) =>
                    settlement.payment.householdId == balance.householdId &&
                    settlement.payment.memberUserId == balance.otherUserId &&
                    settlement.payment.currency ==
                        balance.currency.toUpperCase(),
              ),
              onSettle: () => _settle(balance),
            ),
          if (held.isNotEmpty || withoutOwner.isNotEmpty) ...[
            if (balances.isNotEmpty || hasReadError) const SizedBox(height: 8),
            heading(l10n.heldSettlementsHeading),
          ],
          for (final settlement in held)
            _HeldSettlementRow(
              key: ValueKey(settlement.mutation.clientMutationId),
              payment: settlement.payment,
              recordedAt: settlement.mutation.createdAt,
              reason: l10n.heldSettlementReasonFor(
                settlement.mutation.lastError,
              ),
              onDismiss: () => _dismiss(settlement.mutation),
            ),
          for (final settlement in withoutOwner)
            _HeldSettlementRow(
              key: ValueKey(settlement.clientMutationId),
              payment: null,
              recordedAt: settlement.recordedAt,
              reason: l10n.heldSettlementOwnerUnknown,
              onDismiss: () =>
                  _dismissWithoutOwner(settlement.clientMutationId),
            ),
        ],
      ),
    );
  }

  Future<void> _dismiss(LocalMutationOutboxData mutation) async {
    final database = await ref.read(localDatabaseProvider.future);
    await database.discardMutationReviewIfPayloadMatches(
      clientMutationId: mutation.clientMutationId,
      expectedPayloadJson: mutation.payloadJson,
    );
    if (mounted) ref.invalidate(openSettlementsProvider);
  }

  Future<void> _dismissWithoutOwner(String clientMutationId) async {
    final userId = ref.read(authProvider).uid;
    final database = await ref.read(localDatabaseProvider.future);
    database.dismissSettlementWithoutOwner(userId, clientMutationId);
    if (mounted) ref.invalidate(settlementsWithoutOwnerProvider);
  }

  Future<void> _settle(FormerSpaceBalance balance) async {
    if (_pending.contains(balance.key)) return;
    final l10n = context.l10n;
    final name =
        balance.otherDisplayName ?? l10n.formerSpaceBalanceUnknownPerson;
    final amount = formatCurrency(
      balance.amountCents / 100,
      balance.currency,
      context: context,
    );
    final confirmed = await MonekoAlertDialog.show(
      context: context,
      title: l10n.formerSpaceBalanceSettleConfirmTitle,
      description: l10n.formerSpaceBalanceSettleConfirmBody(amount, name),
      confirmLabel: l10n.formerSpaceBalanceSettle,
      cancelLabel: l10n.cancel,
    );
    if (confirmed?.confirmed != true || !mounted) return;

    setState(() => _pending.add(balance.key));
    final toastContext = Navigator.of(context, rootNavigator: true).context;
    final container = ProviderScope.containerOf(context, listen: false);
    MonekoDatabase? database;
    LocalMutationOutboxData? queued;
    try {
      final store = await container.read(localDatabaseProvider.future);
      database = store;
      // Stored before it is sent: without a reply the queue asks again with
      // the same key.
      queued = await store.enqueueHouseholdSettlementMutation(
        userId: container.read(authProvider).uid,
        householdId: balance.householdId,
        memberUserId: balance.otherUserId,
        mode: 'both',
        amountCents: balance.amountCents,
        currency: balance.currency,
        note: null,
        expectedSnapshotToken: balance.snapshotToken,
        clientMutationId: const Uuid().v4(),
      );
      final status = await settleFormerSpaceBalance(
        container.read(householdServiceProvider),
        balance,
        clientMutationId: queued.clientMutationId,
      );
      // Else the queue sent it at the same time, and tells the user.
      final isSettledHere = await store.markMutationSyncedIfPayloadMatches(
        clientMutationId: queued.clientMutationId,
        expectedPayloadJson: queued.payloadJson,
      );
      if (!isSettledHere || !toastContext.mounted) return;
      switch (status) {
        case SettlementWriteStatusV2.applied:
          AppToast.success(toastContext, l10n.formerSpaceBalanceSettled);
        case SettlementWriteStatusV2.snapshotConflict:
        case SettlementWriteStatusV2.nothingToSettle:
          AppToast.warning(toastContext, l10n.formerSpaceBalanceChanged);
      }
    } catch (error) {
      final payment = queued;
      final isRefused =
          payment != null &&
          isHouseholdSettlementRefusal(error) &&
          await database!.markMutationCancelledIfPayloadMatches(
            clientMutationId: payment.clientMutationId,
            expectedPayloadJson: payment.payloadJson,
            error: error,
            // The queue is sending it: it reaches the same answer.
            includeSyncing: false,
          );
      // This payment, or an earlier one that kept it from being stored.
      final isWaiting =
          await database?.hasPendingHouseholdSettlementMutations(
            householdId: balance.householdId,
            memberUserId: balance.otherUserId,
            currency: balance.currency,
          ) ??
          false;
      if (isWaiting) {
        scheduleMobileOutboxDrain(container);
        if (toastContext.mounted) {
          AppToast.info(toastContext, l10n.pendingSettlement);
        }
      } else if (error is SettlementWaitsForPaymentError) {
        if (toastContext.mounted) {
          AppToast.info(toastContext, l10n.settlementWaitsForPayment);
        }
      } else if ((payment == null || isRefused) && toastContext.mounted) {
        AppToast.error(
          toastContext,
          isHouseholdSettlementUnavailable(error)
              ? l10n.heldSettlementReason
              : l10n.formerSpaceBalanceSettleFailed,
          originalError: error,
        );
      }
      // Otherwise the queue has settled it meanwhile and told the user.
    } finally {
      // The server answer is authoritative; reload the remaining balances.
      container.invalidate(formerSpaceBalancesProvider);
      container.invalidate(openSettlementsProvider);
      if (mounted) setState(() => _pending.remove(balance.key));
    }
  }
}

class _FormerSpaceBalanceRow extends StatelessWidget {
  const _FormerSpaceBalanceRow({
    super.key,
    required this.balance,
    required this.isPending,
    required this.isWaiting,
    required this.onSettle,
  });

  final FormerSpaceBalance balance;
  final bool isPending;

  /// Sent without a reply yet; the queue resolves it.
  final bool isWaiting;
  final VoidCallback onSettle;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final name =
        balance.otherDisplayName ?? l10n.formerSpaceBalanceUnknownPerson;
    final amount = formatCurrency(
      balance.amountCents / 100,
      balance.currency,
      context: context,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  balance.userOwes
                      ? l10n.formerSpaceBalanceYouOwe(name, amount)
                      : l10n.formerSpaceBalanceOwesYou(name, amount),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: colorScheme.foreground,
                  ),
                ),
                if (balance.householdName != null)
                  Text(
                    balance.householdName!,
                    style: TextStyle(
                      fontSize: 13,
                      color: colorScheme.mutedForeground,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: isPending
                ? const SizedBox(
                    key: ValueKey('pending'),
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : isWaiting
                ? Text(
                    key: const ValueKey('waiting'),
                    l10n.pendingSettlement,
                    style: TextStyle(
                      fontSize: 13,
                      color: colorScheme.mutedForeground,
                    ),
                  )
                : TextButton(
                    key: const ValueKey('settle'),
                    onPressed: onSettle,
                    child: Text(l10n.formerSpaceBalanceSettle),
                  ),
          ),
        ],
      ),
    );
  }
}

class _HeldSettlementRow extends StatelessWidget {
  const _HeldSettlementRow({
    super.key,
    required this.payment,
    required this.recordedAt,
    required this.reason,
    required this.onDismiss,
  });

  /// Null when it may be another account's payment.
  final LocalHouseholdSettlementMutationPayload? payment;
  final DateTime recordedAt;
  final String reason;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final payment = this.payment;
    final date = DateFormat.yMMMd(
      Localizations.localeOf(context).toString(),
    ).format(recordedAt.toLocal());
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  payment == null
                      ? date
                      : l10n.heldSettlementTitle(
                          formatCurrency(
                            payment.amountCents / 100,
                            payment.currency,
                            context: context,
                          ),
                          date,
                        ),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: colorScheme.foreground,
                  ),
                ),
                if (payment?.note case final note?)
                  Text(
                    note,
                    style: TextStyle(
                      fontSize: 13,
                      color: colorScheme.mutedForeground,
                    ),
                  ),
                Text(
                  reason,
                  style: TextStyle(
                    fontSize: 13,
                    color: colorScheme.mutedForeground,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          TextButton(onPressed: onDismiss, child: Text(l10n.dismiss)),
        ],
      ),
    );
  }
}
