import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_management_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../helpers/counting_backend.dart';

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'mia', email: 'mia@example.com');
}

/// `subscriptions` is the plan the app goes by; `get-subscription` (slow)
/// adds what Settings and the pages that sell Plus show about it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late CountingBackend backend;
  late ProviderContainer container;
  var status = 'trialing';

  Map<String, dynamic> plan() => {
    'id': 'subscription',
    'user_id': 'mia',
    'provider': 'stripe',
    'plan': 'plus',
    'status': status,
    'created_at': '2026-01-01T00:00:00Z',
  };

  Future<void> refresh() =>
      container.read(subscriptionNotifierProvider.notifier).refresh();

  setUp(() async {
    status = 'trialing';
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    backend = CountingBackend(
      (request) => request.url.path.endsWith('get-subscription')
          ? {'subscription': plan()}
          : [plan()],
    );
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
    // The router holds the plan.
    container.listen(subscriptionNotifierProvider, (_, _) {});
    await container.read(subscriptionNotifierProvider.future);
  });

  tearDown(() async {
    container.dispose();
    await Supabase.instance.dispose();
  });

  test('coming back to the app asks for the plan alone', () async {
    await refresh();
    expect(backend.to('subscriptions'), hasLength(2));
    expect(backend.to('get-subscription'), isEmpty);
  });

  test('an unchanged plan leaves the details for whoever opens them', () async {
    await container.read(subscriptionManagementProvider.future);
    await refresh();
    await pumpEventQueue();
    expect(backend.to('get-subscription'), hasLength(1));

    // As before, they are asked again the next time somebody looks.
    await container.read(subscriptionManagementProvider.future);
    expect(backend.to('get-subscription'), hasLength(2));
  });

  test('the details come without what only Stripe knows', () async {
    await container.read(subscriptionManagementProvider.future);
    expect(backend.to('get-subscription').single.url.queryParameters, {
      'details': 'plan',
    });
  });

  test('a changed plan is loaded for Settings before it is opened', () async {
    await container.read(subscriptionManagementProvider.future);
    status = 'canceled';
    await refresh();
    await pumpEventQueue();
    expect(backend.to('get-subscription'), hasLength(2));
    expect(
      container
          .read(subscriptionManagementProvider)
          .knownDetails
          ?.subscription
          ?.status,
      'canceled',
    );
  });
}
