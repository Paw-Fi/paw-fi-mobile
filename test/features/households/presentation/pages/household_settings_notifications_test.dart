import 'package:adaptive_platform_ui/adaptive_platform_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/pages/household_settings_page.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/profile/data/notification_choices_repository.dart';
import 'package:moneko/features/profile/presentation/widgets/notification_choice_tile.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _spaceId = '11111111-1111-4111-8111-111111111111';
const _meId = 'member-user';

class _TestAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: _meId, email: 'me@example.com');
}

class _Households implements HouseholdRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<HouseholdMember>> getHouseholdMembers(String householdId) async =>
      [];

  @override
  Future<List<HouseholdInvite>> getHouseholdInvites(String householdId) async =>
      [];
}

class _Choices implements NotificationChoicesRepository {
  final saved = <(String, bool, String?)>[];

  @override
  Future<bool> isEnabled(String userId, {String? householdId}) async => true;

  @override
  Future<void> setEnabled(
    String userId,
    bool enabled, {
    String? householdId,
  }) async => saved.add((userId, enabled, householdId));
}

void main() {
  late _Choices choices;

  Future<void> open(WidgetTester tester, {required bool isPortfolio}) async {
    // Tall enough that every section is built: "hidden" means really absent.
    tester.view.physicalSize = const Size(800, 8000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    choices = _Choices();
    final households = _Households();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authProvider.overrideWith(_TestAuth.new),
          currentUserIdProvider.overrideWithValue(_meId),
          notificationChoicesRepositoryProvider.overrideWithValue(choices),
          householdRepositoryProvider.overrideWithValue(households),
          householdProvider(_spaceId).overrideWith(
            (ref) async => Household(
              id: _spaceId,
              name: 'Family',
              ownerId: 'owner-user',
              currency: 'EUR',
              isPortfolio: isPortfolio,
              createdAt: DateTime(2026),
              updatedAt: DateTime(2026),
            ),
          ),
          householdMembersProvider(_spaceId).overrideWith(
            (ref) => HouseholdMembersNotifier(households, _spaceId),
          ),
          householdInvitesProvider(_spaceId).overrideWith(
            (ref) => HouseholdInvitesNotifier(households, _spaceId),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: const HouseholdSettingsPage(householdId: _spaceId),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Family'), findsOneWidget);
  }

  testWidgets('a plain member of a Shared Space decides for themselves what '
      'they hear about the others', (tester) async {
    await open(tester, isPortfolio: false);
    expect(find.text('NOTIFICATIONS'), findsOneWidget);
    expect(find.text('Transactions by others'), findsOneWidget);

    final toggle = find.descendant(
      of: find.byType(NotificationChoiceTile),
      matching: find.byType(AdaptiveSwitch),
    );
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<AdaptiveSwitch>(toggle).value, isFalse);
    expect(choices.saved, [(_meId, false, _spaceId)]);
  });

  testWidgets('a Space without others has nothing to switch off', (
    tester,
  ) async {
    await open(tester, isPortfolio: true);
    expect(find.text('NOTIFICATIONS'), findsNothing);
    expect(find.byType(NotificationChoiceTile), findsNothing);
  });
}
