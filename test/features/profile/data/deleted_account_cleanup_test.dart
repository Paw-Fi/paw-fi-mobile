import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/features/app_lock/data/app_lock_config.dart';
import 'package:moneko/features/app_lock/data/app_lock_repository.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/data/repositories/ai_input_capture_repository.dart';
import 'package:moneko/features/home/presentation/services/ai_background_execution.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/profile/data/deleted_account_cleanup.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _gone = '11111111-1111-4111-8111-111111111111';
const _other = '22222222-2222-4222-8222-222222222222';
const _new = '33333333-3333-4333-8333-333333333333';

class _HangingLockStore extends _BrokenLockStore {
  @override
  Future<void> delete(String key) => Completer<void>().future;
}

class _AiRecords extends AiExecutionBridge {
  final acknowledged = <String>[];
  Future<List<Map<String, dynamic>>> _records(String kind) async => [
    for (final id in [_gone, _other]) {'id': '$kind:$id', 'userId': id},
  ];
  @override
  Future<List<Map<String, dynamic>>> pendingStops() => _records('stop');
  @override
  Future<List<Map<String, dynamic>>> pendingFailures() => _records('failure');
  @override
  Future<void> acknowledgeStop(String id) async => acknowledged.add(id);
  @override
  Future<void> acknowledgeFailure(String id) async => acknowledged.add(id);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestAuth extends Auth {
  _TestAuth({this.onSignOut});
  final Future<void> Function()? onSignOut;

  @override
  AppUser build() => const AppUser(uid: _gone, email: '');

  void switchTo(String uid) => state = AppUser(uid: uid, email: '');

  @override
  Future<void> signOut() async {
    switchTo('');
    await onSignOut?.call();
  }
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => '$root/support';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/documents';
}

class _BrokenPaths extends PathProviderPlatform {}

class _BrokenLockStore implements AppLockKeyValueStore {
  @override
  Future<void> delete(String key) => throw PlatformException(code: 'keychain');
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const widgets = MethodChannel('moneko/widgets');
  const shortcuts = MethodChannel('moneko/siri_shortcut_auth');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory root;
  late MonekoDatabase database;
  late SharedPreferences preferences;
  late List<(String, Object?)> erased;

  AppLockConfig pin(String userId) => AppLockConfig(
    userId: userId,
    passcodeHashBase64: 'hash',
    saltBase64: 'salt',
    hashVersion: 1,
    biometricEnabled: false,
    lockTimeout: AppLockTimeout.immediately,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('deleted_account_');
    addTearDown(() => root.delete(recursive: true));
    final previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    addTearDown(() => PathProviderPlatform.instance = previousPaths);
    database = MonekoDatabase.inMemory();
    addTearDown(database.close);

    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      for (final id in [_gone, _other]) ...{
        appLockEnabledPreferenceKey(id): true,
        'email-import-settings:$id': '{}',
        'onboarding_completed:$id': true,
        'user_custom_category_names_v1_$id': ['Private'],
        'wallet_accounts_order_v2:["$id",null,false]': ['w'],
      },
      'moneko_locale': 'de',
      'households:members:v1:space': '[{"email":"member@example.com"}]',
      'households:budgets:v1:space': '[]',
      'app_init_cache_v2': '{}',
    });
    preferences = await SharedPreferences.getInstance();
    final lock = AppLockRepository(store: FlutterSecureAppLockStore());
    await lock.saveConfig(pin(_gone));
    await lock.saveConfig(pin(_other));

    erased = [];
    for (final channel in [widgets, shortcuts]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'eraseAccountData') {
          erased.add((channel.name, call.arguments));
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
  });

  ProviderContainer open([List<Override> overrides = const []]) {
    final container = ProviderContainer(
      overrides: [
        localDatabaseProvider.overrideWith((_) async => database),
        authProvider.overrideWith(_TestAuth.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...overrides,
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Directory media(String base) =>
      Directory('${root.path}/$base/pending_ai_inputs');

  Future<Directory> capture(String userId) async {
    final saved =
        await AiInputCaptureRepository(
          database,
          directory: () async => media('support'),
        ).capture(
          userId: userId,
          body: {
            'userId': userId,
            'image': {
              'data': base64Encode([1, 2, 3]),
              'contentType': 'image/jpeg',
            },
          },
          target: {},
        );
    return Directory('${media('support').path}/${saved.id}');
  }

  Future<File> receipt(String userId, {String? path}) async {
    final file = File(path ?? '${media('documents').path}/receipt_$userId.jpg');
    await file.create(recursive: true);
    await database.enqueueMutation(
      clientMutationId: 'receipt:$userId',
      entityType: 'transaction',
      entityId: 'receipt:$userId',
      operation: 'create',
      payload: {
        'requestBody': {'userId': userId},
        // iOS moves the app container on updates; only the name stays valid.
        'localReceiptImagePath':
            '/old-container/pending_ai_inputs/${file.uri.pathSegments.last}',
      },
    );
    return file;
  }

  test('removes the saved AI inputs of this account only', () async {
    database.bindTransactionSession(_other);
    final otherCapture = await capture(_other);
    final otherReceipt = await receipt(_other);
    // Signing in as somebody else parks that account's work.
    database.bindTransactionSession(_gone);
    final ownCapture = await capture(_gone);
    final ownReceipt = await receipt(_gone);
    final unowned = Directory('${media('support').path}/ai_input_unknown');
    await unowned.create();

    await clearDeletedAccount(open(), _gone);

    expect(ownCapture.existsSync(), isFalse);
    expect(ownReceipt.existsSync(), isFalse);
    expect(otherCapture.listSync(), isNotEmpty);
    expect(otherReceipt.existsSync(), isTrue);
    expect(unowned.existsSync(), isTrue);
    database.bindTransactionSession(_other);
    expect(await database.getPendingAiInputs(_other), hasLength(1));
  });

  test('removes AI inputs that were parked by a later sign-in', () async {
    database.bindTransactionSession(_gone);
    final parked = await capture(_gone);
    database.bindTransactionSession(_other);
    database.bindTransactionSession(_gone);
    database.bindTransactionSession(_other);

    await clearDeletedAccount(open(), _gone);

    expect(parked.existsSync(), isFalse);
  });

  test('a saved name can never reach outside the AI input folders', () async {
    database.bindTransactionSession(_gone);
    final outside = File('${root.path}/support/keep.jpg');
    await outside.create(recursive: true);
    for (final (index, name) in ['..', '.', '', '../keep.jpg'].indexed) {
      await database.enqueueAiInput(
        clientMutationId: 'odd-$index',
        entityId: name,
        payload: {'userId': _gone, 'localReceiptImagePath': name},
      );
    }
    await media('support').create(recursive: true);

    await clearDeletedAccount(open(), _gone);

    expect(outside.existsSync(), isTrue);
    expect(media('support').existsSync(), isTrue);
  });

  test('removes the PIN and settings of this account only', () async {
    await clearDeletedAccount(open(), _gone);

    final lock = AppLockRepository(store: FlutterSecureAppLockStore());
    expect(await lock.loadConfig(_gone), isNull);
    expect(await lock.loadConfig(_other), isNotNull);
    expect(preferences.getKeys().where((key) => key.contains(_gone)), isEmpty);
    expect(
      preferences.getKeys().where((key) => key.contains(_other)),
      hasLength(5),
    );
    expect(preferences.getKeys().where((key) => !key.contains(_other)), [
      'moneko_locale',
    ]);
  });

  test('removes the stopped analyses of this account only', () async {
    final records = _AiRecords();
    await clearDeletedAccount(
      open([aiExecutionBridgeProvider.overrideWithValue(records)]),
      _gone,
    );
    expect(records.acknowledged, ['stop:$_gone', 'failure:$_gone']);
  });

  test('removes AI inputs saved while the cleanup runs', () async {
    database.bindTransactionSession(_gone);
    late Directory added;
    final container = open([
      authProvider.overrideWith(
        () => _TestAuth(onSignOut: () async => added = await capture(_gone)),
      ),
    ]);

    await clearDeletedAccount(container, _gone);

    expect(added.existsSync(), isFalse);
    expect(await database.getOutboxMutations(), isEmpty);
  });

  test('a sign-out that never ends does not keep the user waiting', () async {
    await clearDeletedAccount(
      open([
        authProvider.overrideWith(
          () => _TestAuth(onSignOut: () => Completer<void>().future),
        ),
      ]),
      _gone,
      stepTimeout: const Duration(milliseconds: 200),
    ).timeout(const Duration(seconds: 10));

    expect(preferences.getKeys().where((key) => key.contains(_gone)), isEmpty);
  });

  test('a step that never ends does not stop the rest', () async {
    await clearDeletedAccount(
      open([
        appLockRepositoryProvider.overrideWithValue(
          AppLockRepository(store: _HangingLockStore()),
        ),
      ]),
      _gone,
      stepTimeout: const Duration(milliseconds: 200),
    );

    expect(preferences.getKeys().where((key) => key.contains(_gone)), isEmpty);
    expect(erased, hasLength(1));
  });

  test('the next account never meets the deleted account PIN', () async {
    final container = open();
    expect(container.read(appLockControllerProvider).shouldBlockApp, isTrue);

    await clearDeletedAccount(container, _gone);

    final auth = container.read(authProvider.notifier) as _TestAuth;
    auth.switchTo(_new);
    await pumpEventQueue();
    expect(container.read(appLockControllerProvider).shouldBlockApp, isFalse);
    // An account with its own PIN still has to enter it.
    auth.switchTo(_other);
    await pumpEventQueue();
    expect(container.read(appLockControllerProvider).shouldBlockApp, isTrue);
  });

  test('an unfinished reset does not block the next account', () async {
    database.saveResetJob(_gone, {'id': 'r', 'status': 'pending'});

    await clearDeletedAccount(open(), _gone);

    expect(database.activeResetOwner, isNull);
  });

  test("another account's reset is kept", () async {
    database.saveResetJob(_other, {'id': 'r', 'status': 'pending'});

    await clearDeletedAccount(open(), _gone);

    expect(database.activeResetOwner, _other);
  });

  group('onboarding answers', () {
    late OnboardingPreauthDraftStore store;
    setUp(() async {
      store = OnboardingPreauthDraftStore(preferences);
      await store.save(
        OnboardingPreauthDraft.initial().copyWith(currentStep: 3),
      );
      await store.markPreauthCompleted();
    });

    test('are not handed to the next account', () async {
      await store.markSyncedForUser(_gone, store.load());

      await clearDeletedAccount(open(), _gone);

      expect(store.load().currentStep, 0);
      expect(store.isPreauthCompleted(), isFalse);
    });

    test('are kept when they were given after this account', () async {
      await store.markSyncedForUser(_gone, store.load());
      await Future<void>.delayed(const Duration(milliseconds: 2));
      await store.save(store.load());

      await clearDeletedAccount(open(), _gone);

      expect(store.load().currentStep, 3);
      expect(store.isPreauthCompleted(), isTrue);
    });
  });

  for (final (platform, channel) in [
    (TargetPlatform.android, 'moneko/widgets'),
    (TargetPlatform.iOS, 'moneko/siri_shortcut_auth'),
  ]) {
    test('asks $platform to remove its copies', () async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      await clearDeletedAccount(open(), _gone);

      expect(erased, [(channel, _gone)]);
    });
  }

  final failures = <String, List<Override> Function()>{
    'the database': () => [
      localDatabaseProvider.overrideWith((_) => throw StateError('locked')),
    ],
    'the PIN store': () => [
      appLockRepositoryProvider.overrideWithValue(
        AppLockRepository(store: _BrokenLockStore()),
      ),
    ],
    'the file system': () {
      PathProviderPlatform.instance = _BrokenPaths();
      return [];
    },
    'the native side': () {
      messenger.setMockMethodCallHandler(
        widgets,
        (_) => throw PlatformException(code: 'x'),
      );
      return [];
    },
    'the Space selection': () => [
      selectedHouseholdProvider.overrideWith((_) => throw StateError('x')),
    ],
  };
  for (final MapEntry(key: name, value: failing) in failures.entries) {
    test('a failure of $name does not stop the rest', () async {
      database.bindTransactionSession(_gone);
      await capture(_gone);
      final container = open(failing());

      await clearDeletedAccount(container, _gone);

      expect(container.read(authProvider).uid, isEmpty);
      expect(
        preferences.getKeys().where((key) => key.contains(_gone)),
        isEmpty,
      );
      if (name != 'the PIN store') {
        final lock = AppLockRepository(store: FlutterSecureAppLockStore());
        expect(await lock.loadConfig(_gone), isNull);
      }
      if (name != 'the database') {
        expect(await database.getOutboxMutations(), isEmpty);
      }
      if (name != 'the native side') expect(erased, hasLength(1));
    });
  }
}
