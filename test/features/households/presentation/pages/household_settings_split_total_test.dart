import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/widgets/custom_split_sheet.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/pages/household_settings_page.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:moneko/shared/widgets/calculator_keypad.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _spaceId = '11111111-1111-4111-8111-111111111111';
final _created = DateTime(2026);

final _space = Household(
  id: _spaceId,
  name: 'Casa',
  ownerId: 'owner',
  currency: 'EUR',
  createdAt: _created,
  updatedAt: _created,
);

class _Repository implements HouseholdRepository {
  final savedConfigs = <Map<String, dynamic>?>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<HouseholdMember>> getHouseholdMembers(String householdId) async =>
      [
        for (final id in ['owner', 'member'])
          HouseholdMember(
            id: 'membership-$id',
            householdId: _spaceId,
            userId: id,
            userName: id,
            role: id == 'owner' ? HouseholdRole.owner : HouseholdRole.member,
            joinedAt: _created,
            createdAt: _created,
            updatedAt: _created,
          ),
      ];

  @override
  Future<List<HouseholdInvite>> getHouseholdInvites(String householdId) async =>
      [];

  @override
  Future<Household> updateHousehold({
    required String householdId,
    String? name,
    String? coverImageUrl,
    String? themeColor,
    bool? isPortfolio,
    bool? autoSplitEnabled,
    Map<String, dynamic>? autoSplitConfig,
    bool updateAutoSplitConfig = false,
  }) async {
    savedConfigs.add(autoSplitConfig);
    return _space;
  }
}

void main() {
  for (final (typed, isSaved) in [('60', true), ('120', false)]) {
    testWidgets('a default split is saved only when it adds up: $typed %', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final repository = _Repository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentUserIdProvider.overrideWithValue('owner'),
            householdRepositoryProvider.overrideWithValue(repository),
            householdProvider(_spaceId).overrideWith((ref) async => _space),
            householdMembersProvider(_spaceId).overrideWith(
              (ref) => HouseholdMembersNotifier(repository, _spaceId),
            ),
            householdInvitesProvider(_spaceId).overrideWith(
              (ref) => HouseholdInvitesNotifier(repository, _spaceId),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const HouseholdSettingsPage(householdId: _spaceId),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Percent'));
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byType(CustomSplitEditor),
        matching: find.byType(TextField),
      );
      await tester.tapAt(tester.getCenter(field.first));
      await tester.pumpAndSettle();
      final keypad = find.byType(CalculatorKeypad);
      for (final digit in typed.split('')) {
        await tester.tap(
          find.descendant(of: keypad, matching: find.text(digit)),
        );
      }
      await tester.tap(
        find.descendant(of: keypad, matching: find.byIcon(Icons.check)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Changes'));
      await tester.pump(const Duration(milliseconds: 500));

      expect(repository.savedConfigs, hasLength(isSaved ? 1 : 0));
      if (isSaved) {
        expect(
          (repository.savedConfigs.single!['memberSplits'] as List).map(
            (split) => split['percentage'],
          ),
          [60.0, 40.0],
        );
      }
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }
}
