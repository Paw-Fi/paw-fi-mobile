import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';
import 'package:moneko/features/wallets/presentation/providers/wallets_cache_store.dart';

/// The read of a `Ref`, a `WidgetRef` or a container.
typedef ReadProvider = T Function<T>(ProviderListenable<T> provider);

/// The feed and the dashboard signal rise together when entries changed, and
/// whoever shows entries looks again. A step of theirs says that anything may
/// have changed, on the server too. A step that says less is counted here as
/// well, so a reader can leave it out.
enum _Known { unsent, everydaySaved, received }

final _knownStepsProvider = StateProvider.family<int, _Known>((ref, kind) => 0);

/// Entries were stored, changed or deleted on this device and still wait to be
/// sent. Lists show them from the device; the server cannot know them yet.
void announceUnsentEntries(ReadProvider read) => _announce(read, _Known.unsent);

/// The server stored what this device sent, and none of it
/// [concernsRecurring].
void announceSavedEverydayEntries(ReadProvider read) =>
    _announce(read, _Known.everydaySaved);

/// Whether one of [entries] is a recurring series or a payment of one.
bool concernsRecurring(Iterable<ExpenseEntry> entries) => entries.any(
  (entry) =>
      entry.isRecurring || entry.parentRecurringId?.trim().isNotEmpty == true,
);

/// The device's copy now holds what the server has. Lists show it from the
/// device; what the server calculates has to be asked for.
void announceReceivedEntries(ReadProvider read) =>
    _announce(read, _Known.received);

void _announce(ReadProvider read, _Known kind) {
  // First, so nobody who looks between the steps takes one for more news.
  read(_knownStepsProvider(kind).notifier).state++;
  read(transactionsFeedRefreshSignalProvider.notifier).state++;
  read(dashboardRefreshSignalProvider.notifier).state++;
  // The Wallets page adds unsent entries to the months it holds. What the
  // server has it counts by loading them again.
  if (kind != _Known.unsent) {
    read(walletsRecurringMutationSignalProvider.notifier).state++;
  }
}

/// [signal] for what the server calculates from entries: it rises when that
/// may have changed.
final serverTotalsSignalProvider = Provider.family<int, StateProvider<int>>(
  (ref, signal) =>
      ref.watch(signal) - ref.watch(_knownStepsProvider(_Known.unsent)),
);

/// [signal] for what the server knows of recurring payments: it rises when
/// that may have changed.
final serverRecurringSignalProvider = Provider.family<int, StateProvider<int>>(
  (ref, signal) =>
      ref.watch(serverTotalsSignalProvider(signal)) -
      ref.watch(_knownStepsProvider(_Known.everydaySaved)),
);

/// Rises when the server may have entries this device has not heard of.
int serverEntriesStep(ReadProvider read) =>
    serverTotalsStep(read) - 2 * read(_knownStepsProvider(_Known.received));

/// Rises when something the server calculates from entries may have changed.
int serverTotalsStep(ReadProvider read) =>
    read(serverTotalsSignalProvider(transactionsFeedRefreshSignalProvider)) +
    read(serverTotalsSignalProvider(dashboardRefreshSignalProvider));

/// Rises when entries were stored that still wait to be sent.
int unsentEntriesStep(ReadProvider read) =>
    read(_knownStepsProvider(_Known.unsent));
