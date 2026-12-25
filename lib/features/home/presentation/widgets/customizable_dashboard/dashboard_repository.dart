import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'dashboard_config.dart';

/// Keeps on this device which cards Home shows and in which order, for
/// Personal by user and for every Space by itself.
class DashboardRepository {
  DashboardRepository(this._prefs);

  final SharedPreferences _prefs;

  static String _key(String id, bool isHousehold) => isHousehold
      ? 'household_dashboard_layout_$id'
      : 'personal_dashboard_layout$id';

  bool isLayoutCustomized(String id, {required bool isHousehold}) =>
      _prefs.getBool('${_key(id, isHousehold)}:customized') ?? false;

  Future<void> markLayoutCustomized(
    String id, {
    required bool isHousehold,
  }) async {
    await _prefs.setBool('${_key(id, isHousehold)}:customized', true);
  }

  Future<List<DashboardWidgetConfig>?> loadLayout(
    String id, {
    required bool isHousehold,
  }) async {
    try {
      final saved = _prefs.getString(_key(id, isHousehold));
      if (saved == null) return null;
      final List<dynamic> decoded = jsonDecode(saved);
      return decoded.map((e) => DashboardWidgetConfig.fromJson(e)).toList();
    } catch (_) {
      return null;
    }
  }

  Future<void> saveLayout(
    String id,
    List<DashboardWidgetConfig> configs, {
    required bool isHousehold,
  }) async {
    final jsonList = configs.map((e) => e.toJson()).toList();
    await _prefs.setString(_key(id, isHousehold), jsonEncode(jsonList));
  }
}
