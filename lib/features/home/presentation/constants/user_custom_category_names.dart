// Plain Dart (no Flutter): the file-import worker reads category names.

Set<String> _userCustomCategoryNames = const <String>{};

/// The signed-in user's own category names (trimmed, lowercase). A user's own
/// category keeps its name: it is never read as a built-in look-alike, such as
/// "vacation" as Travel or "car" as Car repairs (owner rule 2026-12-16).
Set<String> getUserCustomCategoryNames() => _userCustomCategoryNames;

/// Set before [setCustomCategoryStyleOverrides] so its listeners redraw with
/// the new names.
void setUserCustomCategoryNames(Iterable<String> names) {
  _userCustomCategoryNames = Set.unmodifiable({
    for (final name in names)
      if (name.trim().isNotEmpty) name.trim().toLowerCase(),
  });
}
