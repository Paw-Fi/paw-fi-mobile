import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/features/auth/presentation/states/auth_session_renewed_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthChangeEvent;

void main() {
  bool renews(AuthChangeEvent event, {String previous = 'u1', String? now}) =>
      isSameUserSessionRenewal(
        previousUserId: previous,
        event: event,
        sessionUserId: now,
      );

  test(
    'a token refresh or sign-in of the signed-in user renews its session',
    () {
      expect(renews(AuthChangeEvent.tokenRefreshed, now: 'u1'), isTrue);
      expect(renews(AuthChangeEvent.signedIn, now: 'u1'), isTrue);
      expect(renews(AuthChangeEvent.passwordRecovery, now: 'u1'), isTrue);
    },
  );

  test('other events, other users and signed-out states do not', () {
    expect(renews(AuthChangeEvent.initialSession, now: 'u1'), isFalse);
    expect(renews(AuthChangeEvent.userUpdated, now: 'u1'), isFalse);
    expect(renews(AuthChangeEvent.signedOut), isFalse);
    // A different user is an account switch, handled by the uid change.
    expect(renews(AuthChangeEvent.signedIn, now: 'u2'), isFalse);
    expect(renews(AuthChangeEvent.signedIn, previous: '', now: 'u1'), isFalse);
  });
}
