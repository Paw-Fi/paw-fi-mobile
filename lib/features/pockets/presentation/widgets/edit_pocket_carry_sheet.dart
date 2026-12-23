import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:intl/intl.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/utils/intl_locale.dart';
import 'package:moneko/features/pockets/domain/entities/pocket_envelope.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/utils/amount_input_formatter.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

class EditPocketCarrySheet extends HookWidget {
  const EditPocketCarrySheet({
    super.key,
    required this.pocket,
    required this.periodStart,
    required this.periodEnd,
    required this.onSave,
  });

  final PocketEnvelope pocket;
  final DateTime periodStart;
  final DateTime periodEnd;
  final Future<void> Function(int?) onSave;

  static Future<void> show(
    BuildContext context, {
    required PocketEnvelope pocket,
    required DateTime periodStart,
    required DateTime periodEnd,
    required Future<void> Function(int?) onSave,
  }) async {
    await MonekoBottomSheet.show<void>(
      context: context,
      title: context.l10n.pocketEditCurrentCarry,
      isScrollControlled: true,
      onCloseWithContext: (context) => Navigator.of(context).pop(),
      builder: (context) => EditPocketCarrySheet(
        pocket: pocket,
        periodStart: periodStart,
        periodEnd: periodEnd,
        onSave: onSave,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final localeName = intlSafeLocaleName(Localizations.localeOf(context));
    final formatter = NumberFormat.decimalPattern(localeName)
      ..maximumFractionDigits = 2;
    final dateFormat = DateFormat.yMMMd(localeName);
    final controller = useTextEditingController(
      text: formatter.format(pocket.effectiveCarryCents / 100),
    );
    useListenable(controller);
    final reset = useState(false);
    final saving = useState(false);
    final saveFailed = useState(false);
    final rawAmount = controller.text.trim();
    final cents = _parseCarryCents(rawAmount, formatter);
    final valid = reset.value || cents != null;
    final target = reset.value ? null : cents;
    final fromCents = pocket.effectiveCarryCents;
    final preview = valid ? pocket.withCarryOverride(target) : null;

    String money(int value) => NumberFormat.simpleCurrency(
          name: pocket.currency,
          locale: localeName,
        ).format(value / 100);

    Future<void> save() async {
      if (!valid || saving.value) return;
      FocusManager.instance.primaryFocus?.unfocus();
      saving.value = true;
      saveFailed.value = false;
      try {
        await onSave(target);
        if (context.mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
          Navigator.of(context).pop();
        }
      } on PocketsEarlierChangeWaiting {
        // Already reported app-wide, with what to do about it.
      } catch (_) {
        if (context.mounted) saveFailed.value = true;
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        24,
        8,
        24,
        24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${dateFormat.format(periodStart)} – ${dateFormat.format(periodEnd)}',
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: colors.mutedForeground),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('carry-target-input'),
              controller: controller,
              enabled: !saving.value,
              keyboardType: const TextInputType.numberWithOptions(
                signed: true,
                decimal: true,
              ),
              inputFormatters: [AmountInputFormatter(pocket.currency)],
              onChanged: (_) {
                reset.value = false;
                saveFailed.value = false;
              },
              decoration: InputDecoration(
                labelText: l10n.pocketCarryThisCycle,
                suffixText: pocket.currency,
                errorText: rawAmount.isNotEmpty && !valid
                    ? l10n.pocketCarryInvalidAmount
                    : null,
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: saving.value || reset.value
                    ? null
                    : () {
                        controller.text = formatter.format(
                          (pocket.inheritedCarryCents +
                                  pocket.openingRolloverCents) /
                              100,
                        );
                        reset.value = true;
                        saveFailed.value = false;
                      },
                child: Text(l10n.pocketCarryUseAutomatic),
              ),
            ),
            const SizedBox(height: 12),
            AnimatedSize(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              alignment: AlignmentDirectional.topStart,
              child: preview == null
                  ? const SizedBox(height: 84)
                  : Semantics(
                      liveRegion: true,
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: colors.sheetElementBackground,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${money(fromCents)} → ${money(preview.effectiveCarryCents)}',
                            ),
                            Text(
                              l10n.pocketCarryRemainingPreview(
                                money(preview.remainingCents),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
            if (saveFailed.value) ...[
              const SizedBox(height: 8),
              Text(
                l10n.pocketCarrySaveFailed,
                style: TextStyle(color: colors.error),
              ),
            ],
            const SizedBox(height: 20),
            PrimaryAdaptiveButton(
              onPressed: valid && !saving.value ? save : null,
              child: Text(saving.value ? l10n.loading : l10n.save),
            ),
          ],
        ),
      ),
    );
  }
}

int? _parseCarryCents(String input, NumberFormat formatter) {
  final parsed = formatter.tryParse(input);
  if (parsed == null || !parsed.isFinite) return null;
  final parts = input.split(formatter.symbols.DECIMAL_SEP);
  if (parts.length > 2) return null;

  final wholeText = parts.first;
  final whole = switch (wholeText) {
    '' || '-' || '+' => 0,
    _ => formatter.tryParse(wholeText)?.abs(),
  };
  if (whole == null ||
      !whole.isFinite ||
      whole != whole.truncate() ||
      whole > 90071992547409) {
    return null;
  }

  final fractionText = parts.length == 2 ? parts.last : '';
  final fractionLength = fractionText.runes.length;
  if (fractionLength > 2) return null;
  final localZero = formatter.symbols.ZERO_DIGIT.runes.single;
  var fraction = 0;
  for (final code in fractionText.runes) {
    final digit = code >= 48 && code <= 57 ? code - 48 : code - localZero;
    if (digit < 0 || digit > 9) return null;
    fraction = fraction * 10 + digit;
  }
  final cents =
      whole.toInt() * 100 + (fractionLength == 1 ? fraction * 10 : fraction);
  if (cents > 9007199254740991) return null;
  return parsed.isNegative ? -cents : cents;
}
