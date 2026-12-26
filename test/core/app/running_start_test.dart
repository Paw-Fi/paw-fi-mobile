import 'dart:async';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_initialization_provider_v2.dart';
import 'package:moneko/core/services/init_cache_manager.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/widgets/connect_social_banner.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/profile/data/providers/telegram_binding_provider.dart';
import 'package:moneko/features/profile/data/providers/whatsapp_binding_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/counting_backend.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'mia', email: 'mia@example.com');

  void become(String uid) => state = AppUser(uid: uid, email: '$uid@x.test');
}

Map<String, dynamic> _subscription(String userId, {String plan = 'plus'}) => {
  'id': 'subscription-$userId',
  'user_id': userId,
  'plan': plan,
  'status': 'active',
  'current_period_end': '2099-01-01T00:00:00Z',
  'created_at': '2026-01-01T00:00:00Z',
  'updated_at': '2026-01-01T00:00:00Z',
};

Map<String, dynamic> _space(String id, String name, String joinedAt) => {
  'id': id,
  'name': name,
  'owner_id': 'mia',
  'currency': 'EUR',
  'is_portfolio': false,
  'created_at': '2026-01-01T00:00:00Z',
  'updated_at': '2026-01-01T00:00:00Z',
  'joined_at': joinedAt,
};

/// What the start answers for [userId]. Everybody has their own values.
Map<String, dynamic> _startOf(String userId) => {
  'user_contact': {
    'id': 'contact-$userId',
    'user_id': userId,
    'phone_e164': '+4900',
    'telegram_chat_id': null,
    'wallet_capture_enabled': true,
    'email_import_enabled': true,
    'created_at': '2026-01-01T00:00:00Z',
    'updated_at': '2026-01-01T00:00:00Z',
  },
  'subscription': _subscription(userId),
  // By name, as the server sends them.
  'households': [
    _space('attic', 'Attic', '2026-03-01T00:00:00Z'),
    _space('home', 'Home', '2026-01-01T00:00:00Z'),
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CountingBackend backend;
  late ProviderContainer container;

  Future<void> begin(
    FutureOr<Object?> Function(String target, Object? userId) answer,
  ) async {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Moneko',
      packageName: 'moneko',
      version: '1',
      buildNumber: '1',
      buildSignature: '',
    );
    InitCacheManagerProvider.reset();
    dotenv.testLoad(fileInput: 'SUPABASE_URL=https://x.test');
    final preferences = await SharedPreferences.getInstance();
    backend = CountingBackend((request) {
      final target = request.url.pathSegments.last;
      final filter = request.url.queryParameters['user_id'];
      final userId = target == 'initialize_app_v2'
          ? RegExp('mia|ben').stringMatch(request.body)
          : filter?.substring(3);
      return answer(target, userId);
    });
    await Supabase.initialize(
      url: 'https://example.test',
      anonKey: 'test-key',
      httpClient: backend,
    );
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await Supabase.instance.dispose();
      InitCacheManagerProvider.reset();
    });
  }

  test('whoever needs a row the start brings along does not ask', () async {
    final answered = Completer<void>();
    await begin((target, userId) async {
      await answered.future;
      return target == 'initialize_app_v2' ? _startOf('$userId') : null;
    });
    container.read(appInitializationV2Provider);
    final spaces = container.listen(userHouseholdsProvider('mia'), (_, _) {});
    final readers = Future.wait<Object?>([
      container.read(subscriptionNotifierProvider.future),
      container.read(whatsAppBindingProvider.future),
      container.read(telegramBindingProvider.future),
      container.read(walletCaptureEnabledProvider.future),
      container.read(emailImportEnabledProvider.future),
    ]);
    // Longer than the Spaces wait at first.
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(
      container.read(subscriptionGateStatusProvider),
      SubscriptionGateStatus.loading,
    );
    answered.complete();

    expect((await readers).skip(1), [true, false, true, true]);
    expect(
      container.read(subscriptionGateStatusProvider),
      SubscriptionGateStatus.active,
    );
    await pumpEventQueue();
    expect(spaces.read().requireValue.map((space) => space.id), [
      'home',
      'attic',
    ]);
    // A new phone still opens the first Space by name.
    expect(container.read(selectedHouseholdProvider).householdId, 'attic');
    expect(backend.requests.map((request) => request.url.pathSegments.last), [
      'initialize_app_v2',
    ]);

    // From now on the server is asked, never the answer of the start.
    backend.reply = (_) => [_subscription('mia', plan: 'free')];
    container.invalidate(subscriptionNotifierProvider);
    final changed = await container.read(subscriptionNotifierProvider.future);
    expect(changed!.plan, 'free');
    await container.read(subscriptionNotifierProvider.notifier).refresh();
    expect(backend.to('subscriptions'), hasLength(2));
  });

  test('a start that fails leaves the question to each reader', () async {
    await begin(
      (target, userId) => target == 'initialize_app_v2'
          ? throw const FormatException('broken')
          : target == 'subscriptions'
          ? [_subscription('$userId')]
          : null,
    );
    container.read(appInitializationV2Provider);

    final subscription = await container.read(
      subscriptionNotifierProvider.future,
    );
    expect(subscription!.isSubscribed, isTrue);
    expect(backend.to('subscriptions'), hasLength(1));
    expect(await container.read(whatsAppBindingProvider.future), isFalse);
    expect(backend.to('user_contacts'), hasLength(1));
  });

  test('an account never gets the start of the account before', () async {
    final answered = {'mia': Completer<void>(), 'ben': Completer<void>()};
    await begin((target, userId) async {
      if (target != 'initialize_app_v2') return null;
      await answered[userId]!.future;
      return _startOf('$userId');
    });
    container.read(appInitializationV2Provider);
    container.listen(subscriptionNotifierProvider, (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 20));

    (container.read(authProvider.notifier) as _Auth).become('ben');
    container.read(appInitializationV2Provider.notifier).reset();
    final subscription = container.read(subscriptionNotifierProvider.future);
    answered['mia']!.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(container.read(subscriptionNotifierProvider).hasValue, isFalse);

    answered['ben']!.complete();
    expect((await subscription)!.userId, 'ben');
    expect(backend.to('subscriptions'), isEmpty);
  });
}
