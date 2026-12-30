import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:timezone/timezone.dart' as tz;

void main() {
  group('user_timezone utils', () {
    test('parses UTC offsets', () {
      expect(tryParseTimezoneOffsetMinutes('UTC+08:00'), 480);
      expect(tryParseTimezoneOffsetMinutes('UTC-05:30'), -330);
      expect(tryParseTimezoneOffsetMinutes('GMT+01:00'), 60);
    });

    test('reads every offset form the server reads, and no other', () {
      // resolve_user_time_zone_v1, 20261217140000.
      const accepted = {
        'UTC+8': 480,
        'UTC+08': 480,
        'UTC+5:30': 330,
        'UTC+05:30': 330,
        'UTC+0530': 330,
        'UTC+530': 330,
        'GMT-3': -180,
        'gmt-03:30': -210,
        '+08:00': 480,
        '-5': -300,
        ' UTC+14:00 ': 840,
        'UTC-14:00': -840,
        'UTC': 0,
        'gmt': 0,
        'Z': 0,
      };
      accepted.forEach((value, minutes) {
        expect(tryParseTimezoneOffsetMinutes(value), minutes, reason: value);
      });
      for (final value in [
        'UTC+14:01',
        'UTC+15:00',
        'UTC+08:60',
        'UTC+8:5',
        'UTC+008:00',
        'UTC+12345',
        'UTC+1:2:3',
        'UTC+',
        'UTC+a8',
        'UTC 8',
        'UTC8',
        '08:00',
        '',
      ]) {
        expect(tryParseTimezoneOffsetMinutes(value), isNull, reason: value);
        expect(resolveProfileTimezone(value), 'UTC', reason: value);
      }
    });

    test('named zones include the aliases devices report, in any case', () {
      final instant = DateTime.utc(2026, 7, 1, 20);
      const offsets = {
        'Asia/Calcutta': 330,
        'Asia/Kolkata': 330,
        'Asia/Saigon': 420,
        'Asia/Katmandu': 345,
        'Europe/Kiev': 180,
        'America/Buenos_Aires': -180,
        'US/Pacific': -420,
        'Japan': 540,
        'asia/tokyo': 540,
        'Etc/GMT-8': 480,
      };
      offsets.forEach((zone, minutes) {
        expect(resolveProfileTimezone(zone), zone);
        expect(
          resolveUserTimezoneOffsetMinutes(zone, at: instant),
          minutes,
          reason: zone,
        );
      });
      for (final zone in [null, '', '  ', 'Unknown/Zone', 'JST (GMT+09:00)']) {
        expect(resolveProfileTimezone(zone), 'UTC', reason: '$zone');
      }
      expect(resolveProfileTimezone('UTC+5:30'), 'UTC+05:30');
    });

    test('every helper reads a zone the same way', () {
      for (final instant in [
        DateTime.utc(2026, 1, 1, 3, 30),
        DateTime.utc(2026, 7, 1, 20, 30),
      ]) {
        DateTime expected(String? zone) => switch (zone) {
          // Not loaded yet: the device's zone.
          null => instant.toLocal(),
          'Asia/Tokyo' => instant.add(const Duration(hours: 9)),
          'America/Los_Angeles' => instant.subtract(
            Duration(hours: instant.month == 7 ? 7 : 8),
          ),
          'UTC+05:30' => instant.add(const Duration(hours: 5, minutes: 30)),
          // Loaded without a usable zone: UTC.
          _ => instant,
        };
        for (final zone in [
          null,
          '',
          'Unknown/Zone',
          'UTC+15:00',
          'Asia/Tokyo',
          'America/Los_Angeles',
          'UTC+05:30',
        ]) {
          List<int> parts(DateTime d) => [d.month, d.day, d.hour, d.minute];
          final wall = toEffectiveWallTime(
            utcOrLocalInstant: instant,
            preferredTimezone: zone,
          );
          final reason = '$zone $instant';
          expect(parts(wall), parts(expected(zone)), reason: reason);
          expect(
            parts(
              profileFinancialWallTime(
                instant: instant,
                preferredTimezone: zone,
              ),
            ),
            parts(wall),
            reason: reason,
          );
          expect(
            utcInstantFromEffectiveLocalDateTime(
              localDateTimeWall: wall,
              preferredTimezone: zone,
            ),
            instant,
            reason: reason,
          );
          expect(
            parts(
              instant.add(
                Duration(
                  minutes: resolveUserTimezoneOffsetMinutes(zone, at: instant),
                ),
              ),
            ),
            parts(wall),
            reason: reason,
          );
        }
      }
    });

    test('an unknown zone uses the offset the caller gives for it', () {
      int offset(String zone, {int? fallback}) =>
          resolveUserTimezoneOffsetMinutes(
            zone,
            fallbackOffsetMinutes: fallback,
          );

      expect(offset('Mars/Olympus', fallback: -300), -300);
      expect(offset('Mars/Olympus'), 0);
      expect(offset('Asia/Tokyo', fallback: -300), 540);
    });

    test('now and today follow the zone', () {
      for (final zone in [null, '', 'Unknown/Zone', 'Pacific/Kiritimati']) {
        final before = toEffectiveWallTime(
          utcOrLocalInstant: DateTime.now(),
          preferredTimezone: zone,
        );
        final now = effectiveNow(preferredTimezone: zone);
        expect(now.difference(before).inSeconds, inInclusiveRange(0, 2));
        expect(now.isUtc, before.isUtc);
      }
      final kiritimati = DateTime.now().toUtc().add(const Duration(hours: 14));
      expect(
        effectiveToday(preferredTimezone: 'Pacific/Kiritimati'),
        DateTime(kiritimati.year, kiritimati.month, kiritimati.day),
      );
    });

    test('a profile zone equal to the device zone changes nothing', () {
      // The named zone the device follows this year, whatever TZ is.
      timezoneLocation('UTC');
      final zone = tz.timeZoneDatabase.locations.values.firstWhere((location) {
        for (var hour = 0; hour < 24 * 365; hour++) {
          final instant = DateTime.utc(2026).add(Duration(hours: hour));
          if (tz.TZDateTime.from(instant, location).timeZoneOffset !=
              instant.toLocal().timeZoneOffset) {
            return false;
          }
        }
        return true;
      }).name;
      for (var hour = 0; hour < 24 * 365; hour += 5) {
        final instant = DateTime.utc(2026).add(Duration(hours: hour));
        final wall = toEffectiveWallTime(
          utcOrLocalInstant: instant,
          preferredTimezone: zone,
        );
        expect(wall, instant.toLocal());
        expect(
          utcInstantFromEffectiveLocalDateTime(
            localDateTimeWall: wall,
            preferredTimezone: zone,
          ),
          wall.toUtc(),
        );
      }
      // Daylight-saving gap and overlap.
      for (final wall in [
        DateTime(2026, 3, 8, 2, 30),
        DateTime(2026, 11, 1, 1, 30),
        DateTime(2026, 3, 29, 1, 30),
        DateTime(2026, 10, 25, 1, 30),
      ]) {
        expect(
          utcInstantFromEffectiveLocalDateTime(
            localDateTimeWall: wall,
            preferredTimezone: zone,
          ),
          wall.toUtc(),
        );
      }
    });

    test(
      'profile financial clock uses the named zone across local midnight',
      () {
        DateTime wall(int hour, int minute) => profileFinancialWallTime(
              instant: DateTime.utc(2026, 12, 3, hour, minute),
              preferredTimezone: 'Pacific/Kiritimati',
            );
        final before = wall(9, 59);
        final after = wall(10, 0);
        expect((before.day, before.hour, before.minute), (3, 23, 59));
        expect((after.day, after.hour, after.minute), (4, 0, 0));
      },
    );

    test('profile financial clock follows named-zone daylight saving', () {
      int localHour(int month) => profileFinancialWallTime(
            instant: DateTime.utc(2026, month, 5, 4),
            preferredTimezone: 'America/New_York',
          ).hour;
      expect(localHour(1), 23);
      expect(localHour(7), 0);
    });

    test(
      'profile financial clock preserves fixed offsets and UTC fallback',
      () {
        final instant = DateTime.utc(2026, 12, 3, 20);
        expect(
          profileFinancialWallTime(
            instant: instant,
            preferredTimezone: 'UTC+05:30',
          ),
          DateTime.utc(2026, 12, 4, 1, 30),
        );
        for (final zone in ['', 'UTC', 'Unknown/Zone']) {
          expect(
            profileFinancialWallTime(instant: instant, preferredTimezone: zone),
            instant,
          );
        }
      },
    );

    test('effective timezone conversion round-trips with fixed offset', () {
      const preferredTimezone = 'UTC-05:00';
      final utcInstant = DateTime.utc(2026, 2, 10, 15, 30);

      final wall = toEffectiveWallTime(
        utcOrLocalInstant: utcInstant,
        preferredTimezone: preferredTimezone,
      );
      expect(wall.year, 2026);
      expect(wall.month, 2);
      expect(wall.day, 10);
      expect(wall.hour, 10);
      expect(wall.minute, 30);

      final backToUtc = utcInstantFromEffectiveLocalDateTime(
        localDateTimeWall: wall,
        preferredTimezone: preferredTimezone,
      );
      expect(backToUtc.toIso8601String(), utcInstant.toIso8601String());
    });

    test('parses date-only strings safely', () {
      final parsed = tryParseDateOnlyYmd('2026-02-10');
      expect(parsed, isNotNull);
      expect(parsed!.year, 2026);
      expect(parsed.month, 2);
      expect(parsed.day, 10);
      expect(tryParseDateOnlyYmd('2026-02-30'), isNull);
      expect(tryParseDateOnlyYmd('2026-2-10'), isNull);
    });

    test('parseCalendarDateFromFlexibleInput keeps calendar day stable', () {
      final samples = <String>[
        '2026-03-26',
        '2026-03-26T00:00:00.000Z',
        '2026-03-26T23:59:59.999Z',
        '2026-03-26T00:00:00-07:00',
        '2026-03-26T00:00:00+08:00',
      ];

      for (final raw in samples) {
        final parsed = parseCalendarDateFromFlexibleInput(raw);
        expect(parsed, isNotNull, reason: raw);
        expect(parsed!.year, 2026, reason: raw);
        expect(parsed.month, 3, reason: raw);
        expect(parsed.day, 26, reason: raw);
      }
    });

    test('builds UTC instant for user local midnight', () {
      final utcMidnightForSg = utcInstantForUserLocalDateTime(
        localDateTime: DateTime(2026, 2, 10),
        offsetMinutes: 480,
      );
      expect(utcMidnightForSg.toIso8601String(), '2026-02-09T16:00:00.000Z');
    });

    test('combines user date and user time', () {
      // 2026-02-10 in UTC+8 should stay on the same user date while taking
      // time components from timeSource in that timezone.
      final combined = combineUserDateWithUserTime(
        date: DateTime.utc(2026, 2, 9, 16),
        timeSource: DateTime.utc(2026, 2, 10, 6, 25),
        offsetMinutes: 480,
      );
      expect(combined.year, 2026);
      expect(combined.month, 2);
      expect(combined.day, 10);
      expect(combined.hour, 14);
      expect(combined.minute, 25);
    });
  });
}
