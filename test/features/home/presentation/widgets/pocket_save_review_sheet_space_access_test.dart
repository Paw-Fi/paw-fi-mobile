import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/core/sync/transaction_write_refusal.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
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
}
