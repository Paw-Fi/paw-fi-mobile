import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/pages/household_members_page.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/widgets/household_members_section.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _householdId = '00000000-0000-4000-8000-000000000001';
const _names = {
  'owner': 'Omar',
  'admin': 'Ada',
  'admin-2': 'Anya',
  'member': 'Mina',
  'member-2': 'Milo',
};
final _l10n = lookupAppLocalizations(const Locale('en'));

/// Who may change whose role, per viewer: an admin only promotes plain
/// members; an admin's role (their own included) is the owner's to change;
/// nobody changes the owner's role or offers the owner role.
final _offered = <String, Map<String, String>>{
  'owner': {
    'admin': _l10n.makeMember,
    'admin-2': _l10n.makeMember,
    'member': _l10n.makeAdmin,
    'member-2': _l10n.makeAdmin,
  },
  'admin': {'member': _l10n.makeAdmin, 'member-2': _l10n.makeAdmin},
  'member': {},
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final onMembersPage in [false, true]) {
    final surface = onMembersPage ? 'the members page' : 'Space settings';
    for (final MapEntry(key: viewer, value: offered) in _offered.entries) {
      for (final MapEntry(key: target, value: name) in _names.entries) {
        final choice = offered[target];
        testWidgets('$surface offers the $viewer ${choice ?? 'no role change'} '
            'on the $target row', (tester) async {
          await _pump(tester, viewer, onMembersPage: onMembersPage);
          expect(find.text(name), findsOneWidget);

          if (onMembersPage) {
            final menu = find.descendant(
              of: find.ancestor(
                of: find.text(name),
                matching: find.byType(Card),
              ),
              matching: find.byType(PopupMenuButton<String>),
            );
            expect(menu, choice == null ? findsNothing : findsOneWidget);
            if (choice != null) await tester.tap(menu);
          } else {
            await tester.tap(find.text(name));
          }
          await tester.pumpAndSettle();

          if (!onMembersPage) {
            expect(
              find.byType(CupertinoActionSheet),
              choice == null ? findsNothing : findsOneWidget,
            );
          }
          for (final label in [_l10n.makeAdmin, _l10n.makeMember]) {
            expect(
              find.text(label),
              label == choice ? findsOneWidget : findsNothing,
            );
          }
        });
      }
    }
  }
}

Future<void> _pump(
  WidgetTester tester,
  String viewer, {
  required bool onMembersPage,
}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repository = _MembersRepository();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentUserIdProvider.overrideWithValue(viewer),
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
        home: onMembersPage
            ? const HouseholdMembersPage(householdId: _householdId)
            : const Scaffold(
                body: SingleChildScrollView(
                  child: HouseholdMembersSection(householdId: _householdId),
                ),
              ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _MembersRepository implements HouseholdRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<HouseholdMember>> getHouseholdMembers(String householdId) async {
    final joined = DateTime(2026);
    return [
      for (final MapEntry(key: userId, value: name) in _names.entries)
        HouseholdMember(
          id: 'member-$userId',
          householdId: _householdId,
          userId: userId,
          role: switch (userId) {
            'owner' => HouseholdRole.owner,
            'admin' || 'admin-2' => HouseholdRole.admin,
            _ => HouseholdRole.member,
          },
          joinedAt: joined,
          createdAt: joined,
          updatedAt: joined,
          userName: name,
        ),
    ];
  }

  @override
  Future<List<HouseholdInvite>> getHouseholdInvites(String householdId) async =>
      [];
}
