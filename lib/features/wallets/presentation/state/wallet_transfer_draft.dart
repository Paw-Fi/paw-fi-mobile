import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/utils/currency_codes.dart';

/// The largest amount in cents the transfer HTTP contract accepts as an
/// exact JSON integer.
const maxTransferCents = 9007199254740991;

/// Amounts are hundredths of the major unit for every currency, as everywhere
/// in Moneko; a received amount is the source amount times the rate, rounded
/// once, half up, to the cent. The server checks the same rule.

bool _isDigit(int unit) => unit >= 0x30 && unit <= 0x39;

/// A positive decimal rate ("1.0825", "160", "3.3e-1") as an exact fraction.
({BigInt numerator, BigInt denominator})? _rateFraction(String value) {
  final text = value.trim();
  if (text.isEmpty || text.length > 100) return null;
  var index = text.codeUnitAt(0) == 0x2b ? 1 : 0; // '+'
  final digits = StringBuffer();
  var fractionDigits = 0;
  var seenPoint = false;
  for (; index < text.length; index++) {
    final unit = text.codeUnitAt(index);
    if (_isDigit(unit)) {
      digits.writeCharCode(unit);
      if (seenPoint) fractionDigits++;
    } else if (unit == 0x2e && !seenPoint) {
      seenPoint = true;
    } else {
      break;
    }
  }
  if (digits.isEmpty) return null;
  var exponent = 0;
  if (index < text.length) {
    final marker = text.codeUnitAt(index);
    if (marker != 0x65 && marker != 0x45) return null; // e / E
    index++;
    var negative = false;
    if (index < text.length &&
        (text.codeUnitAt(index) == 0x2d || text.codeUnitAt(index) == 0x2b)) {
      negative = text.codeUnitAt(index) == 0x2d;
      index++;
    }
    final exponentDigits = text.substring(index);
    if (exponentDigits.isEmpty ||
        exponentDigits.length > 2 ||
        !exponentDigits.codeUnits.every(_isDigit)) {
      return null;
    }
    exponent = int.parse(exponentDigits) * (negative ? -1 : 1);
  }
  var numerator = BigInt.parse(digits.toString());
  if (numerator <= BigInt.zero) return null;
  final scale = fractionDigits - exponent;
  var denominator = BigInt.one;
  if (scale >= 0) {
    denominator = BigInt.from(10).pow(scale);
  } else {
    numerator *= BigInt.from(10).pow(-scale);
  }
  return (numerator: numerator, denominator: denominator);
}

String _trimTrailingZeros(String decimal) {
  if (!decimal.contains('.')) return decimal;
  var end = decimal.length;
  while (end > 0 && decimal[end - 1] == '0') {
    end--;
  }
  if (end > 0 && decimal[end - 1] == '.') end--;
  return decimal.substring(0, end);
}

/// [sourceCents] at [rate], rounded half up to the cent; with [inverse], the
/// source amount that converts to [sourceCents]. Given the result's
/// [currency], it is rounded to a whole amount if that has no decimals (yen).
int? convertTransferCents(
  int sourceCents,
  String rate, {
  bool inverse = false,
  String? currency,
}) {
  final fraction = _rateFraction(rate);
  if (fraction == null || sourceCents <= 0) return null;
  final numerator = inverse ? fraction.denominator : fraction.numerator;
  final denominator = inverse ? fraction.numerator : fraction.denominator;
  final product = BigInt.from(sourceCents) * numerator;
  final unit = isWholeNumberCurrency(currency) ? BigInt.from(100) : BigInt.one;
  final divisor = denominator * unit;
  final rounded =
      (product * BigInt.two + divisor) ~/ (divisor * BigInt.two) * unit;
  if (rounded <= BigInt.zero || rounded > BigInt.from(maxTransferCents)) {
    return null;
  }
  return rounded.toInt();
}

/// [rate] in plain decimal form without an exponent or trailing zeros.
String? normalizeTransferRate(String rate) {
  final fraction = _rateFraction(rate);
  if (fraction == null) return null;
  final scale = fraction.denominator.toString().length - 1;
  if (scale == 0) return fraction.numerator.toString();
  final digits = fraction.numerator.toString().padLeft(scale + 1, '0');
  return _trimTrailingZeros(
    '${digits.substring(0, digits.length - scale)}.'
    '${digits.substring(digits.length - scale)}',
  );
}

/// The rate (24 decimal places, half up) that converts [sourceCents] into
/// [targetCents] under [convertTransferCents].
String deriveTransferRate(int sourceCents, int targetCents) {
  if (sourceCents <= 0 || targetCents <= 0) {
    throw ArgumentError('Transfer principals must be positive');
  }
  final scale = BigInt.from(10).pow(24);
  final source = BigInt.from(sourceCents);
  final scaled =
      (BigInt.from(targetCents) * scale * BigInt.two + source) ~/
      (source * BigInt.two);
  final digits = scaled.toString().padLeft(25, '0');
  return _trimTrailingZeros(
    '${digits.substring(0, digits.length - 24)}.'
    '${digits.substring(digits.length - 24)}',
  );
}

/// [rate], or the rate that gives exactly these amounts if it does not: the
/// server checks amount × rate, so a received whole yen has its own rate.
String _rateForAmounts(int? source, int? target, String rate) =>
    source != null &&
        target != null &&
        convertTransferCents(source, rate) != target
    ? deriveTransferRate(source, target)
    : rate;

/// Where the rate shown in the editor came from.
enum TransferRateOrigin { suggested, calculated, custom, saved }

/// The amounts of a transfer being edited: the source principal in the
/// source wallet's currency, the received principal in the destination
/// wallet's currency, the rate between them and a fee in the source currency.
class WalletTransferDraft {
  const WalletTransferDraft({
    required this.sourceCurrency,
    required this.targetCurrency,
    this.sourceCents,
    this.targetCents,
    this.rate,
    this.feeCents = 0,
    this.rateOrigin = TransferRateOrigin.saved,
    this.sourceFollows = false,
    this.targetFollows = false,
    this.baseRate,
  });

  final String sourceCurrency;
  final String targetCurrency;
  final int? sourceCents;
  final int? targetCents;
  final String? rate;
  final int feeCents;
  final TransferRateOrigin rateOrigin;

  /// The amount was calculated from the other one and follows it. An amount
  /// the user entered, or a saved one, is held and the rate changes instead.
  final bool sourceFollows;
  final bool targetFollows;

  /// The rate before it was fitted to the calculated amount.
  final String? baseRate;

  bool get isCrossCurrency => sourceCurrency != targetCurrency;

  int? get totalDebitCents =>
      sourceCents == null ? null : sourceCents! + feeCents;

  bool get isValid =>
      sourceCents != null &&
      sourceCents! > 0 &&
      targetCents != null &&
      targetCents! > 0 &&
      sourceCents! <= maxTransferCents &&
      targetCents! <= maxTransferCents &&
      feeCents >= 0 &&
      totalDebitCents! <= maxTransferCents &&
      (isCrossCurrency
          ? rate != null &&
                convertTransferCents(sourceCents!, rate!) == targetCents
          : sourceCents == targetCents && rate == '1');

  @override
  bool operator ==(Object other) =>
      other is WalletTransferDraft &&
      other.sourceCurrency == sourceCurrency &&
      other.targetCurrency == targetCurrency &&
      other.sourceCents == sourceCents &&
      other.targetCents == targetCents &&
      other.rate == rate &&
      other.feeCents == feeCents &&
      other.rateOrigin == rateOrigin &&
      other.sourceFollows == sourceFollows &&
      other.targetFollows == targetFollows &&
      other.baseRate == baseRate;

  @override
  int get hashCode => Object.hash(
    sourceCurrency,
    targetCurrency,
    sourceCents,
    targetCents,
    rate,
    feeCents,
    rateOrigin,
    sourceFollows,
    targetFollows,
    baseRate,
  );
}

/// One editor session's draft, keyed by the draft it started from.
final walletTransferDraftProvider = StateNotifierProvider.autoDispose
    .family<
      WalletTransferDraftController,
      WalletTransferDraft,
      WalletTransferDraft
    >((ref, seed) => WalletTransferDraftController(seed));

/// Edits keep the principals consistent, by the rules of Desktop's
/// `wallet-transfer-draft.ts`: a calculated amount follows the other one at the
/// current rate; an amount the user entered, or a saved one, is held and the
/// rate changes. Changing the rate holds the source and recalculates the
/// received amount. A suggested rate never replaces one the user entered or
/// one already saved.
class WalletTransferDraftController extends StateNotifier<WalletTransferDraft> {
  WalletTransferDraftController(super.state);

  void _amounts(
    int? source,
    int? target, {
    required String? rate,
    required String? baseRate,
    TransferRateOrigin? origin,
    bool? sourceFollows,
    bool? targetFollows,
  }) {
    state = WalletTransferDraft(
      sourceCurrency: state.sourceCurrency,
      targetCurrency: state.targetCurrency,
      sourceCents: source,
      targetCents: target,
      rate: rate,
      feeCents: state.feeCents,
      rateOrigin: origin ?? state.rateOrigin,
      sourceFollows: sourceFollows ?? state.sourceFollows,
      targetFollows: targetFollows ?? state.targetFollows,
      baseRate: baseRate,
    );
  }

  /// Confirming an amount without changing it changes nothing.
  void setSource(int? cents) {
    if (cents != state.sourceCents) _setAmount(cents, isSource: true);
  }

  void setTarget(int? cents) {
    if (cents != state.targetCents) _setAmount(cents, isSource: false);
  }

  void _setAmount(int? cents, {required bool isSource}) {
    if (!state.isCrossCurrency) {
      _amounts(
        cents,
        cents,
        rate: '1',
        baseRate: state.baseRate,
        sourceFollows: isSource ? false : null,
        targetFollows: true,
      );
      return;
    }
    final hasEntered = (cents ?? 0) > 0;
    final other = isSource ? state.targetCents : state.sourceCents;
    final hasOther = (other ?? 0) > 0;
    final follows = isSource ? state.targetFollows : state.sourceFollows;
    if (!follows && hasEntered && hasOther) {
      _amounts(
        isSource ? cents : other,
        isSource ? other : cents,
        rate: isSource
            ? deriveTransferRate(cents!, other!)
            : deriveTransferRate(other!, cents!),
        baseRate: null,
        origin: TransferRateOrigin.calculated,
        sourceFollows: isSource ? false : null,
        targetFollows: isSource ? null : false,
      );
      return;
    }
    final rate = state.baseRate ?? state.rate;
    if (!follows && (hasOther || !hasEntered || rate == null)) {
      _amounts(
        isSource ? cents : other,
        isSource ? other : cents,
        rate: state.rate,
        baseRate: state.baseRate,
        sourceFollows: isSource ? false : null,
        targetFollows: isSource ? null : false,
      );
      return;
    }
    // Every edit starts from the same rate, not from the fitted one.
    final calculated = hasEntered && rate != null
        ? convertTransferCents(
            cents!,
            rate,
            inverse: !isSource,
            currency: isSource ? state.targetCurrency : state.sourceCurrency,
          )
        : null;
    if (isSource) {
      _amounts(
        cents,
        calculated,
        rate: rate == null
            ? null
            : _rateForAmounts(hasEntered ? cents : null, calculated, rate),
        baseRate: rate,
        sourceFollows: false,
        targetFollows: true,
      );
    } else {
      _amounts(
        calculated,
        cents,
        rate: hasEntered && calculated != null
            ? deriveTransferRate(calculated, cents!)
            : rate,
        baseRate: rate,
        sourceFollows: true,
        targetFollows: false,
      );
    }
  }

  void setRate(String rate) {
    final normalized = normalizeTransferRate(rate);
    final target = normalized != null && state.sourceCents != null
        ? convertTransferCents(
            state.sourceCents!,
            normalized,
            currency: state.targetCurrency,
          )
        : null;
    _amounts(
      state.sourceCents,
      target,
      rate: normalized == null
          ? null
          : _rateForAmounts(state.sourceCents, target, normalized),
      baseRate: normalized,
      origin: TransferRateOrigin.custom,
      targetFollows: true,
    );
  }

  void suggestRate(String rate) {
    final normalized = normalizeTransferRate(rate);
    if (state.rate != null ||
        state.rateOrigin == TransferRateOrigin.custom ||
        !state.isCrossCurrency ||
        normalized == null) {
      return;
    }
    final hasSource = (state.sourceCents ?? 0) > 0;
    final hasTarget = (state.targetCents ?? 0) > 0;
    if (hasSource && hasTarget) return;
    final source = !hasSource && hasTarget
        ? convertTransferCents(
            state.targetCents!,
            normalized,
            inverse: true,
            currency: state.sourceCurrency,
          )
        : state.sourceCents;
    final target = hasSource
        ? convertTransferCents(
            state.sourceCents!,
            normalized,
            currency: state.targetCurrency,
          )
        : state.targetCents;
    _amounts(
      source,
      target,
      rate: _rateForAmounts(source, target, normalized),
      baseRate: normalized,
      origin: TransferRateOrigin.suggested,
      sourceFollows: !hasSource && hasTarget ? true : null,
      targetFollows: hasSource ? true : null,
    );
  }

  void setFee(int cents) => state = WalletTransferDraft(
    sourceCurrency: state.sourceCurrency,
    targetCurrency: state.targetCurrency,
    sourceCents: state.sourceCents,
    targetCents: state.targetCents,
    rate: state.rate,
    feeCents: cents,
    rateOrigin: state.rateOrigin,
    sourceFollows: state.sourceFollows,
    targetFollows: state.targetFollows,
    baseRate: state.baseRate,
  );

  /// A wallet change: an amount in a currency that changed is cleared; a fee
  /// stays only while the source currency does.
  void changeCurrencies(String source, String target) {
    if (source == state.sourceCurrency && target == state.targetCurrency) {
      return;
    }
    final sourceChanged = source != state.sourceCurrency;
    final sourceAmount = sourceChanged ? null : state.sourceCents;
    final targetAmount = target == state.targetCurrency
        ? state.targetCents
        : null;
    state = WalletTransferDraft(
      sourceCurrency: source,
      targetCurrency: target,
      sourceCents: sourceAmount,
      targetCents: source == target ? sourceAmount : targetAmount,
      rate: source == target ? '1' : null,
      feeCents: sourceChanged ? 0 : state.feeCents,
      sourceFollows: state.sourceFollows,
      targetFollows: state.targetFollows,
    );
  }

  /// Swaps the wallets: the principals change sides and the fee, which
  /// belongs to the source wallet, is cleared.
  void swap() {
    final hasBoth =
        (state.sourceCents ?? 0) > 0 && (state.targetCents ?? 0) > 0;
    // Only amounts the user entered both are held on their new sides.
    final follows = !hasBoth || state.sourceFollows || state.targetFollows;
    state = WalletTransferDraft(
      sourceCurrency: state.targetCurrency,
      targetCurrency: state.sourceCurrency,
      sourceCents: state.targetCents,
      targetCents: state.sourceCents,
      rate: !state.isCrossCurrency
          ? '1'
          : hasBoth
          ? deriveTransferRate(state.targetCents!, state.sourceCents!)
          : null,
      rateOrigin: TransferRateOrigin.calculated,
      sourceFollows: follows,
      targetFollows: follows,
    );
  }
}
