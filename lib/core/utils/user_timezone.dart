export 'calendar_date.dart';

import 'dart:developer' as developer;

import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as timezone_data;
import 'package:timezone/timezone.dart' as timezone;

String currentDeviceTimezoneOffsetLabel() {
  final offset = DateTime.now().timeZoneOffset;
  if (offset.inMinutes == 0) return 'UTC';

  return 'UTC${_formatSignedOffsetMinutes(offset.inMinutes)}';
}

String? canonicalTimezoneValue(String? timezone) {
  final trimmed = timezone?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;

  final offset = tryParseTimezoneOffsetMinutes(trimmed);
  if (offset == null) return trimmed;
  if (offset == 0) return 'UTC';

  return 'UTC${_formatSignedOffsetMinutes(offset)}';
}

Future<String> resolveCanonicalDeviceTimezone() async {
  final resolved =
      canonicalTimezoneValue(await resolveDeviceTimezoneIdentifier());
  final isValidResolvedTimezone = resolved != null &&
      resolved.isNotEmpty &&
      (resolved.contains('/') ||
          tryParseTimezoneOffsetMinutes(resolved) != null);
  if (isValidResolvedTimezone) {
    return resolved;
  }

  return currentDeviceTimezoneOffsetLabel();
}

/// Minutes east of UTC of a fixed offset, in every form the server reads
/// (`resolve_user_time_zone_v1`, 20261217140000): "UTC±H", "UTC±HH",
/// "UTC±H:MM", "UTC±HH:MM", "UTC±HHMM", the same with "GMT" or no prefix, at
/// most 14:00. Null for anything else, including an out-of-range offset.
int? tryParseTimezoneOffsetMinutes(String timezone) {
  final value = timezone.trim().toUpperCase();
  if (value == 'UTC' || value == 'GMT' || value == 'Z') return 0;

  final body = value.startsWith('UTC') || value.startsWith('GMT')
      ? value.substring(3)
      : value;
  if (!body.startsWith('+') && !body.startsWith('-')) return null;

  final digits = body.substring(1);
  final (hours, minutes) = switch (digits.split(':')) {
    [final hours, final minutes] => (hours, minutes),
    _ when digits.length <= 2 => (digits, '00'),
    _ => (
        digits.substring(0, digits.length - 2),
        digits.substring(digits.length - 2),
      ),
  };
  if (hours.isEmpty || hours.length > 2 || minutes.length != 2) return null;
  if (!'$hours$minutes'.codeUnits.every((unit) => unit >= 48 && unit <= 57)) {
    return null;
  }
  final total = int.parse(hours) * 60 + int.parse(minutes);
  if (int.parse(minutes) > 59 || total > 14 * 60) return null;
  return body.startsWith('-') ? -total : total;
}

Map<String, timezone.Location>? _locationsByLowerName;

/// The named zone, matched like the server's: any IANA name including aliases
/// ("Asia/Calcutta", "Japan"), in any letter case. Null when unknown.
timezone.Location? timezoneLocation(String name) {
  // `latest.dart` omits the aliases, and devices still report them.
  final locations = _locationsByLowerName ??= () {
    timezone_data.initializeTimeZones();
    return {
      for (final entry in timezone.timeZoneDatabase.locations.entries)
        entry.key.toLowerCase(): entry.value,
    };
  }();
  return locations[name.trim().toLowerCase()];
}

/// The zone of a loaded profile as the server reads it: a valid value is
/// kept, a missing or unknown one is UTC.
String resolveProfileTimezone(String? stored) {
  final canonical = canonicalTimezoneValue(stored);
  if (canonical == null) return 'UTC';
  return tryParseTimezoneOffsetMinutes(canonical) != null ||
          timezoneLocation(canonical) != null
      ? canonical
      : 'UTC';
}

// Every helper below reads its zone the same way: null means the profile is
// not loaded yet and the device's zone decides; a missing (blank) or unknown
// zone of a loaded profile is UTC, as on the server.

int resolveUserTimezoneOffsetMinutes(
  String? preferredTimezone, {
  int? fallbackOffsetMinutes,
  DateTime? at,
}) {
  final instant = at ?? DateTime.now();
  if (preferredTimezone == null) {
    return fallbackOffsetMinutes ?? instant.toLocal().timeZoneOffset.inMinutes;
  }
  return tryParseTimezoneOffsetMinutes(preferredTimezone) ??
      _namedZoneOffset(preferredTimezone, instant)?.inMinutes ??
      fallbackOffsetMinutes ??
      0;
}

Duration? _namedZoneOffset(String name, DateTime instant) {
  final location = timezoneLocation(name);
  return location == null
      ? null
      : timezone.TZDateTime.from(instant, location).timeZoneOffset;
}

int effectiveOffsetMinutes({
  required String? preferredTimezone,
  DateTime? at,
}) =>
    resolveUserTimezoneOffsetMinutes(preferredTimezone, at: at);

/// Profile wall time for financial cycle decisions made by the server.
DateTime profileFinancialWallTime({
  required DateTime instant,
  required String? preferredTimezone,
}) {
  final utc = instant.toUtc();
  if (preferredTimezone == null) return utc.toLocal();

  final offset = tryParseTimezoneOffsetMinutes(preferredTimezone);
  if (offset != null) return utc.add(Duration(minutes: offset));

  final location = timezoneLocation(preferredTimezone);
  return location == null ? utc : timezone.TZDateTime.from(utc, location);
}

DateTime effectiveNow({required String? preferredTimezone}) =>
    toEffectiveWallTime(
      utcOrLocalInstant: DateTime.now(),
      preferredTimezone: preferredTimezone,
    );

DateTime effectiveToday({required String? preferredTimezone}) {
  final now = effectiveNow(preferredTimezone: preferredTimezone);
  return DateTime(now.year, now.month, now.day);
}

DateTime toEffectiveWallTime({
  required DateTime utcOrLocalInstant,
  required String? preferredTimezone,
}) {
  final utc = utcOrLocalInstant.toUtc();
  if (preferredTimezone == null) return utc.toLocal();
  final fixed = tryParseTimezoneOffsetMinutes(preferredTimezone);
  if (fixed != null) return utc.add(Duration(minutes: fixed));

  // A named zone the device is in stays an ordinary local time.
  final named = _namedZoneOffset(preferredTimezone, utc) ?? Duration.zero;
  final local = utc.toLocal();
  return named == local.timeZoneOffset ? local : utc.add(named);
}

DateTime utcInstantFromEffectiveLocalDateTime({
  required DateTime localDateTimeWall,
  required String? preferredTimezone,
}) {
  if (preferredTimezone == null) return localDateTimeWall.toUtc();
  final location = tryParseTimezoneOffsetMinutes(preferredTimezone) == null
      ? timezoneLocation(preferredTimezone)
      : null;
  if (location == null) {
    return utcInstantForUserLocalDateTime(
      localDateTime: localDateTimeWall,
      offsetMinutes: tryParseTimezoneOffsetMinutes(preferredTimezone) ?? 0,
    );
  }
  // A local time in a zone the device shares already names its instant, also in
  // the repeated hour when daylight saving ends.
  final instant = localDateTimeWall.toUtc();
  if (!localDateTimeWall.isUtc &&
      timezone.TZDateTime.from(instant, location).timeZoneOffset ==
          localDateTimeWall.timeZoneOffset) {
    return instant;
  }
  final wall = timezone.TZDateTime(
    location,
    localDateTimeWall.year,
    localDateTimeWall.month,
    localDateTimeWall.day,
    localDateTimeWall.hour,
    localDateTimeWall.minute,
    localDateTimeWall.second,
    localDateTimeWall.millisecond,
    localDateTimeWall.microsecond,
  );
  return DateTime.fromMicrosecondsSinceEpoch(
    wall.microsecondsSinceEpoch,
    isUtc: true,
  );
}

DateTime userNowFromOffsetMinutes(int offsetMinutes) {
  return DateTime.now().toUtc().add(Duration(minutes: offsetMinutes));
}

DateTime userTodayFromOffsetMinutes(int offsetMinutes) {
  final wallNow = userNowFromOffsetMinutes(offsetMinutes);
  return DateTime(wallNow.year, wallNow.month, wallNow.day);
}

DateTime utcInstantForUserLocalMidnight({
  required DateTime localDate,
  required int offsetMinutes,
}) {
  return DateTime.utc(localDate.year, localDate.month, localDate.day)
      .subtract(Duration(minutes: offsetMinutes));
}

DateTime utcInstantForUserLocalDateTime({
  required DateTime localDateTime,
  required int offsetMinutes,
}) {
  return DateTime.utc(
    localDateTime.year,
    localDateTime.month,
    localDateTime.day,
    localDateTime.hour,
    localDateTime.minute,
    localDateTime.second,
    localDateTime.millisecond,
    localDateTime.microsecond,
  ).subtract(Duration(minutes: offsetMinutes));
}

DateTime toUserWallTime({
  required DateTime dateTime,
  required int offsetMinutes,
}) {
  final utc = dateTime.isUtc ? dateTime : dateTime.toUtc();
  return utc.add(Duration(minutes: offsetMinutes));
}

DateTime combineUserDateWithUserTime({
  required DateTime date,
  required DateTime timeSource,
  required int offsetMinutes,
}) {
  final userDate = toUserWallTime(dateTime: date, offsetMinutes: offsetMinutes);
  final userTime =
      toUserWallTime(dateTime: timeSource, offsetMinutes: offsetMinutes);
  return DateTime(
    userDate.year,
    userDate.month,
    userDate.day,
    userTime.hour,
    userTime.minute,
    userTime.second,
    userTime.millisecond,
    userTime.microsecond,
  );
}

Future<String> resolveDeviceTimezoneIdentifier() async {
  try {
    final timezone = await FlutterTimezone.getLocalTimezone();
    if (timezone.identifier.trim().isNotEmpty) {
      return timezone.identifier;
    }
  } catch (error, stackTrace) {
    developer.log(
      'Failed to determine native timezone',
      name: 'user_timezone',
      error: error,
      stackTrace: stackTrace,
    );
  }

  final fallbackName = DateTime.now().timeZoneName;
  final offsetLabel = _formatUtcOffset(DateTime.now().timeZoneOffset);
  if (fallbackName.isEmpty || fallbackName == 'GMT' || fallbackName == 'UTC') {
    return offsetLabel;
  }
  return '$fallbackName ($offsetLabel)';
}

String _formatUtcOffset(Duration offset) {
  final sign = offset.isNegative ? '-' : '+';
  final totalMinutes = offset.inMinutes.abs();
  final hours = (totalMinutes ~/ 60).toString().padLeft(2, '0');
  final minutes = (totalMinutes % 60).toString().padLeft(2, '0');
  return 'GMT$sign$hours:$minutes';
}

String _formatSignedOffsetMinutes(int offsetMinutes) {
  final sign = offsetMinutes >= 0 ? '+' : '-';
  final absMinutes = offsetMinutes.abs();
  final hours = (absMinutes ~/ 60).toString().padLeft(2, '0');
  final minutes = (absMinutes % 60).toString().padLeft(2, '0');
  return '$sign$hours:$minutes';
}
