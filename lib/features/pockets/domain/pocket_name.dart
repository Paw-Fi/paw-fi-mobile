/// What two Pocket names are compared by. Same steps as the server's
/// `pocket_name_key_v1`: no outer white space, lower case, and the letters
/// whose lower case alone does not match their other forms (final sigma,
/// sharp s, dotted I).
String pocketNameKey(String name) => name
    .trim()
    .toLowerCase()
    .replaceAll('ς', 'σ')
    .replaceAll('ß', 'ss')
    .replaceAll('i\u0307', 'i');

/// Whether a new Pocket, or one renamed from [currentName], would take the
/// name of another Pocket of its month. The server refuses it too. A Pocket
/// that keeps its name always saves, also beside a similar one.
bool isPocketNameTaken(
  String name, {
  String? currentName,
  required Iterable<String> otherNames,
}) {
  if (currentName?.trim() == name.trim()) return false;
  final key = pocketNameKey(name);
  return otherNames.any((other) => pocketNameKey(other) == key);
}
