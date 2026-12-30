import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/bank_payments/domain/bank_import_stage.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final bankImportRepositoryProvider = Provider<BankImportRepository>(
  (ref) => BankImportRepository(ref.watch(supabaseClientProvider)),
);

class BankImportRepository {
  const BankImportRepository(this._client);

  final SupabaseClient _client;

  /// Statuses of a connection whose sync still has to finish.
  static const _unfinished = {
    'newly_connected',
    'initial_sync_in_progress',
    'reconnected',
    'accounts_updated',
    'degraded_unhealthy',
  };

  /// What the server says, which knows nothing of [BankImportStage.delayed].
  Future<BankImportStage> readStage(String connectionId) async {
    final rows = await _client
        .rpc<List<dynamic>>(
          'get_mobile_bank_connection_sync_snapshot',
          params: {'p_connection_id': connectionId},
        )
        .timeout(const Duration(seconds: 15));
    final row = rows.firstOrNull as Map<String, dynamic>?;
    if (row == null) return BankImportStage.gone;
    if (row['status'] == 'needs_reauth' ||
        row['relink_state'] == 'required' ||
        row['item_status'] == 'pending_relink') {
      return BankImportStage.needsReconnect;
    }
    if (row['last_successful_sync_at'] == null ||
        _unfinished.contains(row['item_status'])) {
      return BankImportStage.running;
    }
    return switch (row['metadata']) {
      {'plaid_sync_status': {'historical_update_complete': true}} =>
        BankImportStage.done,
      _ => BankImportStage.history,
    };
  }

  /// Fetches the payments now instead of when the bank reports them.
  Future<void> sync(String connectionId) => _client.functions.invoke(
    'plaid-sync-transactions',
    body: {'connectionId': connectionId},
  );
}
