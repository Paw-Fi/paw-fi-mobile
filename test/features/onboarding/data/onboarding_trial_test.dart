import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/onboarding/data/onboarding_trial.dart';
import 'package:moneko/features/subscription/data/models/subscription_product.dart';
import 'package:moneko/features/subscription/presentation/providers/iap_controller_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_management_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_products_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/shared/widgets/trial_welcome_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../helpers/counting_backend.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'mia', email: 'mia@example.com');

  void become(String uid) => state = AppUser(uid: uid, email: '$uid@x.test');
}

/// The Edge Functions: [grant] is what the server does when asked for a trial.
class _Management extends SubscriptionManagementNotifier {
  _Management(this.grant);

  final FutureOr<void> Function() grant;
  var grants = 0;

  @override
  Future<Map<String, dynamic>?> requestSubscriptionDetails() async => null;

  @override
  Future<void> grantPaywallReturnTrial() async {
    grants += 1;
    await grant();
  }
}

class _NoProducts extends SubscriptionProductsNotifier {
  @override
  Future<List<SubscriptionProduct>> build() async => const [];
}

/// The App Store: [restore] says whether the Apple account owns something.
class _Store extends IapController {
  _Store(this.restore);

  final Future<bool> Function() restore;
  var restores = 0;

  @override
  Future<IapState> build() async => const IapState(
    storeAvailable: true,
    productDetailsById: {},
    lastError: null,
  );

  @override
  Future<bool> restorePurchases() {
    restores += 1;
    return restore();
  }
}

Map<String, dynamic> _row(String status, {String provider = 'stripe'}) => {
  'id': 'subscription',
  'user_id': 'mia',
  'provider': provider,
  'plan': 'plus',
  'status': status,
  'created_at': '2026-01-01T00:00:00Z',
  'updated_at': '2026-01-01T00:00:00Z',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late CountingBackend backend;
  late ProviderContainer container;
  late _Management management;
  late _Store store;
  Map<String, dynamic>? row;

  Future<void> begin({
    FutureOr<void> Function()? grant,
    Future<bool> Function()? restore,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    backend = CountingBackend((_) => [?row]);
    await Supabase.initialize(
      url: 'https://example.test',
      anonKey: 'test-key',
      httpClient: backend,
    );
    management = _Management(grant ?? () => row = _row('trialing'));
    store = _Store(restore ?? () async => false);
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_Auth.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        subscriptionManagementProvider.overrideWith(() => management),
        subscriptionProductsProvider.overrideWith(_NoProducts.new),
        iapControllerProvider.overrideWith(() => store),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await Supabase.instance.dispose();
    });
    // The router holds the plan from the sign-in on.
    container.listen(subscriptionNotifierProvider, (_, _) {});
    await container.read(subscriptionNotifierProvider.future);
    backend.requests.clear();
  }

  bool? welcome() => container
      .read(sharedPreferencesProvider)
      .getBool(trialWelcomePendingKey('mia'));

  setUp(() => row = null);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('a new account asks for its plan before and after the trial', () async {
    await begin();

    expect(await ensurePostAuthTrial(container), isTrue);
    expect(management.grants, 1);
    expect(welcome(), isTrue);
    expect(backend.to('subscriptions'), hasLength(2));
  });

  for (final status in ['active', 'trialing', 'canceled']) {
    test('an account with a plan ($status) is asked once, no trial', () async {
      row = _row(status);
      await begin();

      expect(await ensurePostAuthTrial(container), isTrue);
      expect(management.grants, 0);
      expect(welcome(), isNull);
      expect(backend.to('subscriptions'), hasLength(1));
    });
  }

  test('an account whose plan is unknown gets no trial', () async {
    await begin();
    backend.reply = (_) => const ['broken'];

    expect(await ensurePostAuthTrial(container), isFalse);
    expect(management.grants, 0);
  });

  test('a trial that began although the answer got lost counts', () async {
    await begin(
      grant: () {
        row = _row('trialing');
        throw TimeoutException('no answer');
      },
    );

    expect(await ensurePostAuthTrial(container), isTrue);
    expect(welcome(), isTrue);
  });

  test('a trial the server refused does not count', () async {
    await begin(grant: () => throw Exception('refused'));

    expect(await ensurePostAuthTrial(container), isFalse);
    expect(welcome(), isNull);
  });

  test('signing in as someone else meanwhile starts nothing', () async {
    await begin();
    backend.reply = (_) {
      (container.read(authProvider.notifier) as _Auth).become('ben');
      return null;
    };

    expect(await ensurePostAuthTrial(container), isFalse);
    expect(management.grants, 0);
  });

  group('on an iPhone', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);

    test('an empty App Store account goes straight on to the trial', () async {
      await begin();
      final watch = Stopwatch()..start();

      expect(
        await ensurePostAuthTrial(container, shouldRestorePurchases: true),
        isTrue,
      );
      expect((store.restores, management.grants), (1, 1));
      expect(backend.to('subscriptions'), hasLength(3));
      // The pauses between two checks are for a purchase on its way.
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    });

    test('a purchase comes before the trial, also when it is late', () async {
      await begin(restore: () async => true);
      var reads = 0;
      backend.reply = (_) => [
        if (++reads > 2) _row('active', provider: 'app_store'),
      ];

      expect(
        await ensurePostAuthTrial(container, shouldRestorePurchases: true),
        isTrue,
      );
      expect((store.restores, management.grants), (1, 0));
      expect(welcome(), isNull);
    });

    test('a running plan does not touch the App Store', () async {
      row = _row('active');
      await begin();

      await ensurePostAuthTrial(container, shouldRestorePurchases: true);
      expect(store.restores, 0);
    });
  });
}
