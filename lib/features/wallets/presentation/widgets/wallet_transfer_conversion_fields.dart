import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/moneko_text_scaling.dart';
import 'package:moneko/core/theme/widget_text_styles.dart';
import 'package:moneko/core/ui/widgets/custom_text_field.dart';
import 'package:moneko/core/utils/currency_rate_provider.dart';
import 'package:moneko/core/utils/intl_locale.dart';
import 'package:moneko/core/utils/money_parser.dart';
import 'package:moneko/features/utils/number_format_utils.dart';
import 'package:moneko/features/wallets/presentation/state/wallet_transfer_draft.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';

const _transitionDuration = Duration(milliseconds: 200);

/// The sheet's side margin. Rows run edge to edge and inset their content.
const double _gutter = 20;
const double _chevronExtent = 18;
const double _chevronGap = 4;
const double _chevronEndInset = 14;

/// Where a figure ends, with or without a chevron after it.
const double _valueEndInset = _chevronEndInset + _chevronExtent + _chevronGap;

/// A rate typed in the user's locale, as a plain decimal ("1.0825"), or null.
/// Locale digits (Arabic-Indic, Devanagari, Thai, full-width, ...) and the
/// locale's decimal and grouping separators are read; nothing else is.
String? parseTransferRateInput(String value, String locale) {
  final symbols = NumberFormat.decimalPattern(locale).symbols;
  final zeroes = <int>{
    0x30,
    0x660,
    0x6f0,
    0x966,
    0xe50,
    0xff10,
    symbols.ZERO_DIGIT.runes.first,
  };
  final decimal = symbols.DECIMAL_SEP;
  final group = symbols.GROUP_SEP;
  final integer = StringBuffer();
  final fraction = StringBuffer();
  var inFraction = false;
  var groupLength = -1;
  var firstGroupLength = 0;
  var grouped = false;
  for (final rune in value.trim().runes) {
    int? digit;
    for (final zero in zeroes) {
      if (rune >= zero && rune <= zero + 9) digit = rune - zero;
    }
    final character = String.fromCharCode(rune);
    if (digit != null) {
      if (inFraction) {
        fraction.write(digit);
      } else {
        integer.write(digit);
        if (grouped) {
          groupLength++;
        } else {
          firstGroupLength++;
        }
      }
    } else if (!inFraction && (character == decimal || rune == 0x66b)) {
      if (grouped && groupLength != 3) return null;
      inFraction = true;
    } else if (!inFraction && (character == group || rune == 0x66c)) {
      if (integer.isEmpty || (grouped && groupLength != 3)) return null;
      if (!grouped && firstGroupLength > 3) return null;
      grouped = true;
      groupLength = 0;
    } else {
      return null;
    }
  }
  if (grouped && !inFraction && groupLength != 3) return null;
  if (integer.isEmpty || (inFraction && fraction.isEmpty)) return null;
  final text = fraction.isEmpty ? '$integer' : '$integer.$fraction';
  if (text.length > 60) return null;
  return normalizeTransferRate(text);
}

String transferAmountLabel(BuildContext context, int? cents, String currency) =>
    cents == null
    ? context.l10n.notSet
    : '$currency ${formatLocalizedNumber(context, cents / 100)}';

/// The received amount and rate (between wallets of different currencies),
/// the fee and the total the source wallet gives up. Edits go through the
/// draft, which keeps the two principals and the rate consistent. A market
/// rate only suggests a starting value; the saved rate is the one confirmed.
class WalletTransferConversionFields extends HookConsumerWidget {
  const WalletTransferConversionFields({
    super.key,
    required this.seed,
    required this.disabled,
  });

  final WalletTransferDraft seed;
  final bool disabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(walletTransferDraftProvider(seed));
    final controller = ref.read(walletTransferDraftProvider(seed).notifier);
    final needsSuggestion =
        draft.isCrossCurrency &&
        (draft.rate == null ||
            draft.rateOrigin == TransferRateOrigin.suggested);
    final rates = needsSuggestion ? ref.watch(currencyRateTableProvider) : null;
    final table = rates?.valueOrNull;
    useEffect(() {
      if (table == null) return null;
      var active = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!active || disabled) return;
        final from = table.rates[draft.sourceCurrency];
        final to = table.rates[draft.targetCurrency];
        if (from != null && to != null && from > 0 && to > 0) {
          final ratio = to / from;
          if (ratio.isFinite) controller.suggestRate(ratio.toString());
        }
      });
      return () => active = false;
    }, [table, draft.sourceCurrency, draft.targetCurrency, disabled]);

    Future<void> editMoney({required bool fee}) async {
      final cents = fee ? draft.feeCents : draft.targetCents;
      final result = await showCalculatorKeypadSheet(
        context: context,
        initialValue: cents == null ? '' : (cents / 100).toStringAsFixed(2),
        prefix: fee ? draft.sourceCurrency : draft.targetCurrency,
        currency: fee ? draft.sourceCurrency : draft.targetCurrency,
      );
      if (result == null || !context.mounted) return;
      final parsed = tryParseMoneyToCents(result)?.toInt();
      if (parsed == null || parsed < 0 || parsed > maxTransferCents) return;
      if (fee) {
        controller.setFee(parsed);
      } else {
        controller.setTarget(parsed);
      }
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final locale = intlSafeLocaleName(Localizations.localeOf(context));
    final numericRate = num.tryParse(draft.rate ?? '');
    final displayedRate = numericRate == null
        ? ''
        : (numericRate > 0 && numericRate < 0.000000000001
                  ? NumberFormat.scientificPattern(locale)
                  : NumberFormat('0.############', locale))
              .format(numericRate);
    final rateText = draft.rate == null
        ? context.l10n.notSet
        : '1 ${draft.sourceCurrency} = $displayedRate ${draft.targetCurrency}';
    final status = switch (draft.rateOrigin) {
      TransferRateOrigin.suggested =>
        table?.isStale == true
            ? context.l10n.transferStaleRate
            : table?.fetchedAt == null
            ? context.l10n.transferSuggestedRate
            : context.l10n.transferRateAsOf(
                DateFormat.yMMMd(locale).format(table!.fetchedAt!.toLocal()),
              ),
      TransferRateOrigin.calculated => context.l10n.transferCalculatedRate,
      TransferRateOrigin.custom => context.l10n.transferCustomRate,
      TransferRateOrigin.saved => context.l10n.transferSavedRate,
    };
    final mutedStyle = TextStyle(
      fontSize: 13,
      height: 1.35,
      color: colorScheme.mutedForeground,
    );
    final isLoadingSuggestion =
        rates?.isLoading == true && table == null && draft.rate == null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedSize(
          duration: _transitionDuration,
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: _transitionDuration,
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            child: !draft.isCrossCurrency
                ? const SizedBox(
                    key: ValueKey('same-currency'),
                    width: double.infinity,
                  )
                : Column(
                    key: const ValueKey('cross-currency'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _LedgerRow(
                        key: const ValueKey('wallet-transfer-received'),
                        label: context.l10n.transferReceivedAmount,
                        value: transferAmountLabel(
                          context,
                          draft.targetCents,
                          draft.targetCurrency,
                        ),
                        isValuePlaceholder: draft.targetCents == null,
                        onTap: disabled ? null : () => editMoney(fee: false),
                      ),
                      const _LedgerRule(),
                      _LedgerRow(
                        key: const ValueKey('wallet-transfer-rate'),
                        label: context.l10n.transferExchangeRate,
                        value: rateText,
                        multiline: true,
                        isValuePlaceholder: draft.rate == null,
                        onTap: disabled
                            ? null
                            : () async {
                                final rate = await _editRate(context, draft);
                                if (rate != null && context.mounted) {
                                  controller.setRate(rate);
                                }
                              },
                        // Reserved height: the rate note never shifts the form.
                        caption: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: MediaQuery.textScalerOf(
                              context,
                            ).scale(18),
                          ),
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: AnimatedSwitcher(
                              duration: _transitionDuration,
                              child: isLoadingSuggestion
                                  ? Container(
                                      key: const ValueKey('rate-note-skeleton'),
                                      width: 200,
                                      height: 14,
                                      decoration: BoxDecoration(
                                        color: colorScheme.skeletonBase,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                    )
                                  : Text(
                                      draft.rate == null
                                          ? context.l10n.transferRateUnavailable
                                          : status,
                                      key: ValueKey(
                                        'rate-note-${draft.rateOrigin}-${draft.rate == null}',
                                      ),
                                      style: mutedStyle,
                                    ),
                            ),
                          ),
                        ),
                      ),
                      const _LedgerRule(),
                    ],
                  ),
          ),
        ),
        _LedgerRow(
          key: const ValueKey('wallet-transfer-fee'),
          label: context.l10n.transferFee,
          value: transferAmountLabel(
            context,
            draft.feeCents,
            draft.sourceCurrency,
          ),
          onTap: disabled ? null : () => editMoney(fee: true),
          caption: Text(context.l10n.transferFeeExplanation, style: mutedStyle),
        ),
        // The line items above add up to this.
        const _LedgerRule(thickness: 1),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            _gutter,
            16,
            _valueEndInset,
            16,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  context.l10n.transferTotalDeducted,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                    color: colorScheme.foreground,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              AnimatedSwitcher(
                duration: _transitionDuration,
                child: Text(
                  transferAmountLabel(
                    context,
                    draft.totalDebitCents,
                    draft.sourceCurrency,
                  ),
                  key: ValueKey(
                    'total-${draft.totalDebitCents}-${draft.sourceCurrency}',
                  ),
                  style: WidgetTextStyles.roundedNumber(
                    theme,
                    baseStyle: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: draft.totalDebitCents == null
                          ? colorScheme.foreground.withValues(alpha: 0.4)
                          : colorScheme.foreground,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One line of the transfer's breakdown: what it is on the leading side, its
/// figure on the trailing side. Every figure ends on the same edge, so the
/// lines read as one column down to the total.
class _LedgerRow extends StatelessWidget {
  const _LedgerRow({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.multiline = false,
    this.isValuePlaceholder = false,
    this.caption,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;
  final bool multiline;
  final bool isValuePlaceholder;

  /// A note about the figure, set under the line and part of its tap target.
  final Widget? caption;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isEnabled = onTap != null;
    final isLargeText = MonekoTextScale.isAtLeast(context, 1.5);
    final labelText = Text(
      label,
      style: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w400,
        color: isEnabled
            ? colorScheme.foreground
            : colorScheme.foreground.withValues(alpha: 0.4),
      ),
    );
    final valueText = Text(
      value,
      textAlign: isLargeText ? TextAlign.start : TextAlign.end,
      maxLines: isLargeText ? 6 : (multiline ? 3 : 1),
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w500,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: isValuePlaceholder || !isEnabled
            ? colorScheme.foreground.withValues(alpha: 0.4)
            : colorScheme.foreground,
      ),
    );
    // Kept in place while disabled, so the figure does not move.
    final chevron = AnimatedOpacity(
      opacity: isEnabled ? 1 : 0,
      duration: _transitionDuration,
      child: Icon(
        Icons.chevron_right,
        size: _chevronExtent,
        color: colorScheme.mutedForeground.withValues(alpha: 0.5),
      ),
    );

    final line = isLargeText
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              labelText,
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(child: valueText),
                  const SizedBox(width: _chevronGap),
                  chevron,
                ],
              ),
            ],
          )
        : Row(
            children: [
              labelText,
              const SizedBox(width: 16),
              Expanded(child: valueText),
              const SizedBox(width: _chevronGap),
              chevron,
            ],
          );

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
          _gutter,
          15,
          _chevronEndInset,
          15,
        ),
        child: caption == null
            ? line
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  line,
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      end: _gutter - _chevronEndInset,
                    ),
                    child: caption,
                  ),
                ],
              ),
      ),
    );
  }
}

class _LedgerRule extends StatelessWidget {
  const _LedgerRule({this.thickness = 0.5});

  final double thickness;

  @override
  Widget build(BuildContext context) => Divider(
    height: thickness,
    thickness: thickness,
    indent: _gutter,
    endIndent: _gutter,
    color: Theme.of(context).colorScheme.mutedForeground.withValues(alpha: 0.2),
  );
}

/// A fixed part of the rate equation, set inside the field beside the rate.
class _RateEquationPart extends StatelessWidget {
  const _RateEquationPart(this.text, {required this.isLeading});

  final String text;
  final bool isLeading;

  @override
  Widget build(BuildContext context) => Center(
    widthFactor: 1,
    child: Padding(
      padding: EdgeInsetsDirectional.only(
        start: isLeading ? 16 : 8,
        end: isLeading ? 8 : 16,
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w500,
          color: Theme.of(context).colorScheme.mutedForeground,
        ),
      ),
    ),
  );
}

Future<String?> _editRate(BuildContext context, WalletTransferDraft draft) =>
    MonekoBottomSheet.show<String>(
      context: context,
      isScrollControlled: true,
      title: context.l10n.transferExchangeRate,
      builder: (sheetContext) => HookBuilder(
        builder: (context) {
          final theme = Theme.of(context);
          final locale = intlSafeLocaleName(Localizations.localeOf(context));
          final decimal = NumberFormat.decimalPattern(
            locale,
          ).symbols.DECIMAL_SEP;
          final input = useTextEditingController(
            text: (normalizeTransferRate(draft.rate ?? '') ?? '').replaceAll(
              '.',
              decimal,
            ),
          );
          useListenable(input);
          final parsed = parseTransferRateInput(input.text, locale);
          return SingleChildScrollView(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                _gutter,
                8,
                _gutter,
                MediaQuery.viewInsetsOf(context).bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // The field completes the equation it sits in.
                  CustomTextField(
                    key: const ValueKey('transfer-rate-input'),
                    controller: input,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: WidgetTextStyles.roundedNumber(
                      theme,
                      baseStyle: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.foreground,
                      ),
                    ),
                    prefixIcon: _RateEquationPart(
                      '1 ${draft.sourceCurrency} =',
                      isLeading: true,
                    ),
                    suffixIcon: _RateEquationPart(
                      draft.targetCurrency,
                      isLeading: false,
                    ),
                  ),
                  const SizedBox(height: 20),
                  PrimaryAdaptiveButton(
                    onPressed: parsed == null
                        ? null
                        : () => Navigator.of(sheetContext).pop(parsed),
                    child: Text(context.l10n.done),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
