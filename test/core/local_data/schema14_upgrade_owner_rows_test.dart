import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:sqlite3/sqlite3.dart';

// The genuine Mobile 5.1.0+280 database (schema 14, no owner binding) with
// queued offline work. Opening it with this release purges other members'
// confirmed Shared Space rows; the signed-in owner's own rows and every
// queued write stay readable offline until the next pull.

const _alice = 'a0000000-0000-4000-8000-00000000000a';
const _space = 'c0000000-0000-4000-8000-00000000000c';
const _aliceSpaceRow = 'd0000000-0000-4000-8000-000000000011';
const _bobSpaceRow = 'd0000000-0000-4000-8000-000000000012';
const _bobRowWithAliceEdit = 'd0000000-0000-4000-8000-000000000013';
const _queuedSpaceCreate = 'optimistic_1765000000000002_2';

void main() {
  test(
    'the first launch after a 5.1.0 upgrade keeps the owner\'s own Shared '
    'Space rows and queued work while dropping other members\' copies',
    () async {
      final folder = await Directory.systemTemp.createTemp('moneko-v14-');
      addTearDown(() => folder.delete(recursive: true));
      final path = '${folder.path}/moneko_local.sqlite';
      sqlite3.open(path)
        ..execute(
          File(
            'tool/local_backend/fixtures/mobile_5_1_0_schema14.sql',
          ).readAsStringSync(),
        )
        ..dispose();

      final database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.open(path),
      );
      addTearDown(database.close);
      database.bindTransactionSession(_alice);

      final space = {
        for (final row in await database.getTransactionsFeedItems(
          const LocalTransactionsFeedQuery(
            userId: _alice,
            householdId: _space,
            pageSize: 100,
          ),
        ))
          row.id: row.amountCents,
      };
      expect(space, {
        _aliceSpaceRow: 2500,
        _bobRowWithAliceEdit: 7000,
        _queuedSpaceCreate: 1200000,
      });
      expect(space.containsKey(_bobSpaceRow), isFalse);
      expect(await database.getOutboxMutations(), hasLength(5));
      expect(
        database.isSyncScopeComplete(userId: _alice, householdId: _space),
        isFalse,
      );
    },
  );
}
