import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';

void main() {
  late MonekoDatabase database;
  setUp(() => database = MonekoDatabase.inMemory());
  tearDown(() => database.close());

  ({
    String clientMutationId,
    String entityId,
    Map<String, dynamic> Function(List<LocalMutationOutboxData>) build,
  })
  copy(String currency, {bool refuse = false}) => (
    clientMutationId: 'pockets_$currency',
    entityId: 'personal:personal:2026-10-01:$currency',
    build: (_) {
      if (refuse) throw StateError('A change is waiting in $currency');
      return {'currency': currency, 'mutationRevision': 'r-$currency'};
    },
  );

  test('every copy is queued together, claimed by the caller', () async {
    await database.enqueueClaimedPocketMonthMutations([
      copy('EUR'),
      copy('USD'),
    ]);

    final rows = await database.getOutboxMutations();
    expect(rows.map((row) => row.clientMutationId), [
      'pockets_EUR',
      'pockets_USD',
    ]);
    expect(
      rows.map((row) => row.operation),
      everyElement('save_pockets_month'),
    );
    // The outbox drain does not send a change its step is sending.
    expect(
      rows.map((row) => row.status),
      everyElement(localMutationStatusSyncing),
    );
  });

  test('one refused copy leaves none queued', () async {
    await expectLater(
      database.enqueueClaimedPocketMonthMutations([
        copy('EUR'),
        copy('USD', refuse: true),
      ]),
      throwsStateError,
    );

    expect(await database.getOutboxMutations(), isEmpty);
  });
}
