import 'package:flutter/material.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/features/pockets/presentation/widgets/pocket_editor_form_parts.dart';

/// "Auto-add other currencies" for one Pocket: whether automatic category
/// matching also adds other-currency expenses. Expenses added explicitly
/// count in any currency either way. A settings row for a
/// [PocketEditorGroup]; the editor only includes it when the Space can track
/// every currency in a Pocket. The long explanation sits behind the info hint
/// so the row stays one line.
class PocketCurrencyTrackingSwitch extends StatelessWidget {
  const PocketCurrencyTrackingSwitch({
    super.key,
    required this.value,
    required this.currency,
    required this.onChanged,
  });

  final bool value;
  final String currency;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return PocketEditorSwitchRow(
      title: l10n.pocketAutoAddOtherCurrencies,
      infoMessage: l10n.pocketAutoAddOtherCurrenciesHint(
        currency.trim().toUpperCase(),
      ),
      value: value,
      onChanged: onChanged,
    );
  }
}
