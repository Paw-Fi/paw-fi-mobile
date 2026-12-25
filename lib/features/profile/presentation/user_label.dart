import 'package:moneko/features/auth/auth.dart';

/// Truncates a label for display in menus/pills.
String truncateMenuLabel(String label, {int maxLength = 20}) {
  final trimmed = label.trim();
  if (trimmed.length <= maxLength) return trimmed;
  return '${trimmed.substring(0, maxLength - 1)}…';
}

/// Extracts the local-part of an email address (before the '@').
String emailLocalPart(String email) {
  final trimmed = email.trim();
  final atIndex = trimmed.indexOf('@');
  if (atIndex <= 0) return trimmed;
  return trimmed.substring(0, atIndex);
}

/// Returns a short user label: display name if available, or email (optionally
/// shortened to local-part only).
String userLabel(
  AppUser user, {
  String? profileFullName,
  required bool shortenEmail,
}) {
  final displayName = profileFullName?.trim().isNotEmpty == true
      ? profileFullName!.trim()
      : user.displayName?.trim();
  if (displayName != null && displayName.isNotEmpty) return displayName;

  return shortenEmail ? emailLocalPart(user.email) : user.email.trim();
}
