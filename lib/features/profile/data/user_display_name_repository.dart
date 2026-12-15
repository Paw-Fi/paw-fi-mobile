import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const kUsernameMinLength = 2;
const kUsernameMaxLength = 50;

enum UsernameValidation { valid, tooShort, tooLong }

/// Validates the public display name ("username") shown to other members.
/// Length counts visible characters (grapheme clusters), so combining marks
/// in scripts such as Thai or Devanagari and multi-part emoji count once.
UsernameValidation validateUsername(String raw) {
  final length = raw.trim().characters.length;
  if (length < kUsernameMinLength) return UsernameValidation.tooShort;
  if (length > kUsernameMaxLength) return UsernameValidation.tooLong;
  return UsernameValidation.valid;
}

/// An account needs a username when its profile row exists but has no
/// display name, e.g. Apple sign-in with a hidden name. Callers fall back to
/// the (possibly masked) email in that case.
bool profileNeedsUsername({required bool hasProfile, String? fullName}) =>
    hasProfile && (fullName?.trim().isEmpty ?? true);

final userDisplayNameRepositoryProvider = Provider<UserDisplayNameRepository>(
  (ref) => UserDisplayNameRepository(Supabase.instance.client),
);

class UserDisplayNameRepository {
  const UserDisplayNameRepository(this._client);

  final SupabaseClient _client;

  /// Saves the display name to auth metadata, `users.full_name` and the
  /// denormalized household member name. Throws when the backend rejects it.
  Future<String> save({required String userId, required String name}) async {
    final normalized = name.trim();
    if (userId.isEmpty ||
        validateUsername(normalized) != UsernameValidation.valid) {
      throw ArgumentError.value(name, 'name', 'Invalid username');
    }

    await _client.auth.updateUser(
      UserAttributes(data: {'full_name': normalized, 'name': normalized}),
    );

    await _client
        .from('users')
        .update({
          'full_name': normalized,
          'updated_at': DateTime.now().toIso8601String(),
        })
        .eq('id', userId);

    // Keep denormalized household member names in sync in environments where
    // household_members.user_name exists.
    try {
      await _client
          .from('household_members')
          .update({'user_name': normalized})
          .eq('user_id', userId);
    } on PostgrestException catch (e) {
      final message = e.message.toLowerCase();
      final missingUserNameColumn =
          e.code == '42703' ||
          (e.code == 'PGRST204' && message.contains('user_name'));
      if (!missingUserNameColumn) rethrow;
    }

    return normalized;
  }
}
