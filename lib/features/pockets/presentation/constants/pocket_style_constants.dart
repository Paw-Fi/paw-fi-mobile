import 'package:flutter/material.dart';
import 'package:moneko/core/theme/app_theme.dart';

/// Shared color utilities for pockets.
/// Used by both PocketCard and PocketListTile to ensure consistent visuals.
Color getPocketColor(String? colorHex, Color fallback) {
  if (colorHex == null) return fallback;
  try {
    return Color(int.parse(colorHex.substring(1, 7), radix: 16) + 0xFF000000);
  } catch (_) {
    return fallback;
  }
}

/// A pocket's colour for an icon on a plain surface: a dark colour is lightened
/// in the dark theme, like the category icons.
Color getPocketIconColor(String? colorHex, ColorScheme scheme) =>
    colorHex == null
    ? scheme.primary
    : AppTheme.adaptCategoryColorForTheme(
        getPocketColor(colorHex, scheme.primary),
        scheme,
      );
