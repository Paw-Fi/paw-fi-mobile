import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/plaid/plaid_countries.dart';
import 'package:moneko/core/plaid/plaid_country_code_provider.dart';

void main() {
  test('the region starts where the user most likely has a bank', () {
    const countries = {
      'America/New_York': 'US',
      'America/Los_Angeles': 'US',
      'Pacific/Honolulu': 'US',
      'US/Eastern': 'US',
      'UTC-05:00': 'US',
      'America/Toronto': 'CA',
      'america/vancouver': 'CA',
      'America/St_Johns': 'CA',
      'Canada/Pacific': 'CA',
      // Newfoundland, the only one that is half an hour off.
      'UTC-03:30': 'CA',
      'UTC-02:30': 'CA',
      'Europe/Berlin': null,
      'Asia/Tokyo': null,
      'America/Bogota': null,
      'UTC+05:30': null,
      'UTC+00:00': null,
      'Not/AZone': null,
      '': null,
    };
    for (final MapEntry(key: timezone, value: country) in countries.entries) {
      expect(plaidCountryOfTimezone(timezone), country, reason: timezone);
    }
    expect(plaidCountryOfTimezone(null), isNull);
  });

  test('the picker follows the profile, and keeps what the user picks', () {
    ProviderContainer containerIn(String? timezone) {
      final container = ProviderContainer(
        overrides: [appPreferredTimezoneProvider.overrideWithValue(timezone)],
      );
      addTearDown(container.dispose);
      return container;
    }

    final canadian = containerIn('America/Toronto');
    expect(canadian.read(plaidCountryCodeProvider), 'CA');
    canadian.read(plaidCountryCodeProvider.notifier).state = 'US';
    expect(canadian.read(plaidCountryCodeProvider), 'US');

    expect(containerIn('America/Chicago').read(plaidCountryCodeProvider), 'US');
    expect(containerIn(null).read(plaidCountryCodeProvider), 'US');
  });
}
