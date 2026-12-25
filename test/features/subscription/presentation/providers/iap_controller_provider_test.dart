import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/subscription/data/models/subscription_product.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';
import 'package:moneko/features/subscription/presentation/providers/iap_controller_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_management_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_products_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionResponse;

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user-1', email: 'user@example.com');
}

class _TestProducts extends SubscriptionProductsNotifier {
  @override
  Future<List<SubscriptionProduct>> build() async => const [
        SubscriptionProduct(
          id: 'lifetime',
          platform: 'ios',
          plan: 'lifetime',
          billingInterval: null,
          storeProductId: 'lifetime_earlybird',
          displayName: 'Lifetime',
          tagline: '',
          badgeText: null,
          isPopular: false,
          displayPriceUsd: 99,
          originalPriceUsd: null,
          sortOrder: 0,
        ),
      ];
}

class _TestIapController extends IapController {
  _TestIapController({this.activeProductId = 'monthly'});

  final String activeProductId;

  @override
  Future<IapState> build() async => IapState(
        storeAvailable: true,
        productDetailsById: const {},
        lastError: null,
        isProcessing: true,
        initiatedProductId: activeProductId,
      );

  @override
  Future<FunctionResponse> invokePurchaseVerification(
    Map<String, dynamic> body,
  ) async {
    expect(body['storeProductId'], 'lifetime_earlybird');
    return FunctionResponse(
      status: 400,
      data: {'error': 'Old transaction could not be verified'},
    );
  }
}

/// Answers each subscription check from a script: a map is the server's
/// answer, anything else is thrown, as a lost connection would.
class _ScriptedManagement extends SubscriptionManagementNotifier {
  _ScriptedManagement(this.answers);

  final List<Object> answers;
  var checks = 0;

  @override
  Future<Map<String, dynamic>?> requestSubscriptionDetails() async {
    final answer = answers[checks++];
    if (answer is Map<String, dynamic>) return answer;
    throw answer;
  }
}

/// The App Store: [handOver] is what it does with what the account owns.
class _Store extends InAppPurchasePlatform {
  _Store(this.handOver);

  final void Function() handOver;

  @override
  Future<void> restorePurchases({String? applicationUserName}) async =>
      handOver();
}

/// Checks a restored purchase only when [checked] says so.
class _RestoringController extends _TestIapController {
  _RestoringController(this.checked)
      : super(activeProductId: 'lifetime_earlybird');

  final Future<void> checked;

  @override
  Future<FunctionResponse> invokePurchaseVerification(
    Map<String, dynamic> body,
  ) async {
    await checked;
    return super.invokePurchaseVerification(body);
  }
}

class _NoRouterSubscription extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => null;
}

const _yearlyProduct = SubscriptionProduct(
  id: 'plus_yearly',
  platform: 'ios',
  plan: 'plus',
  billingInterval: 'yearly',
  storeProductId: 'yearly',
  displayName: 'Yearly',
  tagline: '',
  badgeText: null,
  isPopular: false,
  displayPriceUsd: 35,
  originalPriceUsd: null,
  sortOrder: 0,
);

PurchaseDetails _purchase(String productId, PurchaseStatus status) {
  return PurchaseDetails(
    productID: productId,
    purchaseID: 'older-transaction',
    transactionDate: null,
    status: status,
    verificationData: PurchaseVerificationData(
      localVerificationData: 'signed-transaction',
      serverVerificationData: 'signed-transaction',
      source: 'app_store',
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  Future<({ProviderContainer container, _ScriptedManagement management})>
      containerWithFailedFirstCheck(List<Object> laterAnswers) async {
    late _ScriptedManagement management;
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_TestAuth.new),
      subscriptionProductsProvider.overrideWith(_TestProducts.new),
      iapControllerProvider.overrideWith(_TestIapController.new),
      subscriptionNotifierProvider.overrideWith(_NoRouterSubscription.new),
      subscriptionManagementProvider.overrideWith(
        () => management = _ScriptedManagement(
          [Exception('Failed host lookup'), ...laterAnswers],
        ),
      ),
    ]);
    addTearDown(container.dispose);
    container.listen(subscriptionManagementProvider, (_, __) {});
    await container.read(iapControllerProvider.future);
    try {
      await container.read(subscriptionManagementProvider.future);
    } catch (_) {}
    return (container: container, management: management);
  }

  test('no purchase starts while the current subscription is unknown',
      () async {
    final setup = await containerWithFailedFirstCheck(
      [Exception('Failed host lookup')],
    );

    await expectLater(
      setup.container.read(iapControllerProvider.notifier).buy(_yearlyProduct),
      throwsA(isA<SubscriptionUnknownException>()),
    );
    expect(setup.management.checks, 2);
  });

  test('a purchase checks an unknown subscription again and finds Stripe',
      () async {
    final setup = await containerWithFailedFirstCheck([
      {
        'subscription': {
          'id': 'sub_1',
          'user_id': 'user-1',
          'provider': 'stripe',
          'stripe_subscription_id': 'sub_stripe_1',
          'plan': 'plus',
          'status': 'active',
        },
        'invoices': <dynamic>[],
      },
    ]);

    await expectLater(
      setup.container.read(iapControllerProvider.notifier).buy(_yearlyProduct),
      throwsA(
        isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('managed through Stripe'),
        ),
      ),
    );
    expect(setup.management.checks, 2);
  });

  test('background verification failure preserves a different active purchase',
      () async {
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_TestAuth.new),
      subscriptionProductsProvider.overrideWith(_TestProducts.new),
      iapControllerProvider.overrideWith(_TestIapController.new),
    ]);
    addTearDown(container.dispose);

    await container.read(iapControllerProvider.future);
    await container.read(subscriptionProductsProvider.future);

    await container.read(iapControllerProvider.notifier).handlePurchaseUpdates(
      [_purchase('lifetime_earlybird', PurchaseStatus.purchased)],
    );

    final state = container.read(iapControllerProvider).requireValue;
    expect(state.isProcessing, isTrue);
    expect(state.initiatedProductId, 'monthly');
    expect(state.lastError, isNull);
    expect(state.lastCompletedProductId, isNull);
    expect(state.lastCanceledProductId, isNull);
  });

  test('verification failure for the active product remains visible', () async {
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_TestAuth.new),
      subscriptionProductsProvider.overrideWith(_TestProducts.new),
      iapControllerProvider.overrideWith(
        () => _TestIapController(activeProductId: 'lifetime_earlybird'),
      ),
    ]);
    addTearDown(container.dispose);

    await container.read(iapControllerProvider.future);
    await container.read(subscriptionProductsProvider.future);

    await container.read(iapControllerProvider.notifier).handlePurchaseUpdates(
      [_purchase('lifetime_earlybird', PurchaseStatus.purchased)],
    );

    final state = container.read(iapControllerProvider).requireValue;
    expect(state.isProcessing, isFalse);
    expect(state.initiatedProductId, isNull);
    expect(state.lastError, 'Old transaction could not be verified');
    expect(state.lastCompletedProductId, isNull);
  });

  test('unrelated cancellation, stream error, and unknown product are isolated',
      () async {
    final container = ProviderContainer(overrides: [
      authProvider.overrideWith(_TestAuth.new),
      subscriptionProductsProvider.overrideWith(_TestProducts.new),
      iapControllerProvider.overrideWith(_TestIapController.new),
    ]);
    addTearDown(container.dispose);

    await container.read(iapControllerProvider.future);
    await container.read(subscriptionProductsProvider.future);
    await container.read(iapControllerProvider.notifier).handlePurchaseUpdates([
      _purchase('lifetime_earlybird', PurchaseStatus.canceled),
      _purchase('lifetime_earlybird', PurchaseStatus.error),
      _purchase('unknown_old_product', PurchaseStatus.purchased),
    ]);

    final state = container.read(iapControllerProvider).requireValue;
    expect(state.isProcessing, isTrue);
    expect(state.initiatedProductId, 'monthly');
    expect(state.lastError, isNull);
    expect(state.lastCompletedProductId, isNull);
    expect(state.lastCanceledProductId, isNull);
  });

  group('restoring purchases', () {
    late ProviderContainer container;
    late Completer<void> checked;
    bool? found;

    Future<void> begin(WidgetTester tester, void Function() handOver) async {
      InAppPurchasePlatform.instance = _Store(handOver);
      checked = Completer<void>();
      found = null;
      container = ProviderContainer(overrides: [
        authProvider.overrideWith(_TestAuth.new),
        subscriptionProductsProvider.overrideWith(_TestProducts.new),
        iapControllerProvider
            .overrideWith(() => _RestoringController(checked.future)),
      ]);
      await container.read(subscriptionProductsProvider.future);
      await container.read(iapControllerProvider.future);
      unawaited(container
          .read(iapControllerProvider.notifier)
          .restorePurchases()
          .then((value) => found = value));
    }

    void handOverPurchase() => unawaited(container
        .read(iapControllerProvider.notifier)
        .handlePurchaseUpdates(
            [_purchase('lifetime_earlybird', PurchaseStatus.restored)]));

    bool isProcessing() =>
        container.read(iapControllerProvider).requireValue.isProcessing;

    void end() {
      container.dispose();
      debugDefaultTargetPlatformOverride = null;
    }

    testWidgets('nobody waits for an Apple account that owns nothing',
        (tester) async {
      await begin(tester, () {});
      await tester.pump(const Duration(seconds: 1));

      expect(found, isFalse);
      expect(isProcessing(), isFalse);
      end();
    });

    for (final delay in [Duration.zero, const Duration(milliseconds: 800)]) {
      testWidgets('a purchase handed over after $delay is waited for',
          (tester) async {
        await begin(tester, () => Timer(delay, handOverPurchase));
        await tester.pump(delay);
        await tester.pump(const Duration(seconds: 6));
        expect(found, isNull);

        checked.complete();
        await tester.pump();
        expect(found, isTrue);
        expect(isProcessing(), isFalse);
        end();
      });
    }

    testWidgets('a purchase that is never checked is waited for 12 seconds',
        (tester) async {
      await begin(tester, handOverPurchase);
      await tester.pump(const Duration(seconds: 11));
      expect(found, isNull);

      await tester.pump(const Duration(seconds: 1));
      expect(found, isTrue);
      expect(isProcessing(), isFalse);
      end();
    });
  });
}
