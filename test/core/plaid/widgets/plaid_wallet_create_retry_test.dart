import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/testing.dart';
import 'package:moneko/core/plaid/models/bank_sync_review_session.dart';
import 'package:moneko/core/plaid/widgets/plaid_sync_review_page.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// save-wallet stores one wallet per clientMutationId, so retrying the
/// review must resend each bank account's own id.
void main() {
  final sent = <Map<String, dynamic>>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        sent.add(jsonDecode(request.body) as Map<String, dynamic>);
        throw const SocketException('reply lost');
      }),
    );
  });

  testWidgets('Retry after a lost reply resends the same wallet create', (
    tester,
  ) async {
    final session = BankSyncReviewSession.fromResponse(
      data: {
        'connectionId': 'connection-1',
        'accounts': [
          {'id': 'bank-1', 'name': 'Checking', 'currency': 'USD'},
        ],
      },
      flowReason: null,
      provider: 'plaid',
      targetHouseholdId: null,
      defaultAccountName: 'Account',
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlaidSyncReviewPage(session: session),
        ),
      ),
    );
    // The functions client encodes on an isolate, so requests need real time.
    Future<void> untilRefused(int requests) async {
      for (var i = 0; i < 50; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        if (sent.length == requests &&
            find.text('Retry').evaluate().isNotEmpty) {
          return;
        }
      }
      fail('expected $requests refused creates, saw ${sent.length}');
    }

    await untilRefused(1);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await untilRefused(2);

    expect(sent, hasLength(2));
    expect(sent.first['linkedBankAccountId'], 'bank-1');
    expect(sent.first['clientMutationId'], isA<String>());
    expect(sent.last['clientMutationId'], sent.first['clientMutationId']);
  });
}
