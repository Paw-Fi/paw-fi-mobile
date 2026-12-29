import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final notificationChoicesRepositoryProvider =
    Provider<NotificationChoicesRepository>(
      (ref) => NotificationChoicesRepository(Supabase.instance.client),
    );

/// What an account wants to be told: reminders to log spending and, for each
/// Shared Space, the transactions of its other members. The server sends both,
/// so the choices live there and not on the device.
class NotificationChoicesRepository {
  const NotificationChoicesRepository(this._client);

  static const _timeout = Duration(seconds: 10);

  final SupabaseClient _client;

  Future<bool> isEnabled(String userId, {String? householdId}) async {
    final (table, column) = householdId == null
        ? ('user_contacts', 'logging_reminders_enabled')
        : ('sharing_prefs', 'notify_transactions');
    final row = await _client
        .from(table)
        .select(column)
        .match({'user_id': userId, 'household_id': ?householdId})
        .maybeSingle()
        .timeout(_timeout);
    // On until somebody turns them off, also before the row exists.
    return row?[column] as bool? ?? true;
  }

  Future<void> setEnabled(
    String userId,
    bool enabled, {
    String? householdId,
  }) async {
    if (householdId == null) {
      await _client
          .rpc(
            'set_logging_reminders_enabled_v1',
            params: {'p_enabled': enabled},
          )
          .timeout(_timeout);
      return;
    }
    await _client
        .from('sharing_prefs')
        .upsert({
          'user_id': userId,
          'household_id': householdId,
          'notify_transactions': enabled,
        }, onConflict: 'user_id,household_id')
        .timeout(_timeout);
  }
}
