import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/pockets/domain/held_pocket_plan.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:moneko/features/pockets/presentation/widgets/pockets_plan_review_banner.dart';

void main() {
  late MonekoDatabase database;
  late LocalMutationOutboxData review;
  setUp(() async {
    database = MonekoDatabase.inMemory();
    await database.enqueueMutation(
        clientMutationId: 'usd-plan',
        entityType: 'pockets_month',
        entityId: 'USD',
        operation: 'save_pockets_month',
        payload: {
          'currency': 'USD',
          'totalBudgetCents': 7000,
          'pockets': [
            {'name': '食費', 'budgetAmountCents': 7000}
          ],
        });
    final row = (await database.getOutboxMutations()).single;
    await database.markMutationNeedsReviewIfPayloadMatches(
        clientMutationId: row.clientMutationId,
        expectedPayloadJson: row.payloadJson,
        error: 'conflict');
    review = (await database.getOutboxMutations()).single;
  });
  tearDown(() async {
    await database.close();
  });

  testWidgets(
      'review waits for canonical data and reapplies the native currency intent',
      (tester) async {
    final canonical = Completer<PocketsState>();
    final resolved = <(String, bool)>[];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PocketsPlanReviewBanner(
      reviews: [review],
      prepare: (_) => canonical.future,
      resolve: (row, reapply, _) async {
        resolved.add((row.clientMutationId, reapply));
      },
    ))));
    await tester.tap(find.text('Needs review USD'));
    await tester.pump();
    expect(find.textContaining('Current plan:'), findsNothing);
    expect(resolved, isEmpty);
    canonical.complete(
        PocketsState.initial().copyWith(currency: 'USD', savedTotalBudget: 50));
    await tester.pumpAndSettle();
    expect(find.textContaining('Current plan: USD 50'), findsOneWidget);
    expect(find.textContaining('Saved changes: USD 70'), findsOneWidget);
    expect(find.textContaining('食費: USD 70'), findsOneWidget);
    await tester.ensureVisible(find.text('Reapply saved changes'));
    await tester.tap(find.text('Reapply saved changes'));
    await tester.pumpAndSettle();
    expect(resolved, [('usd-plan', true)]);
    expect(tester.takeException(), isNull);
  });

  testWidgets("an older version's converted total is not shown as the plan", (
    tester,
  ) async {
    await database.enqueueMutation(
      clientMutationId: 'eur-plan',
      entityType: 'pockets_month',
      entityId: 'EUR',
      operation: 'save_pockets_month',
      payload: {
        'currency': 'EUR',
        'totalBudgetCents': 145000,
        'selectedCurrencies': ['EUR', 'USD'],
        'rollbackState': {
          'native_budget_by_currency': {'EUR': 1000, 'USD': 500},
        },
        'pockets': [
          {'name': '食費', 'budgetAmountCents': 46000, 'currency': 'EUR'},
          {'name': 'Travel', 'budgetAmountCents': 50000, 'currency': 'USD'},
        ],
      },
    );
    final row = (await database.getOutboxMutations()).singleWhere(
      (row) => row.clientMutationId == 'eur-plan',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PocketsPlanReviewBanner(
            reviews: [row],
            prepare: (_) async => PocketsState.initial().copyWith(
              currency: 'EUR',
              savedTotalBudget: 1000,
            ),
            resolve: (_, _, _) async {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('Needs review EUR'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Saved changes: EUR 1,000'), findsOneWidget);
    expect(find.textContaining('食費: EUR 460'), findsOneWidget);
    expect(find.textContaining('Travel'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard saved changes'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1,450'), findsNothing);
    expect(find.textContaining('食費: EUR 460'), findsOneWidget);
  });

  testWidgets('a held carry-over change can be reviewed and discarded',
      (tester) async {
    await database.enqueueMutation(
        clientMutationId: 'carry',
        entityType: 'pockets_month',
        entityId: 'EUR',
        operation: 'save_pockets_month',
        payload: {
          'currency': 'EUR',
          'totalBudgetCents': 90000,
          'carryOverridesOnly': true,
          'rollbackState': {
            'saved': [
              {'id': 'food', 'name': '食費'},
              {'id': 'coffee', 'name': 'Coffee'},
            ],
          },
          'pockets': [
            {'id': 'food', 'carryOverrideCents': 2500},
            {'id': 'coffee', 'carryOverrideCents': null},
          ],
        });
    final row = (await database.getOutboxMutations())
        .singleWhere((row) => row.clientMutationId == 'carry');
    final resolved = <bool>[];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PocketsPlanReviewBanner(
      reviews: [row],
      prepare: (_) async => PocketsState.initial()
          .copyWith(currency: 'EUR', savedTotalBudget: 1000),
      resolve: (_, reapply, _) async => resolved.add(reapply),
    ))));
    for (final (open, confirm) in [
      ('Needs review EUR', 'Reapply saved changes'),
      ('Discard saved changes', 'Discard saved changes'),
    ]) {
      await tester.tap(find.text(open));
      await tester.pumpAndSettle();
      expect(find.textContaining('食費: Carry-over this month EUR 25'),
          findsOneWidget);
      expect(find.textContaining('Coffee: Use automatic amount'),
          findsOneWidget);
      expect(find.textContaining('EUR 900'), findsNothing);
      await tester.ensureVisible(find.text(confirm).last);
      await tester.tap(find.text(confirm).last);
      await tester.pumpAndSettle();
    }
    expect(resolved, [true, false]);
  });

  testWidgets('discard works offline without a canonical read', (tester) async {
    var reads = 0;
    final resolved = <bool>[];
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
            body: PocketsPlanReviewBanner(
          reviews: [review],
          prepare: (_) async {
            reads++;
            throw StateError('offline');
          },
          resolve: (_, reapply, _) async {
            resolved.add(reapply);
          },
        ))));
    await tester.tap(find.text('Discard saved changes'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Saved changes: USD 70'), findsOneWidget);
    await tester.ensureVisible(find.text('Discard saved changes').last);
    await tester.tap(find.text('Discard saved changes').last);
    await tester.pumpAndSettle();
    expect(reads, 0);
    expect(resolved, [false]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dismissing review retains the durable intent', (tester) async {
    var resolutions = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PocketsPlanReviewBanner(
      reviews: [review],
      prepare: (_) async => PocketsState.initial(),
      resolve: (_, reapply, _) async {
        resolutions++;
      },
    ))));
    await tester.tap(find.text('Needs review USD'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Cancel'));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(resolutions, 0);
    expect((await database.getOutboxMutations()).single.status,
        localMutationStatusNeedsReview);
  });

  testWidgets('a taken name is shown and answered before the plan is applied', (
    tester,
  ) async {
    final asked = <Map<String, String?>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PocketsPlanReviewBanner(
            reviews: [review],
            prepare: (_) async => PocketsState.initial(),
            resolve: (_, _, nameAnswers) async {
              asked.add({...nameAnswers});
              final open = [
                (id: 'new', name: '旅行', canUpdateExisting: true),
                (id: 'renamed', name: 'Rent', canUpdateExisting: false),
              ].where((pocket) => !nameAnswers.containsKey(pocket.id));
              if (open.isNotEmpty) throw HeldPocketNamesTaken(open.toList());
            },
          ),
        ),
      ),
    );
    Future<void> tapLast(String label) async {
      await tester.ensureVisible(find.text(label).last);
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await tapLast('Needs review USD');
    await tapLast('Reapply saved changes');
    expect(find.text('旅行'), findsWidgets);
    expect(find.textContaining('Choose another name'), findsOneWidget);
    await tapLast('Cancel');
    expect(asked, [<String, String?>{}]);

    await tapLast('Needs review USD');
    await tapLast('Reapply saved changes');
    await tapLast('Update existing');
    expect(find.text('Rent'), findsWidgets);
    expect(find.text('Update existing'), findsNothing);
    await tester.enterText(find.byType(EditableText), ' Home ');
    await tester.pump();
    await tapLast('Reapply saved changes');

    expect(asked.last, {'new': null, 'renamed': 'Home'});
    expect(asked, hasLength(3));
    expect(find.textContaining('Choose another name'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
