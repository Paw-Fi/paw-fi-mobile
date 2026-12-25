DateTime? tryParseDateOnlyYmd(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;

  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(trimmed);
  if (match == null) return null;

  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final parsed = DateTime(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    return null;
  }
  return parsed;
}

DateTime? parseCalendarDateFromFlexibleInput(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;

  // Calendar-day values are often serialized as full ISO timestamps (sometimes
  // in UTC at midnight). For calendar semantics we must not apply timezone
  // conversion (which can shift the day). Instead, prefer extracting the
  // YYYY-MM-DD prefix when present.
  final ymdPrefix = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(trimmed);
  if (ymdPrefix != null) {
    final year = int.parse(ymdPrefix.group(1)!);
    final month = int.parse(ymdPrefix.group(2)!);
    final day = int.parse(ymdPrefix.group(3)!);
    final parsed = DateTime(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      return null;
    }
    return parsed;
  }

  final parsed = DateTime.tryParse(trimmed);
  if (parsed == null) return null;

  // As a fallback, keep the calendar day as expressed by the parsed value
  // without shifting it through `toLocal()`.
  return DateTime(parsed.year, parsed.month, parsed.day);
}

String formatDateOnlyYmd(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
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
