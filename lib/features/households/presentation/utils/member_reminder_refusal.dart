import 'package:intl/intl.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// English fallback until the string in translations.json is exported to the
/// localization catalogs.
extension MemberReminderL10nX on AppLocalizations {
  String memberReminderCooldownUntil(String name, String time) =>
      'You already reminded $name. You can send another reminder after $time.';
}

/// Copy for a reminder households-remind-member refused because the 24-hour
/// cooldown for that member is still running (429 with `cooldown_ends_at`),
/// or null for any other failure.
String? memberReminderCooldownMessage(
  AppLocalizations l10n,
  Object error, {
  required String name,
}) {
  if (error is! FunctionException || error.status != 429) return null;
  final details = error.details;
  final rawEndsAt = details is Map ? details['cooldown_ends_at'] : null;
  final endsAt = rawEndsAt is String ? DateTime.tryParse(rawEndsAt) : null;
  if (endsAt == null) {
    return l10n.pleaseWait24HoursBeforeSendingAnotherReminder(name);
  }
  final time = DateFormat.MMMd(
    l10n.localeName,
  ).add_jm().format(endsAt.toLocal());
  return l10n.memberReminderCooldownUntil(name, time);
}
