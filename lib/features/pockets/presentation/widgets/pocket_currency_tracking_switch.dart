import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/pockets/presentation/pockets_v2_l10n.dart';

/// "Auto-add other currencies" for one Pocket: whether automatic category
/// matching also adds other-currency expenses. Expenses added explicitly
/// count in any currency either way. Hidden (zero height) until the Space can
/// track every currency in a Pocket.
class PocketCurrencyTrackingSwitch extends StatelessWidget {
  const PocketCurrencyTrackingSwitch({
    super.key,
    required this.isVisible,
    required this.value,
    required this.currency,
    required this.onChanged,
  });

  final bool isVisible;
  final bool value;
  final String currency;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return AnimatedSize(
      duration: duration,
      curve: Curves.easeOutCubic,
      alignment: AlignmentDirectional.topStart,
      child: !isVisible
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: 20),
              child: MergeSemantics(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onChanged == null ? null : () => onChanged!(!value),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colorScheme.sheetElementBackground,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: colorScheme.border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l10n.pocketAutoAddOtherCurrencies,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.foreground,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                l10n.pocketAutoAddOtherCurrenciesHint(
                                  currency.trim().toUpperCase(),
                                ),
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.25,
                                  color: colorScheme.mutedForeground,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        AdaptiveSwitch(value: value, onChanged: onChanged),
                      ],
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
