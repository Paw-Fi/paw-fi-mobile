import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/domain/repositories/household_repository.dart';
import 'package:moneko/features/households/presentation/pages/household_settings_page.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide Session, User;

const _spaceId = '11111111-1111-4111-8111-111111111111';
final _created = DateTime(2026);
final _english = lookupAppLocalizations(const Locale('en'));

final _space = Household(
  id: _spaceId,
  name: 'Casa',
  ownerId: 'owner',
  currency: 'EUR',
  createdAt: _created,
  updatedAt: _created,
);

/// Every read works, every write fails with [error].
class _Repository implements HouseholdRepository {
  late Object error;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<HouseholdMember>> getHouseholdMembers(String householdId) async =>
      [
        HouseholdMember(
          id: 'membership',
          householdId: _spaceId,
          userId: 'owner',
          userName: 'owner',
          role: HouseholdRole.owner,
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
  }) async => throw error;

  @override
  Future<void> deleteHousehold(String householdId) async => throw error;
}

Future<_Repository> _pump(
  WidgetTester tester, {
  Future<Household?> Function()? load,
}) async {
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
        householdProvider(
          _spaceId,
        ).overrideWith((ref) => load?.call() ?? Future.value(_space)),
        householdMembersProvider(_spaceId).overrideWith(
          (ref) => HouseholdMembersNotifier(repository, _spaceId),
        ),
        householdInvitesProvider(_spaceId).overrideWith(
          (ref) => HouseholdInvitesNotifier(repository, _spaceId),
        ),
      ],
      child: MaterialApp.router(
        theme: AppTheme.lightTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) =>
                  const HouseholdSettingsPage(householdId: _spaceId),
            ),
            GoRoute(
              path: '/plus-locked',
              builder: (_, state) =>
                  Text('Plus: ${state.uri.queryParameters['feature']}'),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repository;
}

/// Closes the toast and lets its timers finish.
Future<void> _close(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 10));
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  testWidgets('settings that could not be read say so and can be read again', (
    tester,
  ) async {
    var reads = 0;
    await _pump(
      tester,
      load: () async => ++reads == 1
          ? throw const PostgrestException(
              message: 'canceling statement due to statement timeout',
              code: '57014',
            )
          : _space,
    );

    expect(find.text(_english.errorLoadingHousehold), findsOneWidget);
    expect(find.textContaining('canceling'), findsNothing);

    await tester.tap(find.text(_english.tryAgain));
    await tester.pumpAndSettle();
    expect(find.text(_english.errorLoadingHousehold), findsNothing);
    expect(find.text('Casa'), findsWidgets);
    await _close(tester);
  });

  final failures = <(Object, String Function(String failure), String)>[
    // Not recognized as technical by the toast itself.
    (
      StateError('No element'),
      (failure) => failure,
      'No element',
    ),
    (
      const PostgrestException(message: 'new row violates check', code: '23514'),
      (failure) => failure,
      'violates',
    ),
    (
      const PostgrestException(message: 'Only the owner …', code: '42501'),
      (_) => _english.errorNoPermission,
      'Only the owner',
    ),
    (
      http.ClientException('SocketException: Failed host lookup: x.y'),
      (_) => _english.errorNoInternet,
      'host lookup',
    ),
    (
      const StorageException('Payload too large', statusCode: '413'),
      (_) => _english.errorImageTooLarge,
      'Payload',
    ),
  ];
  for (final (error, expected, raw) in failures) {
    testWidgets('a refused save never shows the raw error: $error', (
      tester,
    ) async {
      final repository = await _pump(tester);
      repository.error = error;
      await tester.enterText(find.byType(TextField).first, 'Casa 2');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Changes'));
      await tester.pump(const Duration(milliseconds: 500));

      expect(
        find.text(expected(_english.failedToUpdateHousehold)),
        findsOneWidget,
      );
      expect(find.textContaining(raw), findsNothing);
      await _close(tester);
    });
  }

  testWidgets('a refused deletion never shows the raw error', (tester) async {
    final repository = await _pump(tester);
    repository.error = StateError('No element');
    await tester.tap(find.text('Delete Space'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_english.delete).last);
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text(_english.failedToDelete), findsOneWidget);
    expect(find.textContaining('No element'), findsNothing);
    await _close(tester);
  });

  testWidgets('sharing a Space beyond the free limit offers Plus', (
    tester,
  ) async {
    final repository = await _pump(tester);
    repository.error = const PostgrestException(
      message: 'Moneko Plus is required to create more than one shared space.',
      code: 'P0001',
    );
    await tester.enterText(find.byType(TextField).first, '家');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Changes'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Plus: spaceCreation'), findsOneWidget);
    expect(find.text(_english.failedToUpdateHousehold), findsNothing);
    await _close(tester);
  });
}
