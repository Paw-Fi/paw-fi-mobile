import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/utils/currency_codes.dart';
import 'package:moneko/shared/widgets/moneko_bottom_sheet.dart';

Future<String?> showCalculatorKeypadSheet({
  required BuildContext context,
  String initialValue = '',
  ValueChanged<String>? onValueChange,
  String? prefix,
  Widget? prefixWidget,
  Widget? header,
  bool allowNegative = false,
  String? currency,
}) {
  return MonekoBottomSheet.show<String>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => CalculatorKeypad(
      initialValue: initialValue,
      onValueChange: onValueChange,
      prefix: prefix,
      prefixWidget: prefixWidget,
      header: header,
      allowNegative: allowNegative,
      currency: currency,
      onConfirm: (value) {
        if (sheetContext.mounted) {
          Navigator.pop(sheetContext, value);
        }
      },
    ),
  );
}

class CalculatorKeypad extends StatefulWidget {
  const CalculatorKeypad({
    super.key,
    required this.onConfirm,
    this.onValueChange,
    this.initialValue = '0',
    this.prefix,
    this.prefixWidget,
    this.header,
    this.allowNegative = false,
    this.currency,
  });

  final String initialValue;
  final ValueChanged<String>? onValueChange;
  final ValueChanged<String> onConfirm;
  final String? prefix;
  final Widget? prefixWidget;
  final Widget? header;
  final bool allowNegative;

  /// What the amount is in. Without decimals, "50,000" is fifty thousand, never
  /// fifty: the decimal key works only for a factor ("× 1.1"). Otherwise an
  /// amount takes two decimals, so "50.000" never stands for fifty.
  final String? currency;

  @override
  State<CalculatorKeypad> createState() => _CalculatorKeypadState();
}

class _CalculatorKeypadState extends State<CalculatorKeypad> {
  late String _display;
  double? _lastValue;
  String? _operation;
  bool _shouldResetDisplay = false;
  late String _decimalSeparator;
  bool _isFirstInput = true;

  bool get _isWholeNumber => isWholeNumberCurrency(widget.currency);

  bool get _isFactor => _operation == '×' || _operation == '÷';

  /// [_display] with [digit] added.
  String _withDigit(String digit) {
    final decimals = _display.split('.').skip(1).join().length;
    if (widget.currency == null || decimals < 2) return _display + digit;
    if (_isWholeNumber && _isFactor) return _display.replaceAll('.', '') + digit;
    return _isFactor ? _display + digit : _display;
  }

  @override
  void initState() {
    super.initState();
    _display = _normalizeInitialValue(widget.initialValue);
    _decimalSeparator = '.';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _decimalSeparator =
        NumberFormat.decimalPattern(Localizations.localeOf(context).toString())
            .symbols
            .DECIMAL_SEP;
  }

  double _calculate(double first, double second, String op) {
    switch (op) {
      case '+':
        return first + second;
      case '-':
        return first - second;
      case '×':
        return first * second;
      case '÷':
        return second != 0 ? first / second : 0;
      default:
        return second;
    }
  }

  void _handleKeyPress(String key) {
    HapticFeedback.lightImpact();
    setState(() {
      if (RegExp(r'[0-9]').hasMatch(key)) {
        if (_shouldResetDisplay || _isFirstInput) {
          _display = key;
          _shouldResetDisplay = false;
          _isFirstInput = false;
        } else {
          _display = _display == '0' ? key : _withDigit(key);
        }
      } else if (key == '.') {
        if (_shouldResetDisplay || _isFirstInput) {
          _display = '0.';
          _shouldResetDisplay = false;
          _isFirstInput = false;
        } else {
          if (!_display.contains('.')) {
            _display =
                '${_display == '-' ? '-0' : _display.isEmpty ? '0' : _display}.';
          }
        }
      } else if (key == 'AC') {
        _display = '';
        _lastValue = null;
        _operation = null;
        _shouldResetDisplay = false;
        _isFirstInput = false;
      } else if (key == 'backspace') {
        _isFirstInput = false;
        if (_display.isNotEmpty) {
          _display = _display.substring(0, _display.length - 1);
        }
      } else if (key == '-' &&
          widget.allowNegative &&
          _display.isEmpty &&
          _lastValue == null) {
        _display = '-';
        _shouldResetDisplay = false;
        _isFirstInput = false;
      } else if (['+', '-', '×', '÷'].contains(key)) {
        _isFirstInput = false;
        final current = double.tryParse(_display) ?? 0.0;
        if (_lastValue != null && _operation != null && !_shouldResetDisplay) {
          final result = _calculate(_lastValue!, current, _operation!);
          _display = _formatDisplay(result);
          _lastValue = result;
        } else {
          _lastValue = current;
        }
        _operation = key;
        _shouldResetDisplay = true;
      } else if (key == '=' || key == 'Done') {
        _isFirstInput = false;
        final current = double.tryParse(_display) ?? 0.0;
        if (_lastValue != null && _operation != null) {
          final result = _shouldResetDisplay
              ? current
              : _calculate(_lastValue!, current, _operation!);
          _display = _formatDisplay(result);
          _lastValue = null;
          _operation = null;
          _shouldResetDisplay = true;
          if (key == 'Done') {
            widget.onConfirm(_display);
            return;
          }
        } else if (key == 'Done') {
          widget
              .onConfirm(_display.isEmpty || _display == '-' ? '0' : _display);
          return;
        }
      }
    });
    widget.onValueChange
        ?.call(_display.isEmpty || _display == '-' ? '0' : _display);
  }

  String _getLocalizedDisplay(String value) {
    if (value.isEmpty) return value;

    final hasTrailingDecimal = value.endsWith('.');
    final parts = value.split('.');
    final wholePart = parts.first.isEmpty ? '0' : parts.first;
    final fractionPart = parts.length > 1 ? parts.sublist(1).join('') : null;
    final wholeNumber = int.tryParse(wholePart);
    var localizedWhole = wholeNumber == null
        ? wholePart
        : NumberFormat.decimalPattern(
            Localizations.localeOf(context).toString(),
          ).format(wholeNumber);
    if (wholeNumber == 0 && wholePart.startsWith('-')) {
      localizedWhole = '-$localizedWhole';
    }

    if (fractionPart == null) return localizedWhole;
    if (hasTrailingDecimal) return '$localizedWhole$_decimalSeparator';
    return '$localizedWhole$_decimalSeparator$fractionPart';
  }

  String _normalizeInitialValue(String value) {
    final raw = value.trim();
    if (raw.isEmpty || raw == '0') return '';

    final sanitized = raw
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll(RegExp(r'[^0-9,\.\-+]'), '');
    final lastDot = sanitized.lastIndexOf('.');
    final lastComma = sanitized.lastIndexOf(',');

    if (lastDot != -1 && lastComma != -1) {
      return lastDot > lastComma
          ? sanitized.replaceAll(',', '')
          : sanitized.replaceAll('.', '').replaceAll(',', '.');
    }

    if (lastComma != -1) {
      final digitsAfterComma = sanitized.length - lastComma - 1;
      if (digitsAfterComma >= 1 &&
          digitsAfterComma <= 2 &&
          sanitized.indexOf(',') == lastComma) {
        return sanitized.replaceAll(',', '.');
      }
      return sanitized.replaceAll(',', '');
    }

    return sanitized;
  }

  String _formatDisplay(double value) {
    if (_isWholeNumber || value == value.toInt()) {
      return value.round().toString();
    }
    final fixed = value.toStringAsFixed(2);
    return fixed.replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bottomPadding = MediaQuery.of(context).padding.bottom;

    return Container(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + bottomPadding),
      decoration: BoxDecoration(
        color: scheme.sheetBackground,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.header != null) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: widget.header!,
            ),
          ],
          // Display
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            alignment: Alignment.centerRight,
            height: 90,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_lastValue != null && _operation != null)
                  Text(
                    '${_getLocalizedDisplay(_formatDisplay(_lastValue!))} $_operation ${_shouldResetDisplay ? '' : _getLocalizedDisplay(_display)}',
                    style: TextStyle(
                      color: scheme.mutedForeground,
                      fontSize: 14,
                    ),
                  ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (widget.prefixWidget != null) ...[
                      widget.prefixWidget!,
                      const SizedBox(width: 8),
                    ] else if (widget.prefix != null &&
                        widget.prefix!.isNotEmpty) ...[
                      Text(
                        widget.prefix!,
                        style: TextStyle(
                          color: scheme.mutedForeground,
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: _isFirstInput && _display.isNotEmpty
                              ? scheme.primary.withValues(alpha: 0.2)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _display.isEmpty
                              ? '0'
                              : _getLocalizedDisplay(_display),
                          style: TextStyle(
                            color: _isFirstInput && _display.isNotEmpty
                                ? scheme.primary
                                : scheme.foreground,
                            fontSize: 32,
                            fontWeight: FontWeight.bold,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          // Keypad
          LayoutBuilder(builder: (context, constraints) {
            final keyWidth = (constraints.maxWidth - (3 * 12)) / 4;
            return Column(
              children: [
                _buildRow([
                  _buildKey('AC',
                      icon: Icons.refresh,
                      variant: _KeyVariant.action,
                      width: keyWidth),
                  _buildKey('÷',
                      variant: _KeyVariant.operator, width: keyWidth),
                  _buildKey('×',
                      icon: Icons.close,
                      variant: _KeyVariant.operator,
                      width: keyWidth),
                  _buildKey('backspace',
                      icon: Icons.backspace_outlined,
                      variant: _KeyVariant.action,
                      width: keyWidth),
                ]),
                const SizedBox(height: 12),
                _buildRow([
                  _buildKey('7', width: keyWidth),
                  _buildKey('8', width: keyWidth),
                  _buildKey('9', width: keyWidth),
                  _buildKey('-',
                      icon: Icons.remove,
                      variant: _KeyVariant.operator,
                      width: keyWidth),
                ]),
                const SizedBox(height: 12),
                _buildRow([
                  _buildKey('4', width: keyWidth),
                  _buildKey('5', width: keyWidth),
                  _buildKey('6', width: keyWidth),
                  _buildKey('+',
                      icon: Icons.add,
                      variant: _KeyVariant.operator,
                      width: keyWidth),
                ]),
                const SizedBox(height: 12),
                _buildRow([
                  _buildKey('1', width: keyWidth),
                  _buildKey('2', width: keyWidth),
                  _buildKey('3', width: keyWidth),
                  _buildKey('=',
                      variant: _KeyVariant.operator, width: keyWidth),
                ]),
                const SizedBox(height: 12),
                _buildRow([
                  _buildKey('.', label: _decimalSeparator, width: keyWidth),
                  _buildKey('0', width: keyWidth),
                  _buildKey('Done',
                      icon: Icons.check,
                      variant: _KeyVariant.confirm,
                      width: keyWidth * 2 + 12),
                ]),
              ],
            );
          }),
        ],
      ),
    );
  }

  Widget _buildRow(List<Widget> children) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: children,
    );
  }

  Widget _buildKey(String value,
      {String? label,
      IconData? icon,
      _KeyVariant variant = _KeyVariant.standard,
      required double width}) {
    final scheme = Theme.of(context).colorScheme;
    final isSelected = _operation == value && !_shouldResetDisplay;
    final isEnabled = value != '.' || !_isWholeNumber || _isFactor;

    Color bgColor;
    Color fgColor;

    switch (variant) {
      case _KeyVariant.operator:
        bgColor =
            isSelected ? scheme.primary : scheme.primary.withValues(alpha: 0.1);
        fgColor = isSelected ? scheme.onPrimary : scheme.primary;
      case _KeyVariant.action:
        bgColor = scheme.muted.withValues(alpha: 0.5);
        fgColor = scheme.mutedForeground;
      case _KeyVariant.confirm:
        bgColor = scheme.primary;
        fgColor = scheme.onPrimary;
      case _KeyVariant.standard:
        bgColor = scheme.muted.withValues(alpha: 0.3);
        fgColor = isEnabled
            ? scheme.foreground
            : scheme.foreground.withValues(alpha: 0.25);
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: isEnabled ? () => _handleKeyPress(value) : null,
        borderRadius: BorderRadius.circular(16),
        child: Ink(
          width: width,
          height: 60,
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Center(
            child: icon != null
                ? Icon(icon, color: fgColor, size: 24)
                : Text(
                    label ?? value,
                    style: TextStyle(
                      color: fgColor,
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

enum _KeyVariant { standard, operator, action, confirm }
