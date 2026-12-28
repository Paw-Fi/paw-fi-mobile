import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:uuid/uuid.dart';

import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/core/utils/user_timezone.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';

/// Where people find Moneko, by the stable id that is stored, and the name to
/// show; null is a translated one. Desktop offers the same: renaming an id
/// splits the results.
abstract final class HeardAboutSource {
  static const friendOrFamily = 'friend_or_family';
  static const other = 'other';

  /// Without it, people who do not know would pick a wrong one.
  static const forgotten = 'dont_remember';

  static const Map<String, String?> all = {
    'tiktok': 'TikTok',
    'instagram': 'Instagram',
    'threads': 'Threads',
    'youtube': 'YouTube',
    'chatgpt': 'ChatGPT',
    'reddit': 'Reddit',
    'google_search': 'Google Search',
    'app_store': 'App Store',
    friendOrFamily: null,
    other: null,
    forgotten: null,
  };
}

/// Where this account heard about Moneko. It is asked once per new account and
/// kept on the phone until the server has it.
class OnboardingHeardAbout {
  const OnboardingHeardAbout(this._prefs, this.uid);

  final SharedPreferences _prefs;
  final String uid;

  static const _sent = 'sent';

  String get _key => 'onboarding_heard_about:$uid';

  bool get isAnswered => _prefs.containsKey(_key);

  /// The row that still has to reach the server, or null. Its id makes a retry
  /// after a lost reply land on the same record.
  Map<String, Object?>? get unsent {
    final stored = _prefs.getString(_key);
    return stored == null || stored == _sent
        ? null
        : (jsonDecode(stored) as Map).cast<String, Object?>();
  }

  Future<void> answer(String source, {String? otherText}) => _prefs.setString(
    _key,
    jsonEncode({
      'id': const Uuid().v4(),
      'source': source,
      'source_label': HeardAboutSource.all[source] ?? source,
      'other_text': otherText,
      'platform': defaultTargetPlatform.name,
    }),
  );

  Future<void> markSent() => _prefs.setString(_key, _sent);
}

final heardAboutSenderProvider =
    Provider<Future<void> Function(Map<String, Object?> row)>(
      (_) => (row) async {
        final timezone = await resolveDeviceTimezoneIdentifier();
        try {
          await supabase
              .from('onboarding_heard_about_responses')
              .insert({...row, 'timezone': timezone})
              .timeout(const Duration(seconds: 15));
        } on PostgrestException catch (error) {
          // The same id again: an earlier try did arrive.
          if (error.code != '23505') rethrow;
        }
      },
    );

/// Sends the answer that is still on this phone, if any. Nobody waits for it: a
/// failed one is sent again when the app opens the next time.
Future<void> sendHeardAbout(ProviderContainer container) async {
  final heardAbout = OnboardingHeardAbout(
    container.read(sharedPreferencesProvider),
    container.read(authProvider).uid,
  );
  try {
    final row = heardAbout.unsent;
    if (row == null) return;
    await container.read(heardAboutSenderProvider)(row);
    await heardAbout.markSent();
  } catch (_) {}
}
