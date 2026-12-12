import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/home/presentation/state/dashboard_lazy_providers.dart';
import 'package:moneko/features/home/presentation/state/transactions_feed_provider.dart';

/// What one burst of refresh signals was about.
class TransactionChangeEvent {
  const TransactionChangeEvent({required this.sequence, this.earliestByScope});

  final int sequence;

  /// The earliest transaction date that changed, per local scope key. Null
  /// when the signals fired without any stored transaction changing: the
  /// cause is unknown and every dependent view has to assume it is affected.
  final Map<String, DateTime>? earliestByScope;

  /// Whether a view of [scopeKey] built from transactions dated up to
  /// [through] may be affected. A change in an earlier period counts:
  /// carried-over amounts flow forward into every later period.
  bool affects({required String scopeKey, required DateTime through}) {
    final earliest = earliestByScope;
    if (earliest == null) return true;
    final changed = earliest[scopeKey];
    return changed != null && !changed.isAfter(through);
  }
}

/// Turns the app's refresh signals into one event per burst that says which
/// Spaces changed and from which transaction date on. The dashboard and feed
/// signals are bumped together for one mutation; they are read as one event.
final transactionChangeEventProvider =
    NotifierProvider<TransactionChangeEvents, TransactionChangeEvent>(
      TransactionChangeEvents.new,
    );

class TransactionChangeEvents extends Notifier<TransactionChangeEvent> {
  bool _scheduled = false;

  @override
  TransactionChangeEvent build() {
    ref.read(localDatabaseProvider).valueOrNull?.startTransactionChangeDateLog();
    ref.listen(localDatabaseProvider, (_, next) {
      next.valueOrNull?.startTransactionChangeDateLog();
    });
    ref.listen(dashboardRefreshSignalProvider, (_, _) => _schedule());
    ref.listen(transactionsFeedRefreshSignalProvider, (_, _) => _schedule());
    return const TransactionChangeEvent(sequence: 0);
  }

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      final database = ref.read(localDatabaseProvider).valueOrNull;
      final changed = database?.takeTransactionChangeDates();
      state = TransactionChangeEvent(
        sequence: state.sequence + 1,
        earliestByScope: changed == null || changed.isEmpty ? null : changed,
      );
    });
  }
}

/// Counts the changes that may affect a view of one Space built from
/// transactions dated up to `through`. A view that watches this is rebuilt
/// only for those.
final transactionChangesThroughProvider = NotifierProvider.family<
  TransactionChangesThrough,
  int,
  ({String scopeKey, DateTime through})
>(TransactionChangesThrough.new);

class TransactionChangesThrough
    extends FamilyNotifier<int, ({String scopeKey, DateTime through})> {
  @override
  int build(({String scopeKey, DateTime through}) arg) {
    ref.listen(transactionChangeEventProvider, (_, event) {
      if (event.affects(scopeKey: arg.scopeKey, through: arg.through)) {
        state += 1;
      }
    });
    return 0;
  }
}
