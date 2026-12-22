import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/households/data/services/household_service.dart';
import 'package:moneko/features/households/presentation/pages/household_join_page.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/utils/household_invite_refusal.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _token = 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8';
const _householdId = '00000000-0000-4000-8000-000000000001';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'anon',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        // No deep-link listener: app_links has no plugin in tests.
        detectSessionInUri: false,
      ),
      httpClient: MockClient((_) async => http.Response('{}', 200)),
    );
  });

  // households-accept-invite answers 200 for someone who is already a
  // member. Its 409s mean the invitation was used by someone else or is no
  // longer pending: the user has not joined.
  testWidgets('an invitation that was already used is not shown as joined', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          householdServiceProvider.overrideWithValue(_InviteService()),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const HouseholdJoinPage(initialToken: _token),
        ),
      ),
    );
    // The page validates a deep-linked token after a short delay.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    final join = find.text(l10n.joinHouseholdName('Casa'));
    await tester.ensureVisible(join);
    await tester.pumpAndSettle();
    await tester.tap(join);
    await tester.pumpAndSettle();

    expect(find.text(l10n.welcomeAboard), findsNothing);
    expect(find.text(l10n.unableToJoin), findsOneWidget);
    // Translated copy for the server's error_code, never its English text.
    expect(find.text(l10n.householdInviteAlreadyUsed), findsOneWidget);
    expect(
      find.text('This invitation has already been accepted'),
      findsNothing,
    );
  });

  for (final (code, copy) in [
    ('EXPIRED', l10n.householdInviteExpired),
    ('REVOKED', l10n.householdInviteRevoked),
    ('NOT_FOUND', l10n.householdInviteNotFound),
    (null, l10n.householdInviteFailed),
  ]) {
    testWidgets('a refused invitation ($code) shows translated copy', (
      tester,
    ) async {
      final service = _InviteService(
        validation: {
          'valid': false,
          if (code != null) 'error_code': code,
          'error': 'Server wording',
        },
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [householdServiceProvider.overrideWithValue(service)],
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const HouseholdJoinPage(initialToken: _token),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      expect(find.text(l10n.unableToJoin), findsOneWidget);
      expect(find.text(copy), findsOneWidget);
      expect(find.text('Server wording'), findsNothing);
      expect(service.validations, 1);
    });
  }
}

class _InviteService extends HouseholdService {
  _InviteService({this.validation}) : super(Supabase.instance.client);

  final Map<String, dynamic>? validation;
  int validations = 0;

  @override
  Future<Map<String, dynamic>> validateInvite(String token) async {
    validations++;
    return validation ??
        {
          'valid': true,
          'household': {'id': _householdId, 'name': 'Casa'},
          'inviter': {'full_name': 'Ana'},
        };
  }

  @override
  Future<Map<String, dynamic>> acceptInvite(String token) async =>
      throw const FunctionException(
        status: 409,
        details: {
          'error': 'This invitation has already been accepted',
          'error_code': 'ACCEPTED',
        },
        reasonPhrase: 'Conflict',
      );
}
