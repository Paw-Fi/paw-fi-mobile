import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/utils/user_timezone.dart';

void main() {
  group('user_timezone utils', () {
    test('parses UTC offsets', () {
      expect(tryParseTimezoneOffsetMinutes('UTC+08:00'), 480);
      expect(tryParseTimezoneOffsetMinutes('UTC-05:30'), -330);
      expect(tryParseTimezoneOffsetMinutes('GMT+01:00'), 60);
    });

    test('falls back for unknown timezone strings', () {
      expect(
        resolveUserTimezoneOffsetMinutes(
          'America/New_York',
          fallbackOffsetMinutes: -300,
        ),
        -300,
      );
    });

    test('effectiveNow uses device local time in device mode', () {
      final expected = DateTime.now().toLocal();
      final actual = effectiveNow(preferredTimezone: null);
      final deltaSeconds = actual.difference(expected).inSeconds.abs();
      expect(deltaSeconds < 2, isTrue);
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
        for (final zone in [null, 'UTC', 'Unknown/Zone']) {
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
      final utcMidnightForSg = utcInstantForUserLocalMidnight(
        localDate: DateTime(2026, 2, 10),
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
