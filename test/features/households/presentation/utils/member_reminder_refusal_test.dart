import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:moneko/features/households/presentation/utils/member_reminder_refusal.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  setUpAll(() => initializeDateFormatting('en'));

  // households-remind-member answers 429 with cooldown_ends_at while the
  // 24-hour reminder cooldown for that member is running.
  test('a 429 names when the next reminder can be sent', () {
    final endsAt = DateTime.utc(2026, 12, 23, 9, 30);
    final message = memberReminderCooldownMessage(
      l10n,
      FunctionException(
        status: 429,
        details: {
          'error': 'Please wait 5 hour(s) before sending another reminder',
          'cooldown_ends_at': endsAt.toIso8601String(),
        },
      ),
      name: 'Aiko',
    );
    final when = DateFormat.MMMd('en').add_jm().format(endsAt.toLocal());
    expect(message, l10n.memberReminderCooldownUntil('Aiko', when));
    expect(message, isNot(contains('hour(s)')));
  });

  test('a 429 without a usable end time uses the 24-hour copy', () {
    for (final details in <Object?>[
      {'error': 'Please wait 24 hour(s)'},
      {'cooldown_ends_at': null},
      {'cooldown_ends_at': 'not a time'},
      null,
    ]) {
      expect(
        memberReminderCooldownMessage(
          l10n,
          FunctionException(status: 429, details: details),
          name: 'Aiko',
        ),
        l10n.pleaseWait24HoursBeforeSendingAnotherReminder('Aiko'),
      );
    }
  });

  test('other failures are not a cooldown', () {
    for (final error in <Object>[
      const FunctionException(status: 403, details: {'error': 'Forbidden'}),
      const FunctionException(status: 500),
      TimeoutException('offline'),
      Exception('429'),
    ]) {
      expect(memberReminderCooldownMessage(l10n, error, name: 'Aiko'), isNull);
    }
  });
}
