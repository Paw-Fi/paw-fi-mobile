import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/income/domain/models/income_entry.dart';

/// Incomes entered on this phone, newest first.
final incomeListProvider = StateProvider<AsyncValue<List<IncomeEntry>>>(
  (ref) => const AsyncValue.loading(),
);

/// Income save provider
final incomeSaveProvider =
    StateNotifierProvider<IncomeSaveNotifier, AsyncValue<IncomeEntry?>>((ref) {
      return IncomeSaveNotifier(ref);
    });

class IncomeSaveNotifier extends StateNotifier<AsyncValue<IncomeEntry?>> {
  final Ref ref;

  IncomeSaveNotifier(this.ref) : super(const AsyncValue.data(null));

  /// Publish only after the transaction and its outbox item have committed.
  void publishQueuedIncome(IncomeEntry optimisticIncome) {
    final currentIncome =
        ref.read(incomeListProvider).valueOrNull ?? const <IncomeEntry>[];
    ref.read(incomeListProvider.notifier).state = AsyncValue.data([
      optimisticIncome,
      ...currentIncome.where((entry) => entry.id != optimisticIncome.id),
    ]);
    state = AsyncValue.data(optimisticIncome);
  }

  /// Only replace the projected row owned by this create. Other offline
  /// incomes must stay visible when one request succeeds or is rejected.
  void reconcileQueuedIncome(String optimisticId, IncomeEntry? saved) {
    final current = ref.read(incomeListProvider).valueOrNull;
    final index =
        current?.indexWhere((entry) => entry.id == optimisticId) ?? -1;
    if (index < 0 || current == null) return;
    ref.read(incomeListProvider.notifier).state = AsyncValue.data([
      for (final entry in current)
        if (entry.id == optimisticId) ...[
          if (saved != null) saved,
        ] else if (entry.id != saved?.id)
          entry,
    ]);
    if (state.valueOrNull?.id == optimisticId) state = AsyncValue.data(saved);
  }
}
