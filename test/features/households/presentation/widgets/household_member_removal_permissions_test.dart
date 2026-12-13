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

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pump(WidgetTester tester, String viewer, Widget child) async {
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
          home: child,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // The database lets only the Space owner remove members. An admin may
  // still change a member's role.
  for (final (viewer, canRemove) in [('admin', false), ('owner', true)]) {
    final outcome = canRemove ? 'offers' : 'does not offer';

    testWidgets('Space settings $outcome Remove to the $viewer', (
      tester,
    ) async {
      await pump(
        tester,
        viewer,
        const Scaffold(
          body: SingleChildScrollView(
            child: HouseholdMembersSection(householdId: _householdId),
          ),
        ),
      );

      await tester.tap(find.text('Mina'));
      await tester.pumpAndSettle();

      expect(find.text(l10n.makeAdmin), findsOneWidget);
      expect(find.text(l10n.remove), canRemove ? findsOneWidget : findsNothing);
    });

    testWidgets('the members page $outcome Remove to the $viewer', (
      tester,
    ) async {
      await pump(
        tester,
        viewer,
        const HouseholdMembersPage(householdId: _householdId),
      );

      await tester.tap(
        find.descendant(
          of: find.ancestor(of: find.text('Mina'), matching: find.byType(Card)),
          matching: find.byType(PopupMenuButton<String>),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(l10n.makeAdmin), findsOneWidget);
      expect(find.text(l10n.remove), canRemove ? findsOneWidget : findsNothing);
    });
  }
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
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<HouseholdMember>> getHouseholdMembers(String householdId) async =>
      [
        _member('owner', 'Omar', HouseholdRole.owner),
        _member('admin', 'Ada', HouseholdRole.admin),
        _member('member', 'Mina', HouseholdRole.member),
      ];

  @override
  Future<List<HouseholdInvite>> getHouseholdInvites(String householdId) async =>
      [];
}
