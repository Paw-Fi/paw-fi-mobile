import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/navigation/pending_space_link.dart';
import 'package:moneko/core/notifications/notification_dedupe_store.dart';
import 'package:moneko/core/notifications/notification_dispatcher.dart';
import 'package:moneko/core/notifications/notification_intent.dart';
import 'package:moneko/core/notifications/notification_pending_store.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/models/expense_entry.dart';
import 'package:moneko/features/home/presentation/state/analytics_provider.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

class _FakeDedupeStore extends NotificationDedupeStore {
  _FakeDedupeStore() : super(ttl: const Duration(hours: 24));

  final Set<String> _seen = <String>{};

  @override
  Future<bool> hasHandled(String id) async => _seen.contains(id);

  @override
  Future<void> markHandled(String id) async {
    _seen.add(id);
  }
}

class _FakePendingStore extends NotificationPendingStore {
  _FakePendingStore();

  final List<NotificationIntent> pending = <NotificationIntent>[];

  @override
  Future<void> add(NotificationIntent intent) async {
    pending.add(intent);
  }

  @override
  Future<List<NotificationIntent>> loadAll() async {
    return List<NotificationIntent>.from(pending);
  }

  @override
  Future<void> clear() async {
    pending.clear();
  }
}

class _TestAuth extends Auth {
  _TestAuth(this.uid);

  final String uid;

  @override
  AppUser build() => AppUser(uid: uid, email: '');
}

/// A dispatcher on a device that holds [values]; [executed] collects what it
/// opened itself instead of leaving it to setup or the Space link page.
Future<
  ({
    ProviderContainer container,
    NotificationDispatcher dispatcher,
    List<NotificationIntentAction> executed,
  })
>
_onDevice({String? userId, Map<String, Object> values = const {}}) async {
  SharedPreferences.setMockInitialValues(values);
  final prefs = await SharedPreferences.getInstance();
  final executed = <NotificationIntentAction>[];
  final provider = Provider(
    (ref) => NotificationDispatcher(
      ref,
      dedupeStore: _FakeDedupeStore(),
      pendingStore: _FakePendingStore(),
      readinessOverride: () async => true,
      userIdOverride: () => userId,
      resolverOverride: (intent) async => intent,
      executorOverride: (intent) async => executed.add(intent.action),
    ),
  );
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      authProvider.overrideWith(() => _TestAuth(userId ?? '')),
    ],
  );
  addTearDown(container.dispose);
  return (
    container: container,
    dispatcher: container.read(provider),
    executed: executed,
  );
}

const _inviteIntent = NotificationIntent(
  action: NotificationIntentAction.openHouseholdInviteAcceptance,
  args: <String, dynamic>{'invite_token': 'token'},
);
const _importIntent = NotificationIntent(
  action: NotificationIntentAction.openFileImport,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Space links', () {
    test('an invitation waits on the device, also for a guest', () async {
      final device = await _onDevice();
      await device.dispatcher.enqueueIntent(_inviteIntent);
      // Delivered twice by the system: still one invitation.
      await device.dispatcher.enqueueIntent(_inviteIntent);
      expect(
        device.container.read(pendingSpaceLinkProvider),
        const PendingSpaceLink.invite('token'),
      );
      expect(
        device.container
            .read(sharedPreferencesProvider)
            .getString(pendingSpaceLinkKey),
        const PendingSpaceLink.invite('token').encode(),
      );
      expect(device.executed, isEmpty);
    });

    test(
      'a finished invitation does not return with a repeated notification',
      () async {
        final device = await _onDevice(userId: 'u1');
        const notified = NotificationIntent(
          action: NotificationIntentAction.openHouseholdInviteAcceptance,
          notificationId: 'n-1',
          args: <String, dynamic>{'invite_token': 'token'},
        );
        await device.dispatcher.enqueueIntent(notified);
        await device.container
            .read(pendingSpaceLinkProvider.notifier)
            .finish(const PendingSpaceLink.invite('token'));
        await device.dispatcher.enqueueIntent(notified);
        expect(device.container.read(pendingSpaceLinkProvider), isNull);
      },
    );

    test(
      'a Space link waits, a notification about a Space opens as before',
      () async {
        final device = await _onDevice(userId: 'u1');
        const args = <String, dynamic>{'household_id': 'space-1'};
        await device.dispatcher.enqueueIntent(
          const NotificationIntent(
            action: NotificationIntentAction.openHouseholdDashboard,
            notificationId: 'n-1',
            args: args,
          ),
        );
        expect(device.container.read(pendingSpaceLinkProvider), isNull);
        expect(device.executed, [
          NotificationIntentAction.openHouseholdDashboard,
        ]);
        await device.dispatcher.enqueueIntent(
          const NotificationIntent(
            action: NotificationIntentAction.openHouseholdDashboard,
            args: args,
          ),
        );
        expect(
          device.container.read(pendingSpaceLinkProvider),
          const PendingSpaceLink.space('space-1'),
        );
        expect(device.executed, hasLength(1));
      },
    );
  });

  group('an import link', () {
    test('takes someone new straight to importing after sign-up', () async {
      final device = await _onDevice();
      await device.dispatcher.enqueueIntent(_importIntent);
      final store = device.container.read(onboardingPreauthDraftStoreProvider);
      expect(store.load().intent, OnboardingIntent.trackSpending);
      expect(
        store.load().firstAction,
        OnboardingFirstAction.importTransactions,
      );
      expect(store.isPreauthCompleted(), isTrue);
      expect(device.executed, isEmpty);
    });

    test('still opens the importer when the account turns out to have data',
        () async {
      final device = await _onDevice(userId: 'u1');
      // Tapped twice: one importer.
      await device.dispatcher.enqueueIntent(_importIntent);
      await device.dispatcher.enqueueIntent(_importIntent);
      expect(device.executed, isEmpty);
      await OnboardingAccountState(
              device.container.read(sharedPreferencesProvider), 'u1')
          .markCompleted();
      await device.dispatcher.replayPendingIntents();
      expect(device.executed, [NotificationIntentAction.openFileImport]);
    });

    test('is done once setup imports for a new account', () async {
      final device = await _onDevice(userId: 'u1');
      await device.dispatcher.enqueueIntent(_importIntent);
      await device.dispatcher.settleImportForNewAccount();
      await device.dispatcher.replayPendingIntents();
      expect(device.executed, isEmpty);
    });

    test('opens the importer for someone who uses the app', () async {
      final device = await _onDevice(
        userId: 'u1',
        values: {'onboarding_completed:u1': true},
      );
      await device.dispatcher.enqueueIntent(_importIntent);
      expect(device.executed, [NotificationIntentAction.openFileImport]);
      expect(
        device.container
            .read(onboardingPreauthDraftStoreProvider)
            .load()
            .intent,
        isEmpty,
      );
    });
  });

  test('opens the allowlisted pricing page in the external browser', () async {
    Uri? launchedUri;
    LaunchMode? launchMode;
    final dispatcher = NotificationDispatcher(
      null,
      dedupeStore: _FakeDedupeStore(),
      pendingStore: _FakePendingStore(),
      readinessOverride: () async => true,
      userIdOverride: () => null,
      resolverOverride: (intent) async => intent,
      externalUrlLauncherOverride: (uri, mode) async {
        launchedUri = uri;
        launchMode = mode;
        return true;
      },
    );

    await dispatcher.enqueueIntent(
      const NotificationIntent(
        action: NotificationIntentAction.openExternalPricingPage,
        args: <String, dynamic>{
          'external_url': 'https://moneko.io/pricing',
        },
      ),
    );

    expect(launchedUri, Uri.parse('https://moneko.io/pricing'));
    expect(launchMode, LaunchMode.externalApplication);
  });

  test('does not launch an untrusted external URL', () async {
    var launchCalls = 0;
    final dispatcher = NotificationDispatcher(
      null,
      dedupeStore: _FakeDedupeStore(),
      pendingStore: _FakePendingStore(),
      readinessOverride: () async => true,
      userIdOverride: () => null,
      resolverOverride: (intent) async => intent,
      externalUrlLauncherOverride: (uri, mode) async {
        launchCalls += 1;
        return true;
      },
    );

    await dispatcher.enqueueIntent(
      const NotificationIntent(
        action: NotificationIntentAction.openExternalPricingPage,
        args: <String, dynamic>{
          'external_url': 'https://example.com/pricing',
        },
      ),
    );

    expect(launchCalls, 0);
  });

  test('queues until navigation is ready', () async {
    final executed = <String>[];
    var isReady = false;

    final dispatcher = NotificationDispatcher(
      null,
      dedupeStore: _FakeDedupeStore(),
      pendingStore: _FakePendingStore(),
      readinessOverride: () async => isReady,
      userIdOverride: () => 'user-1',
      resolverOverride: (intent) async => intent,
      executorOverride: (intent) async {
        executed.add(intent.notificationId ?? intent.action.name);
      },
    );

    await dispatcher.enqueueIntent(
      const NotificationIntent(
        action: NotificationIntentAction.openHouseholdDashboard,
        notificationId: 'n-1',
      ),
    );

    expect(executed, isEmpty);

    isReady = true;
    await dispatcher.enqueueIntent(
      const NotificationIntent(
        action: NotificationIntentAction.openHouseholdDashboard,
        notificationId: 'n-2',
      ),
    );

    expect(executed, <String>['n-1', 'n-2']);
  });

  test('persists pending intent while logged out then replays after login',
      () async {
    final executed = <String>[];
    final pendingStore = _FakePendingStore();
    String? currentUserId;

    final dispatcher = NotificationDispatcher(
      null,
      dedupeStore: _FakeDedupeStore(),
      pendingStore: pendingStore,
      readinessOverride: () async => true,
      userIdOverride: () => currentUserId,
      resolverOverride: (intent) async => intent,
      executorOverride: (intent) async {
        executed.add(intent.notificationId ?? intent.action.name);
      },
    );

    await dispatcher.enqueueIntent(
      const NotificationIntent(
        action: NotificationIntentAction.openExpenseSheet,
        notificationId: 'n-auth',
      ),
    );

    expect(executed, isEmpty);
    expect(pendingStore.pending.length, 1);

    currentUserId = 'user-1';
    await dispatcher.replayPendingIntents();

    expect(executed, <String>['n-auth']);
    expect(pendingStore.pending, isEmpty);
  });

  test('replay drains in-memory queue even when pending store is empty',
      () async {
    final executed = <String>[];
    var isReady = false;

    final dispatcher = NotificationDispatcher(
      null,
      dedupeStore: _FakeDedupeStore(),
      pendingStore: _FakePendingStore(),
      readinessOverride: () async => isReady,
      userIdOverride: () => 'user-1',
      resolverOverride: (intent) async => intent,
      executorOverride: (intent) async {
        executed.add(intent.notificationId ?? intent.action.name);
      },
    );

    await dispatcher.enqueueIntent(
      const NotificationIntent(
        action: NotificationIntentAction.openHouseholdDashboard,
        notificationId: 'queued-before-ready',
      ),
    );

    expect(executed, isEmpty);

    isReady = true;
    await dispatcher.replayPendingIntents();

    expect(executed, <String>['queued-before-ready']);
  });

  test('resolves expense via direct fetch (primary path)', () async {
    final fetched = ExpenseEntry(
      id: 'exp-direct-1',
      date: DateTime(2026, 1, 1),
      amountCents: 4500,
      createdAt: DateTime(2026, 1, 1, 10, 0),
      currency: 'USD',
      category: 'food',
      type: 'expense',
    );

    ExpenseEntry? injected;

    final dispatcher = NotificationDispatcher(
      null,
      cacheLookupOverride: (_) => null,
      directExpenseFetchOverride: (_) async => fetched,
      cacheInjectionOverride: (expense) {
        injected = expense;
      },
    );

    final resolved = await dispatcher.resolveExpenseForNotification(
      expenseId: 'exp-direct-1',
      userId: 'user-1',
    );

    expect(resolved?.id, 'exp-direct-1');
    expect(injected?.id, 'exp-direct-1');
  });

  test('falls back to RPC fetch when direct fetch returns null', () async {
    final rpcExpense = ExpenseEntry(
      id: 'exp-rpc-1',
      date: DateTime(2026, 1, 1),
      amountCents: 3200,
      createdAt: DateTime(2026, 1, 1, 12, 0),
      currency: 'USD',
      category: 'transport',
      type: 'expense',
    );

    ExpenseEntry? injected;
    var rpcCalls = 0;

    final dispatcher = NotificationDispatcher(
      null,
      cacheLookupOverride: (_) => null,
      directExpenseFetchOverride: (_) async => null,
      rpcFetchOverride: (expenseId, userId) async {
        rpcCalls += 1;
        return expenseId == 'exp-rpc-1' ? rpcExpense : null;
      },
      cacheInjectionOverride: (expense) {
        injected = expense;
      },
    );

    final resolved = await dispatcher.resolveExpenseForNotification(
      expenseId: 'exp-rpc-1',
      userId: 'user-1',
    );

    expect(resolved?.id, 'exp-rpc-1');
    expect(rpcCalls, 1);
    expect(injected?.id, 'exp-rpc-1');
  });

  test('returns null when all fetch paths fail', () async {
    final dispatcher = NotificationDispatcher(
      null,
      cacheLookupOverride: (_) => null,
      directExpenseFetchOverride: (_) async => null,
      rpcFetchOverride: (_, __) async => null,
    );

    final resolved = await dispatcher.resolveExpenseForNotification(
      expenseId: 'exp-missing',
      userId: 'user-1',
    );

    expect(resolved, isNull);
  });

  group('a row this device already holds', () {
    late MonekoDatabase database;
    late ProviderContainer container;
    var serverFetches = 0;

    final stored = ExpenseEntry(
      id: 'exp-stored-1',
      userId: 'user-1',
      date: DateTime(2026, 1, 1),
      amountCents: 185590,
      createdAt: DateTime(2026, 1, 1, 12, 0),
      currency: 'TRY',
      rawText: 'alışveriş',
      type: 'expense',
    );

    // The dispatcher with its real lookups; only the server is replaced.
    NotificationDispatcher dispatcher() => container.read(
          Provider(
            (ref) => NotificationDispatcher(
              ref,
              directExpenseFetchOverride: (_) async {
                serverFetches += 1;
                return null;
              },
              rpcFetchOverride: (_, __) async {
                serverFetches += 1;
                return null;
              },
            ),
          ),
        );

    setUp(() {
      serverFetches = 0;
      database = MonekoDatabase.inMemory();
      container = ProviderContainer(overrides: [
        localDatabaseProvider.overrideWith((ref) async => database),
      ]);
    });

    tearDown(() async {
      container.dispose();
      await database.close();
    });

    test('is found in SQLite without asking the server', () async {
      await database.upsertTransactions([stored]);
      expect(container.read(analyticsProvider).pendingExpenses, isEmpty);

      final resolved = await dispatcher().resolveExpenseForNotification(
        expenseId: stored.id,
        userId: 'user-1',
      );

      expect(resolved?.id, stored.id);
      expect(resolved?.amountCents, 185590);
      expect(resolved?.rawText, 'alışveriş');
      expect(serverFetches, 0);
      // A lookup does not pull the row into memory.
      expect(container.read(analyticsProvider).pendingExpenses, isEmpty);
    });

    test('is taken from the pending list before SQLite', () async {
      await database.upsertTransactions([stored]);
      container
          .read(analyticsProvider.notifier)
          .addOptimisticTransaction(stored.copyWith(amountCents: 200000));

      final resolved = await dispatcher().resolveExpenseForNotification(
        expenseId: stored.id,
        userId: 'user-1',
      );

      expect(resolved?.amountCents, 200000);
      expect(serverFetches, 0);
    });

    test('is asked of the server when it was deleted on this device',
        () async {
      await database.upsertTransactions([stored]);
      await database.writeOptimisticTransactionDelete(
        entries: [stored],
        clientMutationId: 'mobile:delete',
        payload: {'userId': 'user-1', 'expenseIds': stored.id},
        actingUserId: 'user-1',
      );

      final resolved = await dispatcher().resolveExpenseForNotification(
        expenseId: stored.id,
        userId: 'user-1',
      );

      expect(resolved, isNull);
      expect(serverFetches, greaterThan(0));
    });
  });
}
