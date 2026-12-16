import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/features/households/domain/entities/former_space_balance.dart';
import 'package:moneko/features/households/domain/entities/settlement_v2.dart';
import 'package:moneko/features/households/presentation/providers/former_space_balances_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/space_permissions_l10n.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/shared/widgets/moneko_alert_dialog.dart';
import 'package:uuid/uuid.dart';

/// Balances with people in Spaces the user left or was removed from. Each one
/// can be marked as settled; nothing else of those Spaces is shown. Hidden
/// while there is nothing to settle (or nothing known yet).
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
    final balances =
        ref.watch(formerSpaceBalancesProvider).valueOrNull ??
        const <FormerSpaceBalance>[];
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child: balances.isEmpty
            ? const SizedBox(width: double.infinity)
            : _buildList(context, balances),
      ),
    );
  }

  Widget _buildList(BuildContext context, List<FormerSpaceBalance> balances) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      key: const ValueKey('former-space-balances'),
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.formerSpaceBalancesTitle,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: colorScheme.foreground,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            l10n.formerSpaceBalancesDescription,
            style: TextStyle(fontSize: 13, color: colorScheme.mutedForeground),
          ),
          const SizedBox(height: 8),
          for (final balance in balances)
            _FormerSpaceBalanceRow(
              key: ValueKey(balance.key),
              balance: balance,
              isPending: _pending.contains(balance.key),
              onSettle: () => _settle(balance),
            ),
        ],
      ),
    );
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
    try {
      final status = await settleFormerSpaceBalance(
        ref.read(householdServiceProvider),
        balance,
        clientMutationId: const Uuid().v4(),
      );
      if (!toastContext.mounted) return;
      switch (status) {
        case SettlementWriteStatusV2.applied:
          AppToast.success(toastContext, l10n.formerSpaceBalanceSettled);
        case SettlementWriteStatusV2.snapshotConflict:
        case SettlementWriteStatusV2.nothingToSettle:
          AppToast.warning(toastContext, l10n.formerSpaceBalanceChanged);
      }
    } catch (error) {
      if (toastContext.mounted) {
        AppToast.error(
          toastContext,
          l10n.formerSpaceBalanceSettleFailed,
          originalError: error,
        );
      }
    } finally {
      // The server answer is authoritative; reload the remaining balances.
      ref.invalidate(formerSpaceBalancesProvider);
      if (mounted) setState(() => _pending.remove(balance.key));
    }
  }
}

class _FormerSpaceBalanceRow extends StatelessWidget {
  const _FormerSpaceBalanceRow({
    super.key,
    required this.balance,
    required this.isPending,
    required this.onSettle,
  });

  final FormerSpaceBalance balance;
  final bool isPending;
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
