import 'package:moneko/l10n/app_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The `error_code` households-validate-invite or households-accept-invite
/// returned, from a response body or a [FunctionException], upper-cased; null
/// when the failure carries none (transport errors, unexpected server errors).
String? householdInviteErrorCode(Object? source) {
  final body = source is FunctionException ? source.details : source;
  if (body is! Map) return null;
  final code = body['error_code'];
  if (code is! String || code.trim().isEmpty) return null;
  return code.trim().toUpperCase();
}

/// Translated copy for an invitation the server refused. Refusals are final:
/// the same link keeps failing, so the copy points to a new invitation instead
/// of offering a retry. Unknown or missing codes use a generic message; raw
/// server or exception text is never shown.
String householdInviteRefusalMessage(AppLocalizations l10n, String? code) =>
    switch (code) {
      'EXPIRED' => l10n.householdInviteExpired,
      'REVOKED' => l10n.householdInviteRevoked,
      'ACCEPTED' => l10n.householdInviteAlreadyUsed,
      'INVALID_STATUS' => l10n.householdInviteNoLongerValid,
      'NOT_FOUND' => l10n.householdInviteNotFound,
      'PRIVATE_SPACE' => l10n.householdInvitePrivateSpace,
      _ => l10n.householdInviteFailed,
    };
