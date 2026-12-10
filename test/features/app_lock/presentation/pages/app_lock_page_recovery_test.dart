import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/app_lock/data/app_lock_repository.dart';
import 'package:moneko/features/app_lock/domain/app_lock_passcode_hasher.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/app_lock/presentation/pages/app_lock_page.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';

void main() {
  for (final overlay in [false, true]) {
    testWidgets(
      'forgot passcode waits for sign out before login (overlay=$overlay)',
      (tester) async {
        final signOutCompleter = Completer<void>();
        final recoveryCompleter = Completer<void>();
        final appLockController = _RecoveryAppLockController(recoveryCompleter);
        final auth = _DelayedSignOutAuth(signOutCompleter);
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final database = MonekoDatabase.inMemory();
        addTearDown(database.close);
        final entry = ExpenseEntry(
          id: 'optimistic-lock',
          userId: 'user-1',
          amountCents: 14600,
          currency: 'INR',
          date: DateTime(2026, 12, 8),
          createdAt: DateTime.utc(2026, 12, 8),
          type: 'expense',
        );
        await database.writeOptimisticTransaction(
          entry: entry,
          clientMutationId: 'lock-key',
          operation: 'create',
          payload: {
            'functionName': 'save-expense',
            'transaction': entry.toJson(),
            'requestBody': {'userId': 'user-1', 'idempotencyKey': 'lock-key'},
          },
        );

        final router = GoRouter(
          initialLocation: '/app-lock',
          routes: [
            GoRoute(
              path: '/app-lock',
              builder: (context, state) =>
                  overlay ? const Scaffold() : const AppLockPage(),
            ),
            GoRoute(
              path: '/login',
              builder: (context, state) =>
                  const Scaffold(body: Text('Login page')),
            ),
          ],
        );
        addTearDown(router.dispose);
        final showOverlay = ValueNotifier(overlay);
        addTearDown(showOverlay.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appLockControllerProvider.overrideWith(
                (ref) => appLockController,
              ),
              authProvider.overrideWith(() => auth),
              sharedPreferencesProvider.overrideWithValue(prefs),
              localDatabaseProvider.overrideWith((ref) async => database),
            ],
            child: MaterialApp.router(
              routerConfig: router,
              builder: (context, child) => ValueListenableBuilder<bool>(
                valueListenable: showOverlay,
                builder: (context, shown, child) => Stack(
                  fit: StackFit.expand,
                  children: [
                    child!,
                    if (shown)
                      AppLockPage(renderAsOverlay: true, overlayRouter: router),
                  ],
                ),
                child: child,
              ),
            ),
          ),
        );

        await tester.tap(find.text('Forgot passcode? Sign out'));
        await tester.pump();

        expect(find.text('Signing out...'), findsOneWidget);
        expect(find.text('Login page'), findsNothing);
        expect(auth.signOutCalled, isFalse);
        expect(signOutCompleter.isCompleted, isFalse);

        recoveryCompleter.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(auth.signOutCalled, isTrue);
        expect(find.text('Login page'), findsNothing);
        showOverlay.value = false;
        await tester.pump();
        expect(find.text('Signing out...'), findsOneWidget);

        signOutCompleter.complete();
        await tester.pumpAndSettle();

        expect(find.text('Login page'), findsOneWidget);
        expect(find.text('Signing out...'), findsNothing);
        expect(await database.getOutboxMutations(), isEmpty);
        database.restorePendingTransactionsAfterLogin('other');
        expect(await database.getOutboxMutations(), isEmpty);
        database.restorePendingTransactionsAfterLogin('user-1');
        expect(
          (await database.getOutboxMutations()).single.clientMutationId,
          'lock-key',
        );
      },
    );
  }
}

class _DelayedSignOutAuth extends Auth {
  _DelayedSignOutAuth(this.signOutCompleter);

  final Completer<void> signOutCompleter;
  bool signOutCalled = false;

  @override
  AppUser build() => const AppUser(uid: 'user-1', email: 'test@example.com');

  @override
  Future<void> signOut() {
    signOutCalled = true;
    return signOutCompleter.future;
  }
}

class _RecoveryAppLockController extends AppLockController {
  _RecoveryAppLockController(this.recoveryCompleter)
    : super(
        userId: 'user-1',
        repository: AppLockRepository(store: _MemoryAppLockKeyValueStore()),
        hasher: AppLockPasscodeHasher(
          saltBytesFactory: () => List<int>.filled(16, 1),
        ),
        biometricService: const _FakeBiometricService(),
        isEnabledFlagSet: true,
        setEnabledFlag: (_) async {},
      );

  final Completer<void> recoveryCompleter;

  @override
  Future<void> clearForRecovery() => recoveryCompleter.future;
}

class _MemoryAppLockKeyValueStore implements AppLockKeyValueStore {
  final values = <String, String>{};

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

class _FakeBiometricService implements AppLockBiometricService {
  const _FakeBiometricService();

  @override
  Future<bool> authenticate() async => false;

  @override
  Future<AppLockBiometricAvailability> getAvailability() async =>
      const AppLockBiometricAvailability(
        canAuthenticate: false,
        types: <BiometricType>[],
        platform: TargetPlatform.android,
      );
}
