import 'package:hooks_riverpod/hooks_riverpod.dart';

/// Nothing reads this provider. It used to count the in-memory transaction
/// history, which is no longer kept; the currency selector reads
/// `dashboardCurrencySummariesProvider`.
///
/// It stays, empty, only because several files still invalidate it. Remove it
/// together with those `ref.invalidate` calls.
final currencyTransactionCountsProvider =
    Provider.autoDispose<Map<String, int>>((ref) => const <String, int>{});
