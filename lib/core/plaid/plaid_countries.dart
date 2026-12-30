import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/utils/user_timezone.dart';

class PlaidCountryOption {
  const PlaidCountryOption({
    required this.code,
    required this.label,
  });

  /// ISO 3166-1 alpha-2 country code used by Plaid `country_codes`.
  final String code;

  /// Human-readable country name for display in the UI.
  final String label;
}

/// Countries we want to expose for Plaid Link country selection.
///
/// This is intentionally broader than Plaid's current coverage; for some
/// countries Plaid may not yet have any institutions, but we prefer to
/// surface the full list of supported currencies/regions from the app.
const List<PlaidCountryOption> plaidCountryOptions = [
  // Americas / default
  PlaidCountryOption(code: 'US', label: 'US'),
  PlaidCountryOption(code: 'CA', label: 'CA'),
  //We only supports US and CA banks right now!
  // PlaidCountryOption(code: 'MX', label: 'Mexico'),
  // PlaidCountryOption(code: 'BR', label: 'Brazil'),
  // PlaidCountryOption(code: 'CL', label: 'Chile'),
  // PlaidCountryOption(code: 'PY', label: 'Paraguay'),
  // PlaidCountryOption(code: 'GT', label: 'Guatemala'),
  // PlaidCountryOption(code: 'DO', label: 'Dominican Republic'),
  // PlaidCountryOption(code: 'AR', label: 'Argentina'),
  // PlaidCountryOption(code: 'JM', label: 'Jamaica'),
  // PlaidCountryOption(code: 'PE', label: 'Peru'),

  // // Africa & Middle East
  // PlaidCountryOption(code: 'NG', label: 'Nigeria'),
  // PlaidCountryOption(code: 'EG', label: 'Egypt'),
  // PlaidCountryOption(code: 'GH', label: 'Ghana'),
  // PlaidCountryOption(code: 'KE', label: 'Kenya'),
  // PlaidCountryOption(code: 'ZA', label: 'South Africa'),
  // PlaidCountryOption(code: 'AE', label: 'United Arab Emirates'),
  // PlaidCountryOption(code: 'SA', label: 'Saudi Arabia'),
  // PlaidCountryOption(code: 'MW', label: 'Malawi'),
  // PlaidCountryOption(code: 'TR', label: 'Turkey'),

  // // Asia-Pacific
  // PlaidCountryOption(code: 'CN', label: 'China'),
  // PlaidCountryOption(code: 'HK', label: 'Hong Kong'),
  // PlaidCountryOption(code: 'JP', label: 'Japan'),
  // PlaidCountryOption(code: 'KR', label: 'South Korea'),
  // PlaidCountryOption(code: 'VN', label: 'Vietnam'),
  // PlaidCountryOption(code: 'TH', label: 'Thailand'),
  // PlaidCountryOption(code: 'ID', label: 'Indonesia'),
  // PlaidCountryOption(code: 'IN', label: 'India'),
  // PlaidCountryOption(code: 'MY', label: 'Malaysia'),
  // PlaidCountryOption(code: 'PH', label: 'Philippines'),
  // PlaidCountryOption(code: 'SG', label: 'Singapore'),
  // PlaidCountryOption(code: 'AU', label: 'Australia'),
  // PlaidCountryOption(code: 'NZ', label: 'New Zealand'),
  // PlaidCountryOption(code: 'LK', label: 'Sri Lanka'),
  // PlaidCountryOption(code: 'PK', label: 'Pakistan'),
  // PlaidCountryOption(code: 'TW', label: 'Taiwan'),
  // PlaidCountryOption(code: 'MM', label: 'Myanmar'),
  // PlaidCountryOption(code: 'JO', label: 'Jordan'),

  // // Core Europe (including all you listed explicitly)
  // PlaidCountryOption(code: 'DE', label: 'Germany'),
  // PlaidCountryOption(code: 'FR', label: 'France'),
  // PlaidCountryOption(code: 'GB', label: 'United Kingdom'),
  // PlaidCountryOption(code: 'IT', label: 'Italy'),
  // PlaidCountryOption(code: 'ES', label: 'Spain'),
  // PlaidCountryOption(code: 'NL', label: 'Netherlands'),
  // PlaidCountryOption(code: 'BE', label: 'Belgium'),
  // PlaidCountryOption(code: 'CH', label: 'Switzerland'),
  // PlaidCountryOption(code: 'AT', label: 'Austria'),
  // PlaidCountryOption(code: 'IE', label: 'Ireland'),
  // PlaidCountryOption(code: 'LU', label: 'Luxembourg'),

  // // Northern Europe
  // PlaidCountryOption(code: 'SE', label: 'Sweden'),
  // PlaidCountryOption(code: 'NO', label: 'Norway'),
  // PlaidCountryOption(code: 'FI', label: 'Finland'),
  // PlaidCountryOption(code: 'DK', label: 'Denmark'),
  // PlaidCountryOption(code: 'IS', label: 'Iceland'),

  // // Southern Europe / Mediterranean
  // PlaidCountryOption(code: 'PT', label: 'Portugal'),
  // PlaidCountryOption(code: 'GR', label: 'Greece'),
  // PlaidCountryOption(code: 'HR', label: 'Croatia'),
  // PlaidCountryOption(code: 'RS', label: 'Serbia'),
  // PlaidCountryOption(code: 'BG', label: 'Bulgaria'),
  // PlaidCountryOption(code: 'SI', label: 'Slovenia'),
  // PlaidCountryOption(code: 'MK', label: 'North Macedonia'),
  // PlaidCountryOption(code: 'AL', label: 'Albania'),
  // PlaidCountryOption(code: 'ME', label: 'Montenegro'),
  // PlaidCountryOption(code: 'BA', label: 'Bosnia and Herzegovina'),
  // PlaidCountryOption(code: 'MT', label: 'Malta'),
  // PlaidCountryOption(code: 'CY', label: 'Cyprus'),

  // // Eastern Europe
  // PlaidCountryOption(code: 'PL', label: 'Poland'),
  // PlaidCountryOption(code: 'CZ', label: 'Czech Republic'),
  // PlaidCountryOption(code: 'SK', label: 'Slovakia'),
  // PlaidCountryOption(code: 'HU', label: 'Hungary'),
  // PlaidCountryOption(code: 'RO', label: 'Romania'),
  // PlaidCountryOption(code: 'MD', label: 'Moldova'),
  // PlaidCountryOption(code: 'UA', label: 'Ukraine'),
  // PlaidCountryOption(code: 'BY', label: 'Belarus'),
];

String plaidCountryLabel(BuildContext context, PlaidCountryOption option) {
  switch (option.code) {
    case 'US':
      return context.l10n.unitedStates;
    case 'CA':
      return context.l10n.canada;
  }
  return option.label;
}

const _americanTimezones = <String>{
  'america/new_york',
  'america/detroit',
  'america/kentucky/louisville',
  'america/kentucky/monticello',
  'america/indiana/indianapolis',
  'america/indiana/vincennes',
  'america/indiana/winamac',
  'america/indiana/marengo',
  'america/indiana/petersburg',
  'america/indiana/vevay',
  'america/chicago',
  'america/indiana/tell_city',
  'america/indiana/knox',
  'america/menominee',
  'america/north_dakota/center',
  'america/north_dakota/new_salem',
  'america/north_dakota/beulah',
  'america/denver',
  'america/boise',
  'america/phoenix',
  'america/los_angeles',
  'america/anchorage',
  'america/juneau',
  'america/sitka',
  'america/metlakatla',
  'america/yakutat',
  'america/nome',
  'america/adak',
  'pacific/honolulu',
};

const _canadianTimezones = <String>{
  'america/st_johns',
  'america/halifax',
  'america/glace_bay',
  'america/moncton',
  'america/goose_bay',
  'america/blanc-sablon',
  'america/toronto',
  'america/iqaluit',
  'america/atikokan',
  'america/winnipeg',
  'america/rankin_inlet',
  'america/resolute',
  'america/regina',
  'america/swift_current',
  'america/edmonton',
  'america/cambridge_bay',
  'america/inuvik',
  'america/creston',
  'america/dawson_creek',
  'america/fort_nelson',
  'america/vancouver',
  'america/whitehorse',
  'america/dawson',
};

/// Minutes east of UTC of timezones that were stored as an offset.
const _supportedOffsetMinutes = <int>{
  -600,
  -540,
  -480,
  -420,
  -360,
  -300,
  -240,
  -210,
  -180,
  -150,
};

/// Where a user in this timezone most likely has a bank. Null where connecting
/// one is not offered.
String? plaidCountryOfTimezone(String? preferredTimezone) {
  final rawTimezone = preferredTimezone?.trim();
  if (rawTimezone == null || rawTimezone.isEmpty) {
    return null;
  }
  final candidates = {
    rawTimezone,
    ?canonicalTimezoneValue(rawTimezone)?.trim(),
  };
  final names = candidates.map((timezone) => timezone.toLowerCase());

  if (names.any(
    (name) => name.startsWith('canada/') || _canadianTimezones.contains(name),
  )) {
    return 'CA';
  }
  if (names.any(
    (name) => name.startsWith('us/') || _americanTimezones.contains(name),
  )) {
    return 'US';
  }
  for (final timezone in candidates) {
    final offset = _tryParseFlexibleTimezoneOffsetMinutes(timezone);
    if (_supportedOffsetMinutes.contains(offset)) {
      // Only Newfoundland is half an hour off.
      return offset! % 60 == 0 ? 'US' : 'CA';
    }
  }
  return null;
}

bool isPlaidSupportedTimezone(String? preferredTimezone) =>
    kDebugMode || plaidCountryOfTimezone(preferredTimezone) != null;

int? _tryParseFlexibleTimezoneOffsetMinutes(String timezone) {
  final trimmed = timezone.trim();
  if (trimmed.isEmpty) {
    return null;
  }

  final strictOffset = tryParseTimezoneOffsetMinutes(trimmed);
  if (strictOffset != null) {
    return strictOffset;
  }

  final compact = trimmed.toUpperCase().replaceAll(RegExp(r'\s+'), '');
  if (compact == 'Z' || compact == 'UTC' || compact == 'GMT') {
    return 0;
  }

  final etcGmtMatch = RegExp(r'^ETC/GMT([+-])(\d{1,2})$').firstMatch(compact);
  if (etcGmtMatch != null) {
    final hours = int.tryParse(etcGmtMatch.group(2)!);
    if (hours == null || hours > 14) {
      return null;
    }
    final direction = etcGmtMatch.group(1) == '+' ? -1 : 1;
    return direction * hours * 60;
  }

  final flexibleOffsetMatch =
      RegExp(r'^(?:UTC|GMT)?([+-])(\d{1,2})(?::?(\d{2}))?$')
          .firstMatch(compact);
  if (flexibleOffsetMatch == null) {
    return null;
  }

  final hours = int.tryParse(flexibleOffsetMatch.group(2)!);
  final minutes = int.tryParse(flexibleOffsetMatch.group(3) ?? '0');
  if (hours == null || minutes == null) {
    return null;
  }
  if (hours > 14 || minutes < 0 || minutes >= 60) {
    return null;
  }
  if (hours == 14 && minutes > 0) {
    return null;
  }

  final direction = flexibleOffsetMatch.group(1) == '-' ? -1 : 1;
  return direction * ((hours * 60) + minutes);
}
