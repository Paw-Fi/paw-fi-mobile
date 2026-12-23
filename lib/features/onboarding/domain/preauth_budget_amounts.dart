import 'dart:math' as math;

import 'package:moneko/core/utils/money_parser.dart';

class PreauthBudgetRange {
  const PreauthBudgetRange({
    required this.baseline,
    required this.min,
    required this.max,
    required this.rounding,
  });

  final double baseline;
  final double min;
  final double max;
  final double rounding;
}

final manualPreauthBudgetInputPattern = RegExp(
  r'^(?:'
  r'[0-9]+'
  r'|[0-9]+[.,][0-9]{1,2}'
  r'|[0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]{1,2})?'
  r'|[0-9]{1,3}(?:\.[0-9]{3})+(?:,[0-9]{1,2})?'
  r')$',
);

PreauthBudgetRange preauthBudgetRangeForCurrency(String currencyCode) {
  final normalized = currencyCode.trim().toUpperCase();
  final baseline = _currencyBaselines[normalized] ?? _unknownCurrencyBaseline;
  final rounding = _niceNumber(baseline / 100);
  final min = math.max(rounding, (baseline * 0.1 / rounding).ceil() * rounding);

  return PreauthBudgetRange(
    baseline: baseline,
    min: min,
    max: baseline * 3,
    rounding: rounding,
  );
}

/// Friendly step for starter Pocket amounts: a tenth of the currency's
/// budget rounding (USD 5, JPY 500, IDR 5,000).
double preauthPocketStepForCurrency(String currencyCode) =>
    preauthBudgetRangeForCurrency(currencyCode).rounding / 10;

double roundBudgetForCurrency(double amount, String currencyCode) {
  final range = preauthBudgetRangeForCurrency(currencyCode);
  if (!amount.isFinite || amount <= 0) {
    return range.min;
  }
  final rounded = (amount / range.rounding).round() * range.rounding;
  return rounded.clamp(range.min, range.max).toDouble();
}

double? parseManualPreauthBudgetAmount(String input) {
  final normalized = input.trim();
  if (!manualPreauthBudgetInputPattern.hasMatch(normalized)) return null;

  final usesDotGroupingOnly = RegExp(
    r'^[0-9]{1,3}(?:\.[0-9]{3})+$',
  ).hasMatch(normalized);
  final cents = tryParseMoneyToCents(
    usesDotGroupingOnly ? normalized.replaceAll('.', '') : normalized,
  );
  if (cents == null || cents <= 0) return null;

  final amount = centsToAmount(cents);
  return amount.isFinite ? amount : null;
}

/// How a typed amount is stored as an answer: 1500, not 1500.0.
num? budgetAnswerAmount(double? value) => value == null
    ? null
    : value == value.roundToDouble()
    ? value.toInt()
    : value;

double _niceNumber(double rawStep) {
  if (!rawStep.isFinite || rawStep <= 0) return 1;
  final exponent = (math.log(rawStep) / math.ln10).floor();
  final magnitude = math.pow(10.0, exponent).toDouble();
  final fraction = rawStep / magnitude;

  double niceFraction;
  if (fraction <= 1) {
    niceFraction = 1;
  } else if (fraction <= 5) {
    niceFraction = 5;
  } else {
    niceFraction = 10;
  }

  return math.max(1, niceFraction * magnitude);
}

/// Starting monthly amount per supported currency: slightly below (about
/// 90% of) the average monthly take-home pay where the currency is used.
/// Sources: national statistics, Eurostat and ILOSTAT averages as compiled
/// by Wageberg (2026), with series older than 2024 brought up to current
/// wage levels; currencies without a published series use approximate
/// national figures. Users adjust the amount before anything is saved.
/// Keep in sync with moneko-desktop preauth-onboarding.ts.
const Map<String, double> _currencyBaselines = {
  'AED': 11500,
  'AMD': 210000,
  'ARS': 1100000,
  'AUD': 4750,
  'BDT': 14500,
  'BOB': 2500,
  'BRL': 2800,
  'BZD': 1600,
  'CAD': 4000,
  'CHF': 4700,
  'CLP': 710000,
  'CNY': 4300,
  'COP': 1650000,
  'CRC': 490000,
  'CZK': 32500,
  'DKK': 21500,
  'DOP': 25500,
  'DZD': 40000,
  'EGP': 9000,
  'ETB': 9000,
  'EUR': 2000,
  'GBP': 2350,
  'GHS': 1900,
  'GTQ': 3100,
  'HKD': 18000,
  'HNL': 9400,
  'HUF': 360000,
  'IDR': 2700000,
  'ILS': 9900,
  'INR': 18000,
  'IQD': 800000,
  'JMD': 90000,
  'JOD': 450,
  'JPY': 220000,
  'KES': 50000,
  'KRW': 3350000,
  'KZT': 305000,
  'LKR': 40500,
  'MAD': 3700,
  'MDL': 12500,
  'MMK': 360000,
  'MOP': 16500,
  'MUR': 28000,
  'MVR': 13500,
  'MWK': 135000,
  'MXN': 9400,
  'MYR': 3000,
  'NGN': 100000,
  'NOK': 38500,
  'NPR': 27000,
  'NZD': 4600,
  'OMR': 580,
  'PEN': 1550,
  'PHP': 16000,
  'PKR': 40000,
  'PLN': 5700,
  'PYG': 2800000,
  'RON': 4750,
  'RSD': 90000,
  'RUB': 72000,
  'SAR': 6300,
  'SEK': 28000,
  'SGD': 4000,
  'SYP': 900000,
  'THB': 14500,
  'TRY': 37000,
  'TWD': 41000,
  'UAH': 18000,
  'USD': 4650,
  'UYU': 34500,
  'VND': 6900000,
  'XAF': 90000,
  'XOF': 100000,
  'ZAR': 20000,
  'ZMW': 3800,
};

/// Only reached for a code outside the supported currency list.
const double _unknownCurrencyBaseline = 10000;
