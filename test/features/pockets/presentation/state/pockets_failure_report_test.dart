import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:moneko/features/pockets/presentation/constants/budget_templates.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _SignedIn extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'user', email: '');
}

/// The production notifier; only the server write fails.
class _FailingWrite extends PocketsNotifier {
  _FailingWrite(super.ref, super.params, this.failure) {
    state = state.copyWith(
      isLoading: false,
      currency: 'USD',
      periodMonth: params.periodMonth,
    );
  }

  final Object failure;

  @override
  Future<void> load({bool bypassCache = false, bool force = false}) async {}

  @override
  Future<PocketMonthWriteResult> persistQueuedPocketsSnapshotNow(
    PocketsMutationHandle mutation,
  ) async => throw failure;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final scope = PocketsScopeParams(
    scope: PocketsScopeType.personal,
    currency: 'USD',
    periodMonth: DateTime(2026, 10),
  );

  late MonekoDatabase database;
  setUp(() => database = MonekoDatabase.inMemory());
  tearDown(() => database.close());

  Future<({ProviderContainer container, List<AppMutationErrorEvent> events})>
  start(Object failure) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_SignedIn.new),
        sharedPreferencesProvider.overrideWithValue(prefs),
        localDatabaseProvider.overrideWith((ref) async => database),
        localTransactionRevisionProvider.overrideWith(
          (ref) => const Stream.empty(),
        ),
        pocketsProvider(
          scope,
        ).overrideWith((ref) => _FailingWrite(ref, scope, failure)),
      ],
    );
    addTearDown(container.dispose);
    final events = <AppMutationErrorEvent>[];
    container.listen(appMutationErrorProvider, (_, next) {
      if (next != null) events.add(next);
    });
    return (container: container, events: events);
  }

  Future<void> createPlan(ProviderContainer container) => container
      .read(pocketsProvider(scope).notifier)
      .createBudgetFromTemplate(
        totalBudget: 100,
        pockets: [
          PocketTemplate(name: 'Groceries', weight: 1, iconName: 'cart'),
        ],
      );

  test('a rejected plan is reported once, with its text, and marked so its '
      'caller does not repeat it', () async {
    const rejection = PostgrestException(message: 'duplicate', code: '23505');
    final (:container, :events) = await start(rejection);

    Object? thrown;
    try {
      await createPlan(container);
    } catch (error) {
      thrown = error;
    }

    expect(thrown, same(rejection));
    expect(isReportedPocketsFailure(rejection), isTrue);
    expect(events, hasLength(1));
    final state = container.read(pocketsProvider(scope));
    // Not the raw English server text: the translated generic Pockets
    // failure applies.
    expect(events.single.message, isNull);
    expect(state.error, isNotNull);
    // The grid's error listener treats it as already shown.
    expect(
      container
          .read(pocketsProvider(scope).notifier)
          .isReportedMutationError(state.error),
      isTrue,
    );
    expect(
      (await database.getOutboxMutations()).single.status,
      localMutationStatusCancelled,
    );
  });

  test('an offline plan stays queued without an error', () async {
    final offline = TimeoutException('offline');
    final (:container, :events) = await start(offline);

    await createPlan(container);

    expect(events, isEmpty);
    expect(isReportedPocketsFailure(offline), isFalse);
    expect(container.read(pocketsProvider(scope)).error, isNull);
    final status = (await database.getOutboxMutations()).single.status;
    expect(status, isNot(localMutationStatusCancelled));
    expect(status, isNot(localMutationStatusSynced));
  });

  test('a string or number cannot carry the mark', () {
    markPocketsFailureReported('text');
    expect(isReportedPocketsFailure('text'), isFalse);
    expect(isReportedPocketsFailure(42), isFalse);
  });
}
