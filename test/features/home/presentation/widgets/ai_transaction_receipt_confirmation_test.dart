import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/app_lock/data/app_lock_repository.dart';
import 'package:moneko/features/app_lock/domain/app_lock_passcode_hasher.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/ai_receipt_confirmation_provider.dart';
import 'package:moneko/features/home/presentation/widgets/ai_transaction_receipt.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

class _Store implements AppLockKeyValueStore {
  @override
  Future<void> delete(String key) async {}
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
}

class _Biometrics implements AppLockBiometricService {
  @override
  Future<bool> authenticate() async => false;
  @override
  Future<AppLockBiometricAvailability> getAvailability() async =>
      const AppLockBiometricAvailability.unavailable();
}

const _cash = WalletEntity(
  id: 'wallet-cash',
  userId: 'owner',
  householdId: null,
  name: 'Bargeld',
  icon: 'wallet',
  color: '#6B7280',
  currency: 'EUR',
  openingBalanceCents: 0,
  goalAmountCents: null,
  isDefault: false,
  isSystem: false,
  isArchived: false,
  currentBalanceCents: 0,
);

void main() {
  final queued = ExpenseEntry(
    id: 'optimistic_receipt',
    userId: 'owner',
    amountCents: 1890,
    currency: 'EUR',
    date: DateTime(2026, 12, 10),
    createdAt: DateTime.utc(2026, 12, 10, 9),
    category: 'food',
    type: 'expense',
    walletId: _cash.id,
  );

  Future<(MonekoDatabase, ProviderContainer)> showReceipt(
    WidgetTester tester, {
    List<ExpenseEntry> others = const [],
  }) async {
    final db = MonekoDatabase.inMemory();
    addTearDown(db.close);
    await db.writeOptimisticTransaction(
      entry: queued,
      clientMutationId: 'mobile:receipt',
      operation: 'create',
      payload: {'functionName': 'save-expense', 'requestBody': {}},
    );
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        localDatabaseProvider.overrideWith((ref) async => db),
        walletsByHouseholdIdProvider(null).overrideWith((ref) async => [_cash]),
        appLockControllerProvider.overrideWith(
          (ref) => AppLockController(
            userId: 'owner',
            repository: AppLockRepository(store: _Store()),
            hasher: AppLockPasscodeHasher(),
            biometricService: _Biometrics(),
            isEnabledFlagSet: false,
            setEnabledFlag: (_) async {},
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SizedBox()),
        ),
      ),
    );
    showAiTransactionReceipt(
      tester.element(find.byType(Scaffold)),
      actorId: 'owner',
      pocket: (id: 'lineage-h', name: 'Urlaub'),
      items: [
        (entry: queued, space: 'Personal'),
        for (final other in others) (entry: other, space: 'Personal'),
      ],
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return (db, container);
  }

  Future<void> confirm(MonekoDatabase db) => db.replaceOptimisticTransaction(
    optimisticId: queued.id,
    savedEntry: queued.copyWith(id: 'server-expense'),
    clientMutationId: 'mobile:receipt',
  );

  // Reconciliation, then the wallet names it reveals, then the transition.
  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 3; frame++) {
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 250));
  }

  Future<void> closeReceipt(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('the Pocket and wallet appear only once the server saved them', (
    tester,
  ) async {
    final (db, container) = await showReceipt(tester);
    // Queued locally: the receipt claims neither yet.
    expect(find.textContaining('Urlaub'), findsNothing);
    expect(find.textContaining('Bargeld'), findsNothing);

    container.read(confirmedSavePocketsProvider.notifier).state = {
      queued.id: 'lineage-h',
    };
    await tester.pump();
    expect(
      find.textContaining('Urlaub'),
      findsNothing,
      reason: 'the expense row is not reconciled yet',
    );

    await tester.runAsync(() => confirm(db));
    await settle(tester);
    expect(find.textContaining('Urlaub'), findsOneWidget);
    expect(find.textContaining('Bargeld'), findsOneWidget);
    await closeReceipt(tester);
  });

  testWidgets('a save the server did not add to the Pocket never names it', (
    tester,
  ) async {
    final (db, _) = await showReceipt(tester);
    await tester.runAsync(() => confirm(db));
    await settle(tester);
    expect(find.textContaining('Urlaub'), findsNothing);
    expect(find.textContaining('Bargeld'), findsOneWidget);
    await closeReceipt(tester);
  });

  testWidgets('an income logged with a Pocket is named as not added to it', (
    tester,
  ) async {
    final salary = ExpenseEntry(
      id: 'optimistic_salary',
      userId: 'owner',
      amountCents: 250000,
      currency: 'EUR',
      date: DateTime(2026, 12, 10),
      createdAt: DateTime.utc(2026, 12, 10, 9),
      category: 'salary',
      type: 'income',
    );
    await showReceipt(tester, others: [salary]);
    expect(find.textContaining('1 item not added to Urlaub'), findsOneWidget);
    await closeReceipt(tester);
  });

  test('only an inclusion in the requested Pocket is a confirmation', () {
    Map<String, dynamic> reply(Object? assignment) => {
      'success': true,
      'pocketAssignment': assignment,
    };
    expect(
      confirmedSavePocketId(
        reply({'pocketId': 'lineage-h', 'state': 'include'}),
        'lineage-h',
      ),
      'lineage-h',
    );
    expect(
      confirmedSavePocketId(
        reply({'pocketId': 'lineage-x', 'state': 'include'}),
        'lineage-h',
      ),
      isNull,
    );
    expect(
      confirmedSavePocketId(
        reply({'pocketId': 'lineage-h', 'state': 'exclude'}),
        'lineage-h',
      ),
      isNull,
    );
    expect(confirmedSavePocketId(reply(null), 'lineage-h'), isNull);
    expect(
      confirmedSavePocketId(
        reply({'pocketId': 'lineage-h', 'state': 'include'}),
        null,
      ),
      isNull,
    );
  });
}
