import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/resources/lib/supabase.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/bank_connection.dart';

final bankConnectionsProvider =
    FutureProvider.autoDispose<List<BankConnection>>((ref) async {
  final user = ref.watch(authProvider);
  if (user.uid.isEmpty) {
    return const [];
  }
  // What failed without a connection is asked for again once there is one.
  ref.listen(networkReachabilityProvider, (before, now) {
    if (before?.valueOrNull == false &&
        now.valueOrNull == true &&
        ref.state.hasError) {
      ref.invalidateSelf();
    }
  });

  try {
    final response = await supabase.rpc('list_mobile_bank_connections');

    final rows = (response as List?)?.cast<Map<String, dynamic>>() ?? const [];
    final connections =
        rows.map(BankConnection.fromJson).toList(growable: false);
    connections.sort(
      (a, b) =>
          a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
    );

    return connections;
  } catch (error) {
    rethrow;
  }
});
