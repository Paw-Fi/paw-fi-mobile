import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/navigation/main_shell.dart';
import 'package:moneko/core/sync/mobile_sync_provider.dart';
import 'package:moneko/core/sync/mobile_sync_service.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/recurring/data/recurring_read_repository.dart';
import 'package:moneko/features/recurring/domain/models/recurring_read_models.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_lazy_providers.dart';
import 'package:moneko/features/recurring/presentation/providers/recurring_providers.dart';

const _userId = '11111111-1111-4111-8111-111111111111';
const _scope = RecurringReadScope(
  userId: _userId,
  householdId: null,
  currencies: ['USD'],
);
const _ledger = (
  userId: _userId,
  recurringId: '22222222-2222-4222-8222-222222222222',
);

void main() {
  testWidgets('a payment changed on another device reloads the recurring reads '
      'once', (tester) async {
    final database = MonekoDatabase.inMemory();
    addTearDown(database.close);
    final remote = _Remote();
    final sync = _Sync();
    var ledgerReads = 0;
    late WidgetRef shell;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_SignedIn.new),
          mobileSyncServiceProvider.overrideWith((ref) async => sync),
          recurringReadRepositoryProvider.overrideWith(
            (ref) async =>
                RecurringReadRepository(database: database, remote: remote),
          ),
          recurringOccurrenceLedgerLoaderProvider.overrideWithValue(
            RecurringOccurrenceLedgerLoader((_) async {
              ledgerReads++;
              return {
                'success': true,
                'data': {'items': const []},
              };
            }),
          ),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            shell = ref;
            ref.watch(recurringActionableBadgeProvider(_scope));
            ref.watch(recurringOccurrenceLedgerPageProvider(_ledger));
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
    }

    await settle();
    int? badge() =>
        shell.read(recurringActionableBadgeProvider(_scope)).valueOrNull;
    expect((badge(), remote.badgeReads, ledgerReads), (0, 1, 1));

    // Nothing new on the server.
    await pullMobileDeltaForTesting(shell, _userId);
    await settle();
    expect((badge(), remote.badgeReads, ledgerReads), (0, 1, 1));

    // The payment was deleted elsewhere: its slot is due again.
    remote.hasDuePayment = true;
    sync.changedLocally = true;
    await pullMobileDeltaForTesting(shell, _userId);
    await settle();
    expect((badge(), remote.badgeReads, ledgerReads), (1, 2, 2));
  });
}

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: _userId, email: '');
}

class _Sync implements MobileSyncService {
  bool changedLocally = false;

  @override
  Future<MobileSyncResult> sync({required String userId}) async =>
      MobileSyncResult(finished: true, changedLocally: changedLocally);

  @override
  int begunPasses = 0;

  @override
  Future<MobileSyncResult> syncAfter(int begun, {required String userId}) =>
      sync(userId: userId);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Remote implements RecurringReadRemoteDataSource {
  bool hasDuePayment = false;
  int badgeReads = 0;

  @override
  Future<dynamic> invoke(
    String functionName, {
    required Map<String, dynamic> body,
  }) async {
    if (body['operation'] != 'badge') throw StateError('unexpected $body');
    badgeReads++;
    return {'success': true, 'data': hasDuePayment};
  }
}
