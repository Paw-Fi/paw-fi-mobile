import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/features/home/presentation/models/user_contact.dart';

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
}
