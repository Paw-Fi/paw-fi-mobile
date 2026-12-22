import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/app_lock/data/app_lock_repository.dart';
import 'package:moneko/features/app_lock/domain/app_lock_passcode_hasher.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/repositories/expense_activity_transaction_repository.dart';
import 'package:moneko/features/home/presentation/expense_activity_l10n.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/providers/expense_activity_provider.dart';
import 'package:moneko/features/home/presentation/widgets/expense_activity_pill.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:sqlite3/sqlite3.dart';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _AppLockRepository extends Mock implements AppLockRepository {}

class _AppLockHasher extends Mock implements AppLockPasscodeHasher {}

class _AppLockBiometrics extends Mock implements AppLockBiometricService {}

class _DisabledAppLock extends AppLockController {
  _DisabledAppLock()
    : super(
        userId: 'owner',
        repository: _AppLockRepository(),
        hasher: _AppLockHasher(),
        biometricService: _AppLockBiometrics(),
        isEnabledFlagSet: false,
        setEnabledFlag: (_) async {},
      );
}

class _Repository implements ExpenseActivityTransactionRepository {
  final calls = <({String userId, String captureId, String? transactionId})>[];
  final result = Completer<ExpenseActivityTransaction>();

  @override
  Future<ExpenseActivityTransaction> resolve({
    required String userId,
    required String captureId,
    String? transactionId,
  }) {
    calls.add((
      userId: userId,
      captureId: captureId,
      transactionId: transactionId,
    ));
    return result.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const ExpenseActivity _added = (
  status: ExpenseActivityStatus.added,
  source: ExpenseActivitySource.text,
  imagePath: null,
  imageUrl: null,
  canDiscard: false,
  title: 'Bäckerei',
  space: null,
  saved: 1,
  amount: null,
  currency: null,
  transactionId: 'optimistic_ai_input_cafe_0',
  transactionIsRecurring: false,
  transactionVisual: null,
  showConfirmation: true,
  awaitingAnalysis: false,
);

void main() {
  final pill = find.byKey(const ValueKey('expense-activity-pill'));

  Future<void> pumpPillWith(
    WidgetTester tester,
    ExpenseActivityTransactionRepository repository, {
    Map<String, ExpenseActivity> activity = const {'ai_input_cafe': _added},
  }) async {
    // A waiting entry animates continuously, so it never settles.
    final settles = activity.values.every(
      (entry) => entry.status == ExpenseActivityStatus.added,
    );
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_TestAuth.new),
        appLockControllerProvider.overrideWith((ref) => _DisabledAppLock()),
        expenseActivityProvider(
          'owner',
        ).overrideWith((ref) => Stream.value(activity)),
        expenseActivityTransactionRepositoryProvider.overrideWith(
          (ref) async => repository,
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            appBar: AppBar(
              actions: [
                ExpenseActivityPill(
                  userId: 'owner',
                  onOpen: () {},
                  onAdd: () {},
                  onResolve: (_) async {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (settles) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump(const Duration(milliseconds: 600));
    }
    expect(pill, findsOneWidget);
  }

  Future<_Repository> pumpPill(WidgetTester tester) async {
    final repository = _Repository();
    await pumpPillWith(tester, repository);
    return repository;
  }

  AppLocalizations l10n(WidgetTester tester) =>
      AppLocalizations.of(tester.element(pill))!;

  /// Runs the tap's work until [reached], for at most 20 steps. Before its
  /// server read, the repository awaits stream-subscription cancellations;
  /// those return a future of the root zone (`Future._nullFuture`), which
  /// resumes on the real event loop, never in the test's fake-async zone.
  Future<void> runTapUntil(WidgetTester tester, bool Function() reached) async {
    for (var step = 0; step < 20 && !reached(); step++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
  }

  Future<void> clearToast(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a save still being written shows a calm saving notice, not an error',
    (tester) async {
      final repository = await pumpPill(tester);
      await tester.tap(pill);
      await tester.pump();
      // In-place progress while the lookup runs; a second tap is ignored.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(pill);
      await tester.pump();
      expect(repository.calls, [
        (
          userId: 'owner',
          captureId: 'ai_input_cafe',
          transactionId: 'optimistic_ai_input_cafe_0',
        ),
      ]);

      repository.result.complete((
        status: ExpenseActivityTransactionStatus.saving,
        entry: null,
      ));
      await tester.pumpAndSettle();

      expect(
        find.text(l10n(tester).expenseActivityStillSaving),
        findsOneWidget,
      );
      expect(find.text(l10n(tester).expenseNotFoundOrDeleted), findsNothing);
      expect(find.byIcon(Icons.error_rounded), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await clearToast(tester);
    },
  );

  for (final status in [
    ExpenseActivityStatus.queued,
    ExpenseActivityStatus.offline,
  ]) {
    testWidgets('a ${status.name} input that can be discarded offers the '
        'remove action', (tester) async {
      await pumpPillWith(
        tester,
        _Repository(),
        activity: {
          'ai_input_waiting': (
            status: status,
            source: ExpenseActivitySource.text,
            imagePath: null,
            imageUrl: null,
            canDiscard: true,
            title: 'Kaffee 3,50 €',
            space: 'Personal',
            saved: 0,
            amount: null,
            currency: null,
            transactionId: null,
            transactionIsRecurring: false,
            transactionVisual: null,
            showConfirmation: false,
            awaitingAnalysis: true,
          ),
        },
      );
      await tester.tap(pill);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Kaffee 3,50 €'), findsWidgets);
      expect(find.byTooltip(l10n(tester).remove), findsOneWidget);
    });
  }

  testWidgets('a transaction gone for its owner is reported as deleted', (
    tester,
  ) async {
    final repository = await pumpPill(tester);
    await tester.tap(pill);
    await tester.pump();
    repository.result.complete((
      status: ExpenseActivityTransactionStatus.unavailable,
      entry: null,
    ));
    await tester.pumpAndSettle();

    expect(find.text(l10n(tester).expenseNotFoundOrDeleted), findsOneWidget);
    expect(find.byIcon(Icons.error_rounded), findsNothing);
    await clearToast(tester);
  });

  testWidgets('an unreachable server is not reported as a deletion', (
    tester,
  ) async {
    final repository = await pumpPill(tester);
    await tester.tap(pill);
    await tester.pump();
    repository.result.complete((
      status: ExpenseActivityTransactionStatus.unreachable,
      entry: null,
    ));
    await tester.pumpAndSettle();

    expect(find.text(l10n(tester).expenseActivityCouldNotOpen), findsOneWidget);
    expect(find.text(l10n(tester).expenseNotFoundOrDeleted), findsNothing);
    await clearToast(tester);
  });

  testWidgets(
    'a stalled network ends the spinner within the bound and a later tap '
    'tries again',
    (tester) async {
      // A confirmed save whose row this device no longer holds.
      final database = MonekoDatabase.fromExistingDatabaseForTesting(
        sqlite3.openInMemory(),
      );
      addTearDown(database.close);
      await database.enqueueAiInput(
        clientMutationId: 'mobile:ai_input_cafe',
        entityId: 'ai_input_cafe',
        payload: {
          'captureVersion': 1,
          'userId': 'owner',
          'body': {'userId': 'owner', 'text': 'Bäckerei'},
        },
      );
      await database.markMutationSynced('mobile:ai_input_cafe');
      final optimistic = ExpenseEntry(
        id: 'optimistic_ai_input_cafe_0',
        userId: 'owner',
        date: DateTime.utc(2026, 12, 15),
        amountCents: 1290,
        currency: 'EUR',
        createdAt: DateTime.utc(2026, 12, 15, 8),
      );
      const serverId = '1b4e28ba-2fa1-11d2-883f-0016d3cca427';
      await database.writeOptimisticTransaction(
        entry: optimistic,
        clientMutationId: 'mobile:${optimistic.id}',
        operation: 'create',
        payload: {
          'aiCaptureId': 'ai_input_cafe',
          'requestBody': {'userId': 'owner'},
          'transaction': optimistic.toJson(),
        },
      );
      await database.replaceOptimisticTransaction(
        optimisticId: optimistic.id,
        savedEntry: optimistic.copyWith(id: serverId),
        clientMutationId: 'mobile:${optimistic.id}',
      );
      await database.deleteTransactionsByIds([serverId]);

      var lookups = 0;
      await pumpPillWith(
        tester,
        ExpenseActivityTransactionRepository(
          database: database,
          networkWait: const Duration(seconds: 1),
          fetchRows: ({required userId, required kind, required ids}) =>
              throw StateError('not reached'),
          findBySaveKeys: ({required userId, required saveKeys}) {
            lookups++;
            // Never answers.
            return Completer<List<ExpenseSaveKeyMatch>>().future;
          },
          isSpaceMember: ({required userId, required householdId}) =>
              throw StateError('not reached'),
        ),
      );

      await tester.tap(pill);
      await runTapUntil(tester, () => lookups == 1);
      expect(lookups, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        find.text(l10n(tester).expenseActivityCouldNotOpen),
        findsOneWidget,
      );
      expect(find.text(l10n(tester).expenseNotFoundOrDeleted), findsNothing);
      await clearToast(tester);

      // The guard was released: a later tap asks again.
      await tester.tap(pill);
      await runTapUntil(tester, () => lookups == 2);
      expect(lookups, 2);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await clearToast(tester);
    },
  );
}
