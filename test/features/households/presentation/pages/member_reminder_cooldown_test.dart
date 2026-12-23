import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/pages/household_member_details_page.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  final requests = <http.Request>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://reminder.test',
      anonKey: 'test',
      // No app_links plugin in tests: its late error would fail this test.
      authOptions: const FlutterAuthClientOptions(detectSessionInUri: false),
      httpClient: MockClient((request) async {
        requests.add(request);
        http.Response json(Object? body, int status) => http.Response(
          jsonEncode(body),
          status,
          request: request,
          headers: {'content-type': 'application/json'},
        );
        if (request.url.path.endsWith('/households-remind-member')) {
          return json({
            'error': 'Please wait 5 hour(s) before sending another reminder',
            'cooldown_ends_at': '2026-12-23T09:30:00.000Z',
          }, 429);
        }
        // The sender can read their own reminder of the last 24 hours.
        if (request.url.path.endsWith('/notification_events')) {
          return json([
            {'created_at': '2026-12-22T09:30:00.000Z'},
          ], 200);
        }
        return json([], 200);
      }),
    );
  });

  testWidgets('a repeated reminder says when the next one can be sent', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: HouseholdMemberDetailsPage(
            member: HouseholdMember(
              id: 'membership-a',
              householdId: 'household-1',
              userId: 'member-a',
              role: HouseholdRole.member,
              joinedAt: DateTime(2026, 1, 1),
              createdAt: DateTime(2026, 1, 1),
              updatedAt: DateTime(2026, 1, 1),
              userName: 'Avery',
            ),
            transactions: const [],
            currency: 'USD',
            householdId: 'household-1',
            initialStartDate: DateTime(2030, 1, 1),
            initialEndDate: DateTime(2030, 1, 31),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Nudge'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send Reminder'));
    // The Functions client decodes its reply on a real isolate.
    final cooldown = find.textContaining('You already reminded Avery');
    for (var i = 0; i < 50 && cooldown.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    expect(
      requests.where((r) => r.url.path.endsWith('/households-remind-member')),
      hasLength(1),
    );
    expect(cooldown, findsOneWidget);
    // Let the toast's own timer end.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });
}
