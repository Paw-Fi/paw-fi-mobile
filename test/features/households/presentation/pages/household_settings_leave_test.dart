import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/household_membership_l10n.dart';
import 'package:moneko/features/households/presentation/pages/household_settings_page.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _spaceId = '11111111-1111-4111-8111-111111111111';
const _otherSpaceId = '22222222-2222-4222-8222-222222222222';
const _ownerId = 'owner-user';
const _meId = 'member-user';
final _english = lookupAppLocalizations(const Locale('en'));

Household _space(String id, {String ownerId = _ownerId}) => Household(
  id: id,
  name: 'Casa',
  ownerId: ownerId,
  currency: 'EUR',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

HouseholdMember _member(String userId, HouseholdRole role) => HouseholdMember(
  id: 'membership-$userId',
  householdId: _spaceId,
  userId: userId,
  role: role,
  joinedAt: DateTime(2026),
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

class _Repository implements HouseholdRepository {
  _Repository(this.members);

  List<HouseholdMember> members;
  final events = <String>[];
  Future<void> Function() leave = () async {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<HouseholdMember>> getHouseholdMembers(String householdId) async {
    events.add('members');
    return members;
  }

  @override
  Future<List<HouseholdInvite>> getHouseholdInvites(String householdId) async =>
      [];

  @override
  Future<void> leaveHousehold(String householdId) async {
    events.add('leave:$householdId');
    await leave();
  }
}

class _Households extends UserHouseholdsNotifier {
  _Households(
    super.repository,
    super.userId,
    super.ref,
    this.events,
    this.remaining,
  ) : super(initialHouseholds: [_space(_spaceId), _space(_otherSpaceId)]);

  final List<String> events;
  final List<Household> Function() remaining;

  @override
  Future<void> load() async {
    events.add('households');
    state = AsyncData(remaining());
  }
}

class _Selection extends SelectedHouseholdNotifier {
  _Selection(super.ref, super.prefs, super.userId, this.events, this.next);

  final List<String> events;
  final List<Household> Function() next;

  @override
  Future<void> initialize({List<Household>? preloadedHouseholds}) async {
    events.add('selection');
    final households = next();
    state = households.isEmpty
        ? const SelectedHouseholdState()
        : SelectedHouseholdState(
            householdId: households.first.id,
            household: households.first,
          );
  }
}

class _Harness {
  _Harness(this.repository, {this.ownerId = _ownerId});

  final _Repository repository;
  final String ownerId;
  bool hasUnsyncedWork = false;
  List<Household> remaining = [_space(_otherSpaceId)];
  late ProviderContainer container;

  Future<void> mount(WidgetTester tester) async {
    // Tall enough that every section is built: "hidden" means really absent.
    tester.view.physicalSize = const Size(800, 8000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'moneko_view_mode': 'household'});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        currentUserIdProvider.overrideWithValue(_meId),
        householdRepositoryProvider.overrideWithValue(repository),
        sharedPreferencesProvider.overrideWithValue(prefs),
        householdProvider(
          _spaceId,
        ).overrideWith((ref) async => _space(_spaceId, ownerId: ownerId)),
        householdMembersProvider(
          _spaceId,
        ).overrideWith((ref) => HouseholdMembersNotifier(repository, _spaceId)),
        householdInvitesProvider(
          _spaceId,
        ).overrideWith((ref) => HouseholdInvitesNotifier(repository, _spaceId)),
        householdHasUnsyncedWorkProvider(
          _spaceId,
        ).overrideWith((ref) async => hasUnsyncedWork),
        userHouseholdsProvider.overrideWith(
          (ref, userId) => _Households(
            repository,
            userId,
            ref,
            repository.events,
            () => remaining,
          ),
        ),
        selectedHouseholdProvider.overrideWith(
          (ref) =>
              _Selection(ref, prefs, _meId, repository.events, () => remaining),
        ),
        viewModeProvider.overrideWith((ref) => ViewModeNotifier(prefs)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          const HouseholdSettingsPage(householdId: _spaceId),
                    ),
                  ),
                  child: const Text('Open settings'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();
  }

  Future<void> openLeaveConfirmation(WidgetTester tester) async {
    final leave = find.text(_english.spaceLeave);
    await tester.scrollUntilVisible(
      leave,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(leave);
    await tester.pumpAndSettle();
  }
}

/// Lets the toast's dismissal timer finish before the test ends.
Future<void> _drainToasts(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 8));
  await tester.pumpAndSettle();
}

// The page's own action reads "Leave Space"; only the dialog says "Leave".
Finder _confirmButton() => find.text(_english.leave);

void main() {
  testWidgets('Delete Space names the Space and says what every member loses', (
    tester,
  ) async {
    await _Harness(
      _Repository([_member(_meId, HouseholdRole.owner)]),
      ownerId: _meId,
    ).mount(tester);
    await tester.tap(find.text(_english.deleteHousehold));
    await tester.pumpAndSettle();

    expect(find.text(_english.deleteSpaceDescription('Casa')), findsOneWidget);
  });

  group('Leave Space', () {
    for (final role in [HouseholdRole.member, HouseholdRole.admin]) {
      testWidgets(
        'a ${role.name} confirms, leaves and lands on another Space',
        (tester) async {
          final repository = _Repository([
            _member(_ownerId, HouseholdRole.owner),
            _member(_meId, role),
          ]);
          final harness = _Harness(repository);
          await harness.mount(tester);

          await harness.openLeaveConfirmation(tester);
          expect(
            find.text(_english.spaceLeaveConfirmTitle('Casa')),
            findsOneWidget,
          );
          expect(
            find.textContaining(_english.spaceLeaveConfirmBody),
            findsOneWidget,
          );
          expect(
            find.textContaining(_english.spaceLeaveUnsyncedWarning),
            findsNothing,
          );
          expect(repository.events, isNot(contains('leave:$_spaceId')));

          await tester.tap(_confirmButton());
          await tester.pumpAndSettle();

          expect(repository.events, contains('leave:$_spaceId'));
          expect(
            repository.events.indexOf('households'),
            greaterThan(repository.events.indexOf('leave:$_spaceId')),
          );
          expect(
            repository.events.indexOf('selection'),
            greaterThan(repository.events.indexOf('households')),
          );
          expect(
            harness.container.read(selectedHouseholdProvider).householdId,
            _otherSpaceId,
          );
          expect(
            harness.container.read(viewModeProvider).mode,
            ViewMode.household,
          );
          expect(find.byType(HouseholdSettingsPage), findsNothing);
          expect(find.text(_english.spaceLeft('Casa')), findsOneWidget);
          await _drainToasts(tester);
        },
      );
    }

    testWidgets('leaving the last Space switches to Personal', (tester) async {
      final repository = _Repository([
        _member(_ownerId, HouseholdRole.owner),
        _member(_meId, HouseholdRole.member),
      ]);
      final harness = _Harness(repository)..remaining = [];
      await harness.mount(tester);
      await harness.openLeaveConfirmation(tester);
      await tester.tap(_confirmButton());
      await tester.pumpAndSettle();

      expect(
        harness.container.read(selectedHouseholdProvider).hasSelection,
        isFalse,
      );
      expect(harness.container.read(viewModeProvider).mode, ViewMode.personal);
      await _drainToasts(tester);
    });

    testWidgets('warns about unsynced work for this Space before leaving', (
      tester,
    ) async {
      final repository = _Repository([
        _member(_ownerId, HouseholdRole.owner),
        _member(_meId, HouseholdRole.member),
      ]);
      final harness = _Harness(repository)..hasUnsyncedWork = true;
      await harness.mount(tester);
      await harness.openLeaveConfirmation(tester);

      expect(
        find.textContaining(_english.spaceLeaveUnsyncedWarning),
        findsOneWidget,
      );
    });

    testWidgets('cancelling keeps the membership', (tester) async {
      final repository = _Repository([
        _member(_ownerId, HouseholdRole.owner),
        _member(_meId, HouseholdRole.member),
      ]);
      final harness = _Harness(repository);
      await harness.mount(tester);
      await harness.openLeaveConfirmation(tester);
      await tester.tap(find.text(_english.cancel).last);
      await tester.pumpAndSettle();

      expect(repository.events, isNot(contains('leave:$_spaceId')));
      expect(find.byType(HouseholdSettingsPage), findsOneWidget);
    });

    testWidgets('a leave that removed nothing is not reported as success', (
      tester,
    ) async {
      final repository = _Repository([
        _member(_ownerId, HouseholdRole.owner),
        _member(_meId, HouseholdRole.member),
      ])..leave = () async => throw const HouseholdMemberNotRemovedException();
      // The Space is still listed after the reload: the leave was refused.
      final harness = _Harness(repository)
        ..remaining = [_space(_spaceId), _space(_otherSpaceId)];
      await harness.mount(tester);
      await harness.openLeaveConfirmation(tester);
      final memberReads = repository.events
          .where((event) => event == 'members')
          .length;

      await tester.tap(_confirmButton());
      await tester.pumpAndSettle();

      expect(find.text(_english.spaceLeaveFailed), findsOneWidget);
      expect(find.byType(HouseholdSettingsPage), findsOneWidget);
      // What the server holds now is shown again.
      expect(repository.events, contains('households'));
      expect(
        repository.events.where((event) => event == 'members').length,
        greaterThan(memberReads),
      );
      expect(repository.events, isNot(contains('selection')));
      expect(harness.container.read(viewModeProvider).mode, ViewMode.household);
      // The action can be tried again.
      expect(find.text(_english.spaceLeave), findsOneWidget);
      await _drainToasts(tester);
    });

    testWidgets('a failed request keeps the membership and says so', (
      tester,
    ) async {
      final repository = _Repository([
        _member(_ownerId, HouseholdRole.owner),
        _member(_meId, HouseholdRole.member),
      ])..leave = () async => throw TimeoutException('offline');
      final harness = _Harness(repository);
      await harness.mount(tester);
      await harness.openLeaveConfirmation(tester);
      await tester.tap(_confirmButton());
      await tester.pumpAndSettle();

      expect(find.text(_english.spaceLeaveFailed), findsOneWidget);
      expect(find.textContaining('offline'), findsNothing);
      expect(find.byType(HouseholdSettingsPage), findsOneWidget);
      expect(repository.events, isNot(contains('selection')));
      await _drainToasts(tester);
    });

    testWidgets('closing the page mid-leave still finishes leaving', (
      tester,
    ) async {
      final left = Completer<void>();
      final repository = _Repository([
        _member(_ownerId, HouseholdRole.owner),
        _member(_meId, HouseholdRole.member),
      ])..leave = () => left.future;
      final harness = _Harness(repository)..remaining = [];
      await harness.mount(tester);
      await harness.openLeaveConfirmation(tester);
      await tester.tap(_confirmButton());
      await tester.pump();

      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      expect(find.byType(HouseholdSettingsPage), findsNothing);

      left.complete();
      await tester.pumpAndSettle();

      expect(
        repository.events,
        containsAllInOrder(['households', 'selection']),
      );
      expect(
        harness.container.read(selectedHouseholdProvider).hasSelection,
        isFalse,
      );
      expect(harness.container.read(viewModeProvider).mode, ViewMode.personal);
    });

    testWidgets('a leave that removed nothing because the membership is '
        'already gone is treated as left', (tester) async {
      final repository = _Repository([
        _member(_ownerId, HouseholdRole.owner),
        _member(_meId, HouseholdRole.member),
      ])..leave = () async => throw const HouseholdMemberNotRemovedException();
      final harness = _Harness(repository);
      await harness.mount(tester);
      await harness.openLeaveConfirmation(tester);
      await tester.tap(_confirmButton());
      await tester.pumpAndSettle();

      expect(find.text(_english.spaceLeaveFailed), findsNothing);
      expect(find.text(_english.spaceLeft('Casa')), findsOneWidget);
      expect(find.byType(HouseholdSettingsPage), findsNothing);
      expect(
        harness.container.read(selectedHouseholdProvider).householdId,
        _otherSpaceId,
      );
      await _drainToasts(tester);
    });

    testWidgets('the owner cannot leave (only delete)', (tester) async {
      final repository = _Repository([
        _member(_meId, HouseholdRole.owner),
        _member('someone', HouseholdRole.member),
      ]);
      final harness = _Harness(repository, ownerId: _meId);
      await harness.mount(tester);

      expect(find.text(_english.spaceLeave), findsNothing);
      expect(find.text(_english.deleteHousehold), findsOneWidget);
    });

    testWidgets('hidden while the caller is not a confirmed member', (
      tester,
    ) async {
      final repository = _Repository([_member(_ownerId, HouseholdRole.owner)]);
      final harness = _Harness(repository);
      await harness.mount(tester);

      expect(find.text(_english.spaceLeave), findsNothing);
    });
  });
}
