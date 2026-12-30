import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_kind.dart';
import 'package:moneko/features/bank_payments/presentation/bank_payment_l10n.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/sheet_scrollable_body.dart';

/// A [kind] of null leaves it to Moneko again.
typedef BankPaymentChoice = ({BankPaymentKind? kind, bool isForSimilar});

/// Asks what a payment is. Null when the sheet is closed without a choice.
Future<BankPaymentChoice?> showBankPaymentKindSheet(
  BuildContext context, {
  required bool isIncome,
  BankPaymentKind? selected,

  /// Whether it is for similar ones to begin with, which the user can change.
  /// Null when there is nothing to choose.
  bool? isForSimilar,
  bool canReset = false,
}) => MonekoBottomSheet.show<BankPaymentChoice>(
  context: context,
  isScrollControlled: true,
  title: context.l10n.importEditTypeLabel,
  onClose: () => Navigator.of(context).pop(),
  builder: (context) => _BankPaymentKindOptions(
    isIncome: isIncome,
    selected: selected,
    isForSimilar: isForSimilar,
    canReset: canReset,
  ),
);

class _BankPaymentKindOptions extends HookWidget {
  const _BankPaymentKindOptions({
    required this.isIncome,
    required this.selected,
    required this.isForSimilar,
    required this.canReset,
  });

  final bool isIncome;
  final BankPaymentKind? selected;
  final bool? isForSimilar;
  final bool canReset;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final similar = useState(isForSimilar ?? false);

    void choose(BankPaymentKind? kind) =>
        Navigator.of(context).pop((kind: kind, isForSimilar: similar.value));

    return SafeArea(
      top: false,
      child: SheetScrollableBody(
        scrollKey: const ValueKey('bank-payment-kinds'),
        footer: [
          if (isForSimilar != null)
            MergeSemantics(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                title: Text(
                  l10n.bankPaymentSimilarToo,
                  style: TextStyle(
                    fontSize: 14,
                    color: Theme.of(context).colorScheme.foreground,
                  ),
                ),
                trailing: AdaptiveSwitch(
                  value: similar.value,
                  onChanged: (value) => similar.value = value,
                ),
                onTap: () => similar.value = !similar.value,
              ),
            ),
          const SizedBox(height: 12),
        ],
        children: [
          for (final kind in BankPaymentKind.optionsFor(isIncome: isIncome))
            _Option(
              title: l10n.bankPaymentKindLabel(kind, isIncome: isIncome),
              subtitle: l10n.bankPaymentEffect(kind),
              isSelected: kind == selected,
              onTap: () => choose(kind),
            ),
          if (canReset)
            _Option(
              title: l10n.bankPaymentLetMonekoDecide,
              onTap: () => choose(null),
            ),
        ],
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.title,
    required this.onTap,
    this.subtitle,
    this.isSelected = false,
  });

  final String title;
  final String? subtitle;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      selected: isSelected,
      title: Text(
        title,
        style: TextStyle(
          fontSize: 16,
          fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
          color: colorScheme.foreground,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              style: TextStyle(
                fontSize: 13,
                color: colorScheme.mutedForeground,
              ),
            ),
      trailing: isSelected
          ? Icon(Icons.check_rounded, color: colorScheme.primary)
          : null,
      onTap: onTap,
    );
  }
}
