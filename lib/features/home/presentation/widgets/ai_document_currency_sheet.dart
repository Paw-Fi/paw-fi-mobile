import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/core/ui/widgets/transaction_currency_picker.dart';
import 'package:moneko/core/utils/date_formatter.dart';
import 'package:moneko/features/home/presentation/ai_document_currency_l10n.dart';
import 'package:moneko/features/home/presentation/services/ai_document_currency.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:moneko/shared/widgets/modal_sheet_handle.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

/// The chosen currency of every row, or [isCancelled]: remove the document.
typedef AiDocumentCurrencyResult = ({
  Map<int, String> currencies,
  bool isCancelled,
});

/// Asks which currency the [rows] of a document are in. Null: closed, the
/// document keeps waiting.
Future<AiDocumentCurrencyResult?> showAiDocumentCurrencySheet(
  BuildContext context,
  List<AiMissingCurrencyRow> rows,
) => showModalBottomSheet<AiDocumentCurrencyResult>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  backgroundColor: Theme.of(context).colorScheme.sheetBackground,
  builder: (_) => AiDocumentCurrencySheet(rows: rows),
);

class AiDocumentCurrencySheet extends HookWidget {
  const AiDocumentCurrencySheet({super.key, required this.rows});

  final List<AiMissingCurrencyRow> rows;

  @override
  Widget build(BuildContext context) {
    final choices = useState<AiRowCurrencies>(const {});
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isComplete = rows.every(
      (row) => choices.value.containsKey(row.index),
    );

    void complete({bool isCancelled = false}) {
      if (ModalRoute.of(context)?.isCurrent != true) return;
      if (!isCancelled) HapticFeedback.selectionClick();
      Navigator.of(context).pop<AiDocumentCurrencyResult>((
        currencies: {
          for (final MapEntry(:key, :value) in choices.value.entries)
            key: value.code,
        },
        isCancelled: isCancelled,
      ));
    }

    Future<void> choose(AiMissingCurrencyRow row) async {
      final code = await showCurrencyPicker(
        context: context,
        currentCurrency: choices.value[row.index]?.code ?? '',
      );
      if (code == null || !context.mounted) return;
      choices.value = chooseRowCurrency(rows, choices.value, row.index, code);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Center(child: ModalSheetHandle()),
          const SizedBox(height: 20),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: rows.length + 1,
              separatorBuilder: (_, position) => position == 0
                  ? const SizedBox(height: 8)
                  : Divider(height: 1, color: scheme.sheetBorder),
              itemBuilder: (context, position) {
                // Scrolls with the rows, so large text leaves room for them.
                if (position == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.selectCurrency, style: textTheme.titleLarge),
                      const SizedBox(height: 8),
                      Text(
                        l10n.aiFileCurrencyMissing,
                        style: textTheme.bodyMedium?.copyWith(
                          color: scheme.mutedForeground,
                        ),
                      ),
                    ],
                  );
                }
                final row = rows[position - 1];
                return _CurrencyRow(
                  row: row,
                  code: choices.value[row.index]?.code,
                  onChoose: () => choose(row),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          PrimaryAdaptiveButton(
            onPressed: isComplete ? complete : null,
            child: Text(l10n.continueAction),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => complete(isCancelled: true),
            child: Text(l10n.cancel),
          ),
        ],
      ),
    );
  }
}

class _CurrencyRow extends StatelessWidget {
  const _CurrencyRow({
    required this.row,
    required this.code,
    required this.onChoose,
  });

  final AiMissingCurrencyRow row;
  final String? code;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final date = formatLocalizedDate(context, row.date, includeYear: true);
    final number = formatLocalizedNumber(context, row.amount);
    final amount = row.written.isEmpty ? number : '${row.written} $number';
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (row.label.isNotEmpty)
          Text(
            row.label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodyLarge,
          ),
        Text(
          '$date · $amount',
          style: textTheme.bodyMedium?.copyWith(color: scheme.mutedForeground),
        ),
      ],
    );
    final picker = OutlinedButton(
      onPressed: onChoose,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48),
        side: BorderSide(color: scheme.sheetBorder),
      ),
      child: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200),
        child: Text(code ?? context.l10n.selectCurrency, key: ValueKey(code)),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: MonekoTextScale.isAtLeast(context, 1.25)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [details, const SizedBox(height: 8), picker],
            )
          : Row(
              children: [
                Expanded(child: details),
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * 0.4,
                  ),
                  child: picker,
                ),
              ],
            ),
    );
  }
}
