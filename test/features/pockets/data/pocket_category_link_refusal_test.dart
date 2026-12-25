import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneko/core/local_data/local_database_provider.dart';
import 'package:moneko/core/local_data/moneko_database.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/ui/notifications/app_mutation_error_provider.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/pockets/presentation/state/pockets_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../helpers/signed_in_session.dart';

class _FixtureAuth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'owner@example.com');
}

/// A queued "add this category to a Pocket" link (drag from Unassigned) that
/// the server refuses for good — the Pocket was deleted or the user left the
/// Space (PostgreSQL 42501, verified against the Local Supabase stack in
/// `qa-pockets.local.mjs`) — is a failed Pocket change. The user must be told
/// that the budget was not updated and Pockets must reload, not see the
/// generic "Error loading data" (Korean: "데이터 불러오기 오류").
void main() {
  final linkRequests = <String>[];
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      anonKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/rest/v1/envelope_category_links')) {
          linkRequests.add(request.body);
          return http.Response(
            jsonEncode({
              'code': '42501',
              'details': null,
              'hint': null,
              'message':
                  'new row violates row-level security policy for table '
                  '"envelope_category_links"',
            }),
            403,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  test(
    'a refused queued category link reports a Pocket failure and reloads Pockets',
    () async {
      await signInForTest('owner');
      final db = MonekoDatabase.inMemory();
      addTearDown(db.close);
      const mutationId = 'mobile:pockets_category_envelope-1_카페_1_1';
      await db.enqueueMutation(
        clientMutationId: mutationId,
        entityType: 'pocket_category',
        entityId: 'envelope-1:카페',
        operation: 'assign_pocket_category',
        payload: {
          'userId': 'owner',
          'pocketId': 'envelope-1',
          'category': '카페',
        },
      );
      final container = ProviderContainer(
        overrides: [
          localDatabaseProvider.overrideWith((ref) async => db),
          authProvider.overrideWith(_FixtureAuth.new),
        ],
      );
      addTearDown(container.dispose);
      final pocketsSignal = container.read(pocketsRefreshSignalProvider);

      final coordinator = await container.read(
        mobileOutboxSyncCoordinatorProvider.future,
      );
      await coordinator.drainOutbox();

      expect(linkRequests, hasLength(1));
      expect(
        (await db.getOutboxMutations()).single.status,
        localMutationStatusCancelled,
      );
      final notice = container.read(appMutationErrorProvider);
      expect(notice?.id, mutationId);
      expect(
        notice?.feature,
        'pockets',
        reason: 'shown as "Failed to update budget", not "Error loading data"',
      );
      expect(
        container.read(pocketsRefreshSignalProvider),
        greaterThan(pocketsSignal),
        reason: 'mounted Pockets drop the refused link from their snapshot',
      );
    },
  );
}
