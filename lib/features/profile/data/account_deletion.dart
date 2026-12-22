import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

enum AccountDeletionOutcome {
  /// The server confirmed it: this account's local data may be cleared.
  deleted,

  /// The server refused and the account still exists.
  notDeleted,

  /// Not known, or the deletion may still be running. The local data must be
  /// kept; the user can try again.
  unconfirmed,
}

/// Deletes the signed-in account [userId].
///
/// Only an explicit success counts as deleted. After any other reply, or none,
/// the auth server decides: the reply may have been lost after the deletion.
Future<AccountDeletionOutcome> deleteAccount(
  SupabaseClient client, {
  required String userId,
}) async {
  final session = client.auth.currentSession;
  if (session?.user.id != userId) return AccountDeletionOutcome.notDeleted;
  var refused = false;
  try {
    // A connection dropped while waiting for the reply never ends by itself.
    final Object? reply = await client
        .rpc<dynamic>('delete_user_account')
        .timeout(const Duration(seconds: 30));
    if (reply case {'success': true}) return AccountDeletionOutcome.deleted;
    if (reply case {'success': false}) refused = true;
  } catch (_) {
    // Settled below.
  }
  // Refreshed during the request, or ended by it: a deleted account's session
  // cannot be refreshed, but its last access token still identifies it.
  final current = client.auth.currentSession;
  final own = current?.user.id == userId ? current! : session!;
  return switch (await _accountExists(client.auth, userId, own.accessToken)) {
    false => AccountDeletionOutcome.deleted,
    true when refused => AccountDeletionOutcome.notDeleted,
    _ => AccountDeletionOutcome.unconfirmed,
  };
}

/// Asks the auth server with the account's own token. Only its
/// `user_not_found` proves the deletion; an ended session or no answer proves
/// nothing (null).
Future<bool?> _accountExists(
  GoTrueClient auth,
  String userId,
  String accessToken,
) async {
  try {
    final response = await auth
        .getUser(accessToken)
        .timeout(const Duration(seconds: 10));
    return response.user?.id == userId ? true : null;
  } on AuthApiException catch (error) {
    return error.statusCode == '403' && error.code == 'user_not_found'
        ? false
        : null;
  } catch (_) {
    return null;
  }
}
