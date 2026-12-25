import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_management_provider.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/features/subscription/data/models/subscription.dart';

class _Auth extends Auth {
  _Auth(this._user);

  final AppUser _user;

  @override
  AppUser build() => _user;

  void switchTo(AppUser user) => state = user;
}

/// Answers each check from a script: a map is the server's answer, anything
/// else is thrown, as a lost connection would.
class _Management extends SubscriptionManagementNotifier {
  _Management(this.answers);

  final List<Object> answers;
  var checks = 0;

  @override
  Future<Map<String, dynamic>?> requestSubscriptionDetails() async {
    final answer = answers[checks++];
    if (answer is Map<String, dynamic>) return answer;
    throw answer;
  }
}

class _RouterSubscription extends SubscriptionNotifier {
  @override
  Future<Subscription?> build() async => null;
}

Map<String, dynamic> _plus(String userId) => {
  'subscription': {
    'id': 'sub_$userId',
    'user_id': userId,
    'provider': 'stripe',
    'stripe_subscription_id': 'sub_stripe_$userId',
    'plan': 'plus',
    'status': 'active',
  },
  'invoices': <dynamic>[],
};

const _owner = AppUser(uid: 'user-a', email: 'a@example.test');
const _other = AppUser(uid: 'user-b', email: 'b@example.test');
final _offline = Exception('Failed host lookup');

void main() {
  late _Auth auth;
  late _Management management;

  ProviderContainer containerFor(AppUser user, List<Object> answers) {
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(() => auth = _Auth(user)),
        subscriptionManagementProvider.overrideWith(
          () => management = _Management(answers),
        ),
        subscriptionNotifierProvider.overrideWith(_RouterSubscription.new),
      ],
    );
    addTearDown(container.dispose);
    container.listen(subscriptionManagementProvider, (_, __) {});
    return container;
  }

  Future<void> settle(ProviderContainer container) async {
    try {
      await container.read(subscriptionManagementProvider.future);
    } catch (_) {}
  }

  test(
    'a failed check on return to the app keeps the last known subscription',
    () async {
      final container = containerFor(_owner, [_plus('user-a'), _offline]);
      await settle(container);

      await container.read(subscriptionManagementProvider.notifier).refresh();

      final state = container.read(subscriptionManagementProvider);
      expect(management.checks, 2);
      expect(state.valueOrNull?.subscription?.plan, 'plus');
      expect(
        state.valueOrNull?.subscription?.isActiveStripeManagedSubscription,
        isTrue,
      );
    },
  );

  test(
    'a failed check after an invalidation keeps the last known subscription',
    () async {
      final container = containerFor(_owner, [_plus('user-a'), _offline]);
      await settle(container);

      container.invalidate(subscriptionManagementProvider);
      await settle(container);

      final state = container.read(subscriptionManagementProvider);
      expect(management.checks, 2);
      expect(state.valueOrNull?.subscription?.plan, 'plus');
    },
  );

  test('a failed first check is unknown, never "no subscription"', () async {
    final container = containerFor(_owner, [_offline]);
    await settle(container);

    final state = container.read(subscriptionManagementProvider);
    expect(state.hasError, isTrue);
    expect(state.hasValue, isFalse);
    expect(state.isSubscriptionUnknown, isTrue);
    expect(state.knownDetails, isNull);
  });

  test('a check that works again replaces the unknown state', () async {
    final container = containerFor(_owner, [_offline, _plus('user-a')]);
    await settle(container);

    await container.read(subscriptionManagementProvider.notifier).refresh();

    final state = container.read(subscriptionManagementProvider);
    expect(state.isSubscriptionUnknown, isFalse);
    expect(state.knownDetails?.subscription?.plan, 'plus');
  });

  test('an answer "no subscription" stays a known answer', () async {
    final container = containerFor(_owner, [
      {'subscription': null, 'invoices': <dynamic>[]},
      _offline,
    ]);
    await settle(container);

    await container.read(subscriptionManagementProvider.notifier).refresh();

    final state = container.read(subscriptionManagementProvider);
    expect(state.isSubscriptionUnknown, isFalse);
    expect(state.knownDetails, isNotNull);
    expect(state.knownDetails?.subscription, isNull);
  });

  test("a failed check never shows another account's subscription", () async {
    final container = containerFor(_owner, [_plus('user-a'), _offline]);
    await settle(container);

    auth.switchTo(_other);
    await settle(container);

    final state = container.read(subscriptionManagementProvider);
    expect(management.checks, 2);
    expect(state.isSubscriptionUnknown, isTrue);
    expect(state.knownDetails, isNull);
  });

  test(
    'a failed check after signing out and in again is unknown, not Free',
    () async {
      final container = containerFor(_owner, [_plus('user-a'), _offline]);
      await settle(container);

      auth.switchTo(AppUser.empty);
      await settle(container);
      expect(
        container.read(subscriptionManagementProvider).knownDetails,
        isNull,
      );

      auth.switchTo(_owner);
      await settle(container);

      final state = container.read(subscriptionManagementProvider);
      expect(management.checks, 2);
      expect(state.isSubscriptionUnknown, isTrue);
      expect(state.knownDetails, isNull);
    },
  );
}
