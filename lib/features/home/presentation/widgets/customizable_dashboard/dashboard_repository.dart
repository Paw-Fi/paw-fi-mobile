import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'dashboard_config.dart';

/// How Home is arranged, stored on this device only.
class DashboardRepository {
  static const String _kPersonalLayoutKey = 'personal_dashboard_layout';
  static const String _kHouseholdLayoutKeyPrefix =
      'household_dashboard_layout_';

  final SharedPreferences _prefs;

  DashboardRepository(this._prefs);

  bool isPersonalLayoutCustomized(String userId) =>
      _prefs.getBool('$_kPersonalLayoutKey$userId:customized') ?? false;

  bool isHouseholdLayoutCustomized(String householdId) =>
      _prefs.getBool('$_kHouseholdLayoutKeyPrefix$householdId:customized') ??
      false;

  Future<void> markPersonalLayoutCustomized(String userId) async {
    await _prefs.setBool('$_kPersonalLayoutKey$userId:customized', true);
  }

  Future<void> markHouseholdLayoutCustomized(String householdId) async {
    await _prefs.setBool(
        '$_kHouseholdLayoutKeyPrefix$householdId:customized', true);
  }

  // ==========================================================================
  // PERSONAL DASHBOARD
  // ==========================================================================

  Future<List<DashboardWidgetConfig>?> loadPersonalLayout(String userId) async {
    try {
      final localJson = _prefs.getString('$_kPersonalLayoutKey$userId');
      if (localJson != null) {
        final List<dynamic> decoded = jsonDecode(localJson);
        return decoded.map((e) => DashboardWidgetConfig.fromJson(e)).toList();
      }
    } catch (e) {}
    return null;
  }

  Future<void> savePersonalLayout(
      String userId, List<DashboardWidgetConfig> configs) async {
    final jsonList = configs.map((e) => e.toJson()).toList();
    await _prefs.setString('$_kPersonalLayoutKey$userId', jsonEncode(jsonList));
  }

  // ==========================================================================
  // HOUSEHOLD DASHBOARD
  // ==========================================================================

  Future<List<DashboardWidgetConfig>?> loadHouseholdLayout(
      String householdId) async {
    try {
      final localJson =
          _prefs.getString('$_kHouseholdLayoutKeyPrefix$householdId');
      if (localJson != null) {
        final List<dynamic> decoded = jsonDecode(localJson);
        return decoded.map((e) => DashboardWidgetConfig.fromJson(e)).toList();
      }
    } catch (e) {}
    return null;
  }

  Future<void> saveHouseholdLayout(
      String householdId, List<DashboardWidgetConfig> configs) async {
    final jsonList = configs.map((e) => e.toJson()).toList();
    await _prefs.setString(
        '$_kHouseholdLayoutKeyPrefix$householdId', jsonEncode(jsonList));
  }
}
