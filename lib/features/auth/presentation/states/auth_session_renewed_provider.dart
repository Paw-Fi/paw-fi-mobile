import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthChangeEvent;

/// Bumped when GoTrue renews the signed-in user's session: a token refresh or
/// a new sign-in of the same user. Reads that failed before the renewal (for
/// example a resume resync that ran before the token refresh) may retry.
final authSessionRenewedSignalProvider = StateProvider<int>((ref) => 0);

/// Whether an auth event renews the session of the user already signed in.
bool isSameUserSessionRenewal({
  required String previousUserId,
  required AuthChangeEvent event,
  required String? sessionUserId,
}) =>
    previousUserId.isNotEmpty &&
    sessionUserId == previousUserId &&
    (event == AuthChangeEvent.tokenRefreshed ||
        event == AuthChangeEvent.signedIn ||
        event == AuthChangeEvent.passwordRecovery);
