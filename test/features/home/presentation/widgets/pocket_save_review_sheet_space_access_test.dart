import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/providers/ai_input_capture_provider.dart';
import 'package:moneko/features/home/presentation/widgets/expense_activity_pill.dart';
import 'package:moneko/features/home/presentation/widgets/pocket_save_review_sheet.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _FixtureAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'member', email: 'member@example.com');
}

/// What the user sees for a save held because they left its Space: why, the
/// expense, no Space Pocket choice, and "Save to Personal" or "Discard".
void main() {
  testWidgets('a held Space save offers Save to Personal and Discard, and '
      'saving queues it for Personal with the same key', (tester) async {
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    db.bindTransactionSession('member');
    const id = 'optimistic_left_space';
    const key = 'mobile:optimistic_left_space';
    final entry = ExpenseEntry(
      id: id,
      userId: 'member',
      householdId: 'space-left',
      amountCents: 2550,
      currency: 'EUR',
      date: DateTime(2026, 12, 7),
      createdAt: DateTime.utc(2026, 12, 7, 9),
      category: 'food',
      merchant: '午饭',
      type: 'expense',
    );
    await tester.runAsync(() async {
      await db.writeOptimisticTransaction(
        entry: entry,
        clientMutationId: key,
        operation: 'create',
        payload: {
          'functionName': 'save-expense',
          'requestBody': {
            'userId': 'member',
            'idempotencyKey': key,
            'amount': 25.5,
            'currency': 'EUR',
            'merchant': '午饭',
            'date': '2026-12-07',
            'householdId': 'space-left',
            'isPortfolio': false,
            'accountId': 'space-wallet',
          },
          'transaction': entry.toJson(),
        },
      );
      final queued = (await db.getOutboxMutations()).single;
      await db.markMutationNeedsReviewIfPayloadMatches(
        clientMutationId: key,
        expectedPayloadJson: queued.payloadJson,
        error: const ManualReviewLocalMutationException(spaceAccessRevokedCode),
      );
    });
    final held = (await tester.runAsync(
      () => db.getReviewedTransactionCreates('member'),
    ))!.single;
    expect(held.lastError, spaceAccessRevokedCode);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localDatabaseProvider.overrideWith((ref) async => db),
          authProvider.overrideWith(_FixtureAuth.new),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: PocketSaveReviewSheet(mutation: held)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining("no longer a member of the Space"),
      findsOneWidget,
    );
    expect(find.textContaining('午饭'), findsOneWidget);
    expect(find.text('Pocket (optional)'), findsNothing);
    expect(find.text('Discard'), findsOneWidget);
    await tester.tap(find.text('Save to Personal'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    final mutation = (await tester.runAsync(db.getOutboxMutations))!.single;
    // Back in the send queue (the drain the sheet starts has no backend
    // here, so it may already be waiting for a retry).
    expect(
      mutation.status,
      isIn([localMutationStatusQueued, localMutationStatusFailed]),
    );
    final body =
        (jsonDecode(mutation.payloadJson) as Map)['requestBody'] as Map;
    expect(body['idempotencyKey'], key);
    expect(body.containsKey('householdId'), isFalse);
    expect(body['accountId'], isNull);
    final shown = (await tester.runAsync(
      () => db.getTransactionByIdOrClientRecordId(id),
    ))!;
    expect(shown.householdId, isNull);
  });

  // The Space is gone, so no list shows its rows. The activity list does.
  for (final (kind, function, recurring) in [
    ('expense', 'save-expense', false),
    ('income', 'save-income', false),
    ('recurring series', 'save-expense', true),
    ('import', 'save-transactions-batch', false),
  ]) {
    testWidgets('a held $kind is reached from the activity list', (
      tester,
    ) async {
      final db = MonekoDatabase.inMemory();
      addTearDown(db.close);
      db.bindTransactionSession('member');
      await tester.runAsync(() async {
        if (kind == 'import') {
          final [id] = await db.queueImportBatches([
            {
              'userId': 'member',
              'debugTraceId': 'import-1:0-2',
              'householdId': 'space-left',
              'transactions': [
                {'amount': 3, 'currency': 'EUR', 'description': '咖啡'},
                {'amount': 3, 'currency': 'EUR', 'description': '咖啡'},
              ],
            },
          ]);
          await db.markMutationNeedsReviewIfPayloadMatches(
            clientMutationId: id,
            expectedPayloadJson: (await db.getOutboxMutation(id))!.payloadJson,
            error: spaceAccessRevokedCode,
          );
          return;
        }
        await db.enqueueMutation(
          clientMutationId: 'mobile:optimistic_held',
          entityType: 'transaction',
          entityId: 'optimistic_held',
          operation: 'create',
          payload: {
            'functionName': function,
            'requestBody': {
              'userId': 'member',
              'idempotencyKey': 'mobile:optimistic_held',
              'amount': 25.5,
              'currency': 'EUR',
              'merchant': '午饭',
              'date': '2026-12-07',
              'householdId': 'space-left',
              if (recurring) 'isRecurring': true,
            },
          },
        );
        final queued = (await db.getOutboxMutations()).single;
        await db.markMutationNeedsReviewIfPayloadMatches(
          clientMutationId: queued.clientMutationId,
          expectedPayloadJson: queued.payloadJson,
          error: const ManualReviewLocalMutationException(
            spaceAccessRevokedCode,
          ),
        );
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localDatabaseProvider.overrideWith((ref) async => db),
            authProvider.overrideWith(_FixtureAuth.new),
            aiInputCaptureRepositoryProvider.overrideWith(
              (ref) async => AiInputCaptureRepository(
                db,
                directory: () async => Directory.systemTemp,
              ),
            ),
            networkReachabilityProvider.overrideWith(
              (ref) => Stream.value(true),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Center(
                child: ExpenseActivityPill(
                  userId: 'member',
                  onOpen: () {},
                  onAdd: () {},
                  onResolve: (_) async {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('expense-activity-pill')));
      await tester.pumpAndSettle();
      if (kind != 'import') expect(find.text('午饭'), findsOneWidget);
      await tester.tap(find.byTooltip('View Details'));
      await tester.pumpAndSettle();
      expect(find.text('Save to Personal'), findsOneWidget);
      expect(find.text('Discard'), findsOneWidget);
      if (kind == 'import') {
        expect(find.text('2 transactions'), findsOneWidget);
      }
    });
  }
}
