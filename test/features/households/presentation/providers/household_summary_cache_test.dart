import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/auth/domain/app_user.dart';
import 'package:moneko/features/auth/presentation/states/auth.dart';
import 'package:moneko/features/households/data/services/device_registration_service.dart';
import 'package:moneko/features/households/domain/entities/household_summary.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _householdId = '00000000-0000-0000-0000-000000000001';
const _params = HouseholdSummaryParams(
  householdId: _householdId,
  currency: 'EUR',
  startDate: '2026-12-01',
  endDate: '2026-12-31',
);

class _TestAuth extends Auth {
  _TestAuth(this.userId);
  final String userId;

  @override
  AppUser build() => AppUser(uid: userId, email: 'test@example.com');
}

class _SummaryRepository implements HouseholdRepository {
  _SummaryRepository(this.summary);
  final HouseholdSummary? summary;

  @override
  Future<HouseholdSummary> getHouseholdSummary({
    required String householdId,
    required String currency,
    String? startDate,
    String? endDate,
  }) async =>
      summary ?? (throw StateError('No network should be used offline'));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

HouseholdSummary _summaryOf(String userId) => HouseholdSummary(
  householdId: _householdId,
  currency: 'EUR',
  period: const DatePeriod(startDate: '2026-12-01', endDate: '2026-12-31'),
  totals: const Totals(
    totalExpensesCents: 12000,
    totalIncomeCents: 0,
    netCents: -12000,
    transactionCount: 2,
    splitCount: 1,
  ),
  memberContributions: const [],
  categoryBreakdown: const [],
  budgets: const [],
  balances: {userId: 12000},
);

Future<HouseholdSummary?> _readSummary({
  required String userId,
  required bool online,
  HouseholdSummary? remote,
}) async {
  final container = ProviderContainer(
    overrides: [
      authProvider.overrideWith(() => _TestAuth(userId)),
      householdRepositoryProvider.overrideWith(
        (ref) => _SummaryRepository(remote),
      ),
      networkReachabilityProvider.overrideWith((ref) => Stream.value(online)),
    ],
  );
  addTearDown(container.dispose);
  await container.read(networkReachabilityProvider.future);
  final summary = await container.read(
    householdSummaryProvider(_params).future,
  );
  // The cache write is not awaited by the provider.
  await Future<void>.delayed(Duration.zero);
  return summary;
}

void main() {
  test('a cached Space summary is never read by another account', () async {
    SharedPreferences.setMockInitialValues({});
    final first = await _readSummary(
      userId: 'first-user',
      online: true,
      remote: _summaryOf('first-user'),
    );
    expect(first!.balances, {'first-user': 12000});

    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().where((key) => key.startsWith('households:summary:')),
      [
        'households:summary:v2:$_householdId:first-user:EUR:2026-12-01:2026-12-31',
      ],
    );

    // Another account on the same device, offline: nothing to show.
    expect(await _readSummary(userId: 'second-user', online: false), isNull);
    // The first account still gets its own copy offline.
    expect(
      (await _readSummary(userId: 'first-user', online: false))!.balances,
      {'first-user': 12000},
    );
  });

  test('a household mutation push clears every summary version', () async {
    SharedPreferences.setMockInitialValues({
      'households:summary:v1:$_householdId:EUR': 'old',
      'households:summary:v2:$_householdId:first-user:EUR:a:b': 'current',
      'households:members:v1:$_householdId': 'keep',
    });

    await clearHouseholdMutationCaches(const {
      'event_type': 'expense_added',
      'household_id': _householdId,
    });

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {'households:members:v1:$_householdId'});
  });
}
