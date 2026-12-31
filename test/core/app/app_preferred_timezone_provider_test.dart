import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/home/presentation/models/user_contact.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';

void main() {
  String? zoneOf(UserContact? contact) {
    final container = ProviderContainer(
      overrides: [appUserContactProvider.overrideWithValue(contact)],
    );
    addTearDown(container.dispose);
    return container.read(appPreferredTimezoneProvider);
  }

  UserContact contact(String? timezone) =>
      UserContact(id: 'contact', verified: true, preferredTimezone: timezone);

  test('a profile that is not loaded has no zone yet', () {
    expect(zoneOf(null), isNull);
  });

  test('a loaded profile without a usable zone is in UTC', () {
    for (final zone in [null, '', ' ', 'Unknown/Zone', 'UTC+15:00']) {
      expect(zoneOf(contact(zone)), 'UTC', reason: '$zone');
    }
  });

  test('a loaded profile keeps a valid zone', () {
    for (final zone in [
      'Asia/Tokyo',
      'America/Los_Angeles',
      'Asia/Calcutta',
      'UTC+05:30',
    ]) {
      expect(zoneOf(contact(zone)), zone);
    }
  });

  // Its entries are dated by the device's clock, wherever the guest is.
  test("today in the preview is the device's day", () {
    for (final now in [
      DateTime(2026, 12, 31, 0, 30),
      DateTime(2026, 12, 31, 23, 30),
    ]) {
      final container = ProviderContainer(
        overrides: [
          previewModeProvider.overrideWith(
            (ref) => PreviewModeNotifier(initiallyActive: true),
          ),
          homePeriodClockProvider.overrideWithValue(() => now),
        ],
      );
      addTearDown(container.dispose);
      expect(container.read(appPreferredTimezoneProvider), isNull);
      expect(container.read(homeTodayProvider), DateTime(2026, 12, 31));
    }
  });
}
