import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/pages/household_invites_page.dart';
import 'package:moneko/features/households/presentation/pages/household_members_page.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/widgets/household_members_section.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _householdId = '00000000-0000-4000-8000-000000000001';
final _english = lookupAppLocalizations(const Locale('en'));

/// Lets a toast's dismissal timer finish before the test ends.
Future<void> _drainToasts(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 8));
  await tester.pumpAndSettle();
}

Future<_MembersRepository> _pump(
  WidgetTester tester,
  Widget child, {
  Object roleError = const HouseholdMemberRoleNotChangedException(),
  List<HouseholdInvite> invites = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  final repository = _MembersRepository(roleError, invites);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentUserIdProvider.overrideWithValue('owner'),
        householdRepositoryProvider.overrideWithValue(repository),
        householdMembersProvider(_householdId).overrideWith(
          (ref) => HouseholdMembersNotifier(repository, _householdId),
        ),
        householdInvitesProvider(_householdId).overrideWith(
          (ref) => HouseholdInvitesNotifier(repository, _householdId),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: child,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repository;
}

const _section = Scaffold(
  body: SingleChildScrollView(
    child: HouseholdMembersSection(householdId: _householdId),
  ),
);

const _page = HouseholdMembersPage(householdId: _householdId);

Future<void> _openMemberActions(WidgetTester tester, Widget surface) async {
  if (identical(surface, _section)) {
    await tester.tap(find.text('Mina'));
  } else {
    await tester.tap(
      find.descendant(
        of: find.ancestor(of: find.text('Mina'), matching: find.byType(Card)),
        matching: find.byType(PopupMenuButton<String>),
      ),
    );
  }
  await tester.pumpAndSettle();
}

void main() {
  for (final (name, surface) in [
    ('Space settings', _section),
    (
      'the invitations page',
      const HouseholdInvitesPage(householdId: _householdId),
    ),
  ]) {
    testWidgets('$name says how long an invitation is still valid', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pump(
        tester,
        surface,
        invites: [
          // Sent a minute ago, valid for 7 days.
          _invite('new', const Duration(days: 6, hours: 23, minutes: 59)),
          _invite('later', const Duration(days: 3, hours: 2)),
          _invite('today', const Duration(hours: 5, minutes: 30)),
          _invite('soon', const Duration(minutes: 20)),
        ],
      );
      for (final label in [
        _english.expiresInDays(7),
        _english.expiresInDays(3),
        _english.expiresInHours(5),
        _english.expiresSoon,
      ]) {
        expect(find.textContaining(label), findsOneWidget, reason: label);
      }
    });
  }

  for (final (name, surface) in [
    ('Space settings', _section),
    ('the members page', _page),
  ]) {
    // Row-level security answers a refused role change with no rows.
    testWidgets('$name reports a role change the server refused', (
      tester,
    ) async {
      final repository = await _pump(tester, surface);
      final readsBefore = repository.memberReads;

      await _openMemberActions(tester, surface);
      await tester.tap(find.text(_english.makeAdmin));
      await tester.pumpAndSettle();

      expect(repository.roleRequests, ['member-member:admin']);
      expect(find.text(_english.failedToUpdateRole), findsOneWidget);
      expect(find.text(_english.saved), findsNothing);
      expect(find.textContaining(_english.updatedMemberRole), findsNothing);
      expect(find.textContaining('Exception'), findsNothing);
      // What the server holds now is shown again.
      expect(repository.memberReads, greaterThan(readsBefore));
      await _drainToasts(tester);
    });

    testWidgets('$name reports any other role-change failure in plain copy', (
      tester,
    ) async {
      await _pump(tester, surface, roleError: Exception('socket closed'));

      await _openMemberActions(tester, surface);
      await tester.tap(find.text(_english.makeAdmin));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(_english.failedToUpdateRole), findsOneWidget);
      expect(find.textContaining('socket closed'), findsNothing);
      await _drainToasts(tester);
    });

    testWidgets('$name reports a failed removal in plain copy', (
      tester,
    ) async {
      await _pump(tester, surface);

      await _openMemberActions(tester, surface);
      await tester.tap(find.text(_english.remove));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_english.remove).last);
      await tester.pumpAndSettle();

      expect(find.text(_english.failedToRemoveMember), findsOneWidget);
      expect(find.textContaining('No element'), findsNothing);
      await _drainToasts(tester);
    });

    testWidgets('$name asks to remove a member in one full sentence', (
      tester,
    ) async {
      await _pump(tester, surface);

      await _openMemberActions(tester, surface);
      await tester.tap(find.text(_english.remove));
      await tester.pumpAndSettle();

      expect(find.text(_english.removeMemberConfirm('Mina')), findsOneWidget);
      expect(find.textContaining(_english.confirmRemoveMember), findsNothing);
    });
  }
}

HouseholdInvite _invite(String id, Duration left) {
  final now = DateTime.now();
  return HouseholdInvite(
    id: id,
    token: 'token-$id',
    householdId: _householdId,
    inviterId: 'owner',
    invitedEmail: '$id@example.test',
    status: InviteStatus.pending,
    expiresAt: now.add(left),
    createdAt: now,
    updatedAt: now,
  );
}

HouseholdMember _member(String userId, String name, HouseholdRole role) {
  final joined = DateTime(2026, 1, 1);
  return HouseholdMember(
    id: 'member-$userId',
    householdId: _householdId,
    userId: userId,
    role: role,
    joinedAt: joined,
    createdAt: joined,
    updatedAt: joined,
    userName: name,
  );
}

class _MembersRepository implements HouseholdRepository {
  _MembersRepository(this.roleError, this.invites);

  final Object roleError;
  final List<HouseholdInvite> invites;
  int memberReads = 0;
  final roleRequests = <String>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<HouseholdMember>> getHouseholdMembers(String householdId) async {
    memberReads++;
    return [
      _member('owner', 'Omar', HouseholdRole.owner),
      _member('member', 'Mina', HouseholdRole.member),
    ];
  }

  @override
  Future<List<HouseholdInvite>> getHouseholdInvites(String householdId) async =>
      invites;

  @override
  Future<void> removeMember(String memberId) async =>
      throw StateError('No element');

  @override
  Future<void> updateMemberRole(String memberId, HouseholdRole role) async {
    roleRequests.add('$memberId:${role.name}');
    throw roleError;
  }
}
