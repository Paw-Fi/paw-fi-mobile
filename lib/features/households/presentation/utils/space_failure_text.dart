import 'package:moneko/core/utils/error_handler.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show PostgrestException, StorageException;

/// What the user reads after an action on a Space failed with [error]: that
/// the device is offline, that they may not do it, that the picture is too
/// large, or [failure], which says what failed. The error itself is never
/// shown, as on Desktop; give it to the toast as `originalError`, so that a
/// report contains it.
String spaceFailureText(AppLocalizations l10n, Object error, String failure) {
  // The database answered, whatever its text says about timeouts.
  if (error is PostgrestException) {
    return error.code == '42501' ? l10n.errorNoPermission : failure;
  }
  if (error is StorageException && error.statusCode == '413') {
    return l10n.errorImageTooLarge;
  }
  return ErrorHandler.isTransportFailure(error)
      ? l10n.errorNoInternet
      : failure;
}
