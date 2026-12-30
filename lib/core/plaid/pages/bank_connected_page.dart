import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/plaid/models/connected_bank.dart';
import 'package:moneko/core/plaid/pages/plaid_sync_walkthrough_page.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/bank_payments/domain/bank_import_stage.dart';
import 'package:moneko/features/bank_payments/presentation/providers/bank_import_provider.dart';
import 'package:moneko/features/bank_payments/presentation/widgets/bank_payments_to_check.dart';
import 'package:moneko/features/utils/currency.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/features/wallets/presentation/widgets/create_edit_wallet_sheet.dart';
import 'package:moneko/features/wallets/presentation/widgets/wallet_icon_resolver.dart';
import 'package:moneko/features/wallets/presentation/widgets/wallet_stack_card.dart'
    show noBalanceLabel;
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

/// Shown once a bank is connected. Nothing has to be done here: the payments
/// come in by themselves, also when the page is left.
class BankConnectedPage extends ConsumerWidget {
  const BankConnectedPage({super.key, required this.bank});

  final ConnectedBank bank;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final stage = ref.watch(bankImportProvider(bank.connectionId));
    final wallets = _wallets(
      ref.watch(transferWalletCatalogProvider(bank.householdId)),
    );

    return Scaffold(
      backgroundColor: colorScheme.appBackground,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
                children: [
                  _Heading(name: bank.name, stage: stage),
                  if (stage == BankImportStage.needsReconnect) ...[
                    const SizedBox(height: 20),
                    PrimaryAdaptiveButton.outlined(
                      onPressed: () => unawaited(_reconnect(context)),
                      child: Text(context.l10n.bankConnectionReconnect),
                    ),
                  ],
                  if (wallets.isNotEmpty && stage != BankImportStage.gone) ...[
                    const SizedBox(height: 28),
                    _Wallets(wallets: wallets),
                  ],
                  const BankPaymentsToCheckCard(
                    margin: EdgeInsets.only(top: 20),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: PrimaryAdaptiveButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(context.l10n.done),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Those of the server's answer, and as they are now once this device has
  /// read them again.
  List<WalletEntity> _wallets(List<WalletEntity> stored) {
    final current = {
      for (final wallet in stored)
        if (bank.accountIds.contains(wallet.linkedBankAccountId))
          wallet.id: wallet,
    };
    return [
      for (final wallet in bank.wallets) current.remove(wallet.id) ?? wallet,
      ...current.values,
    ];
  }

  Future<void> _reconnect(BuildContext context) =>
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => PlaidSyncWalkthroughPage(
            connectionId: bank.connectionId,
            targetHouseholdId: bank.householdId,
            flowReason: 'reconnect',
          ),
        ),
      );
}

class _Heading extends StatelessWidget {
  const _Heading({required this.name, required this.stage});

  final String? name;
  final BankImportStage stage;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    final color = stage.needsAttention
        ? colorScheme.warning
        : colorScheme.success;
    const duration = Duration(milliseconds: 250);

    return AnimatedSize(
      duration: duration,
      curve: Curves.easeInOut,
      alignment: Alignment.topCenter,
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: Icon(
              stage.needsAttention
                  ? Icons.sync_problem_rounded
                  : Icons.check_rounded,
              size: 36,
              color: color,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            switch ((stage, name)) {
              (BankImportStage.needsReconnect, _) => l10n.bankNeedsAttention,
              (BankImportStage.gone, _) => l10n.bankConnectionUnavailable,
              (_, final name?) => l10n.bankConnectedTitle(name),
              (_, null) => l10n.bankConnectedTitleUnnamed,
            },
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              height: 1.15,
              color: colorScheme.foreground,
            ),
          ),
          const SizedBox(height: 10),
          Semantics(
            liveRegion: true,
            child: AnimatedSwitcher(
              duration: duration,
              child: Text(
                switch (stage) {
                  BankImportStage.running => l10n.bankImportRunning,
                  BankImportStage.delayed => l10n.bankImportDelayed,
                  BankImportStage.history => l10n.bankImportHistory,
                  BankImportStage.done => l10n.bankImportDone,
                  BankImportStage.needsReconnect =>
                    l10n.thisBankNeedsToBeReconnected,
                  BankImportStage.gone => l10n.bankConnectionRemoved,
                },
                key: ValueKey(stage),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.4,
                  color: colorScheme.mutedForeground,
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          // Keeps its place, so that the wallets below stay where they are.
          SizedBox(
            width: 120,
            height: 4,
            child: AnimatedSwitcher(
              duration: duration,
              child: stage.isWaiting
                  ? LinearProgressIndicator(
                      borderRadius: BorderRadius.circular(2),
                      color: colorScheme.primary,
                      backgroundColor: colorScheme.primary.withValues(
                        alpha: 0.16,
                      ),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _Wallets extends ConsumerWidget {
  const _Wallets({required this.wallets});

  final List<WalletEntity> wallets;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Material(
          color: colorScheme.homeCardSurface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: colorScheme.homeCardBorder),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            children: [
              for (final (index, wallet) in wallets.indexed) ...[
                if (index > 0)
                  Divider(height: 1, color: colorScheme.homeCardBorder),
                _WalletRow(
                  wallet: wallet,
                  onTap: () => unawaited(editWallet(context, ref, wallet)),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          context.l10n.bankWalletsHint,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: colorScheme.mutedForeground),
        ),
      ],
    );
  }
}

class _WalletRow extends StatelessWidget {
  const _WalletRow({required this.wallet, required this.onTap});

  final WalletEntity wallet;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final cents = wallet.currentBalanceCents;
    final balance = formatCurrency(
      cents.abs() / 100,
      wallet.currency,
      context: context,
    );
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            WalletLogoAvatar(
              logoUrl: wallet.logoUrl,
              icon: resolveWalletIcon(wallet.icon),
              baseColor: parseWalletColor(wallet.color, colorScheme.primary),
              size: 36,
              iconSize: 18,
            ),
            const SizedBox(width: 12),
            Expanded(
              // A balance that does not fit next to the name goes below it.
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                children: [
                  Text(
                    wallet.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.foreground,
                    ),
                  ),
                  if (wallet.hasProviderBalance)
                    Text(
                      '${cents < 0 ? '-' : ''}$balance',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.foreground,
                      ),
                    )
                  else
                    Text(
                      noBalanceLabel,
                      semanticsLabel: context.l10n.noData,
                      style: TextStyle(
                        fontSize: 15,
                        color: colorScheme.mutedForeground,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
