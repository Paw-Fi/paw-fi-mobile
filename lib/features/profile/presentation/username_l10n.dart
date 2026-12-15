import 'package:moneko/l10n/app_localizations.dart';

/// English fallback until the nickname strings in translations.json are
/// exported to the localization catalogs.
extension NicknameL10nX on AppLocalizations {
  String get nicknamePromptTitle => 'What should we call you?';
  String get nicknamePromptDescription =>
      'Your nickname is visible to people you share Spaces with.';
  String nicknameMaxLength(int max) =>
      'Nickname can be at most $max characters long';
  String get nicknameSaveFailed =>
      "Couldn't save your nickname. Please try again.";
}
