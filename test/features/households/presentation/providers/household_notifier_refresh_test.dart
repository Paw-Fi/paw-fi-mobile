import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:moneko/core/network/network_reachability_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/domain/entities/expense_split.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/entities/shared_budget.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';

const _householdId = '00000000-0000-0000-0000-000000000001';

class _MockHouseholdRepository extends Mock implements HouseholdRepository {}

class _FakeSplitRequest extends Fake implements SplitRequest {}

HouseholdMember _member(String id) {
  final now = DateTime(2026);
  return HouseholdMember(
    id: id,
    householdId: _householdId,
    userId: id,
    role: HouseholdRole.member,
    joinedAt: now,
    createdAt: now,
    updatedAt: now,
    userName: 'Hanna',
  );
}

HouseholdInvite _reusableLink(InviteStatus status) {
  final now = DateTime(2026);
  return HouseholdInvite(
    isReusable: true,
    invitedRole: HouseholdRole.member,
    id: 'link-1',
    token: 'token-1',
    householdId: _householdId,
    inviterId: 'owner',
    status: status,
    createdAt: now,
    updatedAt: now,
  );
}

SharedBudget _budget(String id) {
  final now = DateTime(2026);
  return SharedBudget(
    id: id,
    householdId: _householdId,
    name: 'Groceries',
    period: BudgetPeriod.monthly,
    currency: 'USD',
    amountCents: 10000,
    warnThreshold: 0.8,
    alertThreshold: 1.0,
    isActive: true,
    budgetType: BudgetType.household,
    countSplitPortionOnly: false,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(HouseholdRole.member);
    registerFallbackValue(_FakeSplitRequest());
  });

  group('household refresh notifiers', () {
    late _MockHouseholdRepository repository;

    setUp(() {
      repository = _MockHouseholdRepository();
      when(() => repository.getUserHouseholds(any()))
          .thenAnswer((_) async => const <Household>[]);
      when(() => repository.getHousehold(any())).thenAnswer((_) async => null);
      when(
        () => repository.createHousehold(
          name: any(named: 'name'),
          currency: any(named: 'currency'),
          coverImageUrl: any(named: 'coverImageUrl'),
          themeColor: any(named: 'themeColor'),
          isPortfolio: any(named: 'isPortfolio'),
        ),
      ).thenThrow(UnimplementedError());
      when(
        () => repository.updateHousehold(
          householdId: any(named: 'householdId'),
          name: any(named: 'name'),
          coverImageUrl: any(named: 'coverImageUrl'),
          themeColor: any(named: 'themeColor'),
          isPortfolio: any(named: 'isPortfolio'),
          autoSplitEnabled: any(named: 'autoSplitEnabled'),
          autoSplitConfig: any(named: 'autoSplitConfig'),
          updateAutoSplitConfig: any(named: 'updateAutoSplitConfig'),
        ),
      ).thenThrow(UnimplementedError());
      when(() => repository.deleteHousehold(any()))
          .thenThrow(UnimplementedError());
      when(() => repository.removeMember(any())).thenAnswer((_) async {});
      when(() => repository.updateMemberRole(any(), any()))
          .thenAnswer((_) async {});
      when(() => repository.leaveHousehold(any())).thenAnswer((_) async {});
      when(() => repository.getHouseholdInvites(any()))
          .thenAnswer((_) async => const <HouseholdInvite>[]);
      when(
        () => repository.createInvite(
          householdId: any(named: 'householdId'),
          invitedEmail: any(named: 'invitedEmail'),
          personalMessage: any(named: 'personalMessage'),
          inviterName: any(named: 'inviterName'),
          householdName: any(named: 'householdName'),
          expiresInDays: any(named: 'expiresInDays'),
        ),
      ).thenThrow(UnimplementedError());
      when(() => repository.validateInvite(any()))
          .thenThrow(UnimplementedError());
      when(() => repository.acceptInvite(any()))
          .thenThrow(UnimplementedError());
      when(
        () => repository.revokeInvite(
          inviteId: any(named: 'inviteId'),
          token: any(named: 'token'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => repository.getHouseholdSplits(
          householdId: any(named: 'householdId'),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenAnswer((_) async => const <ExpenseSplitGroup>[]);
      when(() => repository.computeSplit(any()))
          .thenThrow(UnimplementedError());
      when(
        () => repository.createBudget(
          householdId: any(named: 'householdId'),
          name: any(named: 'name'),
          period: any(named: 'period'),
          currency: any(named: 'currency'),
          amountCents: any(named: 'amountCents'),
          warnThreshold: any(named: 'warnThreshold'),
          alertThreshold: any(named: 'alertThreshold'),
          budgetType: any(named: 'budgetType'),
          countSplitPortionOnly: any(named: 'countSplitPortionOnly'),
        ),
      ).thenThrow(UnimplementedError());
      when(
        () => repository.updateBudget(
          budgetId: any(named: 'budgetId'),
          name: any(named: 'name'),
          amountCents: any(named: 'amountCents'),
          warnThreshold: any(named: 'warnThreshold'),
          alertThreshold: any(named: 'alertThreshold'),
          isActive: any(named: 'isActive'),
        ),
      ).thenThrow(UnimplementedError());
      when(() => repository.deleteBudget(any())).thenAnswer((_) async {});
      when(
        () => repository.getSharingPreferences(
          userId: any(named: 'userId'),
          householdId: any(named: 'householdId'),
        ),
      ).thenAnswer((_) async => null);
      when(
        () => repository.updateSharingPreferences(
          userId: any(named: 'userId'),
          householdId: any(named: 'householdId'),
          defaultTransactionShareScope:
              any(named: 'defaultTransactionShareScope'),
          defaultAccountShareScope: any(named: 'defaultAccountShareScope'),
          perCategoryOverrides: any(named: 'perCategoryOverrides'),
          enableNudges: any(named: 'enableNudges'),
          nudgeQuietHoursStart: any(named: 'nudgeQuietHoursStart'),
          nudgeQuietHoursEnd: any(named: 'nudgeQuietHoursEnd'),
        ),
      ).thenThrow(UnimplementedError());
      when(
        () => repository.getHouseholdSummary(
          householdId: any(named: 'householdId'),
          currency: any(named: 'currency'),
          startDate: any(named: 'startDate'),
          endDate: any(named: 'endDate'),
        ),
      ).thenThrow(UnimplementedError());
      when(() => repository.watchHouseholdMembers(any())).thenReturn(null);
      when(() => repository.watchHouseholdInvites(any())).thenReturn(null);
      when(() => repository.watchHouseholdBudgets(any())).thenReturn(null);
    });

    test('members refresh keeps the previous value visible while loading',
        () async {
      final initialMembers = [_member('u2')];
      when(() => repository.getHouseholdMembers(_householdId))
          .thenAnswer((_) async => initialMembers);

      final notifier = HouseholdMembersNotifier(repository, _householdId);
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(notifier.state.value, initialMembers);

      final refreshCompleter = Completer<List<HouseholdMember>>();
      when(() => repository.getHouseholdMembers(_householdId))
          .thenAnswer((_) => refreshCompleter.future);

      final refresh = notifier.load();

      expect(notifier.state.value, initialMembers);

      final refreshedMembers = [_member('u3')];
      refreshCompleter.complete(refreshedMembers);
      await refresh;

      expect(notifier.state.value, refreshedMembers);
    });

    for (final (label, error, reloads) in <(String, Object, bool)>[
      (
        'refused with 42501',
        const PostgrestException(
          message: 'household_admin_role_change_requires_owner',
          code: '42501',
        ),
        true,
      ),
      (
        'refused with 0 rows',
        const HouseholdMemberRoleNotChangedException(),
        true,
      ),
      ('that never reached the server', TimeoutException('offline'), false),
    ]) {
      test(
          'a role change $label '
          '${reloads ? 'reloads' : 'does not reload'} the members and fails',
          () async {
        var reads = 0;
        when(() => repository.getHouseholdMembers(any())).thenAnswer((_) async {
          reads++;
          return [_member('member-1')];
        });
        when(() => repository.updateMemberRole(any(), any())).thenThrow(error);
        final notifier = HouseholdMembersNotifier(repository, _householdId);
        addTearDown(notifier.dispose);
        await pumpEventQueue();
        expect(reads, 1);

        await expectLater(
          notifier.updateRole('member-1', HouseholdRole.admin),
          throwsA(same(error)),
        );

        expect(reads, reloads ? 2 : 1);
        expect(notifier.state.valueOrNull?.single.id, 'member-1');
      });
    }

    group('removing a member', () {
      late ProviderContainer container;
      var removed = false;

      setUp(() {
        removed = false;
        when(() => repository.getHouseholdMembers(_householdId))
            .thenAnswer((_) async => [if (!removed) _member('u2')]);
        when(() => repository.removeMember('u2')).thenAnswer((_) async {
          removed = true;
        });
        // The server turns the Space's reusable links off with the removal.
        when(() => repository.getHouseholdInvites(_householdId))
            .thenAnswer((_) async => [
                  _reusableLink(
                      removed ? InviteStatus.revoked : InviteStatus.pending),
                ]);
        container = ProviderContainer(overrides: [
          currentUserIdProvider.overrideWithValue('owner'),
          householdRepositoryProvider.overrideWithValue(repository),
          networkReachabilityProvider.overrideWith((ref) => Stream.value(true)),
        ]);
        addTearDown(container.dispose);
      });

      test('reloads the invite links that are on screen or cached', () async {
        final links = householdInvitesProvider(_householdId);
        addTearDown(container.listen(links, (_, __) {}).close);
        await pumpEventQueue();
        expect(
            container.read(links).value!.single.status, InviteStatus.pending);

        await container
            .read(householdMembersProvider(_householdId).notifier)
            .removeMember('u2');
        await pumpEventQueue();

        expect(
            container.read(links).value!.single.status, InviteStatus.revoked);
        expect(container.read(householdMembersProvider(_householdId)).value,
            isEmpty);
        verify(() => repository.getHouseholdInvites(_householdId)).called(2);
      });

      test('does not read invite links nobody opened', () async {
        await container
            .read(householdMembersProvider(_householdId).notifier)
            .removeMember('u2');
        await pumpEventQueue();

        expect(
            container.exists(householdInvitesProvider(_householdId)), isFalse);
        verifyNever(() => repository.getHouseholdInvites(any()));
      });
    });

    test('budgets refresh keeps the previous value visible while loading',
        () async {
      final initialBudgets = [_budget('b1')];
      when(() => repository.getHouseholdBudgets('h1'))
          .thenAnswer((_) async => initialBudgets);

      final notifier = HouseholdBudgetsNotifier(repository, 'h1');
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(notifier.state.value, initialBudgets);

      final refreshCompleter = Completer<List<SharedBudget>>();
      when(() => repository.getHouseholdBudgets('h1'))
          .thenAnswer((_) => refreshCompleter.future);

      final refresh = notifier.load();

      expect(notifier.state.value, initialBudgets);

      final refreshedBudgets = [_budget('b2')];
      refreshCompleter.complete(refreshedBudgets);
      await refresh;

      expect(notifier.state.value, refreshedBudgets);
    });

    test('global household list rejects non-persisted optimistic IDs', () {
      final container = ProviderContainer(
        overrides: [
          householdRepositoryProvider.overrideWithValue(repository),
          preloadedUserHouseholdsProvider('u1').overrideWith(
            (ref) => const <Household>[],
          ),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(userHouseholdsProvider('u1').notifier);
      final now = DateTime(2026, 7, 12);

      notifier.addOrReplaceHousehold(
        Household(
          id: 'optimistic-household-1783843926425266',
          name: 'Pending shared space',
          ownerId: 'u1',
          currency: 'EUR',
          createdAt: now,
          updatedAt: now,
        ),
      );

      expect(
        container.read(userHouseholdsProvider('u1')).valueOrNull,
        isEmpty,
      );
    });

    test('global household hydration removes previously cached optimistic IDs',
        () {
      final container = ProviderContainer(
        overrides: [
          householdRepositoryProvider.overrideWithValue(repository),
          preloadedUserHouseholdsProvider('u1').overrideWith(
            (ref) => const <Household>[],
          ),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(userHouseholdsProvider('u1').notifier);
      final now = DateTime(2026, 7, 12);
      final persisted = Household(
        id: 'ce1aabf8-90b1-41d1-9fe6-a4188b36a27f',
        name: 'Private Space',
        ownerId: 'u1',
        currency: 'EUR',
        isPortfolio: true,
        createdAt: now,
        updatedAt: now,
      );

      notifier.hydrate([
        Household(
          id: 'optimistic-household-1783843926425266',
          name: 'Poisoned cache row',
          ownerId: 'u1',
          currency: 'EUR',
          createdAt: now,
          updatedAt: now,
        ),
        persisted,
      ]);

      expect(container.read(userHouseholdsProvider('u1')).valueOrNull, [
        persisted,
      ]);
    });

    test('global household list still publishes persisted households', () {
      final container = ProviderContainer(
        overrides: [
          householdRepositoryProvider.overrideWithValue(repository),
          preloadedUserHouseholdsProvider('u1').overrideWith(
            (ref) => const <Household>[],
          ),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(userHouseholdsProvider('u1').notifier);
      final now = DateTime(2026, 7, 12);
      final persisted = Household(
        id: 'ce1aabf8-90b1-41d1-9fe6-a4188b36a27f',
        name: 'Shared Space',
        ownerId: 'u1',
        currency: 'EUR',
        createdAt: now,
        updatedAt: now,
      );

      notifier.addOrReplaceHousehold(persisted);

      expect(
        container.read(userHouseholdsProvider('u1')).valueOrNull,
        [persisted],
      );
    });
  });
}
