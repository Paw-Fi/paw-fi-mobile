import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the strings in translations.json are exported to
/// the localization catalogs.
extension NotificationCaptureL10nX on AppLocalizations {
  String get notificationCaptureSecureStorageUnavailable =>
      'Secure storage on this device couldn\'t be opened. Restart Moneko and '
      'try again. If it keeps happening, contact support.';
}
