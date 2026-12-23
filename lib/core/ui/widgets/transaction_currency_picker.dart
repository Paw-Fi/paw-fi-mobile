import 'package:flutter/material.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/ui/widgets/transaction_selection_sheet.dart';
import 'package:moneko/features/utils/currency.dart';

/// Shows a currency picker for selecting transaction currency
///
/// This is a low-level widget that only handles showing the currency
/// selection UI and returning the selected currency code. It has no
/// knowledge of what will be done with the selected currency.
///
/// [context] - BuildContext for showing the modal
/// [currentCurrency] - Currently selected currency code (e.g., 'USD'), or ''
/// for none: then none is preselected
/// [excluded] - A currency code that is not offered
///
/// Returns the selected currency code or null if cancelled
Future<String?> showCurrencyPicker({
  required BuildContext context,
  required String currentCurrency,
  String? excluded,
}) async {
  final options = getAvailableCurrencyOptions();
  final current = currentCurrency.trim().toUpperCase();
  // The entry's own currency is always offered, or confirming would change it.
  final codes = {
    ...options.keys,
    if (current.isNotEmpty) current,
  }.where((code) => code != excluded).toList()..sort();
  final initial = current.isEmpty || codes.contains(current)
      ? current
      : codes.first;

  final selected = await showTransactionSelectionSheet<String>(
    context: context,
    items: [if (initial.isEmpty) '', ...codes],
    getLabel: (code) => code.isEmpty
        ? context.l10n.selectCurrency
        : [code, ?options[code]].join('  '),
    initial: initial,
  );
  return selected == '' ? null : selected;
}
